import Foundation

/// The haptic a batch of alerts deserves, weakest first: several alerts falling
/// together give one tap, the strongest.
public enum HapticCue: Int, Comparable, Sendable, CaseIterable {
    case tick, reminder, rest, work, go, overtime, finish

    public static func < (a: HapticCue, b: HapticCue) -> Bool { a.rawValue < b.rawValue }
}

extension HapticCue {
    /// The strongest cue of `alerts`, or nil. Count-in ticks and "Go" follow the run's
    /// count-in setting, all others the timer's alerts; `enabled` is the app-wide setting.
    public static func strongest(of alerts: [ScheduledAlert], run: TimerRun, enabled: Bool) -> HapticCue? {
        guard enabled else { return nil }
        // Built only for a segment change: flattening a program is not free.
        var segments: [FlatSegment]?
        var strongest: HapticCue?
        for alert in alerts {
            let cue: HapticCue
            switch alert.kind {
            case .countIn, .start:
                guard run.countIn.haptic else { continue }
                cue = alert.kind == .start ? .go : .tick
            default:
                guard run.definition.alerts.haptics else { continue }
                switch alert.kind {
                case .segment(_, let index):
                    let all = segments ?? run.timeline.segments
                    segments = all
                    cue = switch all.indices.contains(index) ? all[index].segment.role : nil {
                    case .rest, .coolDown: .rest
                    case .work: .work
                    default: .go
                    }
                case .finish: cue = .finish
                case .overtime: cue = .overtime
                case .finalCount: cue = .tick
                case .halfway, .interval, .remaining, .cuePoint: cue = .reminder
                case .countIn, .start: continue
                }
            }
            strongest = strongest.map { max($0, cue) } ?? cue
        }
        return strongest
    }
}
