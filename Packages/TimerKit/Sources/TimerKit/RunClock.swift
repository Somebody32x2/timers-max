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
    /// Seconds subtracted from elapsed. Only runs saved by builds before added time
    /// became `Timeline` extensions carry a non-zero value; nothing sets it any more.
    public private(set) var adjustment: TimeInterval

    public init(startedAt: Date) {
        self.startedAt = startedAt
        self.pauses = []
        self.adjustment = 0
    }

    public var isPaused: Bool { pauses.last.map { $0.end == nil } ?? false }

    public mutating func pause(at date: Date) {
        guard !isPaused else { return }
        // A clock that went back must not start a pause inside the previous one: the overlap would count twice.
        pauses.append(Pause(start: max(date, startedAt, pauses.last?.end ?? startedAt)))
    }

    public mutating func resume(at date: Date) {
        guard isPaused, let last = pauses.indices.last else { return }
        pauses[last].end = max(date, pauses[last].start)
    }

    /// Moves every stored date by `delta`, keeping the elapsed time. Used when the
    /// device clock is set while a run is active.
    public mutating func shift(by delta: TimeInterval) {
        startedAt.addTimeInterval(delta)
        for i in pauses.indices {
            pauses[i].start.addTimeInterval(delta)
            pauses[i].end?.addTimeInterval(delta)
        }
    }

    /// Total paused seconds up to `date`. An open pause counts up to `date`.
    public func pausedDuration(at date: Date) -> TimeInterval {
        pauses.reduce(0) { total, pause in
            let end = min(pause.end ?? date, date)
            return total + max(0, end.timeIntervalSince(pause.start))
        }
    }

    /// Active (running) seconds since start (minus a legacy adjustment). Never
    /// negative through clock math (clamped at 0 before the adjustment).
    public func elapsed(at date: Date) -> TimeInterval {
        let raw = max(0, date.timeIntervalSince(startedAt) - pausedDuration(at: date))
        return raw - adjustment
    }
}
