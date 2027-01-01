import Foundation
import Observation
import os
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
    /// Returns once the system calls started by earlier changes are done.
    func settle() async
    /// Called after the app settings changed (and were saved).
    func settingsDidChange(service: TimerService)
}

extension TimerSideEffects {
    func tick(_ items: [TimerItem], from: Date?, to: Date, service: TimerService) {}
    func settingsDidChange(service: TimerService) {}
    func settle() async {}
}

/// Why a timer started now would end without any alert.
enum MissingAlerts: Sendable { case notAsked, denied }

/// Single entry point for timer state changes, used by the UI, App Intents and
/// widgets. Persists runs, copies log events into `LogEntry`, records finished
/// runs and fans changes out to side effects and widgets.
@MainActor
@Observable
final class TimerService {
    static let shared = TimerService()

    let container: ModelContainer
    /// Why the store could not be opened; `container` is then an empty stand-in.
    let storeError: (any Error)?
    /// The last save failed. Changes stay pending and are retried by the next `save()`.
    private(set) var saveFailed = false
    var context: ModelContext { container.mainContext }
    var settings: AppSettings { didSet { settingsChanged() } }
    /// Timer the UI should open next (set from `timers://timer/<id>` deep links and notification taps).
    var openTimerID: UUID?
    /// Counts the timers opened that way: open sheets close when it changes.
    var openedTimers = 0
    /// A sheet has unsaved input, so `openTimerID` waits until it is closed.
    var sheetHoldsEdits = false
    @ObservationIgnored var sideEffects: [any TimerSideEffects] = []
    @ObservationIgnored private var lastTick: Date?
    @ObservationIgnored var startAlarms: (any StartAlarmScheduling)?
    /// The paired iPhone or watch, once the app has linked to it.
    @ObservationIgnored weak var peer: (any TimerPeer)?
    /// Whether this device may show no alert at all (set by the app; Siri says so when it starts a timer).
    @ObservationIgnored var missingAlerts: (@MainActor () async -> MissingAlerts?)?
    /// Called when timers are added, renamed, given another symbol, archived, unarchived or deleted (the app
    /// refreshes its Siri phrases). Not called for run changes.
    @ObservationIgnored var onTimersListChanged: (@MainActor () -> Void)?
    /// Settings the side effects and widgets last saw, to skip no-op assignments.
    @ObservationIgnored private var appliedSettings: AppSettings

    init(container: ModelContainer? = nil) {
        // Settings first: `load()` tells a fresh install from an old one by whether the store exists.
        // UI tests start from default settings, like their in-memory store: settings live in the
        // app-group defaults, so ones a test changed would otherwise carry into later launches.
        let settings = AppGroup.isUITesting ? AppSettings() : AppSettings.load()
        self.settings = settings
        self.appliedSettings = settings
        let opened = container.map { (container: $0, error: (any Error)?.none) } ?? TimersSchema.openOrStandIn()
        self.container = opened.container
        self.storeError = opened.error
    }

    /// Waits for alarms, notifications and Live Activities to match the store. Every
    /// App Intent calls this before returning: the process may be suspended right after.
    func settle() async {
        for effect in sideEffects { await effect.settle() }
    }

    // MARK: Queries

    func allItems(includeArchived: Bool = false) -> [TimerItem] {
        let descriptor = FetchDescriptor<TimerItem>(sortBy: [SortDescriptor(\.sortIndex), SortDescriptor(\.createdAt)])
        let items = (try? context.fetch(descriptor)) ?? []
        return includeArchived ? items : items.filter { !$0.isArchived }
    }

    /// Items with run data. Throws, so "could not read" is not mistaken for "nothing runs".
    func startedItems() throws -> [TimerItem] {
        try context.fetch(FetchDescriptor<TimerItem>(
            predicate: #Predicate { $0.runData != nil },
            sortBy: [SortDescriptor(\.sortIndex), SortDescriptor(\.createdAt)]))
    }

