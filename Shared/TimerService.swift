import Foundation
import Observation
import SwiftData
import TimerKit
#if canImport(WidgetKit)
import WidgetKit
#endif

/// What just happened to a timer, for side effects (alarms, Live Activities, sounds).
enum TimerChange: String, Sendable {
    case started, paused, resumed, timeAdded, lapped, stopped, finished, reset, edited, deleted
}

/// Side effects of timer changes. The app installs concrete implementations at
/// launch (AlarmKit / notifications, Live Activities, in-app sounds and speech);
/// in the widget extension none are installed and changes only update data and widgets.
@MainActor
protocol TimerSideEffects: AnyObject {
    /// Called after every user or system action on `item`.
    func timerDidChange(_ item: TimerItem, change: TimerChange, service: TimerService)
    /// Called by the UI refresh loop with the active items; `from == nil` on the first tick.
    func tick(_ items: [TimerItem], from: Date?, to: Date, service: TimerService)
}

extension TimerSideEffects {
    func tick(_ items: [TimerItem], from: Date?, to: Date, service: TimerService) {}
}

/// Single entry point for timer state changes, used by the UI, App Intents and
/// widgets. Persists runs, copies log events into `LogEntry`, records finished
/// runs and fans changes out to side effects and widgets.
@MainActor
@Observable
final class TimerService {
    static let shared = TimerService()

    let container: ModelContainer
    var context: ModelContext { container.mainContext }
    var settings: AppSettings { didSet { settings.save() } }
    /// Timer the UI should open next (set from `timers://timer/<id>` deep links).
    var openTimerID: UUID?
    @ObservationIgnored var sideEffects: [any TimerSideEffects] = []
    @ObservationIgnored private var lastTick: Date?

    init(container: ModelContainer = TimersSchema.makeContainer()) {
        self.container = container
        self.settings = AppSettings.load()
    }

    // MARK: Queries

    func allItems(includeArchived: Bool = false) -> [TimerItem] {
        let descriptor = FetchDescriptor<TimerItem>(sortBy: [SortDescriptor(\.sortIndex), SortDescriptor(\.createdAt)])
        let items = (try? context.fetch(descriptor)) ?? []
        return includeArchived ? items : items.filter { !$0.isArchived }
    }

    func activeItems() -> [TimerItem] { allItems(includeArchived: true).filter(\.isActive) }

