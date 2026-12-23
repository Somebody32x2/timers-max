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
    public static func alerts(
        timeline: Timeline,
        config: AlertConfig,
        countIn: CountIn,
        in range: ClosedRange<TimeInterval>,
        limit: Int = 500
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
            while c + Double(k) * every < upper, c + Double(k) * every <= range.upperBound, out.count < limit {
                add(c + Double(k) * every, .interval(Double(k) * every))
                k += 1
            }
        }
        if let duration {
            for mark in Set(config.remainingMarks).sorted(by: >) where mark < duration {
                add(c + duration - mark, .remaining(mark))
            }
            add(c + duration, .finish)
            if timeline.overcount, let repeatEvery = config.overtimeRepeat {
                for k in 0..<config.overtimeMaxRepeats {
                    let over = Double(k + 1) * repeatEvery
                    add(c + duration + over, .overtime(over))
                }
            }
        }
        out.sort { $0.offset < $1.offset }
        return Array(out.prefix(limit))
    }

    /// Alerts of `run` with their absolute dates, from `date` on, for notification
    /// or alarm scheduling. Empty while paused or ended.
    public static func upcoming(for run: TimerRun, after date: Date, horizon: TimeInterval = 24 * 3600, limit: Int = 60) -> [(date: Date, alert: ScheduledAlert)] {
        guard !run.isEnded, !run.isPaused else { return [] }
        let now = run.offset(at: date)
        let alerts = alerts(timeline: run.timeline, config: run.definition.alerts, countIn: run.countIn,
                            in: now.nextUp...(now + horizon), limit: limit)
        return alerts.compactMap { alert in
            run.clock.date(forElapsed: alert.offset).map { ($0, alert) }
        }
    }

    /// Alerts crossed between two evaluations (`from`, `to`], for in-app sounds and
    /// speech. `from == nil` means "since the start" and includes offset 0.
    public static func crossed(for run: TimerRun, from: Date?, to: Date) -> [ScheduledAlert] {
        let lower = from.map { run.offset(at: $0).nextUp } ?? 0
        let upper = run.offset(at: to)
        guard upper >= lower else { return [] }
        return alerts(timeline: run.timeline, config: run.definition.alerts, countIn: run.countIn, in: lower...upper)
    }
}
