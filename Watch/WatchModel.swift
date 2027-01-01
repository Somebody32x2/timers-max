import Foundation
import Observation
import TimerKit
import WidgetKit

/// A run as the watch shows it, its own or the iPhone's.
struct WatchRun: Identifiable, Hashable {
    var run: TimerRun
    var isRemote: Bool
    var id: UUID { run.id }
    var timerID: UUID { run.definition.id }
}

enum WatchRoute: Hashable {
    /// Run id.
    case run(UUID)
    case library, quickTimer
}

/// The only thing the watch views talk to. Own runs are changed through the
/// service; the iPhone's are only shown, and every action on them is a command
/// to the iPhone. Installed as the last side effect, so it reloads once the
/// others have handled a change.
@MainActor
@Observable
final class WatchModel: TimerSideEffects {
    let service: TimerService
    @ObservationIgnored let haptics: WatchHaptics
    @ObservationIgnored private let alerts: WatchAlerts
    private(set) var link: SyncLink?
    /// Own active runs, own ended ones not yet dismissed, then the iPhone's;
    /// soonest zero first inside each.
    private(set) var runs: [WatchRun] = []
    /// Synced from the iPhone, in its order.
    private(set) var libraryTimers: [TimerItem] = []
    var path: [WatchRoute] = []
    /// "Alert on Watch" was refused because this watch may not notify; the iPhone keeps the run.
    private(set) var takeoverBlocked = false

    init(service: TimerService, haptics: WatchHaptics, alerts: WatchAlerts, link: SyncLink?) {
        self.service = service
        self.haptics = haptics
        self.alerts = alerts
        self.link = link
        reload()
    }

    /// The last command failed because the iPhone could not be reached.
    var needsPhone: Bool { link?.failure == .notReachable }

    /// Notifications are off, so timers only alert while the app is open.
    var alertsDenied: Bool { alerts.isDenied }

    func run(id: UUID) -> WatchRun? { runs.first { $0.id == id } }

    func isPending(_ run: WatchRun) -> Bool { link?.pending.contains(run.id) ?? false }

    // MARK: State

    func reload() {
        reload(excluding: nil)
    }

