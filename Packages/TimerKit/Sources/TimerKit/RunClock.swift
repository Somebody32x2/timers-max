import Foundation

/// Absolute-date run bookkeeping. Elapsed time is always derived from stored
/// dates (start, pause intervals, adjustments) — never from tick counters — so a
/// run survives suspension, termination, reboot and time-zone changes.
public struct RunClock: Codable, Hashable, Sendable {
    public struct Pause: Codable, Hashable, Sendable {
        public var start: Date
        public var end: Date?

        public init(start: Date, end: Date? = nil) {
            self.start = start
            self.end = end
        }
    }

    public private(set) var startedAt: Date
    public private(set) var pauses: [Pause]
    /// Seconds subtracted from elapsed (e.g. "+1 min" on a countdown adds 60 here).
    public private(set) var adjustment: TimeInterval

    public init(startedAt: Date) {
        self.startedAt = startedAt
        self.pauses = []
        self.adjustment = 0
    }

    public var isPaused: Bool { pauses.last.map { $0.end == nil } ?? false }

    public mutating func pause(at date: Date) {
        guard !isPaused else { return }
        pauses.append(Pause(start: max(date, startedAt)))
    }

    public mutating func resume(at date: Date) {
        guard isPaused, let last = pauses.indices.last else { return }
        pauses[last].end = max(date, pauses[last].start)
    }

    /// Extends a countdown by reducing effective elapsed time.
    public mutating func addTime(_ seconds: TimeInterval) {
        adjustment += seconds
    }

    /// Total paused seconds up to `date`. An open pause counts up to `date`.
    public func pausedDuration(at date: Date) -> TimeInterval {
        pauses.reduce(0) { total, pause in
            let end = min(pause.end ?? date, date)
            return total + max(0, end.timeIntervalSince(pause.start))
        }
    }

    /// Active (running) seconds since start, minus adjustments. May be negative
    /// only through adjustments; never through clock math (clamped at 0 before adjustment).
    public func elapsed(at date: Date) -> TimeInterval {
        let raw = max(0, date.timeIntervalSince(startedAt) - pausedDuration(at: date))
        return raw - adjustment
    }
}
