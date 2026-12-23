import Foundation

/// A single logged event of a run.
public struct RunLogEvent: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case start, pause, resume, lap, segmentChange, finish, overtime, addTime, stop, cancel
    }

    public var id: UUID
    public var runID: UUID
    public var timerID: UUID
    public var timerName: String
    public var kind: Kind
    public var date: Date
    /// Active seconds of the timer proper (count-in excluded) at the event.
    public var elapsed: TimeInterval
    public var detail: String?
    /// Seconds past zero at the event, when in overtime.
    public var overtime: TimeInterval?

    public init(id: UUID = UUID(), runID: UUID, timerID: UUID, timerName: String, kind: Kind,
                date: Date, elapsed: TimeInterval, detail: String? = nil, overtime: TimeInterval? = nil) {
        self.id = id
        self.runID = runID
        self.timerID = timerID
        self.timerName = timerName
        self.kind = kind
        self.date = date
        self.elapsed = elapsed
        self.detail = detail
        self.overtime = overtime
    }
}

public struct Lap: Codable, Hashable, Sendable, Identifiable {
    public var id: Int { index }
    /// 1-based lap number.
    public var index: Int
    /// Total elapsed at the lap.
    public var elapsed: TimeInterval
    /// Time since the previous lap.
    public var split: TimeInterval
    public var date: Date
}

/// Snapshot of a run at an instant, for display.
public struct RunSnapshot: Hashable, Sendable {
    public var position: TimelinePosition
    public var isPaused: Bool
    public var isEnded: Bool
    /// Multi-segment or repeating: the headline shows the segment's remaining time.
    public var isProgram: Bool
    /// Active seconds of the timer proper (count-in excluded, ≥ 0).
    public var elapsed: TimeInterval
    /// Seconds until zero; nil for stopwatches and endless repeats.
    public var remaining: TimeInterval?
    /// Seconds past zero (0 unless in overtime).
    public var overtime: TimeInterval
    /// 0...1 progress of the timer proper (1 in overtime).
    public var progress: Double

    public var isOvertime: Bool { if case .overtime = position { true } else { false } }
    public var isCountingIn: Bool { if case .countIn = position { true } else { false } }

    public var segment: FlatSegment? {
        if case .running(let s, _, _) = position { s } else { nil }
    }

    /// Seconds left in the current segment.
    public var segmentRemaining: TimeInterval? {
        if case .running(let s, _, let e) = position { s.segment.duration - e } else { nil }
    }

    /// The headline value: count-in remaining, time remaining, overtime or stopwatch elapsed.
    public var primaryText: String {
        switch position {
        case .countIn(let r): return String(Int(r.rounded(.up)))
        case .stopwatch(let e): return TimeFormat.clock(e, fractional: true)
        case .overtime(let o): return TimeFormat.overtime(o)
        case .finished: return TimeFormat.clock(0)
        case .running:
            if isProgram, let segmentRemaining {
                return TimeFormat.clock(segmentRemaining.rounded(.up))
            }
            return TimeFormat.clock((remaining ?? 0).rounded(.up))
        }
    }
}

/// One execution of a timer. Every derived value is computed from the absolute
/// dates held in `clock`; `advance(to:)` back-fills timeline events (segment
/// changes, finish, overtime) with their true dates, even after the app was killed.
public struct TimerRun: Codable, Hashable, Sendable, Identifiable {
    public enum EndReason: String, Codable, Sendable { case finished, stopped, cancelled }

    public var id: UUID
    public var definition: TimerDefinition
    public var countIn: CountIn
    public private(set) var clock: RunClock
    /// For clock-time alarms: the absolute fire date.
    public private(set) var alarmFireDate: Date?
    /// Clock-time alarms: seconds added before it rang, on top of the wall-clock time.
    /// Optional, like `alarmSnoozed`, so runs saved before they existed still decode.
    private var alarmAddedTime: TimeInterval?
    /// True once an alarm was snoozed after ringing: it then counts down like a timer
    /// instead of following the wall-clock time.
    private var alarmSnoozed: Bool?
    public private(set) var laps: [Lap]
    public private(set) var events: [RunLogEvent]
    public private(set) var endedAt: Date?
    public private(set) var endReason: EndReason?
    /// Run offset up to which timeline events have been logged; negative before the
    /// first `advance`, so a zero at offset 0 is logged too.
    public private(set) var loggedThrough: TimeInterval
    /// Time added with "+N", per segment occurrence. Optional so runs saved before it existed still decode.
    private var addedTime: [TimeExtension]?

