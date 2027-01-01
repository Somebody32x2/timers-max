import Foundation
import SwiftData
import SwiftUI
import TimerKit
import WidgetKit

// MARK: - Model

/// One run, the watch's own or the iPhone's, as a complication shows it at a given entry date.
struct ComplicationTimer: Identifiable, Hashable, Sendable {
    /// The run's id.
    var id: UUID
    var timerID: UUID
    var name: String
    var symbol: String
    var colorHex: String
    var isRemote: Bool
    var state: TimerDisplayState
    /// Instant `state` was computed for (anchors self-updating progress).
    var computedAt: Date
    var isStopwatch: Bool
    var lapCount: Int

    var tint: Color { Color(hex: state.colorHex) }
}

/// The runs in display order: overtime, soonest zero, stopwatch, paused, just finished.
struct WatchTimersEntry: TimelineEntry, Sendable {
    let date: Date
    let timers: [ComplicationTimer]

    /// The one the complications show.
    var next: ComplicationTimer? { timers.first }
}

// MARK: - Data

/// The watch's own runs from its store, and the iPhone's from the last snapshot it sent.
/// Runs carry absolute dates, so every future entry is computed here and the watch's own
/// runs need no reload between start and end.
@MainActor
struct WatchTimersSource {
    /// How long a finished countdown stays listed, as `SyncRules.visible` does for the iPhone's.
    private static let finishedLinger: TimeInterval = 60

    private var own: [TimerRun] = []
    private var peer: SyncSnapshot?
    private var claimed: Set<UUID> = []

    static func load() -> WatchTimersSource {
        var source = WatchTimersSource(peer: SyncStore.readPeer(), claimed: SyncStore.readClaimed())
        let service = TimerService.shared
        // The stand-in of an unreadable store is empty: the iPhone's runs still show.
        if service.storeError == nil {
            let items = (try? ModelContext(service.container).fetch(FetchDescriptor<TimerItem>())) ?? []
            source.own = items.compactMap(\.run)
        }
        return source
    }

    func timers(at date: Date) -> [ComplicationTimer] {
        var listed: [(timer: ComplicationTimer, zero: Date)] = []
        func list(_ run: TimerRun, isRemote: Bool) {
            let timer = Self.timer(run, isRemote: isRemote, at: date)
            // The whole timer's zero, not the current segment's; endless repeats have only the latter.
            listed.append((timer, run.finishDate ?? timer.state.countdownTarget ?? .distantFuture))
        }
        for run in own {
            if run.isEnded, run.endReason != .finished { continue }
            if let removal = Self.removalDate(of: run), date > removal { continue }
            list(run, isRemote: false)
        }
        if let peer {
            let ownIDs = Set(own.map(\.id))
            for run in SyncRules.visible(peer, claimed: claimed, endedHere: [], now: date) where !ownIDs.contains(run.id) {
                list(run, isRemote: true)
            }
        }
        func rank(_ timer: ComplicationTimer) -> Int {
            switch timer.state.phase {
            case .overtime: 0
            case .countIn, .running: timer.isStopwatch ? 2 : 1
            case .paused: 3
            case .idle, .finished: 4
            }
        }
        return listed.enumerated().sorted { lhs, rhs in
            let (l, r) = (rank(lhs.element.timer), rank(rhs.element.timer))
            if l != r { return l < r }
            if lhs.element.zero != rhs.element.zero { return lhs.element.zero < rhs.element.zero }
            return lhs.offset < rhs.offset
        }.map { $0.element.timer }
    }

    /// Entries at `now` and at every upcoming zero, segment boundary and removal of a
    /// finished countdown, as `RunningTimersSource.timeline` does.
    func timeline(now: Date, limit: Int = 48) -> WidgetKit.Timeline<WatchTimersEntry> {
        var removals: [UUID: Date] = [:]
        // The watch's own last: of a run taken over, the iPhone's old copy may still be here.
        for run in (peer?.runs ?? []) + own {
            removals[run.id] = Self.removalDate(of: run)
        }
        var entries: [WatchTimersEntry] = []
        var date = now
        while entries.count < limit {
            // Evaluate just past the boundary so the new phase is current.
            let timers = self.timers(at: date.addingTimeInterval(0.05))
            entries.append(WatchTimersEntry(date: date, timers: timers))
            let changes = timers.flatMap { [$0.state.countdownTarget, removals[$0.id]].compactMap { $0 } }
            // A change only just after this entry (near-simultaneous zeros) still gets an
            // entry, pushed back to the threshold, so that timer does not stick at 0:00.
            guard let next = changes.filter({ $0 > date }).min() else {
                return WidgetKit.Timeline(entries: entries, policy: .never)
            }
            date = max(next, date.addingTimeInterval(0.5))
        }
        return WidgetKit.Timeline(entries: entries, policy: .after(date))
    }

    // MARK: Smart Stack relevance

