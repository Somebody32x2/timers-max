import Foundation

/// Seconds added ("+1 min") to one occurrence of a segment: cycle `cycle`,
/// `segment` = index into `Timeline.segments`. The occurrence gets longer; the
/// rest of the timeline moves later.
public struct TimeExtension: Codable, Hashable, Sendable {
    public var cycle: Int
    public var segment: Int
    public var seconds: TimeInterval

    public init(cycle: Int, segment: Int, seconds: TimeInterval) {
        self.cycle = cycle
        self.segment = segment
        self.seconds = seconds
    }
}

/// The static shape of a run, in "run offset" coordinates: seconds of active
/// time since the start button was pressed (count-in included, pauses excluded).
/// `[0, countIn)` is the pre-roll; the timer proper starts at `countIn`.
/// Added time lengthens individual segment occurrences (`extensions`), so the
/// remaining time can grow past the timer's original duration.
public struct Timeline: Hashable, Sendable {
    public var countIn: TimeInterval
    /// Segments of one cycle as defined, offsets relative to the end of the count-in.
    public var segments: [FlatSegment]
    /// Length of one cycle as defined (without extensions).
    public var cycleDuration: TimeInterval
    /// Total cycles; nil = repeats forever. Ignored for stopwatches.
    public var cycles: Int?
    public var isStopwatch: Bool
    public var overcount: Bool
    /// Added time, at most one entry per occurrence, sorted by cycle then segment.
    public private(set) var extensions: [TimeExtension]
    /// Sum of `extensions`.
    public private(set) var extraTime: TimeInterval

    public init(countIn: TimeInterval, segments: [FlatSegment], cycles: Int?, isStopwatch: Bool, overcount: Bool,
                extensions: [TimeExtension] = []) {
        self.countIn = max(0, countIn)
        self.segments = segments
        self.cycleDuration = segments.last?.end ?? 0
        self.cycles = cycles
        self.isStopwatch = isStopwatch
        self.overcount = overcount
        self.extensions = []
        self.extraTime = 0
        for e in extensions { extend(cycle: e.cycle, segment: e.segment, by: e.seconds) }
    }

    /// Duration of the timer proper as defined (count-in and added time excluded).
    public var baseDuration: TimeInterval? {
        guard !isStopwatch, let cycles else { return nil }
        return cycleDuration * Double(cycles)
    }

    /// Duration of the timer proper including added time; nil for stopwatches and endless repeats.
    public var duration: TimeInterval? { baseDuration.map { $0 + extraTime } }

    /// Run offset at which the timer reaches zero.
    public var finishOffset: TimeInterval? { duration.map { countIn + $0 } }

