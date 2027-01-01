import Foundation
import Observation
import TimerKit
import UserNotifications
import WatchKit

/// Local notifications for the watch's own runs; mirrored iPhone runs are not in
/// the service and so never get one. watchOS has no AlarmKit, so this is what
/// alerts whenever the app is not active.
///
/// `LocalAlertPlanner` decides what should be pending and `LocalAlertSlots` what to
/// change for that. A finished timer's pending repeats are its ringing while the app
/// is away: only the user acting on the timer, or opening it from its notification,
/// removes them.
@MainActor
@Observable
final class WatchAlerts: TimerSideEffects {
    /// Which alert a delivered notification was for.
    struct Delivered: Sendable {
        var timerID: UUID
        var runID: UUID
        var date: Date
        /// 0 = the alert itself; n = nth repeat of the finish.
        var repeatIndex: Int

        fileprivate init?(_ userInfo: [AnyHashable: Any]) {
            guard let timerID = (userInfo[WatchAlerts.timerIDKey] as? String).flatMap(UUID.init(uuidString:)),
                  let runID = (userInfo[WatchAlerts.runIDKey] as? String).flatMap(UUID.init(uuidString:)),
                  let date = userInfo[WatchAlerts.dateKey] as? Date,
                  let repeatIndex = userInfo[WatchAlerts.repeatIndexKey] as? Int else { return nil }
            self.timerID = timerID
            self.runID = runID
            self.date = date
            self.repeatIndex = repeatIndex
        }
    }

    private struct Request: Hashable, Sendable {
        var runID: UUID
        var repeatIndex: Int
        var date: Date
        var title: String
        var body: String
        var category: String
    }

    private enum Operation: Sendable {
        case update(timerID: UUID, LocalAlertSlots<Request>.Change)
        /// The user acted on the timer: nothing of it stays.
        case cancel(timerID: UUID)
        case removeDelivered
        /// Removes every pending notification but these.
        case purge(keeping: Set<String>)
    }

    private nonisolated static let timerIDKey = "timerID"
    private nonisolated static let runIDKey = "runID"
    private nonisolated static let dateKey = "date"
    private nonisolated static let repeatIndexKey = "repeatIndex"
    /// An alert that came due while its request waited its turn is still sent this much later.
    private nonisolated static let maxLateness: TimeInterval = 2
    private nonisolated static let stopAction = "stop"
    private nonisolated static let addActionPrefix = "add."
    /// Userinfo of the background refresh; matches the app's `.appRefresh` task.
    static let refreshIdentifier = "refresh"

    /// The user turned notifications off: timers only alert while the app is open.
    private(set) var isDenied = false
    /// Opens a timer whose notification was tapped.
    @ObservationIgnored var open: ((UUID) -> Void)?

    @ObservationIgnored private let service: TimerService
    @ObservationIgnored private let haptics: WatchHaptics
    @ObservationIgnored private var delegate: WatchNotificationDelegate?
    /// What each timer has pending; no entry = nothing.
    @ObservationIgnored private var scheduled: [UUID: LocalAlertSlots<Request>] = [:]
    /// By timer, the run whose finish the user answered by tapping its notification: it
    /// repeats no more, or it would cover the timer they just opened.
    @ObservationIgnored private var answered: [UUID: UUID] = [:]
    /// When to plan again, because the plan does not reach the end of every run.
    @ObservationIgnored private var refillDate: Date?
    /// "+N" amounts that have a registered category; 0 = Stop only.
    @ObservationIgnored private var amounts: Set<Int> = []
    @ObservationIgnored private var queue: Task<Void, Never>?
    @ObservationIgnored private var didRequestPermission = false

    init(service: TimerService, haptics: WatchHaptics) {
        self.service = service
        self.haptics = haptics
    }

    /// Call before the app finishes launching, so actions are delivered.
    func install() {
        let delegate = WatchNotificationDelegate(
            isFelt: { [weak self] alert in self?.isFelt(alert) ?? false },
            respond: { [weak self] action, timerID, runID in
                await self?.handle(action: action, timerID: timerID, runID: runID)
            })
        self.delegate = delegate
        UNUserNotificationCenter.current().delegate = delegate
        rebalance(afresh: true)
    }

