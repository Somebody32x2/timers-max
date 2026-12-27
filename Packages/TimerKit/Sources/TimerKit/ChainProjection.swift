import Foundation

extension TimerRun {
    /// Id of the run this run's chain starts. Derived from this run's id, so a follower
    /// announced before it exists (a notification planned ahead, the other device's copy)
    /// is recognized as the same run once it does.
    public var chainedRunID: UUID {
        let bytes = withUnsafeBytes(of: id.uuid) { Array($0) }
        func half(_ range: Range<Int>) -> UInt64 {
            bytes[range].reduce(0) { ($0 << 8) | UInt64($1) }
        }
        let high = Self.mixed(half(0..<8))
        let low = Self.mixed(half(8..<16) ^ high)
        func byte(_ value: UInt64, _ index: Int) -> UInt8 {
            UInt8(truncatingIfNeeded: value >> UInt64(56 - 8 * index))
        }
        // Version 8 (custom) and the RFC 9562 variant.
        return UUID(uuid: (
            byte(high, 0), byte(high, 1), byte(high, 2), byte(high, 3),
            byte(high, 4), byte(high, 5), (byte(high, 6) & 0x0F) | 0x80, byte(high, 7),
            (byte(low, 0) & 0x3F) | 0x80, byte(low, 1), byte(low, 2), byte(low, 3),
            byte(low, 4), byte(low, 5), byte(low, 6), byte(low, 7)))
    }

    /// SplitMix64. Never change it: both devices, and builds of different ages, must agree.
    private static func mixed(_ value: UInt64) -> UInt64 {
        var z = value &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// The runs that chains will start by themselves, computed before they exist, so a device
/// that is asleep then can still alert for them.
public enum ChainProjection {
    /// One chain about to fire.
    private struct Step {
        var source: TimerRun
        var firesAt: Date
        var nextID: UUID
        var start: Date
    }

    /// Followers of `sources`, in the order their chains fire; each has the id and dates it
    /// will really start with. `lookup` returns only timers that may start then. A timer still
    /// running when a chain fires is not started; one that is over by then is, so a loop is
    /// followed round by round, to its end at `TimerChain.maxHops`: a short round is over before
    /// a sleeping device can be expected to plan the next. Paused runs and overtime that waits
    /// for the user set nothing off. A run that just ended counts until its chain was handled.
    public static func followers(of sources: [TimerRun], defaultCountIn: CountIn,
                                 lookup: (UUID) -> TimerDefinition?) -> [TimerRun] {
        var open = sources.compactMap { step(after: $0) }
        guard !open.isEmpty else { return [] }
        /// By timer.
        var busyUntil: [UUID: Date] = [:]
        for run in sources where !run.isEnded { busyUntil[run.definition.id] = endDate(of: run) }

        var followers: [TimerRun] = []
        while let index = open.indices.min(by: { open[$0].firesAt < open[$1].firesAt }) {
            let step = open.remove(at: index)
            if let busy = busyUntil[step.nextID], step.firesAt < busy { continue }
            guard let definition = lookup(step.nextID) else { continue }
            var follower = TimerRun(id: step.source.chainedRunID, definition: definition,
                                    defaultCountIn: defaultCountIn, startedAt: step.start)
            follower.chainDepth = (step.source.chainDepth ?? 0) + 1
            followers.append(follower)
            busyUntil[step.nextID] = endDate(of: follower)
            if let next = Self.step(after: follower) { open.append(next) }
        }
        return followers
    }

    /// When the active `run` is over if nobody touches it.
    private static func endDate(of run: TimerRun) -> Date {
        run.timeline.overcount ? .distantFuture : run.finishDate ?? .distantFuture
    }

    /// What `source` sets off at its zero if nobody touches it.
    private static func step(after source: TimerRun) -> Step? {
        guard source.chainFired != true, (source.chainDepth ?? 0) < TimerChain.maxHops,
              let chain = source.definition.chain, let zero = source.endedAt ?? source.finishDate else { return nil }
        // A hair past zero, which a rounded date can fall just short of; the start is dated
        // from the run itself, so this does not show.
        let after = zero.addingTimeInterval(0.001)
        var ended = source
        ended.advance(to: after)
        return chain.startDate(after: ended, now: after).map {
            Step(source: source, firesAt: zero, nextID: chain.nextID, start: $0)
        }
    }
}
