import ActivityKit
import AlarmKit
import AppIntents
import Foundation
import Observation
import SwiftUI
import TimerKit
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
            service.stop(item)
        }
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
        return .result()
    }
}

/// Keys of the `userInfo` of timer alert notifications.
enum TimerNotificationKey {
    static let timerID = "timerID"
    static let isMajor = "isMajor"
}

/// Schedules what alerts the user while the app is not in the foreground:
/// one AlarmKit alarm per running timer at its finish (when authorized and
/// enabled), plus time-sensitive notifications for intermediate alerts
/// (and for the finish when AlarmKit is unavailable).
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
    }

    private struct NotificationPlan: Sendable {
        var identifier: String
        var timerID: UUID
        var title: String
        var body: String
        var sound: String
        var date: Date
        var isMajor: Bool
    }

    private enum Operation: Sendable {
        case schedule(timerID: UUID, alarm: AlarmPlan?, notifications: [NotificationPlan])
        case cancel(timerID: UUID, keepAlerting: Bool)
        case clearPending(timerID: UUID)
        case purge(keeping: Set<UUID>)
    }

    /// Pending notification count per timer, for the global budget.
    private var notificationCounts: [UUID: Int] = [:]
    /// When to top up a timer whose upcoming alerts did not all fit.
    private var refillDates: [UUID: Date] = [:]
    /// Timers whose finish is covered by an AlarmKit alarm.
    private var alarmTimers: Set<UUID> = []
    private var queue: Task<Void, Never>?
    private var didRequestPermission = false
    private var usedAlarmKit: Bool?

    /// Whether the finish of `timerID` rings as a system alarm (so in-app playback can stay quiet).
    func hasSystemAlarm(for timerID: UUID) -> Bool { alarmTimers.contains(timerID) }

    /// Re-syncs everything after launch and follows the AlarmKit setting.
    func install(on service: TimerService) {
        resyncAll(service)
        observeSettings(service)
    }

    // MARK: TimerSideEffects

    func timerDidChange(_ item: TimerItem, change: TimerChange, service: TimerService) {
        switch change {
        case .started:
            requestPermissionIfNeeded(service)
            sync(item, service: service)
        case .paused, .resumed, .timeAdded, .edited, .stopped, .reset:
            sync(item, service: service)
        case .finished:
            // The AlarmKit alarm is ringing now: leave it to the user, drop leftovers only.
            notificationCounts[item.id] = nil
            refillDates[item.id] = nil
            enqueue(.clearPending(timerID: item.id))
        case .deleted:
            cancel(item.id)
        case .lapped:
            break
        }
    }

    func tick(_ items: [TimerItem], from: Date?, to: Date, service: TimerService) {
        for item in items {
            if let refill = refillDates[item.id], to >= refill { sync(item, service: service) }
        }
    }

    // MARK: Scheduling

    private func sync(_ item: TimerItem, service: TimerService, now: Date = .now) {
        let id = item.id
        guard let run = item.run, !run.isEnded, !run.isPaused else { return cancel(id) }
        let definition = run.definition
        let useAlarmKit = AlertPermissions.usesAlarmKit(settings: service.settings)

        var alarm: AlarmPlan?
        var finishNotification: NotificationPlan?
        if let finish = run.finishDate, finish > now {
            if useAlarmKit {
                // Snoozing an alarm should buy at least a minute.
                let snooze = service.quickAddAmounts(for: item).first { $0 >= 60 } ?? 60
                alarm = AlarmPlan(id: id, timerID: id, title: definition.name, colorHex: definition.colorHex,
                                  sound: definition.sound, date: finish, snoozeSeconds: snooze)
            } else {
                finishNotification = NotificationPlan(
                    identifier: Self.finishIdentifier(id), timerID: id, title: definition.name,
                    body: String(localized: "Time's up"), sound: definition.sound, date: finish, isMajor: true)
            }
        }

        let others = notificationCounts.filter { $0.key != id }.values.reduce(0, +)
        let budget = max(0, min(Self.perTimerLimit, Self.totalLimit - others) - (finishNotification == nil ? 0 : 1))
        let upcoming = AlertScheduler.upcoming(for: run, after: now).filter { entry in
            switch entry.alert.kind {
            case .countIn, .start, .finish: false
            default: entry.date.timeIntervalSince(now) > 0.5
            }
        }
        let chosen = Array(upcoming.prefix(budget))
        var notifications = chosen.enumerated().map { index, entry in
            NotificationPlan(
                identifier: Self.alertIdentifier(id, index), timerID: id, title: definition.name,
                body: AlertCue.text(for: entry.alert), sound: AlertCue.sound(for: entry.alert, run: run),
                date: entry.date, isMajor: entry.alert.isMajor)
        }
        if let finishNotification { notifications.append(finishNotification) }

        notificationCounts[id] = notifications.isEmpty ? nil : notifications.count
        // Top up once half of a truncated schedule has been delivered.
        refillDates[id] = upcoming.count > chosen.count && !chosen.isEmpty ? chosen[chosen.count / 2].date : nil
        setAlarm(alarm != nil, for: id)
        enqueue(.schedule(timerID: id, alarm: alarm, notifications: notifications))
    }

    /// Drops everything scheduled for `id`; `keepAlerting` leaves an alarm that is ringing right now.
    private func cancel(_ id: UUID, keepAlerting: Bool = false) {
        notificationCounts[id] = nil
        refillDates[id] = nil
        setAlarm(false, for: id)
        enqueue(.cancel(timerID: id, keepAlerting: keepAlerting))
    }

    /// Reschedules every active timer and drops alarms and notifications of timers that no longer run.
    private func resyncAll(_ service: TimerService) {
        usedAlarmKit = AlertPermissions.usesAlarmKit(settings: service.settings)
        let active = service.activeItems()
        let activeIDs = Set(active.map(\.id))
        for id in storedAlarmTimers() where !activeIDs.contains(id) { cancel(id, keepAlerting: true) }
        for item in active { sync(item, service: service) }
        enqueue(.purge(keeping: activeIDs))
    }

    private func requestPermissionIfNeeded(_ service: TimerService) {
        guard !didRequestPermission, !AppGroup.isUITesting else { return }
        didRequestPermission = true
        Task { [weak self] in
            _ = await AlertPermissions.request()
            self?.resyncAll(service)
        }
    }

    /// Re-syncs when the "use AlarmKit" setting changes.
    private func observeSettings(_ service: TimerService) {
        withObservationTracking {
            _ = service.settings
        } onChange: { [weak self] in
            Task { @MainActor in self?.settingsDidChange(service) }
        }
    }

    private func settingsDidChange(_ service: TimerService) {
        if AlertPermissions.usesAlarmKit(settings: service.settings) != usedAlarmKit { resyncAll(service) }
        observeSettings(service)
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

    private nonisolated static func identifiers(for id: UUID) -> [String] {
        (0..<perTimerLimit).map { alertIdentifier(id, $0) } + [finishIdentifier(id)]
    }

    // MARK: System calls (serialized, off the main actor)

    private func enqueue(_ operation: Operation) {
        let previous = queue
        queue = Task {
            await previous?.value
            await Self.perform(operation)
        }
    }

    private nonisolated static func perform(_ operation: Operation) async {
        let center = UNUserNotificationCenter.current()
        switch operation {
        case .schedule(let timerID, let alarm, let notifications):
            center.removePendingNotificationRequests(withIdentifiers: identifiers(for: timerID))
            // Without a new alarm, an alarm ringing for a timer now in overtime keeps ringing.
            cancelAlarm(timerID, keepAlerting: alarm == nil)
            if let alarm {
                if #available(iOS 26.1, *) { await schedule(alarm) }
            }
            for plan in notifications {
                guard let request = request(for: plan) else { continue }
                try? await center.add(request)
            }
        case .cancel(let timerID, let keepAlerting):
            center.removePendingNotificationRequests(withIdentifiers: identifiers(for: timerID))
            cancelAlarm(timerID, keepAlerting: keepAlerting)
        case .clearPending(let timerID):
            center.removePendingNotificationRequests(withIdentifiers: identifiers(for: timerID))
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
    private nonisolated static func schedule(_ plan: AlarmPlan) async {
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
        let configuration = AlarmManager.AlarmConfiguration<TimerAlarmMetadata>(
            schedule: .fixed(plan.date),
            attributes: attributes,
            stopIntent: AlarmStopIntent(timerID: plan.timerID),
            secondaryIntent: AlarmAddTimeIntent(timerID: plan.timerID, seconds: Int(plan.snoozeSeconds)),
            sound: sound
        )
        _ = try? await AlarmManager.shared.schedule(id: plan.id, configuration: configuration)
    }

    private nonisolated static func request(for plan: NotificationPlan) -> UNNotificationRequest? {
        let interval = plan.date.timeIntervalSinceNow
        guard interval > 0.5 else { return nil }
        let content = UNMutableNotificationContent()
        content.title = plan.title
        content.body = plan.body
        content.threadIdentifier = plan.timerID.uuidString
        content.interruptionLevel = .timeSensitive
        content.userInfo = [TimerNotificationKey.timerID: plan.timerID.uuidString, TimerNotificationKey.isMajor: plan.isMajor]
        if plan.sound != "none" {
            content.sound = UNNotificationSound(named: UNNotificationSoundName(rawValue: "\(plan.sound).wav"))
        }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        return UNNotificationRequest(identifier: plan.identifier, content: content, trigger: trigger)
    }
}