    /// When the watch's own running runs matter in the Smart Stack: until 10 minutes after
    /// zero, or the next 2 hours for a stopwatch. Paused runs give no clue, and the
    /// iPhone's are left to its Live Activity.
    func relevantRuns(now: Date) -> [(timerID: UUID, interval: DateInterval)] {
        own.compactMap { run in
            guard !run.isEnded, !run.isPaused else { return nil }
            let end: Date
            if run.timeline.isStopwatch {
                end = now.addingTimeInterval(2 * 3600)
            } else if let finish = run.finishDate, run.definition.overcount || finish > now {
                end = finish.addingTimeInterval(10 * 60)
            } else {
                return nil
            }
            guard end > now else { return nil }
            return (run.definition.id, DateInterval(start: now, end: end))
        }
    }

    /// The watch's own run of `timerID` for a relevance widget, which has no timeline: it
    /// counts down to the end of the whole timer, so no segment boundary makes it stale.
    /// Where the count goes on past zero (overtime, or a stopwatch after its count-in),
    /// `countUpFrom` lies ahead: the timer text counts down to it and then up.
    func relevantEntry(timerID: UUID, now: Date) -> WatchTimersEntry {
        guard let run = own.first(where: { $0.definition.id == timerID && (!$0.isEnded || $0.endReason == .finished) }) else {
            return WatchTimersEntry(date: now, timers: [])
        }
        var timer = Self.timer(run, isRemote: false, at: now)
        let zero = timer.isStopwatch
            ? (timer.state.phase == .countIn ? timer.state.targetDate : nil)
            : run.finishDate.flatMap { $0 > now ? $0 : nil }
        if let zero {
            let goesOn = timer.isStopwatch || run.timeline.overcount
            timer.state.phase = .running
            timer.state.title = timer.name
            timer.state.colorHex = timer.colorHex
            timer.state.targetDate = goesOn ? nil : zero
            timer.state.countUpFrom = goesOn ? zero : nil
            timer.state.roundText = nil
        }
        return WatchTimersEntry(date: now, timers: [timer])
    }

    // MARK: Helpers

    /// When a countdown that ends at zero leaves the list; nil for paused and overcounting runs.
    private static func removalDate(of run: TimerRun) -> Date? {
        guard !run.definition.overcount, let end = run.endedAt ?? run.finishDate else { return nil }
        return end.addingTimeInterval(finishedLinger)
    }

    private static func timer(_ run: TimerRun, isRemote: Bool, at date: Date) -> ComplicationTimer {
        let definition = run.definition
        return ComplicationTimer(id: run.id, timerID: definition.id, name: definition.name, symbol: definition.symbol,
                                 colorHex: definition.colorHex, isRemote: isRemote,
                                 state: TimerDisplayState.make(definition: definition, run: run, now: date),
                                 computedAt: date, isStopwatch: run.timeline.isStopwatch, lapCount: run.laps.count)
    }

    // MARK: Samples

    /// The situations a complication can be in, for placeholders and the debug gallery.
    static var samples: [(title: String, entry: WatchTimersEntry)] {
        let now = Date.now
        var stopwatch = TimerRun(definition: TimerDefinition(name: String(localized: "Stopwatch"), colorHex: "#8D8D8D",
                                                             symbol: "stopwatch", kind: .stopwatch, countIn: .off),
                                 defaultCountIn: .off, startedAt: now.addingTimeInterval(-95))
        stopwatch.lap(at: now.addingTimeInterval(-53))
        stopwatch.lap(at: now.addingTimeInterval(-12))
        let egg = Presets.countdown("Soft egg", minutes: 6, symbol: "frying.pan", colorHex: "#F5B700")
        return [
            ("Countdown", sample),
            ("Program", entry(Presets.tabata(), startedAgo: 51, now: now)),
            ("Stopwatch with laps", WatchTimersEntry(date: now, timers: [timer(stopwatch, isRemote: false, at: now)])),
            ("Overtime", entry(Presets.countdown(String(localized: "Tea"), minutes: 1, symbol: "cup.and.saucer",
                                                 colorHex: "#30A46C"), startedAgo: 72, now: now)),
            ("iPhone run", entry(egg, startedAgo: 100, isRemote: true, now: now)),
            ("Idle", WatchTimersEntry(date: now, timers: [])),
        ]
    }

    /// A running countdown.
    static var sample: WatchTimersEntry {
        entry(Presets.countdown(String(localized: "Tea"), minutes: 3, symbol: "cup.and.saucer", colorHex: "#30A46C"),
              startedAgo: 48, now: .now)
    }

    private static func entry(_ definition: TimerDefinition, startedAgo: TimeInterval, isRemote: Bool = false,
                              now: Date) -> WatchTimersEntry {
        let run = TimerRun(definition: definition, defaultCountIn: .off, startedAt: now.addingTimeInterval(-startedAgo))
        return WatchTimersEntry(date: now, timers: [timer(run, isRemote: isRemote, at: now)])
    }
}
