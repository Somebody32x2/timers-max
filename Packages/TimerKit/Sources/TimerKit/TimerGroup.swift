import Foundation

/// "Finish together": shorter timers wait before they start, so that every member
/// of a group reaches zero at the same moment. A run that has started is never
/// delayed; only members still waiting move.
public enum FinishTogether {
    /// Whether a timer has an end to align: not a stopwatch, clock-time alarm or endless repeat.
    public static func canJoin(_ definition: TimerDefinition) -> Bool {
        if case .alarm = definition.kind { return false }
        return Timeline.make(for: definition, defaultCountIn: .off).duration != nil
    }

    /// New runs for the definitions that can join (in order), all ending together.
    public static func start(_ definitions: [TimerDefinition], defaultCountIn: CountIn, at date: Date,
                             group: UUID = UUID()) -> [TimerRun] {
        var runs = definitions.filter(canJoin).map { definition in
            var run = TimerRun(definition: definition, defaultCountIn: defaultCountIn, startedAt: date)
            run.finishGroup = group
            return run
        }
        align(&runs, at: date)
        return runs
    }

    /// Re-plans the waiting members of one group after any member changed (paused,
    /// resumed, given time, stopped, removed). While a member the user paused is
    /// unfinished the end is unknown, so waiting members are held.
    public static func align(_ runs: inout [TimerRun], at date: Date) {
        // A pause in overtime no longer moves the end, so it blocks nobody.
        let blocked = runs.contains { run in
            guard !run.isEnded, run.isPaused, run.isHeld != true, let finish = run.timeline.finishOffset else { return false }
            return run.offset(at: date) < finish
        }
        if blocked {
            for i in runs.indices where runs[i].isWaiting(at: date) && !runs[i].isPaused {
                runs[i].pause(at: date)
                runs[i].isHeld = true
            }
            return
        }
        for i in runs.indices where runs[i].isHeld == true {
            runs[i].resume(at: date)
        }
        // Seconds from `date` to zero: a waiting member without its wait, a started one as it is.
        let needed = runs.map { run -> TimeInterval? in
            guard !run.isEnded, let finish = run.timeline.finishOffset else { return nil }
            if run.isWaiting(at: date) { return finish - (run.startDelay ?? 0) }
            return max(0, finish - run.offset(at: date))
        }
        guard let longest = needed.compactMap({ $0 }).max() else { return }
        for i in runs.indices where runs[i].isWaiting(at: date) && !runs[i].isPaused {
            guard let own = needed[i] else { continue }
            runs[i].startDelay = runs[i].offset(at: date) + (longest - own)
        }
    }
}

extension TimerRun {
    /// Still before its delayed start. A member starting immediately has a zero delay
    /// and counts as waiting only at the instant it was created.
    public func isWaiting(at date: Date) -> Bool {
        guard !isEnded, finishGroup != nil else { return false }
        let offset = offset(at: date)
        return offset == 0 || offset < (startDelay ?? 0)
    }

    /// Applies an edited definition to a member that has not started yet.
    public mutating func updateWaitingDefinition(_ new: TimerDefinition, at date: Date) {
        guard isWaiting(at: date), FinishTogether.canJoin(new) else { return }
        // An edited length counts again after `shorten`.
        if new.kind != definition.kind { newLength = nil }
        definition = new
    }
}
