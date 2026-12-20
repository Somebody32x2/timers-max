import Foundation

/// The static shape of a run, in "run offset" coordinates: seconds of active
/// time since the start button was pressed (count-in included, pauses excluded,
/// "+time" adjustments subtracted). `[0, countIn)` is the pre-roll; the timer
/// proper starts at `countIn`.
public struct Timeline: Hashable, Sendable {
    public var countIn: TimeInterval
    /// Segments of one cycle, offsets relative to the end of the count-in.
    public var segments: [FlatSegment]
    public var cycleDuration: TimeInterval
    /// Total cycles; nil = repeats forever. Ignored for stopwatches.
    public var cycles: Int?
    public var isStopwatch: Bool
    public var overcount: Bool

    public init(countIn: TimeInterval, segments: [FlatSegment], cycles: Int?, isStopwatch: Bool, overcount: Bool) {
        self.countIn = max(0, countIn)
        self.segments = segments
        self.cycleDuration = segments.last?.end ?? 0
        self.cycles = cycles
        self.isStopwatch = isStopwatch
        self.overcount = overcount
    }

    /// Duration of the timer proper (count-in excluded); nil for stopwatches and endless repeats.
    public var duration: TimeInterval? {
        guard !isStopwatch, let cycles else { return nil }
        return cycleDuration * Double(cycles)
    }

    /// Run offset at which the timer reaches zero.
    public var finishOffset: TimeInterval? { duration.map { countIn + $0 } }

    /// Builds the timeline for a definition. `alarmDuration` is the seconds from
    /// start until a clock-time alarm fires.
    public static func make(
        for definition: TimerDefinition,
        defaultCountIn: CountIn,
        alarmDuration: TimeInterval? = nil
    ) -> Timeline {
        let countIn = definition.countIn ?? defaultCountIn
        let single: (TimeInterval) -> [FlatSegment] = { duration in
            [FlatSegment(
                index: 0,
                segment: Segment(id: definition.id, name: definition.name, role: .custom, duration: duration, colorHex: definition.colorHex),
                start: 0,
                round: 0,
                repeatPath: []
            )]
        }
        switch definition.kind {
        case .countdown(let duration):
            return Timeline(countIn: TimeInterval(countIn.seconds), segments: single(duration),
                            cycles: definition.repeatMode.cycles, isStopwatch: false, overcount: definition.overcount)
        case .stopwatch:
            return Timeline(countIn: TimeInterval(countIn.seconds), segments: [], cycles: 1, isStopwatch: true, overcount: false)
        case .alarm:
            // Alarms fire at a wall-clock time: no pre-roll, no auto-repeat.
            return Timeline(countIn: 0, segments: single(max(0, alarmDuration ?? 0)),
                            cycles: 1, isStopwatch: false, overcount: definition.overcount)
        case .program(let program):
            return Timeline(countIn: TimeInterval(countIn.seconds), segments: program.flattened(),
                            cycles: definition.repeatMode.cycles, isStopwatch: false, overcount: definition.overcount)
        }
    }

    /// Where `offset` falls in the timeline.
    public func position(at offset: TimeInterval) -> TimelinePosition {
        if offset < countIn {
            return .countIn(remaining: countIn - offset)
        }
        let t = offset - countIn
        if isStopwatch {
            return .stopwatch(elapsed: t)
        }
        if let duration, t >= duration {
            return overcount ? .overtime(t - duration) : .finished
        }
        guard cycleDuration > 0 else {
            return overcount ? .overtime(t) : .finished
        }
        let cycle = Int((t / cycleDuration).rounded(.down))
        let inCycle = t - Double(cycle) * cycleDuration
        // Last segment whose start <= inCycle, skipping zero-length segments.
        let index = segments.lastIndex { $0.start <= inCycle && $0.segment.duration > 0 } ?? 0
        let flat = segments[index]
        return .running(segment: flat, cycle: cycle, segmentElapsed: inCycle - flat.start)
    }

    /// Run offsets of every segment start after the first, for cycles overlapping `range`.
    public func segmentBoundaries(in range: ClosedRange<TimeInterval>, limit: Int = 1_000) -> [(offset: TimeInterval, segment: FlatSegment, cycle: Int)] {
        guard !isStopwatch, cycleDuration > 0 else { return [] }
        let lastCycle = cycles.map { $0 - 1 }
        let firstCycle = max(0, Int(((range.lowerBound - countIn) / cycleDuration).rounded(.down)))
        let endCycleUnbounded = Int(((range.upperBound - countIn) / cycleDuration).rounded(.down))
        let endCycle = min(endCycleUnbounded, lastCycle ?? endCycleUnbounded)
        guard firstCycle <= endCycle else { return [] }
        var result: [(TimeInterval, FlatSegment, Int)] = []
        outer: for cycle in firstCycle...endCycle {
            for flat in segments where flat.segment.duration > 0 {
                if cycle == 0 && flat.start == 0 { continue }
                let offset = countIn + Double(cycle) * cycleDuration + flat.start
                guard range.contains(offset) else { continue }
                result.append((offset, flat, cycle))
                if result.count >= limit { break outer }
            }
        }
        return result
    }
}

public enum TimelinePosition: Hashable, Sendable {
    case countIn(remaining: TimeInterval)
    case running(segment: FlatSegment, cycle: Int, segmentElapsed: TimeInterval)
    case stopwatch(elapsed: TimeInterval)
    case overtime(TimeInterval)
    case finished
}