    func appBecameActive() {
        enqueue(.removeDelivered)
        rebalance()
        Task { note(await Self.authorizationStatus()) }
    }

    // MARK: TimerSideEffects

    func timerDidChange(_ item: TimerItem, change: TimerChange, service: TimerService) {
        switch change {
        case .started where isPlanned(item):
            // A chain's next timer: what is pending for it, and for its later rounds in a
            // loop, is right already.
            break
        case .started, .paused, .resumed, .timeAdded, .stopped, .reset, .deleted:
            scheduled[item.id] = nil
            answered[item.id] = nil
            enqueue(.cancel(timerID: item.id))
        case .finished, .edited:
            break
        case .lapped:
            return
        }
        // A takeover from the iPhone arrives as `.edited` and is this watch's first start too.
        if change == .started || change == .edited, item.isActive { requestPermissionIfNeeded() }
        // A deletion is announced while the timer is still stored.
        rebalance(excluding: change == .deleted ? item.id : nil)
    }

    /// Ring lengths and the "+N" amounts follow the settings.
    func settingsDidChange(service: TimerService) {
        rebalance()
    }

    func tick(_ items: [TimerItem], from: Date?, to: Date, service: TimerService) {
        if let refillDate, to >= refillDate { rebalance(now: to) }
    }

    func settle() async {
        await queue?.value
    }

    // MARK: Planning

    /// Plans the notifications of all runs, those their chains will start included, and
    /// changes what is pending accordingly. `afresh`: what is pending is not known.
    func rebalance(now: Date = .now, excluding deleted: UUID? = nil, afresh: Bool = false) {
        // After a failed read, keep what is pending.
        guard let started = try? service.startedItems() else { return }
        if afresh { scheduled = [:] }
        /// By run.
        var labels: [UUID: (title: String, category: String)] = [:]
        var runs: [(run: TimerRun, ring: RingSettings)] = []
        var used: Set<Int> = []
        func add(_ run: TimerRun, of item: TimerItem) {
            let amount = run.timeline.isStopwatch
                ? 0 : Int(service.quickAddAmounts(for: item).first { $0 >= 60 } ?? 60)
            used.insert(amount)
            labels[run.id] = (run.definition.name, Self.category(amount))
            runs.append((run, service.settings.ring(for: run.definition)))
        }
        for item in started where item.id != deleted {
            if let run = item.run { add(run, of: item) }
        }
        let own = runs.map(\.run)

        // The app may be suspended when a chain fires: its timers alert all the same.
        var next: [UUID: (item: TimerItem, definition: TimerDefinition)] = [:]
        let followers = ChainProjection.followers(of: own, defaultCountIn: service.settings.defaultCountIn) { id in
            // A loop asks for the same timers again.
            if let known = next[id] { return known.definition }
            guard id != deleted, let item = service.item(id: id), !item.isArchived,
                  let definition = try? item.decodedDefinition() else { return nil }
            next[id] = (item, definition)
            return definition
        }
        for follower in followers {
            if let item = next[follower.definition.id]?.item { add(follower, of: item) }
        }
        register(used)

        let plan = LocalAlertPlanner.plan(runs, now: now)
        refillDate = plan.refillDate
        var requests: [UUID: [Request]] = [:]
        for alert in plan.alerts {
            guard let label = labels[alert.runID] else { continue }
            if alert.repeatIndex > 0, answered[alert.timerID] == alert.runID { continue }
            requests[alert.timerID, default: []].append(Request(
                runID: alert.runID, repeatIndex: alert.repeatIndex, date: alert.date,
                title: label.title, body: AlertCue.text(for: alert.alert), category: label.category))
        }

        for id in Set(requests.keys).union(scheduled.keys) {
            var slots = scheduled[id] ?? LocalAlertSlots()
            let change = slots.update(to: requests[id] ?? [], now: now) { $0.date }
            scheduled[id] = slots.requests.isEmpty ? nil : slots
            if !change.isEmpty { enqueue(.update(timerID: id, change)) }
        }
        if afresh {
            // After the additions, so there is no moment without anything pending.
            enqueue(.purge(keeping: Set(scheduled.flatMap { id, slots in
                slots.requests.keys.map { Self.identifier(for: id, slot: $0) }
            })))
        }

        // The system picks the actual moment.
        let chained = Set(followers.map(\.id))
        let wakes = own.compactMap { Self.wakeDate(for: $0, startsNext: chained.contains($0.chainedRunID), now: now) }
        if let wake = (wakes + [plan.refillDate].compactMap { $0 }).min() {
            WKApplication.shared().scheduleBackgroundRefresh(
                withPreferredDate: wake,
                userInfo: Self.refreshIdentifier as NSString,
                scheduledCompletion: { @Sendable _ in })
        }
    }

