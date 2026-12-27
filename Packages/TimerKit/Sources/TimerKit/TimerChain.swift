import Foundation

/// "When this timer ends, start another one."
public struct TimerChain: Codable, Hashable, Sendable {
    public enum Trigger: String, Codable, CaseIterable, Sendable {
        /// When zero is reached, even if the timer keeps overcounting.
        case atZero
        /// When the run is over: stopped by the user, or ended at zero without overcount.
        case dismissed
    }

    public enum Condition: String, Codable, CaseIterable, Sendable {
        /// Only when zero was reached, after every repeat.
        case completed
        /// Also when stopped during the last repeat.
        case lastRepeat
        /// However the run ended, cancelling included.
        case always
    }

    /// Most timers one manual start can set off. Loops (A → B → A) are allowed and end here.
    public static let maxHops = 20

    public var nextID: UUID
    public var delay: TimeInterval
    public var trigger: Trigger
    public var condition: Condition

    public init(nextID: UUID, delay: TimeInterval = 0, trigger: Trigger = .dismissed, condition: Condition = .completed) {
        self.nextID = nextID
        self.delay = max(0, delay)
        self.trigger = trigger
        self.condition = condition
    }

    /// When the next timer starts, or nil if `run` does not (yet) set it off at `now`.
    /// Derived from the run's own dates, so it is the same however late it is asked.
    public func startDate(after run: TimerRun, now: Date) -> Date? {
        let timeline = run.timeline
        let offset = run.offset(at: now)
        let reachedZero = run.endReason == .finished || run.endReason == .stopped
            || timeline.finishOffset.map { offset >= $0 } == true

        if trigger == .atZero, reachedZero, let finish = timeline.finishOffset,
           let date = run.clock.date(forElapsed: finish) {
            return date.addingTimeInterval(delay)
        }
        guard let endedAt = run.endedAt else { return nil }
        let allowed: Bool
        switch condition {
        case .always: allowed = true
        case .completed: allowed = reachedZero
        case .lastRepeat: allowed = reachedZero || Self.isInLastRepeat(timeline, offset: offset)
        }
        return allowed ? endedAt.addingTimeInterval(delay) : nil
    }

    private static func isInLastRepeat(_ timeline: Timeline, offset: TimeInterval) -> Bool {
        guard let cycles = timeline.cycles,
              case .running(_, let cycle, _) = timeline.position(at: offset) else { return false }
        return cycle == cycles - 1
    }
}

/// The timers a chain would start, in order.
public struct ChainPreview: Hashable, Sendable {
    public var steps: [TimerDefinition]
    /// The chain returns to a timer already in it.
    public var loops: Bool

    public init(from first: TimerDefinition, lookup: (UUID) -> TimerDefinition?) {
        var steps = [first]
        var seen: Set<UUID> = [first.id]
        var loops = false
        var current = first
        while let id = current.chain?.nextID {
            // `first` may be an unsaved edit: prefer it over the stored copy.
            guard let next = id == first.id ? first : lookup(id) else { break }
            steps.append(next)
            if !seen.insert(next.id).inserted {
                loops = true
                break
            }
            current = next
        }
        self.steps = steps
        self.loops = loops
    }
}
