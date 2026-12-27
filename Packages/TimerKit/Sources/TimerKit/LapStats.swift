import Foundation

/// What a lap is compared against.
public enum LapReference: Codable, Hashable, Sendable {
    case best, previous, average, lap(Int)
}

/// Statistics over the laps of a run.
public struct LapStats: Hashable, Sendable {
    public struct Entry: Hashable, Sendable, Identifiable {
        public var id: Int { index }
        public var index: Int
        public var split: TimeInterval
        public var elapsed: TimeInterval
        /// The lap still running (or cut off by the end of the run).
        public var isUnfinished: Bool
        public var name: String?
        public var note: String?
    }

    public enum Rank: Hashable, Sendable { case best, slowest, none }

    public enum Trend: Hashable, Sendable { case faster(TimeInterval), slower(TimeInterval), steady }

    /// Splits closer than this count as equal.
    static let tolerance: TimeInterval = 0.0005

    /// All laps including the unfinished one, in lap order.
    public private(set) var entries: [Entry]
    /// Those used for statistics.
    public private(set) var counted: [Entry]
    public private(set) var best: Entry?
    public private(set) var slowest: Entry?
    public private(set) var mean: TimeInterval?
    public private(set) var median: TimeInterval?
    /// Population standard deviation of the splits; nil with fewer than 2 counted.
    public private(set) var standardDeviation: TimeInterval?
    /// 0...1: 1 minus the coefficient of variation; nil with fewer than 2 counted.
    public private(set) var consistency: Double?
    /// Mean of the second half against the first (odd count: the middle lap is left
    /// out); nil with fewer than 4 counted.
    public private(set) var trend: Trend?

    public var count: Int { counted.count }
    /// The unfinished lap, if any.
    public var current: Entry? { entries.last.flatMap { $0.isUnfinished ? $0 : nil } }

    /// `currentElapsed`: total elapsed now (live) or at the end; adds an unfinished
    /// last lap when it is past the last lap.
    public init(laps: [Lap], currentElapsed: TimeInterval? = nil, countUnfinished: Bool = false) {
        var entries = laps.map {
            Entry(index: $0.index, split: $0.split, elapsed: $0.elapsed, isUnfinished: false, name: $0.name, note: $0.note)
        }
        let finished = entries
        let lastElapsed = laps.last?.elapsed ?? 0
        if let currentElapsed, currentElapsed - lastElapsed > Self.tolerance {
            entries.append(Entry(index: (laps.last?.index ?? 0) + 1, split: currentElapsed - lastElapsed,
                                 elapsed: currentElapsed, isUnfinished: true))
        }
        let counted = countUnfinished ? entries : finished
        self.entries = entries
        self.counted = counted

        guard !counted.isEmpty else { return }
        best = counted.min { $0.split < $1.split }
        slowest = counted.max { $0.split < $1.split }
        let splits = counted.map(\.split)
        let mean = Self.average(splits[...])
        self.mean = mean
        let sorted = splits.sorted()
        let half = sorted.count / 2
        median = sorted.count.isMultiple(of: 2) ? (sorted[half - 1] + sorted[half]) / 2 : sorted[half]

        guard splits.count >= 2 else { return }
        let deviation = (splits.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(splits.count)).squareRoot()
        standardDeviation = deviation
        if mean > 0 { consistency = min(1, max(0, 1 - deviation / mean)) }

        guard splits.count >= 4 else { return }
        let difference = Self.average(splits.suffix(half)) - Self.average(splits.prefix(half))
        if difference == 0 || abs(difference) < 0.01 * mean {
            trend = .steady
        } else {
            trend = difference < 0 ? .faster(-difference) : .slower(difference)
        }
    }

    /// `.none` for fewer than 3 counted laps, for unfinished laps and when all
    /// splits are equal. Tied laps share a rank.
    public func rank(of index: Int) -> Rank {
        guard counted.count >= 3, let best, let slowest, slowest.split - best.split > Self.tolerance,
              let entry = entry(index), !entry.isUnfinished else { return Rank.none }
        if entry.split - best.split <= Self.tolerance { return .best }
        if slowest.split - entry.split <= Self.tolerance { return .slowest }
        return Rank.none
    }

    /// The split a reference stands for. `.previous` depends on the lap compared,
    /// so it is nil here; see `difference(of:to:)`.
    public func reference(_ ref: LapReference) -> TimeInterval? {
        switch ref {
        case .best: best?.split
        case .previous: nil
        case .average: mean
        case .lap(let index): entry(index)?.split
        }
    }

    /// The lap's split minus the reference: positive means slower.
    public func difference(of index: Int, to ref: LapReference) -> TimeInterval? {
        let other = ref == .previous ? entry(index - 1)?.split : reference(ref)
        guard let split = entry(index)?.split, let other else { return nil }
        return split - other
    }

    /// Laps of runs saved before laps were stored, from their `.lap` log events.
    public static func laps(from events: [RunLogEvent]) -> [Lap] {
        var laps: [Lap] = []
        for event in events.filter({ $0.kind == .lap }).sorted(by: { $0.elapsed < $1.elapsed }) {
            let previous = laps.last?.elapsed
            if let previous, event.elapsed - previous <= tolerance { continue }
            laps.append(Lap(index: laps.count + 1, elapsed: event.elapsed,
                            split: event.elapsed - (previous ?? 0), date: event.date))
        }
        return laps
    }

    private func entry(_ index: Int) -> Entry? {
        entries.first { $0.index == index }
    }

    private static func average(_ values: ArraySlice<TimeInterval>) -> TimeInterval {
        values.reduce(0, +) / Double(values.count)
    }
}
