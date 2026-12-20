import Foundation
import TimerKit

/// Display-ready state of one timer, shared by widgets, Live Activities and
/// intents. Contains absolute dates so views can use `Text(timerInterval:)`
/// and stay correct without updates.
struct TimerDisplayState: Codable, Hashable, Sendable {
    enum Phase: String, Codable, Sendable { case idle, countIn, running, paused, overtime, finished }

    var phase: Phase
    /// Segment name for programs, else the timer name.
    var title: String
    var colorHex: String
    /// When the current countdown reaches zero (segment end for programs). Nil when paused/idle.
    var targetDate: Date?
    /// Count-up reference: zero date in overtime, start for stopwatches.
    var countUpFrom: Date?
    /// Frozen headline while paused, idle or finished ("04:12", "+01:03").
    var frozenText: String
    /// 0...1 progress of the timer proper.
    var progress: Double
    /// e.g. "3 / 8" for repeated programs.
    var roundText: String?
    /// Total remaining (not just the segment); nil for stopwatches.
    var remaining: TimeInterval?
    var overtime: TimeInterval

    static func make(definition: TimerDefinition, run: TimerRun?, now: Date) -> TimerDisplayState {
        guard let run else {
            let duration: TimeInterval? = switch definition.kind {
            case .countdown(let d): d
            case .program(let p): p.totalDuration
            case .stopwatch, .alarm: nil
            }
            return TimerDisplayState(phase: .idle, title: definition.name, colorHex: definition.colorHex,
                                     targetDate: nil, countUpFrom: nil,
                                     frozenText: TimeFormat.clock(duration ?? 0), progress: 0,
                                     roundText: nil, remaining: duration, overtime: 0)
        }
        let snap = run.snapshot(at: now)
        let live = !run.isEnded && !run.isPaused
        var state = TimerDisplayState(phase: .running, title: definition.name, colorHex: definition.colorHex,
                                      targetDate: nil, countUpFrom: nil, frozenText: snap.primaryText,
                                      progress: snap.progress, roundText: nil,
                                      remaining: snap.remaining, overtime: snap.overtime)
        switch snap.position {
        case .countIn(let remaining):
            state.phase = .countIn
            state.title = String(localized: "Get ready")
            if live { state.targetDate = now.addingTimeInterval(remaining) }
        case .running(let segment, _, let segmentElapsed):
            state.phase = .running
            if snap.isProgram {
                state.title = segment.segment.name
                state.colorHex = segment.segment.colorHex
                let total = run.timeline.segments.filter { $0.segment.duration > 0 }.count
                let position = run.timeline.segments.prefix(segment.index + 1).filter { $0.segment.duration > 0 }.count
                if total > 1 { state.roundText = "\(position) / \(total)" }
            }
            if live {
                let left = snap.isProgram ? segment.segment.duration - segmentElapsed : (snap.remaining ?? 0)
                state.targetDate = now.addingTimeInterval(left)
            }
        case .stopwatch(let elapsed):
            state.phase = .running
            if live { state.countUpFrom = now.addingTimeInterval(-elapsed) }
        case .overtime(let over):
            state.phase = .overtime
            if live { state.countUpFrom = now.addingTimeInterval(-over) }
        case .finished:
            state.phase = .finished
            state.title = definition.name
        }
        if run.isPaused { state.phase = .paused }
        if run.isEnded, state.phase != .overtime { state.phase = .finished }
        return state
    }
}

/// Snapshot of the board written to the app group for widgets and controls.
struct WidgetSnapshot: Codable, Sendable {
    struct Entry: Codable, Hashable, Sendable, Identifiable {
        var id: UUID
        var name: String
        var symbol: String
        var colorHex: String
        var kindLabel: String
        var state: TimerDisplayState
    }

    struct Preset: Codable, Hashable, Sendable, Identifiable {
        var id: String { name }
        var name: String
        var symbol: String
        var colorHex: String
        var summary: String
    }

    var updatedAt: Date
    var timers: [Entry]
    var presets: [Preset]

    static var empty: WidgetSnapshot { WidgetSnapshot(updatedAt: .now, timers: [], presets: presetEntries) }

    static var presetEntries: [Preset] {
        Presets.all.map { def in
            let summary: String = switch def.kind {
            case .countdown(let d): TimeFormat.short(d)
            case .program(let p): TimeFormat.short(p.totalDuration)
            case .stopwatch: String(localized: "Stopwatch")
            case .alarm(let t): String(format: "%02d:%02d", t.hour, t.minute)
            }
            return Preset(name: def.name, symbol: def.symbol, colorHex: def.colorHex, summary: summary)
        }
    }

    static func make(items: [TimerItem], now: Date) -> WidgetSnapshot {
        let timers = items.map { item in
            let def = item.definition
            return Entry(id: item.id, name: def.name, symbol: def.symbol, colorHex: def.colorHex,
                         kindLabel: def.kind.label, state: TimerDisplayState.make(definition: def, run: item.run, now: now))
        }
        return WidgetSnapshot(updatedAt: now, timers: timers, presets: presetEntries)
    }

    private static var url: URL { AppGroup.containerURL.appending(path: "widget-snapshot.json") }

    func write() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: Self.url, options: .atomic)
    }

    static func read() -> WidgetSnapshot {
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else { return .empty }
        return snapshot
    }
}
