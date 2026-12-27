import Foundation

/// An alert at a run offset (count-in included, see `Timeline`).
public struct ScheduledAlert: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// Count-in tick, `n` seconds before the start.
        case countIn(Int)
        case start
        case segment(name: String, index: Int)
        case halfway
        /// Every-N reminder; associated value is active seconds elapsed.
        case interval(TimeInterval)
        /// Custom "time left" mark.
        case remaining(TimeInterval)
        case finish
        /// Last-ten countdown, `n` seconds before zero.
        case finalCount(Int)
        /// A cue point the user picked.
        case cuePoint(CuePoint)
        /// Overtime repeat; associated value is seconds past zero.
        case overtime(TimeInterval)
    }

    public var offset: TimeInterval
    public var kind: Kind

    public init(offset: TimeInterval, kind: Kind) {
        self.offset = offset
        self.kind = kind
    }

    /// Spoken announcement for `AVSpeechSynthesizer` and notification bodies.
    public var message: String {
        switch kind {
        case .countIn(let n): "\(n)"
        case .start: "Go"
        case .segment(let name, _): name
        case .halfway: "Halfway"
        case .interval(let e): "\(TimeFormat.spoken(e)) elapsed"
        case .remaining(let r): "\(TimeFormat.spoken(r)) left"
        case .finish: "Time's up"
        case .finalCount(let n): "\(n)"
        case .cuePoint(let point):
            switch point.anchor {
            case .elapsed: "\(TimeFormat.spoken(point.value)) elapsed"
            case .remaining: "\(TimeFormat.spoken(point.value)) left"
            case .percent: "\(Int(point.value)) percent"
            }
        case .overtime(let o): "\(TimeFormat.spoken(o)) over"
        }
    }

    /// Whether this alert should play the full alarm sound (vs. a short cue).
    public var isMajor: Bool {
        switch kind {
        case .finish, .overtime: true
        default: false
        }
    }
}

public enum AlertScheduler {
    /// Every alert of a run whose offset lies in `range`, sorted by offset.
    /// Endless timers (stopwatch, repeat forever) are bounded by `range`.
    /// A non-nil `ring` sets the overtime repeats in place of `config`'s.
    public static func alerts(
        timeline: Timeline,
        config: AlertConfig,
        countIn: CountIn,
        in range: ClosedRange<TimeInterval>,
        limit: Int = 500,
        ring: RingSettings? = nil
    ) -> [ScheduledAlert] {
        var out: [ScheduledAlert] = []
        let c = timeline.countIn
        func add(_ offset: TimeInterval, _ kind: ScheduledAlert.Kind) {
            if range.contains(offset) { out.append(ScheduledAlert(offset: offset, kind: kind)) }
        }

        // Count-in ticks: n, n-1, … 1, then "Go".
        if c > 0, countIn.sound || countIn.spoken || countIn.haptic {
            for n in stride(from: Int(c), through: 1, by: -1) {
                add(c - TimeInterval(n), .countIn(n))
            }
        }
        if c > 0 { add(c, .start) }

        // Segment announcements (first segment announced at start).
        if config.announceSegments, timeline.segments.count > 1 || timeline.cycles != 1 {
            if let first = timeline.segments.first(where: { $0.segment.duration > 0 }) {
                add(c, .segment(name: first.segment.name, index: first.index))
            }
            for b in timeline.segmentBoundaries(in: range, limit: limit) {
                add(b.offset, .segment(name: b.segment.segment.name, index: b.segment.index))
            }
        }

        let duration = timeline.duration
        // Halfway of the timer as defined: added time must not announce "halfway" a second time.
        if config.halfway, let base = timeline.baseDuration, base > 0 {
            add(c + base / 2, .halfway)
        }
        if let every = config.every {
            let upper = duration.map { c + $0 } ?? range.upperBound
            let firstK = max(1, Int(((range.lowerBound - c) / every).rounded(.up)))
            var k = firstK
            // Counted apart from `out`: segment changes must not crowd these out before sorting.
            while c + Double(k) * every < upper, c + Double(k) * every <= range.upperBound, k - firstK < limit {
                add(c + Double(k) * every, .interval(Double(k) * every))
                k += 1
            }
        }
        if let duration {
            for mark in Set(config.remainingMarks).sorted(by: >) where mark < duration {
                add(c + duration - mark, .remaining(mark))
            }
            add(c + duration, .finish)
            let repeats = overtimeRepeats(config: config, ring: ring)
            if timeline.overcount, let repeatEvery = repeats.every, repeatEvery > 0 {
                let zero = c + duration
                let firstK = max(1, Int(((range.lowerBound - zero) / repeatEvery).rounded(.down)))
                let lastK = repeats.count ?? Int.max
                var k = firstK
                while k <= lastK, k - firstK <= limit, zero + Double(k) * repeatEvery <= range.upperBound {
                    add(zero + Double(k) * repeatEvery, .overtime(Double(k) * repeatEvery))
                    k += 1
                }
            }
        }
        if let cues = config.cues {
            out += CuePlanner.cues(timeline: timeline, settings: cues, remainingMarks: config.remainingMarks, in: range)
        }
        out.sort { $0.offset < $1.offset }
        return Array(out.prefix(limit))
    }