    func activeItems() -> [TimerItem] { ((try? startedItems()) ?? []).filter(\.isActive) }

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
        onTimersListChanged?()
        return item
    }

    func update(_ item: TimerItem, definition: TimerDefinition) {
        let relisted = item.definition.name != definition.name || item.definition.symbol != definition.symbol
        item.definition = definition
        save()
        armSchedule(item)
        notify(item, .edited)
        if let group = item.run?.finishGroup { realign(group) }
        if relisted { onTimersListChanged?() }
    }

    @discardableResult
    func duplicate(_ item: TimerItem) -> TimerItem {
        create(item.definition.duplicated(name: String(localized: "\(item.definition.name) copy")), on: item.board)
    }

    func setArchived(_ item: TimerItem, _ archived: Bool) {
        if archived, item.isActive { suppressChain(item); stop(item) }
        let changed = item.isArchived != archived
        item.isArchived = archived
        save()
        armSchedule(item)
        notify(item, .edited)
        if changed { onTimersListChanged?() }
    }

    func delete(_ item: TimerItem) {
        if item.isActive { suppressChain(item); stop(item) }
        notify(item, .deleted)
        startAlarms?.setStartAlarm(nil, for: item.id)
        context.delete(item)
        save()
        // `notify` ran while the timer still existed: write the snapshot again without it.
        reloadWidgets()
        onTimersListChanged?()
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
        guard item.isReadable else { return }
        followClockChange()
        if let run = item.run, !run.isEnded { suppressChain(item); stop(item, at: date) }
        item.run = TimerRun(definition: item.definition, defaultCountIn: settings.defaultCountIn, startedAt: date)
        item.persistedEventCount = 0
        commit(item, .started, at: date)
    }

    /// Creates a timer from a preset on the default board and starts it. `preset` is the
    /// library definition as shown to the user (`PresetText.localized`), so the timer keeps those names.
    @discardableResult
    func startPreset(_ preset: TimerDefinition, at date: Date = .now) -> TimerItem {
        let elsewhere = peerRunningIDs(now: date)
        let item = allItems().first { $0.name == preset.name && !$0.isActive && !elsewhere.contains($0.id) }
            ?? create(preset.duplicated(name: preset.name))
        start(item, at: date)
        return item
    }

    /// Timers running on the other device: a second start here would run one of them on both.
    func peerRunningIDs(now: Date = .now) -> Set<UUID> {
        Set((peer?.peerRuns(now: now) ?? []).filter { !$0.isEnded }.map(\.definition.id))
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

    /// Cuts a running or paused countdown so it lasts `total` in all. False if it can't be.
    func shorten(_ item: TimerItem, to total: TimeInterval, at date: Date = .now) -> Bool {
        followClockChange()
        guard var run = item.run, run.shorten(to: total, at: date) else { return false }
        item.run = run
        commit(item, .timeAdded, at: date)
        return true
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

    /// Takes back the last lap of a running or paused run.
    func undoLastLap(_ item: TimerItem, at date: Date = .now) {
        guard item.run?.laps.isEmpty == false else { return }
        mutate(item, .lapped, at: date) { run in
            if let lap = run.undoLastLap() { deleteLogEntry(of: lap, runID: run.id) }
        }
    }

    /// Names or annotates the lap numbered `index`; blank text clears the field.
    func setLapLabel(_ item: TimerItem, index: Int, name: String?, note: String?) {
        mutate(item, .edited, at: .now) { $0.setLapLabel(index: index, name: name, note: note) }
    }

    /// Removes the lap numbered `index`, merging its time into the next one.
    func deleteLap(_ item: TimerItem, index: Int) {
        mutate(item, .edited, at: .now) { run in
            guard let lap = run.laps.first(where: { $0.index == index }) else { return }
            run.deleteLap(index: index)
            deleteLogEntry(of: lap, runID: run.id)
        }
    }

    /// Stops a running timer (logged as stop after zero, cancel before).
    func stop(_ item: TimerItem, at date: Date = .now) {
        mutate(item, .stopped, at: date) { $0.stop(at: date) }
    }

    /// Clears an ended run so the timer shows its full duration again.
    func reset(_ item: TimerItem, at date: Date = .now) {
        if item.isActive { suppressChain(item); stop(item, at: date) }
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
        // Before advancing: an alarm past its old zone's time may not be due in this one.
        followTimeZoneChange(at: date)
        runDueSchedules(at: date)
        let items = activeItems()
        var advanced: [TimerItem] = []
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
            advanced.append(item)
        }
        // After every run is up to date, so a follower sees which timers are still running.
        for item in advanced { fireChain(item, at: date) }
        save()
        for effect in sideEffects { effect.tick(items, from: lastTick, to: date, service: self) }
        lastTick = date
    }

    /// Runs `handleClockChange` if the time zone differs from the last one seen, also
    /// one changed while the app was suspended or killed.
    func followTimeZoneChange(at date: Date = .now) {
        // Extensions schedule nothing: leave the change for the app to act on.
        guard storeError == nil, !AppGroup.isExtension else { return }
        if let stored = AppGroup.defaults.string(forKey: Self.timeZoneKey), stored != TimeZone.current.identifier {
            handleClockChange(at: date)
        } else {
            _ = noteTimeZone(at: date)
        }
    }

    /// After a time-zone or clock change: keeps running timers' elapsed time and
    /// re-resolves clock-time alarms, then reschedules every alert.
    func handleClockChange(at date: Date = .now) {
        followClockChange(notifying: false)
        let oldZoneSeen = noteTimeZone(at: date)
        for item in activeItems() {
            guard var run = item.run else { continue }
            // After a zone change, resolve from when the old zone was last seen: the old
            // zone's fire date may have passed although the alarm is still due here, or the
            // alarm may already have rung here (which must not move it to tomorrow).
            let since = oldZoneSeen.map { min(date, max($0, run.clock.startedAt)) } ?? date
            run.retargetAlarm(now: since)
            item.run = run
            notify(item, .edited)
        }
        save()
        rearmSchedules()
    }

    // MARK: Internals

    /// Detects a device clock change since the last check (also one made while the
    /// app was suspended or killed, as long as the device did not restart) and moves
    /// active runs with it, so a set clock never makes a timer jump. The anchor is in
    /// the app-group defaults so the app and its extensions correct each run once.
    private func followClockChange(notifying: Bool = true) {
        // Without the store no run can be moved: keep the anchor for the next good launch.
        guard storeError == nil else { return }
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
            run.shiftClock(by: change, at: current.wall)
            guard run != before else { continue }
            item.run = run
            moved.append(item)
        }
        guard !moved.isEmpty else { return }
        save()
        if notifying { for item in moved { notify(item, .edited) } }
    }

    private static let clockAnchorKey = "clockAnchor"
    private static let timeZoneKey = "timeZone.identifier"
    private static let timeZoneSeenKey = "timeZone.seen"

    /// Saves the current time zone and when it was seen. If it replaced another one,
    /// returns when that one was last seen.
    private func noteTimeZone(at date: Date) -> Date? {
        guard storeError == nil else { return nil }
        let defaults = AppGroup.defaults
        let current = TimeZone.current.identifier
        let stored = defaults.string(forKey: Self.timeZoneKey)
        let seen = defaults.object(forKey: Self.timeZoneSeenKey) as? Date
        // Called every tick: a minute's precision is enough.
        if stored == current, let seen, abs(date.timeIntervalSince(seen)) < 60 { return nil }
        defaults.set(current, forKey: Self.timeZoneKey)
        defaults.set(date, forKey: Self.timeZoneSeenKey)
        return stored == current ? nil : seen
    }

    private func deleteRecord(of run: TimerRun) {
        let id = run.id
        for record in (try? context.fetch(FetchDescriptor<RunRecord>(predicate: #Predicate { $0.id == id }))) ?? [] {
            context.delete(record)
        }
    }

    /// Deletes the history event of a removed lap: it left the run blob when it was
    /// copied into `LogEntry`. The caller saves.
    private func deleteLogEntry(of lap: Lap, runID: UUID) {
        let kind = RunLogEvent.Kind.lap.rawValue
        let lower = lap.elapsed - 0.001, upper = lap.elapsed + 0.001
        var descriptor = FetchDescriptor<LogEntry>(
            predicate: #Predicate { $0.runID == runID && $0.kindRaw == kind && $0.elapsed >= lower && $0.elapsed <= upper },
            sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 1
        for entry in (try? context.fetch(descriptor)) ?? [] { context.delete(entry) }
    }

    private func mutate(_ item: TimerItem, _ change: TimerChange, at date: Date, _ body: (inout TimerRun) -> Void) {
        followClockChange()
        guard var run = item.run, !run.isEnded else { return }
        run.advance(to: date)
        body(&run)
        item.run = run
        commit(item, change, at: date)
    }

    func commit(_ item: TimerItem, _ change: TimerChange, at date: Date) {
        guard let run = item.run else { return }
        persistEvents(of: item, run: run)
        if run.isEnded { record(item, run: run) }
        save()
        notify(item, change)
        if let group = run.finishGroup { realign(group, at: date) }
        fireChain(item, at: date)
    }

    /// Starts `item` with a run planned by its group.
    func adopt(_ run: TimerRun, for item: TimerItem, at date: Date) {
        item.run = run
        item.persistedEventCount = 0
        persistEvents(of: item, run: run)
        save()
        notify(item, .started)
    }

    /// Stores a run moved by its group, without planning the group again.
    func replan(_ run: TimerRun, for item: TimerItem) {
        item.run = run
        persistEvents(of: item, run: run)
        save()
        notify(item, .edited)
    }

    private func persistEvents(of item: TimerItem, run: TimerRun) {
        for event in run.events.dropFirst(item.persistedEventCount) { context.insert(LogEntry(event)) }
        // `LogEntry` has them now: keep the run blob, decoded many times a second, small.
        var stored = run
        stored.removeLoggedEvents()
        item.run = stored
        item.persistedEventCount = 0
    }

    private func record(_ item: TimerItem, run: TimerRun) {
        guard let summary = RunSummary(run: run) else { return }
        let id = summary.id
        let existing = try? context.fetch(FetchDescriptor<RunRecord>(predicate: #Predicate { $0.id == id }))
        guard existing?.isEmpty ?? true else { return }
        let record = RunRecord(summary, colorHex: run.definition.colorHex, symbol: run.definition.symbol)
        if !run.laps.isEmpty { record.laps = run.laps }
        context.insert(record)
    }

    @discardableResult
    func save() -> Bool {
        guard storeError == nil else { return false }
        do {
            if context.hasChanges { try context.save() }
            if saveFailed { saveFailed = false }
            return true
        } catch {
            if !saveFailed {
                saveFailed = true
                Logger(subsystem: "Timers", category: "store").error("Save failed: \(error)")
            }
            return false
        }
    }

    /// Saves changed settings and passes them on: widgets and Live Activities show the
    /// timer typeface and "+N" amounts, alarms snooze by a "+N" amount.
    private func settingsChanged() {
        guard settings != appliedSettings else { return }
        appliedSettings = settings
        settings.save()
        reloadWidgets()
        for effect in sideEffects { effect.settingsDidChange(service: self) }
    }

    private func notify(_ item: TimerItem, _ change: TimerChange) {
        for effect in sideEffects { effect.timerDidChange(item, change: change, service: self) }
        reloadWidgets()
    }

    func reloadWidgets() {
        guard storeError == nil else { return }
        WidgetSnapshot.make(items: allItems(), now: .now).write()
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        ControlCenter.shared.reloadAllControls()
        #endif
    }
}
