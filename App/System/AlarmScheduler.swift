import ActivityKit
import AlarmKit
import AppIntents
import Foundation
import Observation
import SwiftUI
import TimerKit
import UIKit
import UserNotifications

/// Metadata attached to the AlarmKit alarm of a timer.
struct TimerAlarmMetadata: AlarmMetadata {
    var timerID: UUID
}

/// Stop button of a timer's system alarm: stops the timer.
struct AlarmStopIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Timer Alarm"
    static var isDiscoverable: Bool { false }

    @Parameter(title: "Timer ID")
    var timerID: String

    init() {}

    init(timerID: UUID) {
        self.timerID = timerID.uuidString
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let service = TimerService.shared
        if let id = UUID(uuidString: timerID), let item = service.item(id: id) {
            service.refresh()
            // A finished run is cleared, so it no longer counts as ringing.
            if item.isActive { service.stop(item) } else { service.reset(item) }
        }
        await service.settle()
        return .result()
    }
}

/// "+N" (snooze) button of a timer's system alarm: extends the timer, which reschedules the alarm.
struct AlarmAddTimeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Add Time to Timer Alarm"
    static var isDiscoverable: Bool { false }

    @Parameter(title: "Timer ID")
    var timerID: String

    @Parameter(title: "Seconds", default: 60)
    var seconds: Int

    init() {}

    init(timerID: UUID, seconds: Int) {
        self.timerID = timerID.uuidString
        self.seconds = seconds
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let service = TimerService.shared
        if let id = UUID(uuidString: timerID), let item = service.item(id: id) {
            service.refresh()
            service.addTime(item, seconds: TimeInterval(max(seconds, 1)))
        }
        await service.settle()
        return .result()
    }
}

/// Keys of the `userInfo` of timer alert notifications.
enum TimerNotificationKey {
    static let timerID = "timerID"
    /// The timer of a scheduled start. Apart from `timerID`: this one also shows with the app open.
    static let scheduledTimerID = "scheduledTimerID"
}

extension TimerService {
    /// What snoozing a ringing timer adds: snoozing should buy at least a minute.
    func snoozeAmount(for item: TimerItem) -> TimeInterval {
        quickAddAmounts(for: item).first { $0 >= 60 } ?? 60
    }
}

/// Schedules what alerts the user while the app is not in the foreground:
/// one AlarmKit alarm per running timer at its finish (when authorized and
/// enabled), plus time-sensitive notifications for intermediate alerts
/// (and for the finish when AlarmKit is unavailable). While the app is open a
/// finish rings in the app instead (see `RingHandoff`).
@MainActor
final class AlarmScheduler: TimerSideEffects {
    nonisolated static let perTimerLimit = 20
    /// iOS keeps at most 64 pending notifications per app.
    nonisolated static let totalLimit = 60
    private static let alarmMapKey = "alarmScheduler.alarmIDs.v1"

    private struct AlarmPlan: Sendable {
        var id: Alarm.ID
        var timerID: UUID
        var title: String
        var colorHex: String
        var sound: String
        var date: Date
        /// Seconds the alarm's "+N" button adds.
        var snoozeSeconds: TimeInterval
        /// The finish notification used instead if AlarmKit refuses the alarm.
        var fallback: NotificationPlan
    }

    private struct NotificationPlan: Equatable, Sendable {
        var identifier: String
        var timerID: UUID
        var title: String
        var body: String
        var sound: String
        var date: Date
        /// Set for a clock-time alarm's finish that rings at this local time, so it
        /// follows a time-zone change even while the app isn't running.
        var wallClock: ClockTime?
    }

    private enum Operation: Sendable {
        /// The finish: an alarm or a notification.
        case schedule(timerID: UUID, generation: Int, alarm: AlarmPlan?, finish: NotificationPlan?)
        /// Replaces the intermediate alerts.
        case alerts(timerID: UUID, [NotificationPlan])
        case cancel(timerID: UUID, keepAlerting: Bool)
        case clearPending(timerID: UUID)
        /// Drops the system's ring at zero; later reminders stay, in case the app leaves.
        case silence(timerID: UUID)
        /// A system alert for a timer that already reached zero, due in a second.
        case ringNow(AlarmPlan, generation: Int, useAlarmKit: Bool)
        case removeDelivered
        case purge(keeping: Set<UUID>)
    }