    public init(id: UUID = UUID(), definition: TimerDefinition, defaultCountIn: CountIn, startedAt: Date, calendar: Calendar = .current) {
        self.id = id
        self.definition = definition
        self.countIn = definition.countIn ?? defaultCountIn
        self.clock = RunClock(startedAt: startedAt)
        self.laps = []
        self.events = []
        self.loggedThrough = -1
        if case .alarm(let time) = definition.kind {
            alarmFireDate = time.nextOccurrence(after: startedAt, calendar: calendar)
        }
        log(.start, at: startedAt, offset: 0)
    }

    public var timeline: Timeline {
        Timeline.make(
            for: definition,
            defaultCountIn: countIn,
            alarmDuration: alarmFireDate.map { $0.timeIntervalSince(clock.startedAt) },
            extensions: addedTime ?? []
        )
    }

    public var isEnded: Bool { endedAt != nil }
    public var isPaused: Bool { clock.isPaused }
    public var canPause: Bool {
        if case .alarm = definition.kind { return false }
        return !isEnded
    }
    /// "+N" works while active and on a run that finished at zero (it snoozes it);
    /// not on stopwatches or runs the user stopped.
    public var canAddTime: Bool {
        guard !timeline.isStopwatch else { return false }
        return !isEnded || endReason == .finished
    }

    /// Run offset (count-in included) at `date`, frozen at the end date once ended.
    public func offset(at date: Date) -> TimeInterval {
        max(0, clock.elapsed(at: min(date, endedAt ?? date)))
    }

    public func snapshot(at date: Date) -> RunSnapshot {
        let timeline = timeline
        let offset = offset(at: date)
        let position = timeline.position(at: offset)
        let elapsed = max(0, offset - timeline.countIn)
        let duration = timeline.duration
        let remaining = duration.map { max(0, $0 - elapsed) }
        let overtime = duration.map { max(0, elapsed - $0) } ?? 0
        let progress: Double
        if let duration, duration > 0 {
            progress = min(1, elapsed / duration)
        } else if timeline.cycleDuration > 0, !timeline.isStopwatch {
            progress = timeline.cycleProgress(at: elapsed)
        } else {
            progress = 0
        }
        return RunSnapshot(position: position, isPaused: isPaused, isEnded: isEnded,
                           isProgram: timeline.segments.count > 1 || timeline.cycles != 1,
                           elapsed: elapsed, remaining: remaining, overtime: overtime, progress: progress)
    }

    /// Date at which the timer reaches zero, if running and not paused.
    public var finishDate: Date? {
        guard !isEnded, !isPaused, let finish = timeline.finishOffset else { return nil }
        return clock.date(forElapsed: finish)
    }

    // MARK: Actions

    public mutating func pause(at date: Date) {
        guard canPause, !isPaused else { return }
        advance(to: date)
        clock.pause(at: date)
        log(.pause, at: date, offset: offset(at: date))
    }

    public mutating func resume(at date: Date) {
        guard !isEnded, isPaused else { return }
        clock.resume(at: date)
        log(.resume, at: date, offset: offset(at: date))
    }

    /// "+N": lengthens the current segment occurrence (the first one during the
    /// count-in), so the time left can grow past the original duration; elapsed
    /// time is untouched. Past zero (in overtime, or after a run finished at zero)
    /// the countdown restarts from `date` with `seconds` left.
    public mutating func addTime(_ seconds: TimeInterval, at date: Date) {
        guard seconds > 0, canAddTime else { return }
        let finishedAt = endedAt
        if let finishedAt {
            // Snooze a finished run. Its clock kept counting past the end: leave that wait out
            // of the elapsed time, and follow a device clock set back since then. An alarm's
            // length is wall-clock time, so its clock never pauses.
            if date < finishedAt {
                clock.shift(by: date.timeIntervalSince(finishedAt))
            } else if alarmFireDate == nil {
                clock.pause(at: finishedAt)
                clock.resume(at: date)
            }
            endedAt = nil
            endReason = nil
        } else {
            advance(to: date)
        }
        let now = offset(at: date)
        let timeline = timeline
        let pastZero = timeline.finishOffset.map { max(0, now - $0) } ?? 0
        if let fire = alarmFireDate {
            if finishedAt != nil || pastZero > 0 {
                alarmFireDate = date.addingTimeInterval(seconds)
                alarmSnoozed = true
            } else {
                alarmFireDate = fire.addingTimeInterval(seconds)
                alarmAddedTime = (alarmAddedTime ?? 0) + seconds
            }
        } else if let occurrence = timeline.occurrenceForAddedTime(at: now) {
            var extended = timeline
            extended.extend(cycle: occurrence.cycle, segment: occurrence.segment, by: pastZero + seconds)
            addedTime = extended.extensions
        }
        // Zero moved later: finish and overtime get logged again when reached.
        loggedThrough = min(loggedThrough, now)
        log(.addTime, at: date, offset: now, detail: "+\(TimeFormat.clock(seconds))")
    }