    /// `deleted`: the service reports a deletion while the item is still stored.
    private func reload(excluding deleted: UUID?) {
        let now = Date.now
        // After a failed read, keep showing what was there.
        let own = (try? service.startedItems())?.compactMap { item in item.id == deleted ? nil : item.run }
            ?? runs.filter { !$0.isRemote }.map(\.run)
        let ownIDs = Set(own.map(\.id))
        // A run just taken over is still in the mirror until the claim is recorded.
        let peer = link?.peerRuns(now: now).filter { !ownIDs.contains($0.id) } ?? []
        let next = (Self.sorted(own.filter { !$0.isEnded }, now: now) + Self.sorted(own.filter(\.isEnded), now: now))
            .map { WatchRun(run: $0, isRemote: false) }
            + Self.sorted(peer, now: now).map { WatchRun(run: $0, isRemote: true) }
        if next != runs {
            runs = next
            // The Smart Stack's relevance is only asked for again when told to.
            WidgetCenter.shared.invalidateRelevance(ofKind: "RelevantTimerWidget")
        }

        let shown = Set(next.map(\.id))
        let isGone: (WatchRoute) -> Bool = { route in
            if case .run(let id) = route { !shown.contains(id) } else { false }
        }
        if path.contains(where: isGone) { path.removeAll(where: isGone) }

        let order = link?.store.mirror.snapshot?.library?.timers.map(\.id) ?? []
        var timers: [TimerItem] = []
        if !order.isEmpty {
            let items = Dictionary(service.allItems().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            timers = order.compactMap { $0 == deleted ? nil : items[$0] }
        }
        if timers != libraryTimers { libraryTimers = timers }
    }

    private static func sorted(_ runs: [TimerRun], now: Date) -> [TimerRun] {
        runs.map { run in (run: run, zero: zeroDate(of: run, now: now)) }
            .sorted { ($0.zero, $0.run.clock.startedAt) < ($1.zero, $1.run.clock.startedAt) }
            .map(\.run)
    }

    /// When the run reaches, or reached, zero; stopwatches never do.
    private static func zeroDate(of run: TimerRun, now: Date) -> Date {
        if let date = run.endedAt ?? run.finishDate { return date }
        return run.snapshot(at: now).remaining.map { now.addingTimeInterval($0) } ?? .distantFuture
    }

    /// When an own run next alerts, count-in ticks and a delayed start included.
    func nextAlertDate(after now: Date) -> Date? {
        runs.lazy.filter { !$0.isRemote && !$0.run.isEnded }.compactMap { entry -> Date? in
            let start = entry.run.clock.startedAt
            if start > now { return start }
            return AlertScheduler.upcoming(for: entry.run, after: now,
                                           ring: self.service.settings.ring(for: entry.run.definition),
                                           finalCount: true).first?.date
        }.min()
    }

    // MARK: TimerSideEffects

    func timerDidChange(_ item: TimerItem, change: TimerChange, service: TimerService) {
        reload(excluding: change == .deleted ? item.id : nil)
    }

    func tick(_ items: [TimerItem], from: Date?, to: Date, service: TimerService) {
        // No change announces that a mirrored run is long past its zero.
        let stale = runs.contains { entry in
            guard entry.isRemote, let finish = entry.run.finishDate, to.timeIntervalSince(finish) > 60 else { return false }
            return !entry.run.timeline.overcount
        }
        if stale { reload() }
    }

    // MARK: Starting

    /// Starts `item` here, or opens its run if it already runs on either device.
    /// Clock-time alarms belong to the iPhone, which can ring them as real alarms.
    func start(_ item: TimerItem) {
        if openRunning(where: { $0.timerID == item.id }) { return }
        if case .alarm = item.definition.kind {
            startOnPhone(item.id)
            return
        }
        service.start(item)
        openRunning { $0.timerID == item.id }
    }

    /// Starts `preset` here exactly as it is listed, or opens an own run of it. Never the
    /// iPhone's run or an edited timer that only shares the name.
    func startPreset(_ preset: TimerDefinition) {
        if openRunning(where: { !$0.isRemote && $0.run.definition.runs(like: preset) }) { return }
        // Library timers are left alone: the iPhone may be running the same one.
        let library = link?.store.libraryIDs ?? []
        let item = service.allItems().first {
            $0.name == preset.name && !library.contains($0.id) && !$0.isActive && $0.definition.runs(like: preset)
        } ?? service.create(preset.duplicated(name: preset.name))
        service.start(item)
        openRunning { $0.timerID == item.id }
    }

    func startQuick(seconds: TimeInterval) {
        let name = String(localized: "\(TimeFormat.short(seconds)) timer")
        let kind = TimerKind.countdown(seconds)
        // Reuses an idle one, so repeated quick timers don't pile up.
        let item = service.allItems().first { !$0.isActive && $0.name == name && $0.definition.kind == kind }
            ?? service.create(TimerDefinition(name: name, kind: kind))
        service.start(item)
        openRunning { $0.timerID == item.id }
    }

    func startStopwatch() {
        guard let preset = Presets.all.first(where: { $0.kind == .stopwatch }) else { return }
        startPreset(PresetText.localized(preset))
    }

    @discardableResult
    private func openRunning(where matches: (WatchRun) -> Bool) -> Bool {
        guard let entry = runs.first(where: { !$0.run.isEnded && matches($0) }) else { return false }
        path = [.run(entry.id)]
        return true
    }

    private func startOnPhone(_ timerID: UUID) {
        guard let link, !link.pending.contains(timerID) else { return }
        Task {
            guard await link.perform(.start(timerID: timerID)) else { return }
            reload()
            openRunning { $0.timerID == timerID }
        }
    }

    // MARK: Actions

    func togglePause(_ run: WatchRun) {
        let feedback: WatchHaptics.Tap = run.run.isPaused ? .start : .pause
        if run.isRemote {
            send(run.run.isPaused ? .resume(runID: run.id) : .pause(runID: run.id), feedback: feedback)
        } else if let item = item(for: run), let current = item.run, !current.isEnded, current.canPause {
            haptics.tap(feedback)
            service.togglePause(item)
        }
    }

    /// Stops a running timer; an ended one is cleared.
    func stop(_ run: WatchRun) {
        if run.isRemote {
            send(.stop(runID: run.id), feedback: .stop)
        } else if let item = item(for: run) {
            if item.isActive { haptics.tap(.stop) }
            service.stopAndClear(item)
        }
    }

    func addTime(_ seconds: TimeInterval, to run: WatchRun) {
        if run.isRemote {
            send(.addTime(runID: run.id, seconds: seconds), feedback: .addTime)
        } else if let item = item(for: run), item.run?.canAddTime == true {
            haptics.tap(.addTime)
            service.addTime(item, seconds: seconds)
        }
    }

    func lap(_ run: WatchRun) {
        if run.isRemote {
            send(.lap(runID: run.id), feedback: .lap(newBest: false))
        } else if let item = item(for: run), item.isActive {
            service.lap(item)
            let laps = item.run?.laps ?? []
            let newBest = laps.count >= 2 && laps.dropLast().allSatisfy { $0.split > laps[laps.count - 1].split }
            haptics.tap(.lap(newBest: newBest))
        }
    }

    func undoLap(_ run: WatchRun) {
        guard !run.isRemote, let item = item(for: run) else { return }
        service.undoLastLap(item)
    }

    /// Clears a finished own run.
    func dismiss(_ run: WatchRun) {
        guard !run.isRemote, let item = item(for: run), !item.isActive else { return }
        service.reset(item)
    }

    /// "Alert on Watch": continues an iPhone run here. The iPhone then drops its alarm, so
    /// only if this watch can alert.
    func alertHere(_ run: WatchRun) {
        guard run.isRemote, let link, !link.pending.contains(run.id) else { return }
        haptics.tap(.start)
        Task {
            guard await alerts.ensureAuthorized() else {
                takeoverBlocked = true
                return
            }
            // The run may have changed or ended while the user was asked.
            guard let current = self.run(id: run.id), current.isRemote else { return }
            await link.takeOver(current.run)
            reload()
        }
    }

    func clearTakeoverBlocked() { takeoverBlocked = false }

    func quickAdd(for run: WatchRun) -> [TimeInterval] {
        if !run.isRemote, let item = item(for: run) { return service.quickAddAmounts(for: item) }
        return run.run.definition.quickAdd.map(QuickAdd.normalized) ?? service.settings.quickAddAmounts
    }

    /// Deep link: the timer's run, or the list when it has none.
    func open(timerID: UUID) {
        if openRunning(where: { $0.timerID == timerID }) { return }
        path = runs.first { $0.timerID == timerID }.map { [.run($0.id)] } ?? []
    }

    /// The stored item of an own run; nil once the timer was restarted or cleared.
    private func item(for run: WatchRun) -> TimerItem? {
        guard let item = service.item(id: run.timerID), item.run?.id == run.id else { return nil }
        return item
    }

    private func send(_ action: SyncCommand.Action, feedback: WatchHaptics.Tap) {
        guard let link else { return }
        haptics.tap(feedback)
        Task { await link.perform(action) }
    }
}