    /// The intermediate alerts each timer has pending; no entry = to be written again.
    private var scheduledAlerts: [UUID: [NotificationPlan]] = [:]
    /// When to share the budget again, because some upcoming alerts did not fit.
    private var refillDate: Date?
    /// Timers whose finish is covered by an AlarmKit alarm.
    private var alarmTimers: Set<UUID> = []
    /// Bumped on every change of a timer's alarm, to ignore results of superseded ones.
    private var generations: [UUID: Int] = [:]
    /// Timers whose scheduled start is a pending notification: they share the budget.
    var startNotifications: Set<UUID> = [] {
        didSet {
            // A freed slot goes to an alert that did not fit.
            if startNotifications.count < oldValue.count, refillDate != nil { rebalance(.shared) }
        }
    }
    private var authorizationWatch: Task<Void, Never>?
    /// As of the last check, nil before the first.
    private var notificationAccess: AlertAccess.Notifications?
    private var queue: Task<Void, Never>?
    /// Serializes start-alarm changes (see `AlarmScheduler+Schedule`).
    var startQueue: Task<Void, Never>?
    var startGenerations: [UUID: Int] = [:]
    /// Set once the permission prompt could actually show (the app was active).
    private var didRequestPermission = false
    private var usedAlarmKit: Bool?
    /// Default "+N" amounts when alarms were last synced (their snooze is one of them).
    private var usedQuickAdd: [TimeInterval]?
    /// Who rings each timer's finish: the system or the open app.
    private var handoffs: [UUID: RingHandoff] = [:]
    private var isAppActive = false
    private var alarmWatch: Task<Void, Never>?

    /// Whether the finish of `timerID` rings as a system alarm (so in-app playback can stay quiet).
    func hasSystemAlarm(for timerID: UUID) -> Bool {
        handoffs[timerID]?.ringing != .app && alarmTimers.contains(timerID)
            && AlarmManager.shared.authorizationState == .authorized
    }

    /// Whether any system alarm is ringing right now (so speech can stay out of its way).
    var isAlarmRinging: Bool {
        (try? AlarmManager.shared.alarms)?.contains { $0.state == .alerting } ?? false
    }

    /// Re-syncs everything after launch and follows the AlarmKit setting and permission.
    func install(on service: TimerService) {
        resyncAll(service)
        authorizationWatch = Task { [weak self] in
            for await _ in AlarmManager.shared.authorizationUpdates {
                self?.resyncIfPermissionsChanged(service)
            }
        }
        // A system alarm that goes off while the app is open moves into the app.
        alarmWatch = Task { [weak self] in
            for await alarms in AlarmManager.shared.alarmUpdates {
                self?.takeOverAlerting(alarms)
            }
        }
    }

    // MARK: Ring handoff

    /// At zero with the app open: true if the caller should now ring in the app
    /// (the system alarm is then cancelled).
    func takeOverRing(for timerID: UUID) -> Bool {
        let alerting = (try? AlarmManager.shared.alarms)?.contains { $0.id == timerID && $0.state == .alerting } ?? false
        // The caller starts the in-app ring itself.
        return feed(alerting ? .systemRang : .reachedZero, for: timerID, startsRing: false).contains(.ringInApp)
    }

    /// The app can no longer ring `timerID`: the system alerts right away.
    func handBackRing(for timerID: UUID) {
        feed(.appInactive, for: timerID)
    }

    /// Moves system alarms that are ringing into the app.
    func appBecameActive(_ service: TimerService) {
        isAppActive = true
        let alarms = try? AlarmManager.shared.alarms
        for (id, handoff) in handoffs {
            // Forget a system ring that was stopped while the app was away.
            if handoff.ringing == .system, !stillRings(id, alarms: alarms, service: service) {
                handoffs[id] = nil
            } else {
                feed(.appActive, for: id)
            }
        }
        takeOverAlerting(alarms ?? [])
        enqueue(.removeDelivered)
        // A timer started by Siri or Shortcuts could not ask.
        if service.activeItems().contains(where: { $0.run?.timeline.isStopwatch == false }) {
            requestPermissionIfNeeded(service)
        }
    }