    /// The device clock was set: `delta` is how far wall-clock time jumped beyond
    /// the real time that passed. Moves the run's dates with it so elapsed and
    /// remaining time stay as they were. A clock-time alarm that has not rung keeps its
    /// wall-clock fire date (see `retargetAlarm`); set back, only its start moves, so the
    /// time left grows. One that rang or was snoozed moves like a timer.
    public mutating func shiftClock(by delta: TimeInterval) {
        guard !isEnded, delta != 0 else { return }
        if let fire = alarmFireDate {
            let rang = timeline.finishOffset.map { loggedThrough >= $0 } ?? false
            if alarmSnoozed == true || rang {
                alarmFireDate = fire.addingTimeInterval(delta)
            } else if delta > 0 {
                return // The start could pass the fire date.
            }
        }
        clock.shift(by: delta)
    }

    @discardableResult
    public mutating func lap(at date: Date) -> Lap? {
        guard !isEnded else { return nil }
        let elapsed = max(0, offset(at: date) - timeline.countIn)
        let split = elapsed - (laps.last?.elapsed ?? 0)
        let lap = Lap(index: laps.count + 1, elapsed: elapsed, split: split, date: date)
        laps.append(lap)
        log(.lap, at: date, offset: offset(at: date), detail: "Lap \(lap.index) · \(TimeFormat.clock(split, fractional: true))")
        return lap
    }

    /// Ends the run by user action: `stop` after zero / for stopwatches, `cancel` before zero.
    public mutating func stop(at date: Date) {
        guard !isEnded else { return }
        advance(to: date)
        guard !isEnded else { return }
        let snap = snapshot(at: date)
        let reachedZero = timeline.isStopwatch || snap.isOvertime
        if clock.isPaused { clock.resume(at: date) }
        log(reachedZero ? .stop : .cancel, at: date, offset: offset(at: date),
            overtime: snap.isOvertime ? snap.overtime : nil)
        endedAt = date
        endReason = reachedZero ? .stopped : .cancelled
    }

    /// Re-resolves a clock-time alarm after a time-zone or clock change, keeping
    /// it at the same local wall-clock time plus any added time. A snoozed alarm is left alone.
    public mutating func retargetAlarm(now: Date, calendar: Calendar = .current) {
        guard !isEnded, case .alarm(let time) = definition.kind, let fire = alarmFireDate, fire > now,
              alarmSnoozed != true else { return }
        let added = alarmAddedTime ?? 0
        alarmFireDate = time.nextOccurrence(after: now.addingTimeInterval(-added), calendar: calendar).addingTimeInterval(added)
    }

    /// Logs timeline events (segment changes, finish, overtime) up to `date` with
    /// their true dates, and ends non-overcounting timers at zero.
    public mutating func advance(to date: Date) {
        guard !isEnded else { return }
        let timeline = timeline
        let now = offset(at: date)
        guard now > loggedThrough else { return }
        let range = loggedThrough.nextUp...now
        for boundary in timeline.segmentBoundaries(in: range) {
            let round = boundary.cycle > 0 ? " · cycle \(boundary.cycle + 1)" : ""
            log(.segmentChange, at: clock.date(forElapsed: boundary.offset) ?? date, offset: boundary.offset,
                detail: boundary.segment.segment.name + round)
        }
        if let finish = timeline.finishOffset, range.contains(finish) {
            let finishDate = clock.date(forElapsed: finish) ?? date
            log(.finish, at: finishDate, offset: finish)
            if timeline.overcount {
                log(.overtime, at: finishDate, offset: finish, overtime: 0)
            } else {
                loggedThrough = finish
                endedAt = finishDate
                endReason = .finished
                return
            }
        }
        loggedThrough = now
    }

    private mutating func log(_ kind: RunLogEvent.Kind, at date: Date, offset: TimeInterval, detail: String? = nil, overtime: TimeInterval? = nil) {
        events.append(RunLogEvent(
            runID: id, timerID: definition.id, timerName: definition.name, kind: kind,
            date: date, elapsed: max(0, offset - TimeInterval(timeline.countIn)), detail: detail, overtime: overtime
        ))
    }
}

extension RunClock {
    /// Inverse of `elapsed(at:)`: the date at which `elapsed` is reached, or nil if
    /// it is not reached before the currently open pause.
    public func date(forElapsed elapsed: TimeInterval) -> Date? {
        var remaining = max(0, elapsed + adjustment)
        var cursor = startedAt
        for pause in pauses {
            let active = max(0, pause.start.timeIntervalSince(cursor))
            if remaining <= active { return cursor.addingTimeInterval(remaining) }
            remaining -= active
            guard let end = pause.end else { return nil }
            cursor = max(cursor, end)
        }
        return cursor.addingTimeInterval(remaining)
    }
}