    /// Seconds between overtime alerts (nil = none) and how many (nil = until stopped).
    private static func overtimeRepeats(config: AlertConfig, ring: RingSettings?) -> (every: TimeInterval?, count: Int?) {
        if let ring { return (ring.reminders.interval, ring.reminders.maxCount) }
        return (config.overtimeRepeat, config.overtimeMaxRepeats)
    }

    /// Alerts of `run` with their absolute dates, from `date` on, for notification
    /// or alarm scheduling. Empty while paused or ended. The last-ten countdown is
    /// left out unless `finalCount` is set: it is too dense for notifications.
    public static func upcoming(for run: TimerRun, after date: Date, horizon: TimeInterval = 24 * 3600, limit: Int = 60,
                                ring: RingSettings? = nil, finalCount: Bool = false) -> [(date: Date, alert: ScheduledAlert)] {
        guard !run.isEnded, !run.isPaused else { return [] }
        let now = run.offset(at: date)
        let timeline = run.timeline
        let config = run.definition.alerts
        var end = now + horizon
        // A run with an end gets all of its alerts, however far ahead. Endless
        // reminders stay within the horizon.
        if let finish = timeline.finishOffset {
            let repeats = overtimeRepeats(config: config, ring: ring)
            let overtime = timeline.overcount ? (repeats.every ?? 0) * Double(repeats.count ?? 0) : 0
            end = max(end, finish + overtime)
        }
        // Asked from before the start, the alerts at offset 0 are still to come.
        let beforeStart = run.clock.date(forElapsed: 0).map { date < $0 } ?? false
        let alerts = alerts(timeline: timeline, config: config, countIn: run.countIn,
                            in: (beforeStart ? 0 : now.nextUp)...end, limit: limit, ring: ring)
        return alerts.compactMap { alert -> (date: Date, alert: ScheduledAlert)? in
            if !finalCount, case .finalCount = alert.kind { return nil }
            return run.clock.date(forElapsed: alert.offset).map { (date: $0, alert: alert) }
        }
    }

    /// Alerts crossed between two evaluations (`from`, `to`], for in-app sounds and
    /// speech. `from == nil` means "since the start" and includes offset 0.
    public static func crossed(for run: TimerRun, from: Date?, to: Date, ring: RingSettings? = nil) -> [ScheduledAlert] {
        let lower = from.map { run.offset(at: $0).nextUp } ?? 0
        let upper = run.offset(at: to)
        guard upper >= lower else { return [] }
        return alerts(timeline: run.timeline, config: run.definition.alerts, countIn: run.countIn, in: lower...upper, ring: ring)
    }
}