    /// Builds the timeline for a definition. `alarmDuration` is the seconds from
    /// start until a clock-time alarm fires, added time (`extensions`) excluded.
    public static func make(
        for definition: TimerDefinition,
        defaultCountIn: CountIn,
        alarmDuration: TimeInterval? = nil,
        extensions: [TimeExtension] = []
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
                            cycles: definition.repeatMode.cycles, isStopwatch: false, overcount: definition.overcount,
                            extensions: extensions)
        case .stopwatch:
            return Timeline(countIn: TimeInterval(countIn.seconds), segments: [], cycles: 1, isStopwatch: true, overcount: false)
        case .alarm:
            // Alarms fire at a wall-clock time: no pre-roll, no auto-repeat; added time also moves the fire date.
            return Timeline(countIn: 0, segments: single(max(0, alarmDuration ?? 0)),
                            cycles: 1, isStopwatch: false, overcount: definition.overcount,
                            extensions: extensions)
        case .program(let program):
            return Timeline(countIn: TimeInterval(countIn.seconds), segments: program.flattened(),
                            cycles: definition.repeatMode.cycles, isStopwatch: false, overcount: definition.overcount,
                            extensions: extensions)
        }
    }

    // MARK: Added time

    /// Lengthens one occurrence. Merges with an existing entry for the same occurrence.
    public mutating func extend(cycle: Int, segment: Int, by seconds: TimeInterval) {
        guard seconds > 0, segments.indices.contains(segment), cycle >= 0 else { return }
        if let i = extensions.firstIndex(where: { $0.cycle == cycle && $0.segment == segment }) {
            extensions[i].seconds += seconds
        } else {
            extensions.append(TimeExtension(cycle: cycle, segment: segment, seconds: seconds))
            extensions.sort { ($0.cycle, $0.segment) < ($1.cycle, $1.segment) }
        }
        extraTime += seconds
    }

    /// The occurrence that added time at `offset` should lengthen: the first segment
    /// during the count-in, the current one while running, the last one in overtime.
    /// Nil for stopwatches and timelines without any segment.
    public func occurrenceForAddedTime(at offset: TimeInterval) -> (cycle: Int, segment: Int)? {
        guard !isStopwatch, let firstReal = segments.firstIndex(where: { $0.segment.duration > 0 }) ?? segments.indices.first else {
            return nil
        }
        let t = offset - countIn
        if t < 0 { return (0, firstReal) }
        if let duration, t >= duration {
            let lastReal = segments.lastIndex { $0.segment.duration > 0 } ?? firstReal
            return (max(0, (cycles ?? 1) - 1), lastReal)
        }
        guard let occurrence = locate(t) else { return (0, firstReal) }
        return (occurrence.cycle, occurrence.index)
    }

    private func extra(cycle: Int) -> TimeInterval {
        extensions.reduce(0) { $1.cycle == cycle ? $0 + $1.seconds : $0 }
    }

    private func extra(cycle: Int, segment: Int) -> TimeInterval {
        extensions.first { $0.cycle == cycle && $0.segment == segment }?.seconds ?? 0
    }

    private func extra(beforeCycle cycle: Int) -> TimeInterval {
        extensions.reduce(0) { $1.cycle < cycle ? $0 + $1.seconds : $0 }
    }

    /// Start of `cycle`, relative to the end of the count-in.
    private func cycleStart(_ cycle: Int) -> TimeInterval {
        Double(cycle) * cycleDuration + extra(beforeCycle: cycle)
    }

    /// Lengths of every segment occurrence in `cycle`, with added time.
    private func lengths(inCycle cycle: Int) -> [TimeInterval] {
        guard extensions.contains(where: { $0.cycle == cycle }) else { return segments.map(\.segment.duration) }
        return segments.indices.map { segments[$0].segment.duration + extra(cycle: cycle, segment: $0) }
    }

    /// The segment occurrence containing `t` (seconds after the count-in), with
    /// its start within the cycle, its length and the time spent in it.
    private func locate(_ t: TimeInterval) -> (cycle: Int, index: Int, start: TimeInterval, length: TimeInterval, elapsed: TimeInterval)? {
        var cycle: Int?
        var before: TimeInterval = 0
        var seen = Set<Int>()
        for e in extensions where seen.insert(e.cycle).inserted {
            let start = Double(e.cycle) * cycleDuration + before
            if t < start { break }
            let length = cycleDuration + extra(cycle: e.cycle)
            if t < start + length {
                cycle = e.cycle
                break
            }
            before += extra(cycle: e.cycle)
        }
        if cycle == nil {
            guard cycleDuration > 0 else { return nil }
            cycle = Int(((t - before) / cycleDuration).rounded(.down))
        }
        guard let cycle else { return nil }
        let inCycle = t - cycleStart(cycle)
        var cursor: TimeInterval = 0
        var last: (index: Int, start: TimeInterval, length: TimeInterval)?
        for (index, length) in lengths(inCycle: cycle).enumerated() where length > 0 {
            if inCycle < cursor + length {
                return (cycle, index, cursor, length, inCycle - cursor)
            }
            last = (index, cursor, length)
            cursor += length
        }
        // Rounding at the very end of a cycle: stay in its last segment.
        guard let last else { return nil }
        return (cycle, last.index, last.start, last.length, inCycle - last.start)
    }

    // MARK: Queries

    /// Where `offset` falls in the timeline. A running segment carries its
    /// occurrence's start and length (added time included).
    public func position(at offset: TimeInterval) -> TimelinePosition {
        if offset < countIn {
            return .countIn(remaining: countIn - offset)
        }
        let t = offset - countIn
        if isStopwatch {
            return .stopwatch(elapsed: t)
        }
        // Compared as offsets: `offset - countIn` can round to just below `duration` at the finish.
        if let duration, offset >= countIn + duration {
            return overcount ? .overtime(max(0, t - duration)) : .finished
        }
        guard let occurrence = locate(t) else {
            return overcount ? .overtime(t) : .finished
        }
        var flat = segments[occurrence.index]
        flat.start = occurrence.start
        flat.segment.duration = occurrence.length
        return .running(segment: flat, cycle: occurrence.cycle, segmentElapsed: occurrence.elapsed)
    }

    /// 0...1 through the cycle containing `t` (seconds after the count-in), added time included.
    public func cycleProgress(at t: TimeInterval) -> Double {
        guard !isStopwatch, let occurrence = locate(max(0, t)) else { return 0 }
        let length = cycleDuration + extra(cycle: occurrence.cycle)
        guard length > 0 else { return 0 }
        return min(1, (occurrence.start + occurrence.elapsed) / length)
    }

    /// Run offsets of every segment start after the first, for cycles overlapping `range`.
    public func segmentBoundaries(in range: ClosedRange<TimeInterval>, limit: Int = 1_000) -> [(offset: TimeInterval, segment: FlatSegment, cycle: Int)] {
        guard !isStopwatch, cycleDuration > 0 else { return [] }
        let lastCycle = cycles.map { $0 - 1 }
        // Added time only moves cycles later, so the cycles overlapping `range` lie between these bounds.
        let firstCycle = max(0, Int(((range.lowerBound - countIn - extraTime) / cycleDuration).rounded(.down)))
        let endCycleUnbounded = Int(((range.upperBound - countIn) / cycleDuration).rounded(.down))
        let endCycle = min(endCycleUnbounded, lastCycle ?? endCycleUnbounded)
        guard firstCycle <= endCycle else { return [] }
        var result: [(TimeInterval, FlatSegment, Int)] = []
        outer: for cycle in firstCycle...endCycle {
            let base = countIn + cycleStart(cycle)
            if base > range.upperBound { break }
            var cursor: TimeInterval = 0
            for (index, length) in lengths(inCycle: cycle).enumerated() where length > 0 {
                defer { cursor += length }
                if cycle == 0 && cursor == 0 { continue }
                let offset = base + cursor
                guard range.contains(offset) else { continue }
                var flat = segments[index]
                flat.start = cursor
                flat.segment.duration = length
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
