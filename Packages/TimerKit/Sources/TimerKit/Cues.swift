import Foundation

/// A moment the user picked for a cue.
public struct CuePoint: Codable, Hashable, Sendable {
    public enum Anchor: String, Codable, CaseIterable, Sendable {
        /// `value` seconds after the start.
        case elapsed
        /// `value` seconds before zero.
        case remaining
        /// `value` percent of the duration as defined.
        case percent
    }

    public var anchor: Anchor
    public var value: Double

    public init(anchor: Anchor, value: Double) {
        self.anchor = anchor
        self.value = value
    }
}

/// Extra cues of one timer; all off by default.
public struct CueSettings: Codable, Hashable, Sendable {
    /// Count the last ten seconds before zero.
    public var finalCountdown: Bool
    public var points: [CuePoint]

    public init(finalCountdown: Bool = false, points: [CuePoint] = []) {
        self.finalCountdown = finalCountdown
        self.points = points
    }
}

public enum CuePlanner {
    public static let finalCountdownSeconds = 10

    /// The cues of `settings` whose run offset lies in `range`, unsorted. Points that
    /// fall outside the timer, or need an end it doesn't have, are left out.
    /// `remainingMarks` are already announced, so the countdown skips those seconds.
    public static func cues(
        timeline: Timeline,
        settings: CueSettings,
        remainingMarks: [TimeInterval] = [],
        in range: ClosedRange<TimeInterval>
    ) -> [ScheduledAlert] {
        var out: [ScheduledAlert] = []
        let start = timeline.countIn
        let duration = timeline.duration
        func add(_ offset: TimeInterval, _ kind: ScheduledAlert.Kind) {
            if range.contains(offset) { out.append(ScheduledAlert(offset: offset, kind: kind)) }
        }

        if settings.finalCountdown, let duration {
            for n in 1...finalCountdownSeconds where TimeInterval(n) < duration && !remainingMarks.contains(TimeInterval(n)) {
                add(start + duration - TimeInterval(n), .finalCount(n))
            }
        }
        for point in Set(settings.points) where point.value > 0 {
            let time: TimeInterval?
            switch point.anchor {
            case .elapsed:
                time = point.value
            case .remaining:
                time = duration.map { $0 - point.value }
            case .percent:
                // Of the duration as defined, so added time doesn't repeat the cue.
                time = point.value < 100 ? timeline.baseDuration.map { $0 * point.value / 100 } : nil
            }
            guard let time, time > 0, duration.map({ time < $0 }) ?? true else { continue }
            add(start + time, .cuePoint(point))
        }
        return out
    }
}