    /// Hands whatever rings in the app back to the system.
    func appWillResignActive(_ service: TimerService) {
        guard isAppActive else { return }
        isAppActive = false
        let ringing = RingCenter.shared.ringing.map(\.id)
        for id in ringing { handBackRing(for: id) }
        RingCenter.shared.stopAll()
        // Only a system ring carries state over; the rest starts afresh with the current activity.
        handoffs = handoffs.filter { $0.value.ringing == .system }
        guard !ringing.isEmpty else { return }
        // The app may be suspended before the alerts are scheduled.
        let task = UIApplication.shared.beginBackgroundTask()
        Task {
            await settle()
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    private func takeOverAlerting(_ alarms: [Alarm]) {
        guard isAppActive else { return }
        for alarm in alarms where alarm.state == .alerting {
            // Start alarms have ids of their own, so they match no timer.
            guard let run = TimerService.shared.item(id: alarm.id)?.run, Self.zeroDate(of: run) != nil else { continue }
            feed(.systemRang, for: alarm.id)
        }
    }

    /// Whether the system still rings, or is about to, for a timer it was handed.
    private func stillRings(_ id: UUID, alarms: [Alarm]?, service: TimerService) -> Bool {
        guard let run = service.item(id: id)?.run, Self.zeroDate(of: run) != nil else { return false }
        // A stopped AlarmKit alarm is gone; a notification can't tell, so it still counts.
        guard alarmTimers.contains(id), let alarms else { return true }
        return alarms.contains { $0.id == id }
    }

    /// When the run reached zero; nil if it hasn't, or was stopped or paused.
    private nonisolated static func zeroDate(of run: TimerRun) -> Date? {
        if run.isEnded { return run.endReason == .finished ? run.endedAt : nil }
        guard !run.isPaused, let offset = run.timeline.finishOffset,
              let date = run.clock.date(forElapsed: offset),
              // A system alarm may fire a moment early.
              date.timeIntervalSinceNow < 1 else { return nil }
        return date
    }

    @discardableResult
    private func feed(_ event: RingHandoff.Event, for id: UUID, startsRing: Bool = true) -> [RingHandoff.Action] {
        var handoff = handoffs[id] ?? RingHandoff(appActive: isAppActive)
        let actions = handoff.handle(event)
        handoffs[id] = handoff
        for action in actions {
            switch action {
            case .scheduleSystemAlarm:
                // Only added time asks for this, and `timerDidChange` then syncs.
                break
            case .cancelSystemAlarm:
                setAlarm(false, for: id)
                _ = nextGeneration(id)
                enqueue(.silence(timerID: id))
            case .ringInApp:
                if startsRing { ringInApp(id) }
            case .stopRingInApp:
                RingCenter.shared.stop(timerID: id)
            case .ringSystemNow:
                ringSystemNow(id)
            case .clearDelivered:
                // A ringing alarm is only dismissed by `.cancelSystemAlarm`, never just tidied away.
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: Self.identifiers(for: id))
            }
        }
        return actions
    }

    /// The user acted on the timer: its ringing is over.
    private func endRing(_ id: UUID, _ event: RingHandoff.Event) {
        feed(event, for: id)
        handoffs[id] = nil
    }

    private func ringInApp(_ id: UUID) {
        let service = TimerService.shared
        guard let run = service.item(id: id)?.run, let zero = Self.zeroDate(of: run) else { return }
        let definition = run.definition
        let settings = service.settings.ring(for: definition)
        RingCenter.shared.start(
            RingCenter.Ringing(id: id, name: definition.name, colorHex: definition.colorHex,
                               symbol: definition.symbol, startedAt: zero, isOvertime: !run.isEnded),
            sound: definition.sound,
            duration: run.timeline.overcount ? settings.overtimeRing : settings.ring,
            settings: settings)
    }

    private func ringSystemNow(_ id: UUID) {
        let service = TimerService.shared
        guard let item = service.item(id: id), let run = item.run else { return }
        let definition = run.definition
        // The date is set when the call is made (see `perform`).
        let notification = NotificationPlan(
            identifier: Self.finishIdentifier(id), timerID: id, title: definition.name,
            body: String(localized: "Time's up"), sound: definition.sound, date: .now)
        let alarm = AlarmPlan(id: id, timerID: id, title: definition.name, colorHex: definition.colorHex,
                              sound: definition.sound, date: .now, snoozeSeconds: service.snoozeAmount(for: item),
                              fallback: notification)
        enqueue(.ringNow(alarm, generation: nextGeneration(id),
                         useAlarmKit: AlertPermissions.usesAlarmKit(settings: service.settings)))
    }

    /// Re-syncs when the setting or the permission moved finish alerts to or from AlarmKit, and when
    /// notifications were allowed since the last check: the system dropped what was added before.
    func resyncIfPermissionsChanged(_ service: TimerService) {
        if AlertPermissions.usesAlarmKit(settings: service.settings) != usedAlarmKit { resyncAll(service) }
        Task {
            let access = await AlertPermissions.notificationAccess()
            let before = notificationAccess
            notificationAccess = access
            if access == .authorized, before == .denied { resyncAll(service) }
        }
    }

    func settle() async {
        // Start alarms first: a refused one rebalances, which adds to `queue`.
        await startQueue?.value
        await queue?.value
    }

    /// Shares the notification budget: a slot for every finish and scheduled start, the
    /// rest for the running timers' intermediate alerts, earliest first. So a timer that
    /// got too little gets more as soon as others need less. Only timers whose share
    /// changed are rewritten.
    func rebalance(_ service: TimerService, now: Date = .now) {
        var timers: [(id: UUID, run: TimerRun, upcoming: ArraySlice<(date: Date, alert: ScheduledAlert)>)] = []
        var candidates: [(date: Date, timer: Int)] = []
        var finishes = 0
        var truncated = false
        for item in service.activeItems() {
            guard let run = item.run, !run.isPaused else { continue }
            let hasFinish = run.finishDate.map { $0 > now } ?? false
            if hasFinish { finishes += 1 }
            // Overtime reminders follow the timer's ring settings, also with the app closed.
            let upcoming = AlertScheduler.upcoming(for: run, after: now,
                                                   ring: service.settings.ring(for: run.definition)).filter { entry in
                switch entry.alert.kind {
                case .countIn, .start, .finish: false
                default: entry.date.timeIntervalSince(now) > 0.5
                }
            }
            // The finish is one of the timer's `perTimerLimit`.
            let capped = upcoming.prefix(Self.perTimerLimit - (hasFinish ? 1 : 0))
            if capped.count < upcoming.count { truncated = true }
            candidates += capped.map { (date: $0.date, timer: timers.count) }
            timers.append((item.id, run, capped))
        }
        candidates.sort { $0.date < $1.date }
        let chosen = candidates.prefix(max(0, Self.totalLimit - finishes - startNotifications.count))
        if chosen.count < candidates.count { truncated = true }
        // Share again once half of a truncated schedule has been delivered.
        refillDate = truncated && !chosen.isEmpty ? chosen[chosen.count / 2].date : nil

        var shares = [Int](repeating: 0, count: timers.count)
        for candidate in chosen { shares[candidate.timer] += 1 }
        for (timer, share) in zip(timers, shares) {
            let plans = timer.upcoming.prefix(share).enumerated().map { index, entry in
                NotificationPlan(
                    identifier: Self.alertIdentifier(timer.id, index), timerID: timer.id, title: timer.run.definition.name,
                    body: AlertCue.text(for: entry.alert), sound: AlertCue.sound(for: entry.alert, run: timer.run),
                    date: entry.date)
            }
            guard scheduledAlerts[timer.id] != plans else { continue }
            scheduledAlerts[timer.id] = plans
            enqueue(.alerts(timerID: timer.id, plans))
        }
    }

    // MARK: TimerSideEffects

    func timerDidChange(_ item: TimerItem, change: TimerChange, service: TimerService) {
        switch change {
        case .started, .paused, .stopped, .reset, .deleted: endRing(item.id, .stopped)
        // Also the system alarm's snooze button.
        case .timeAdded: endRing(item.id, .timeAdded)
        case .resumed, .finished, .edited, .lapped: break
        }
        switch change {
        case .started:
            requestPermissionIfNeeded(service)
            sync(item, service: service)
        case .paused, .resumed, .timeAdded, .edited, .stopped, .reset:
            sync(item, service: service)
        case .finished:
            // The AlarmKit alarm is ringing now: leave it to the user, drop leftovers only.
            scheduledAlerts[item.id] = nil
            enqueue(.clearPending(timerID: item.id))
        case .deleted:
            cancel(item.id)
        case .lapped:
            return
        }
        rebalance(service)
    }

    func tick(_ items: [TimerItem], from: Date?, to: Date, service: TimerService) {
        if let refillDate, to >= refillDate { rebalance(service, now: to) }
    }

    // MARK: Scheduling

    /// Schedules the finish of one timer; `rebalance` must follow for its other alerts.
    private func sync(_ item: TimerItem, service: TimerService, now: Date = .now) {
        let id = item.id
        guard let run = item.run, !run.isEnded, !run.isPaused else { return cancel(id) }
        let definition = run.definition
        let useAlarmKit = AlertPermissions.usesAlarmKit(settings: service.settings)

        var alarm: AlarmPlan?
        var finishNotification: NotificationPlan?
        if let finish = run.finishDate, finish > now {
            let notification = NotificationPlan(
                identifier: Self.finishIdentifier(id), timerID: id, title: definition.name,
                body: String(localized: "Time's up"), sound: definition.sound, date: finish,
                wallClock: Self.wallClockTime(of: run, finish: finish, now: now))
            if useAlarmKit {
                alarm = AlarmPlan(id: id, timerID: id, title: definition.name, colorHex: definition.colorHex,
                                  sound: definition.sound, date: finish, snoozeSeconds: service.snoozeAmount(for: item), fallback: notification)
            } else {
                finishNotification = notification
            }
        }

        // Write its alerts again too, in case the system dropped them (permission was off).
        scheduledAlerts[id] = nil
        // A new alarm is marked only once AlarmKit has taken it (see `finishScheduling`).
        if alarm == nil { setAlarm(false, for: id) }
        enqueue(.schedule(timerID: id, generation: nextGeneration(id), alarm: alarm, finish: finishNotification))
    }

    /// The alarm's time of day, when a non-repeating wall-clock schedule means `finish`:
    /// it is the next occurrence of that time. Added time and snoozes move the finish off it.
    private nonisolated static func wallClockTime(of run: TimerRun, finish: Date, now: Date) -> ClockTime? {
        guard case .alarm(let time) = run.definition.kind else { return nil }
        let calendar = Calendar.current
        let parts = calendar.dateComponents([.hour, .minute], from: finish)
        // The components differ for a time skipped by daylight saving.
        guard parts.hour == time.hour, parts.minute == time.minute,
              abs(time.nextOccurrence(after: now, calendar: calendar).timeIntervalSince(finish)) < 0.5 else { return nil }
        return time
    }

    private func nextGeneration(_ id: UUID) -> Int {
        let next = (generations[id] ?? 0) + 1
        generations[id] = next
        return next
    }

    private func finishScheduling(_ id: UUID, generation: Int, succeeded: Bool) {
        guard generations[id] == generation else { return }
        setAlarm(succeeded, for: id)
    }

    /// Drops everything scheduled for `id`; `keepAlerting` leaves an alarm that is ringing right now.
    private func cancel(_ id: UUID, keepAlerting: Bool = false) {
        scheduledAlerts[id] = nil
        _ = nextGeneration(id)
        setAlarm(false, for: id)
        enqueue(.cancel(timerID: id, keepAlerting: keepAlerting))
    }

    /// Reschedules every active timer and drops alarms and notifications of timers that no longer run.
    func resyncAll(_ service: TimerService) {
        usedAlarmKit = AlertPermissions.usesAlarmKit(settings: service.settings)
        usedQuickAdd = service.settings.quickAddAmounts
        // After a failed read, keep every alarm rather than cancel them all.
        guard let started = try? service.startedItems() else { return }
        let active = started.filter(\.isActive)
        // A run this build can't decode may still be active: keep its alarm too.
        let activeIDs = Set(started.filter { $0.isActive || $0.run == nil }.map(\.id))
        for id in storedAlarmTimers() where !activeIDs.contains(id) { cancel(id, keepAlerting: true) }
        // First, so that the timers' budget knows about the start notifications.
        service.rearmSchedules()
        for item in active { sync(item, service: service) }
        rebalance(service)
        enqueue(.purge(keeping: activeIDs.union(service.scheduledItems().map { Self.startAlarmID(for: $0.id) })))
    }

    private func requestPermissionIfNeeded(_ service: TimerService) {
        guard !didRequestPermission, !AppGroup.isUITesting else { return }
        // A start from Siri or Shortcuts runs in the background, where no prompt can show:
        // leave the request for when the app is next in front.
        guard isAppActive else { return }
        didRequestPermission = true
        Task { [weak self] in
            _ = await AlertPermissions.request()
            self?.resyncAll(service)
        }
    }

    /// Re-syncs when the "use AlarmKit" setting changes, or the default "+N" amounts
    /// that alarms snooze by.
    func settingsDidChange(service: TimerService) {
        if service.settings.quickAddAmounts != usedQuickAdd {
            resyncAll(service)
        } else {
            resyncIfPermissionsChanged(service)
        }
    }

    // MARK: Persistent alarm map (timer id → AlarmKit id)

    private func storedAlarmTimers() -> [UUID] {
        let map = AppGroup.defaults.dictionary(forKey: Self.alarmMapKey) as? [String: String] ?? [:]
        return map.keys.compactMap(UUID.init(uuidString:))
    }

    private func setAlarm(_ scheduled: Bool, for id: UUID) {
        if scheduled { alarmTimers.insert(id) } else { alarmTimers.remove(id) }
        var map = AppGroup.defaults.dictionary(forKey: Self.alarmMapKey) as? [String: String] ?? [:]
        let key = id.uuidString
        guard (map[key] != nil) != scheduled else { return }
        map[key] = scheduled ? key : nil
        AppGroup.defaults.set(map, forKey: Self.alarmMapKey)
    }

    // MARK: Identifiers

    private nonisolated static func alertIdentifier(_ id: UUID, _ index: Int) -> String { "\(id.uuidString).alert.\(index)" }
    private nonisolated static func finishIdentifier(_ id: UUID) -> String { "\(id.uuidString).finish" }

    nonisolated static func identifiers(for id: UUID) -> [String] {
        (0..<perTimerLimit).map { alertIdentifier(id, $0) } + [finishIdentifier(id)]
    }

    // MARK: System calls (serialized, off the main actor)

    private func enqueue(_ operation: Operation) {
        let previous = queue
        queue = Task { [weak self] in
            await previous?.value
            let succeeded = await Self.perform(operation)
            guard let succeeded else { return }
            switch operation {
            case .schedule(let id, let generation, _, _):
                self?.finishScheduling(id, generation: generation, succeeded: succeeded)
            case .ringNow(let plan, let generation, _):
                self?.finishScheduling(plan.timerID, generation: generation, succeeded: succeeded)
            default:
                break
            }
        }
    }

    /// Whether the planned alarm was taken; nil when the operation planned none.
    private nonisolated static func perform(_ operation: Operation) async -> Bool? {
        var succeeded: Bool?
        let center = UNUserNotificationCenter.current()
        switch operation {
        case .schedule(let timerID, _, let alarm, let finish):
            center.removePendingNotificationRequests(withIdentifiers: [finishIdentifier(timerID)])
            // Without a new alarm, an alarm ringing for a timer now in overtime keeps ringing.
            cancelAlarm(timerID, keepAlerting: alarm == nil)
            if let alarm {
                var scheduled = false
                if #available(iOS 26.1, *) { scheduled = await schedule(alarm) }
                if !scheduled, let request = Self.request(for: alarm.fallback) { try? await center.add(request) }
                succeeded = scheduled
            }
            if let finish, let request = request(for: finish) { try? await center.add(request) }
        case .alerts(let timerID, let plans):
            center.removePendingNotificationRequests(
                withIdentifiers: (0..<perTimerLimit).map { alertIdentifier(timerID, $0) })
            for plan in plans {
                guard let request = request(for: plan) else { continue }
                try? await center.add(request)
            }
        case .cancel(let timerID, let keepAlerting):
            center.removePendingNotificationRequests(withIdentifiers: identifiers(for: timerID))
            cancelAlarm(timerID, keepAlerting: keepAlerting)
        case .clearPending(let timerID):
            center.removePendingNotificationRequests(withIdentifiers: identifiers(for: timerID))
        case .silence(let timerID):
            center.removePendingNotificationRequests(withIdentifiers: [finishIdentifier(timerID)])
            cancelAlarm(timerID, keepAlerting: false)
        case .ringNow(var alarm, _, let useAlarmKit):
            cancelAlarm(alarm.id, keepAlerting: false)
            alarm.date = .now + 1
            alarm.fallback.date = alarm.date
            var scheduled = false
            if useAlarmKit, #available(iOS 26.1, *) { scheduled = await schedule(alarm) }
            if !scheduled {
                alarm.fallback.date = .now + 1
                if let request = request(for: alarm.fallback) { try? await center.add(request) }
            }
            succeeded = scheduled
        case .removeDelivered:
            let identifiers = await center.deliveredNotifications()
                .filter { $0.request.content.userInfo[TimerNotificationKey.timerID] != nil }
                .map(\.request.identifier)
            center.removeDeliveredNotifications(withIdentifiers: identifiers)
        case .purge(let keeping):
            let stale = await center.pendingNotificationRequests().map(\.identifier).filter { identifier in
                guard let prefix = identifier.split(separator: ".").first,
                      let id = UUID(uuidString: String(prefix)) else { return false }
                return !keeping.contains(id)
            }
            if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }
            for alarm in (try? AlarmManager.shared.alarms) ?? []
            where !keeping.contains(alarm.id) && alarm.state != .alerting {
                try? AlarmManager.shared.cancel(id: alarm.id)
            }
        }
        return succeeded
    }

