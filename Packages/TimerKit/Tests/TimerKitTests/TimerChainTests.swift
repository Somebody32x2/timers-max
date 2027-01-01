import Foundation
import Testing
@testable import TimerKit

struct TimerChainTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func run(overcount: Bool, repeatMode: RepeatMode = .once) -> TimerRun {
        let definition = TimerDefinition(name: "A", kind: .countdown(60), countIn: .off,
                                         overcount: overcount, repeatMode: repeatMode)
        return TimerRun(definition: definition, defaultCountIn: .off, startedAt: t0)
    }

    @Test func atZeroIsDatedFromTheFinishHoweverLateItIsAsked() {
        let chain = TimerChain(nextID: UUID(), delay: 5, trigger: .atZero)
        let run = run(overcount: true)
        #expect(chain.startDate(after: run, now: t0 + 30) == nil)
        #expect(chain.startDate(after: run, now: t0 + 3_600) == t0 + 65)
    }

    @Test func dismissedWaitsForStop() {
        let chain = TimerChain(nextID: UUID())
        var run = run(overcount: true)
        #expect(chain.startDate(after: run, now: t0 + 90) == nil)
        run.stop(at: t0 + 100)
        #expect(chain.startDate(after: run, now: t0 + 500) == t0 + 100)
    }

    @Test func endedWhileClosedUsesTheFinishDate() {
        let chain = TimerChain(nextID: UUID(), delay: 10)
        var run = run(overcount: false)
        run.advance(to: t0 + 3_600)
        #expect(chain.startDate(after: run, now: t0 + 3_600) == t0 + 70)
    }

    @Test func lastRepeatCondition() {
        let completed = TimerChain(nextID: UUID(), condition: .completed)
        let last = TimerChain(nextID: UUID(), condition: .lastRepeat)
        var early = run(overcount: false, repeatMode: .times(3))
        early.stop(at: t0 + 70)
        #expect(last.startDate(after: early, now: t0 + 70) == nil)
        var late = run(overcount: false, repeatMode: .times(3))
        late.stop(at: t0 + 130)
        #expect(last.startDate(after: late, now: t0 + 130) == t0 + 130)
        #expect(completed.startDate(after: late, now: t0 + 130) == nil)
    }

    @Test func previewStopsAtALoop() {
        var a = TimerDefinition(name: "A", kind: .countdown(60))
        var b = TimerDefinition(name: "B", kind: .countdown(60))
        a.chain = TimerChain(nextID: b.id)
        b.chain = TimerChain(nextID: a.id)
        let preview = ChainPreview(from: a) { [a.id: a, b.id: b][$0] }
        #expect(preview.loops)
        #expect(preview.steps.map(\.name) == ["A", "B", "A"])
    }

    @Test func definitionsSavedWithoutAChainStillDecode() throws {
        let data = try JSONEncoder().encode(TimerDefinition(name: "A", kind: .stopwatch))
        #expect(try JSONDecoder().decode(TimerDefinition.self, from: data).chain == nil)
    }
}