    /// When the suspended app should catch up with `run`: at its zero if that starts another
    /// timer, else once the user had time to react, to log the finish.
    private static func wakeDate(for run: TimerRun, startsNext: Bool, now: Date) -> Date? {
        guard let finish = run.finishDate else { return nil }
        let date = startsNext ? finish : finish.addingTimeInterval(60)
        if date > now { return date }
        // Overdue. Overtime that starts nothing has nothing left to catch up with.
        return startsNext || !run.timeline.overcount ? now : nil
    }

    /// Whether `item`'s run was planned before it started.
    private func isPlanned(_ item: TimerItem) -> Bool {
        guard let runID = item.run?.id, let slots = scheduled[item.id] else { return false }
        return slots.requests.values.contains { $0.runID == runID }
    }

    private func register(_ used: Set<Int>) {
        guard !used.isSubset(of: amounts) else { return }
        // Keeps earlier amounts: pending notifications still name their categories.
        amounts.formUnion(used)
        let stop = UNNotificationAction(identifier: Self.stopAction, title: String(localized: "Stop"),
                                        options: [.destructive])
        let categories = amounts.map { amount in
            var actions = [stop]
            if amount > 0 {
                actions.append(UNNotificationAction(identifier: Self.addActionPrefix + String(amount),
                                                    title: QuickAdd.label(TimeInterval(amount)), options: []))
            }
            return UNNotificationCategory(identifier: Self.category(amount), actions: actions, intentIdentifiers: [])
        }
        UNUserNotificationCenter.current().setNotificationCategories(Set(categories))
    }

    private static func category(_ amount: Int) -> String { "timer.\(amount)" }

    // MARK: Permission

    private func requestPermissionIfNeeded() {
        guard !didRequestPermission else { return }
        didRequestPermission = true
        Task { await ensureAuthorized() }
    }

    /// Whether this watch may alert with notifications; asks the user if that is still open.
    @discardableResult
    func ensureAuthorized() async -> Bool {
        guard !AppGroup.isUITesting else { return true }
        let status = await Self.authorizationStatus()
        guard status == .notDetermined else {
            note(status)
            return status != .denied
        }
        let granted = await Self.requestAuthorization()
        isDenied = !granted
        // Nothing added before the permission was kept.
        if granted { rebalance(afresh: true) }
        return granted
    }

    private func note(_ status: UNAuthorizationStatus) {
        let denied = status == .denied
        // Allowed again in Settings: the system may have dropped what was added meanwhile.
        if isDenied, !denied { rebalance(afresh: true) }
        isDenied = denied
    }

    private nonisolated static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    private nonisolated static func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    // MARK: Actions

    /// Whether `WatchHaptics` alerts in place of this notification. If not, it must show
    /// even with the app active, or nothing would alert.
    private func isFelt(_ alert: Delivered) -> Bool {
        // The notification can be a moment ahead of the refresh loop, which may only now
        // start a chain's next timer or a finish's ring.
        service.refresh()
        return haptics.covers(alert)
    }

    private func handle(action: String, timerID: UUID, runID: UUID?) async {
        service.refresh()
        if action == UNNotificationDefaultActionIdentifier {
            open?(timerID)
            // Only once it is over: a tap on an earlier alert says nothing about the finish.
            if let run = service.item(id: timerID)?.run, run.id == runID,
               run.isEnded || run.finishDate.map({ $0 <= .now }) == true {
                answered[timerID] = run.id
                rebalance()
            }
        } else if let item = service.item(id: timerID), let run = item.run, run.id == runID {
            // A notification of an earlier run must not touch the one started since.
            if action == Self.stopAction {
                service.stopAndClear(item)
            } else if action.hasPrefix(Self.addActionPrefix),
                      let seconds = TimeInterval(action.dropFirst(Self.addActionPrefix.count)) {
                service.addTime(item, seconds: seconds)
            }
        }
        await service.settle()
    }

