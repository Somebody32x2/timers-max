import Foundation
import Testing
@testable import TimerKit

@Suite struct ChainProjectionTests {
    private func timer(_ name: String, seconds: TimeInterval = 60, overcount: Bool = false) -> TimerDefinition {
        TimerDefinition(name: name, kind: .countdown(seconds), countIn: .off, overcount: overcount)
    }

    private func run(_ definition: TimerDefinition) -> TimerRun {
        TimerRun(definition: definition, defaultCountIn: .off, startedAt: t0)
    }

    private func followers(of sources: [TimerRun], among timers: [TimerDefinition]) -> [TimerRun] {
        ChainProjection.followers(of: sources, defaultCountIn: .off) { id in timers.first { $0.id == id } }
    }

    @Test func chainedRunIDIsStable() throws {
        var source = run(timer("A"))
        source.id = try #require(UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF"))
        #expect(source.chainedRunID.uuidString == "736628FC-2350-8E92-8524-0359BA67225A")
        source.id = source.chainedRunID
        #expect(source.chainedRunID.uuidString == "8DBC4AA1-60FF-8B7F-BF94-2F871483A966")
    }

    @Test func followersCarryTheirRealIDsAndDates() {
        var a = timer("A"), b = timer("B", seconds: 30)
        let c = timer("C")
        a.chain = TimerChain(nextID: b.id, delay: 10)
        b.chain = TimerChain(nextID: c.id)
        let source = run(a)
        let projected = followers(of: [source], among: [a, b, c])
        #expect(projected.map(\.definition.name) == ["B", "C"])
        #expect(projected.map(\.clock.startedAt) == [at(70), at(100)])
        #expect(projected.map(\.id) == [source.chainedRunID, projected[0].chainedRunID])
        #expect(projected.map(\.chainDepth) == [1, 2])
    }

    @Test func overtimeOnlyLeadsOnAtZero() {
        let b = timer("B")
        var a = timer("A", overcount: true)
        a.chain = TimerChain(nextID: b.id, trigger: .atZero)
        #expect(followers(of: [run(a)], among: [b]).map(\.clock.startedAt) == [at(60)])
        a.chain = TimerChain(nextID: b.id, trigger: .dismissed)
        #expect(followers(of: [run(a)], among: [b]).isEmpty)
    }

    @Test func pausedHandledAndUnavailableGiveNothing() {
        let b = timer("B")
        var a = timer("A")
        a.chain = TimerChain(nextID: b.id)
        #expect(followers(of: [run(a)], among: []).isEmpty)
        var paused = run(a)
        paused.pause(at: at(10))
        #expect(followers(of: [paused], among: [b]).isEmpty)
        var fired = run(a)
        fired.chainFired = true
        #expect(followers(of: [fired], among: [b]).isEmpty)
        var cancelled = run(a)
        cancelled.stop(at: at(10))
        #expect(followers(of: [cancelled], among: [b]).isEmpty)
    }

    /// Between a run's end and its chain being handled, the plan must not drop the follower.
    @Test func endedRunStillLeadsOnUntilItsChainWasHandled() {
        let b = timer("B")
        var a = timer("A")
        a.chain = TimerChain(nextID: b.id, delay: 5)
        var source = run(a)
        source.advance(to: at(63))
        let projected = followers(of: [source], among: [b])
        #expect(projected.map(\.clock.startedAt) == [at(65)])
        #expect(projected.map(\.id) == [source.chainedRunID])
        source.chainFired = true
        #expect(followers(of: [source], among: [b]).isEmpty)
    }

    @Test func timerStillRunningWhenTheChainFiresIsNotStarted() {
        func starts(whileRunning b: TimerDefinition, paused: Bool = false) -> [Date] {
            var a = timer("A")
            a.chain = TimerChain(nextID: b.id)
            var running = run(b)
            if paused { running.pause(at: at(10)) }
            return followers(of: [run(a), running], among: [b]).map(\.clock.startedAt)
        }
        #expect(starts(whileRunning: timer("B", seconds: 30)) == [at(60)])
        #expect(starts(whileRunning: timer("B", seconds: 90)).isEmpty)
        #expect(starts(whileRunning: timer("B", seconds: 30, overcount: true)).isEmpty)
        #expect(starts(whileRunning: timer("B", seconds: 30), paused: true).isEmpty)
    }

    @Test func loopIsFollowedRoundByRound() {
        var work = timer("Work", seconds: 40), rest = timer("Rest", seconds: 20)
        work.chain = TimerChain(nextID: rest.id)
        rest.chain = TimerChain(nextID: work.id)
        var first = run(work)
        let projected = followers(of: [first], among: [work, rest])
        let starts = (0..<10).flatMap { [at(40 + 60 * Double($0)), at(60 + 60 * Double($0))] }
        #expect(projected.map(\.clock.startedAt) == starts)
        let names = (1...20).map { $0.isMultiple(of: 2) ? "Work" : "Rest" }
        #expect(projected.map(\.definition.name) == names)
        #expect(projected.compactMap(\.chainDepth) == Array(1...20))
        #expect(Set(projected.map(\.id)).count == 20)

        // Once the first chain fired, the rest of the loop is the same runs.
        first.advance(to: at(41))
        first.chainFired = true
        let later = followers(of: [first, projected[0]], among: [work, rest])
        #expect(later.map(\.id) == projected.dropFirst().map(\.id))
        #expect(later.map(\.clock.startedAt) == Array(starts.dropFirst()))
    }

    @Test func timerCanFollowItself() {
        var a = timer("A")
        a.chain = TimerChain(nextID: a.id, delay: 10)
        let projected = followers(of: [run(a)], among: [a])
        #expect(projected.map(\.clock.startedAt) == (1...20).map { at(70 * Double($0)) })

        // In overtime it still runs when its chain fires.
        a.overcount = true
        a.chain = TimerChain(nextID: a.id, trigger: .atZero)
        #expect(followers(of: [run(a)], among: [a]).isEmpty)
    }

    @Test func theFirstChainToFireStartsASharedFollower() {
        let shared = timer("Shared")
        var slow = timer("Slow"), fast = timer("Fast", seconds: 30)
        slow.chain = TimerChain(nextID: shared.id)
        // Later start, but fired first: the timer counts as running from then on.
        fast.chain = TimerChain(nextID: shared.id, delay: 45)
        let first = run(fast)
        let projected = followers(of: [run(slow), first], among: [shared])
        #expect(projected.map(\.id) == [first.chainedRunID])
        #expect(projected.map(\.clock.startedAt) == [at(75)])
    }

    @Test func stopsAtTheHopLimit() {
        var timers = (0..<8).map { timer("\($0)") }
        for i in 0..<7 { timers[i].chain = TimerChain(nextID: timers[i + 1].id) }
        #expect(followers(of: [run(timers[0])], among: timers).map(\.definition.name) == ["1", "2", "3", "4", "5", "6", "7"])
        var late = run(timers[0])
        late.chainDepth = 18
        #expect(followers(of: [late], among: timers).map(\.chainDepth) == [19, 20])
        late.chainDepth = 20
        #expect(followers(of: [late], among: timers).isEmpty)
    }
}