    func item(id: UUID) -> TimerItem? {
        var descriptor = FetchDescriptor<TimerItem>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    /// Case-insensitive name lookup (exact match preferred, then prefix, then contains).
    func item(named name: String) -> TimerItem? {
        let needle = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let items = allItems()
        return items.first { $0.name.lowercased() == needle }
            ?? items.first { $0.name.lowercased().hasPrefix(needle) }
            ?? items.first { $0.name.lowercased().contains(needle) }
    }

    func boards() -> [TimerBoard] {
        (try? context.fetch(FetchDescriptor<TimerBoard>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []
    }

    /// The first board, created on demand.
    func defaultBoard() -> TimerBoard {
        if let board = boards().first { return board }
        let board = TimerBoard(name: String(localized: "Timers"), sortIndex: 0)
        context.insert(board)
        save()
        return board
    }

    // MARK: Library

    @discardableResult
    func create(_ definition: TimerDefinition, on board: TimerBoard? = nil) -> TimerItem {
        let target = board ?? defaultBoard()
        let nextIndex = (allItems(includeArchived: true).map(\.sortIndex).max() ?? -1) + 1
        let item = TimerItem(definition: definition, board: target, sortIndex: nextIndex)
        context.insert(item)
        save()
        notify(item, .edited)
        return item
    }

    func update(_ item: TimerItem, definition: TimerDefinition) {
        item.definition = definition
        save()
        notify(item, .edited)
    }

    @discardableResult
    func duplicate(_ item: TimerItem) -> TimerItem {
        create(item.definition.duplicated(), on: item.board)
    }

    func setArchived(_ item: TimerItem, _ archived: Bool) {
        if archived, item.isActive { stop(item) }
        item.isArchived = archived
        save()
        notify(item, .edited)
    }

    func delete(_ item: TimerItem) {
        if item.isActive { stop(item) }
        notify(item, .deleted)
        context.delete(item)
        save()
    }

    /// Rewrites `sortIndex` to match `ordered`.
    func reorder(_ ordered: [TimerItem]) {
        for (index, item) in ordered.enumerated() where item.sortIndex != index { item.sortIndex = index }
        save()
        reloadWidgets()
    }

    // MARK: Actions

    /// Starts (or restarts) a timer now.
    func start(_ item: TimerItem, at date: Date = .now) {
        followClockChange()
        if let run = item.run, !run.isEnded { stop(item, at: date) }
        item.run = TimerRun(definition: item.definition, defaultCountIn: settings.defaultCountIn, startedAt: date)
        item.persistedEventCount = 0
        commit(item, .started, at: date)
    }

    /// Creates a timer from a preset on the default board and starts it.
    @discardableResult
    func startPreset(_ preset: TimerDefinition, at date: Date = .now) -> TimerItem {
        let item = allItems().first { $0.name == preset.name && !$0.isActive } ?? create(preset.duplicated(name: preset.name))
        start(item, at: date)
        return item
    }

    func pause(_ item: TimerItem, at date: Date = .now) {
        mutate(item, .paused, at: date) { $0.pause(at: date) }
    }

    func resume(_ item: TimerItem, at date: Date = .now) {
        mutate(item, .resumed, at: date) { $0.resume(at: date) }
    }

    func togglePause(_ item: TimerItem, at date: Date = .now) {
        guard let run = item.run, !run.isEnded else { return start(item, at: date) }
        run.isPaused ? resume(item, at: date) : pause(item, at: date)
    }

    /// "+N". On a run that finished at zero (a ringing alarm's snooze) it restarts
    /// the countdown; the run's history record is redone when it finishes again.
    func addTime(_ item: TimerItem, seconds: TimeInterval = 60, at date: Date = .now) {
        followClockChange()
        guard var run = item.run, run.canAddTime else { return }
        let snoozes = run.isEnded
        if !snoozes { run.advance(to: date) }
        run.addTime(seconds, at: date)
        item.run = run
        if snoozes { deleteRecord(of: run) }
        commit(item, .timeAdded, at: date)
    }

    /// "+N" amounts for `item`: its own, else the app default.
    func quickAddAmounts(for item: TimerItem) -> [TimeInterval] {
        item.definition.quickAdd.map(QuickAdd.normalized) ?? settings.quickAddAmounts
    }

    /// Start-time amounts for `item`: its own list, else the app default (which may follow
    /// the quick-add buttons, the timer's own ones included).
    func startQuickAddAmounts(for item: TimerItem) -> [TimeInterval] {
        if let own = item.definition.startQuickAdd { return QuickAdd.normalized(own) }
        return settings.startQuickAddFollowsQuickAdd ? quickAddAmounts(for: item) : settings.customStartQuickAddAmounts
    }

    /// Whether start-time buttons show for `item`: an idle or ended countdown.
    func canAdjustStartTime(_ item: TimerItem) -> Bool {
        item.definition.canAdjustStartTime && !item.isActive
    }

    /// Lengthens (positive `seconds`) or shortens a countdown's saved duration before it starts.
    func adjustStartTime(_ item: TimerItem, by seconds: TimeInterval) {
        guard canAdjustStartTime(item) else { return }
        var definition = item.definition
        guard definition.adjustStartTime(by: seconds) else { return }
        // An ended run would keep showing "Done"; clear it so the face shows the new start time.
        if item.run != nil { reset(item) }
        update(item, definition: definition)
    }

    func lap(_ item: TimerItem, at date: Date = .now) {
        mutate(item, .lapped, at: date) { $0.lap(at: date) }
    }

    /// Stops a running timer (logged as stop after zero, cancel before).
    func stop(_ item: TimerItem, at date: Date = .now) {
        mutate(item, .stopped, at: date) { $0.stop(at: date) }
    }

    /// Clears an ended run so the timer shows its full duration again.
    func reset(_ item: TimerItem, at date: Date = .now) {
        if item.isActive { stop(item, at: date) }
        item.run = nil
        item.persistedEventCount = 0
        save()
        notify(item, .reset)
    }

    // MARK: Time

    /// Brings every active run up to `date`: back-fills log events (segment
    /// changes, finish, overtime) and finalizes runs that ended. Call at launch,
    /// on foreground and from the UI refresh loop.
    func refresh(at date: Date = .now) {
        followClockChange()
        let items = activeItems()
        for item in items {
            guard var run = item.run else { continue }
            let wasEnded = run.isEnded
            let eventCount = run.events.count
            run.advance(to: date)
            guard run.events.count != eventCount || run.isEnded != wasEnded else { continue }
            item.run = run
            persistEvents(of: item, run: run)
            if run.isEnded && !wasEnded {
                record(item, run: run)
                notify(item, .finished)
            }
        }
        save()
        for effect in sideEffects { effect.tick(items, from: lastTick, to: date, service: self) }
        lastTick = date
    }

    /// After a time-zone or clock change: keeps running timers' elapsed time and
    /// re-resolves clock-time alarms, then reschedules every alert.
    func handleClockChange(at date: Date = .now) {
        followClockChange(notifying: false)
        for item in activeItems() {
            guard var run = item.run else { continue }
            run.retargetAlarm(now: date)
            item.run = run
            notify(item, .edited)
        }
        save()
    }

    // MARK: Internals

    /// Detects a device clock change since the last check (also one made while the
    /// app was suspended or killed, as long as the device did not restart) and moves
    /// active runs with it, so a set clock never makes a timer jump. The anchor is in
    /// the app-group defaults so the app and its extensions correct each run once.
    private func followClockChange(notifying: Bool = true) {
        let defaults = AppGroup.defaults
        let current = ClockAnchor.now()
        let stored = defaults.data(forKey: Self.clockAnchorKey).flatMap { try? JSONDecoder().decode(ClockAnchor.self, from: $0) }
        let change = stored.flatMap { $0.clockChange(to: current) }
        if let change, abs(change) < ClockAnchor.tolerance { return }
        defaults.set(try? JSONEncoder().encode(current), forKey: Self.clockAnchorKey)
        guard let change else { return }
        var moved: [TimerItem] = []
        for item in activeItems() {
            guard var run = item.run else { continue }
            let before = run
            run.shiftClock(by: change)
            guard run != before else { continue }
            item.run = run
            moved.append(item)
        }
        guard !moved.isEmpty else { return }
        save()
        if notifying { for item in moved { notify(item, .edited) } }
    }

    private static let clockAnchorKey = "clockAnchor"

    private func deleteRecord(of run: TimerRun) {
        let id = run.id
        for record in (try? context.fetch(FetchDescriptor<RunRecord>(predicate: #Predicate { $0.id == id }))) ?? [] {
            context.delete(record)
        }
    }

    private func mutate(_ item: TimerItem, _ change: TimerChange, at date: Date, _ body: (inout TimerRun) -> Void) {
        followClockChange()
        guard var run = item.run, !run.isEnded else { return }
        run.advance(to: date)
        body(&run)
        item.run = run
        commit(item, change, at: date)
    }

    private func commit(_ item: TimerItem, _ change: TimerChange, at date: Date) {
        guard let run = item.run else { return }
        persistEvents(of: item, run: run)
        if run.isEnded { record(item, run: run) }
        save()
        notify(item, change)
    }

    private func persistEvents(of item: TimerItem, run: TimerRun) {
        let start = min(item.persistedEventCount, run.events.count)
        for event in run.events[start...] { context.insert(LogEntry(event)) }
        item.persistedEventCount = run.events.count
    }

    private func record(_ item: TimerItem, run: TimerRun) {
        guard let summary = RunSummary(run: run) else { return }
        let id = summary.id
        let existing = try? context.fetch(FetchDescriptor<RunRecord>(predicate: #Predicate { $0.id == id }))
        guard existing?.isEmpty ?? true else { return }
        context.insert(RunRecord(summary, colorHex: run.definition.colorHex, symbol: run.definition.symbol))
    }

    func save() {
        guard context.hasChanges else { return }
        try? context.save()
    }

    private func notify(_ item: TimerItem, _ change: TimerChange) {
        for effect in sideEffects { effect.timerDidChange(item, change: change, service: self) }
        reloadWidgets()
    }

    func reloadWidgets() {
        WidgetSnapshot.make(items: allItems(), now: .now).write()
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        ControlCenter.shared.reloadAllControls()
        #endif
    }
}