    // MARK: System calls (serialized, off the main actor)

    private func enqueue(_ operation: Operation) {
        let previous = queue
        queue = Task {
            await previous?.value
            await Self.perform(operation)
        }
    }

    private nonisolated static func identifier(for timerID: UUID, slot: Int) -> String {
        "\(timerID.uuidString).\(slot)"
    }

    private nonisolated static func perform(_ operation: Operation) async {
        let center = UNUserNotificationCenter.current()
        switch operation {
        case .update(let timerID, let change):
            if !change.removed.isEmpty {
                center.removePendingNotificationRequests(
                    withIdentifiers: change.removed.map { identifier(for: timerID, slot: $0) })
            }
            for (slot, request) in change.added {
                let interval = request.date.timeIntervalSinceNow
                guard interval > -maxLateness else { continue }
                let content = UNMutableNotificationContent()
                content.title = request.title
                content.body = request.body
                // Also for timers without a sound: a silent notification may not tap the wrist.
                content.sound = .default
                content.interruptionLevel = .timeSensitive
                content.threadIdentifier = timerID.uuidString
                content.categoryIdentifier = request.category
                content.userInfo = [timerIDKey: timerID.uuidString, runIDKey: request.runID.uuidString,
                                    dateKey: request.date, repeatIndexKey: request.repeatIndex] as [String: Any]
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(interval, 0.1), repeats: false)
                try? await center.add(UNNotificationRequest(identifier: identifier(for: timerID, slot: slot),
                                                            content: content, trigger: trigger))
            }
        case .cancel(let timerID):
            let slots = (0..<LocalAlertPlanner.totalLimit).map { identifier(for: timerID, slot: $0) }
            center.removePendingNotificationRequests(withIdentifiers: slots)
            center.removeDeliveredNotifications(withIdentifiers: slots)
        case .removeDelivered:
            center.removeAllDeliveredNotifications()
        case .purge(let keeping):
            let stale = await center.pendingNotificationRequests().map(\.identifier).filter { !keeping.contains($0) }
            if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }
        }
    }

    // MARK: Delegate

    /// The system calls its delegate off the main actor, so only identifiers cross over.
    private final class WatchNotificationDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
        private let isFelt: @MainActor @Sendable (Delivered) -> Bool
        private let respond: @MainActor @Sendable (String, UUID, UUID?) async -> Void

        init(isFelt: @escaping @MainActor @Sendable (Delivered) -> Bool,
             respond: @escaping @MainActor @Sendable (String, UUID, UUID?) async -> Void) {
            self.isFelt = isFelt
            self.respond = respond
        }

        /// With the app active, a haptic and the screen replace the notification.
        func userNotificationCenter(
            _ center: UNUserNotificationCenter,
            willPresent notification: UNNotification,
            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
        ) {
            let alert = Delivered(notification.request.content.userInfo)
            nonisolated(unsafe) let complete = completionHandler
            Task { @MainActor [isFelt] in
                complete(alert.map { isFelt($0) } == true ? [] : [.banner, .sound, .list])
            }
        }

        func userNotificationCenter(
            _ center: UNUserNotificationCenter,
            didReceive response: UNNotificationResponse,
            withCompletionHandler completionHandler: @escaping () -> Void
        ) {
            let userInfo = response.notification.request.content.userInfo
            let action = response.actionIdentifier
            let timerID = (userInfo[WatchAlerts.timerIDKey] as? String).flatMap(UUID.init(uuidString:))
            let runID = (userInfo[WatchAlerts.runIDKey] as? String).flatMap(UUID.init(uuidString:))
            nonisolated(unsafe) let complete = completionHandler
            Task { @MainActor [respond] in
                if let timerID { await respond(action, timerID, runID) }
                complete()
            }
        }
    }
}
