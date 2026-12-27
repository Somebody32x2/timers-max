import Foundation
import Testing
@testable import TimerKit

@Suite struct HapticCueTests {
    private func program(countInHaptic: Bool = true, haptics: Bool = true) -> TimerRun {
        let program = Program(nodes: [
            .segment(Segment(role: .prepare, duration: 10)),
            .segment(Segment(role: .work, duration: 10)),
            .segment(Segment(role: .rest, duration: 10)),
            .segment(Segment(role: .coolDown, duration: 10)),
        ])
        let definition = TimerDefinition(name: "Program", kind: .program(program),
                                         countIn: CountIn(seconds: 3, haptic: countInHaptic),
                                         alerts: AlertConfig(haptics: haptics))
        return TimerRun(definition: definition, defaultCountIn: .off, startedAt: t0)
    }

    private func cue(_ kinds: [ScheduledAlert.Kind], run: TimerRun, enabled: Bool = true) -> HapticCue? {
        HapticCue.strongest(of: kinds.map { ScheduledAlert(offset: 0, kind: $0) }, run: run, enabled: enabled)
    }

    @Test func segmentsFollowTheirRole() {
        let run = program()
        let cues = (0..<4).map { cue([.segment(name: "", index: $0)], run: run) }
        #expect(cues == [.go, .work, .rest, .rest])
    }

    @Test func otherKinds() {
        let run = program()
        #expect(cue([.countIn(2)], run: run) == .tick)
        #expect(cue([.start], run: run) == .go)
        #expect(cue([.finalCount(3)], run: run) == .tick)
        #expect(cue([.halfway], run: run) == .reminder)
        #expect(cue([.interval(30)], run: run) == .reminder)
        #expect(cue([.remaining(10)], run: run) == .reminder)
        #expect(cue([.finish], run: run) == .finish)
        #expect(cue([.overtime(60)], run: run) == .overtime)
        #expect(cue([], run: run) == nil)
    }

    @Test func strongestOfSeveralWins() {
        let run = program()
        #expect(cue([.halfway, .segment(name: "", index: 2), .finalCount(1)], run: run) == .rest)
        #expect(cue([.overtime(60), .finish, .halfway], run: run) == .finish)
    }

    @Test func disabledHapticsGiveNothingButKeepTheCountIn() {
        #expect(cue([.finish, .start], run: program(), enabled: false) == nil)
        let silent = program(haptics: false)
        #expect(cue([.finish, .halfway], run: silent) == nil)
        #expect(cue([.finish, .start], run: silent) == .go)
    }

    @Test func countInHapticOffSilencesOnlyTheCountIn() {
        let run = program(countInHaptic: false)
        #expect(cue([.countIn(1), .start], run: run) == nil)
        #expect(cue([.start, .halfway], run: run) == .reminder)
    }
}