    private nonisolated static func cancelAlarm(_ id: Alarm.ID, keepAlerting: Bool) {
        let manager = AlarmManager.shared
        guard let alarm = (try? manager.alarms)?.first(where: { $0.id == id }) else { return }
        if alarm.state == .alerting {
            guard !keepAlerting else { return }
            try? manager.stop(id: id)
        }
        try? manager.cancel(id: id)
    }

    @available(iOS 26.1, *)
    private nonisolated static func schedule(_ plan: AlarmPlan) async -> Bool {
        let tint = Color(hex: plan.colorHex)
        let addTime = AlarmButton(text: "\(QuickAdd.label(plan.snoozeSeconds))", textColor: tint, systemImageName: "plus")
        let alert = AlarmPresentation.Alert(
            title: LocalizedStringResource(stringLiteral: plan.title),
            secondaryButton: addTime,
            secondaryButtonBehavior: .custom
        )
        let attributes = AlarmAttributes<TimerAlarmMetadata>(
            presentation: AlarmPresentation(alert: alert),
            metadata: TimerAlarmMetadata(timerID: plan.timerID),
            tintColor: tint
        )
        let sound: AlertConfiguration.AlertSound = plan.sound == "none" ? .default : .named("\(plan.sound).wav")
        let schedule: Alarm.Schedule = if let time = plan.fallback.wallClock {
            .relative(Alarm.Schedule.Relative(
                time: Alarm.Schedule.Relative.Time(hour: time.hour, minute: time.minute), repeats: .never))
        } else {
            .fixed(plan.date)
        }
        let configuration = AlarmManager.AlarmConfiguration<TimerAlarmMetadata>(
            schedule: schedule,
            attributes: attributes,
            stopIntent: AlarmStopIntent(timerID: plan.timerID),
            secondaryIntent: AlarmAddTimeIntent(timerID: plan.timerID, seconds: Int(plan.snoozeSeconds)),
            sound: sound
        )
        do {
            _ = try await AlarmManager.shared.schedule(id: plan.id, configuration: configuration)
            return true
        } catch {
            return false
        }
    }

    private nonisolated static func request(for plan: NotificationPlan) -> UNNotificationRequest? {
        let interval = plan.date.timeIntervalSinceNow
        guard interval > 0.5 else { return nil }
        let content = UNMutableNotificationContent()
        content.title = plan.title
        content.body = plan.body
        content.threadIdentifier = plan.timerID.uuidString
        content.interruptionLevel = .timeSensitive
        content.userInfo = [TimerNotificationKey.timerID: plan.timerID.uuidString]
        if plan.sound != "none" {
            content.sound = UNNotificationSound(named: UNNotificationSoundName(rawValue: "\(plan.sound).wav"))
        }
        let trigger: UNNotificationTrigger = if let time = plan.wallClock {
            // No time zone in the components: matched against the device's current one.
            UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: time.hour, minute: time.minute, second: 0),
                                          repeats: false)
        } else {
            UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        }
        return UNNotificationRequest(identifier: plan.identifier, content: content, trigger: trigger)
    }
}
