import Foundation
import Testing
@testable import TimerKit

@Suite struct IntervalBuilderTests {
    @Test func warmUpAndCoolDownRunOnceAroundRounds() {
        let program = Program(
            nodes: [.segment(Segment(name: "W", duration: 10))], rounds: 3,
            warmUp: Segment(name: "Up", role: .prepare, duration: 60),
            coolDown: Segment(name: "Down", role: .coolDown, duration: 30))
        let flat = program.flattened()
        #expect(flat.map(\.segment.name) == ["Up", "W", "W", "W", "Down"])
        #expect(flat.map(\.start) == [0, 60, 70, 80, 90])
        #expect(flat.map(\.index) == [0, 1, 2, 3, 4])
        #expect(program.totalDuration == 120)
    }

    @Test func stepFollowsTheInnermostRepeatAndResetsPerSet() {
        let rounds = ProgramNode.block(ProgramBlock(repeats: 3, children: [
            .segment(Segment(duration: 20, roundStep: 5)),
        ]))
        let program = Program(nodes: [.block(ProgramBlock(repeats: 2, children: [rounds]))])
        #expect(program.flattened().map(\.segment.duration) == [20, 25, 30, 20, 25, 30])
    }

    @Test func topLevelStepFollowsProgramRounds() {
        let program = Program(nodes: [.segment(Segment(duration: 20, roundStep: 5))], rounds: 3)
        #expect(program.flattened().map(\.start) == [0, 20, 45])
        #expect(program.totalDuration == 75)
    }

    @Test func shorteningKeepsOneSecondAndEmptyStaysEmpty() {
        let program = Program(nodes: [
            .segment(Segment(duration: 10, roundStep: -8)),
            .segment(Segment(duration: 0, roundStep: 5)),
        ], rounds: 3)
        #expect(program.flattened().map(\.segment.duration) == [10, 0, 2, 0, 1, 0])
    }

    @Test func programsSavedBeforeTheseFieldsStillDecode() throws {
        let json = """
        {"rounds":2,"nodes":[{"type":"segment","segment":{"id":"00000000-0000-0000-0000-000000000001",
        "name":"Work","role":"work","duration":20,"colorHex":"#E5484D"}}]}
        """
        let program = try JSONDecoder().decode(Program.self, from: Data(json.utf8))
        #expect(program.warmUp == nil)
        #expect(program.coolDown == nil)
        #expect(program.totalDuration == 40)
    }

    @Test func newFieldsSurviveARoundTrip() throws {
        guard case .program(let ladder) = ProgramTemplates.ladder().kind else { Issue.record("not a program"); return }
        let decoded = try JSONDecoder().decode(Program.self, from: JSONEncoder().encode(ladder))
        #expect(decoded == ladder)
    }

    @Test func summarySplitsWorkAndRest() {
        guard case .program(let sets) = ProgramTemplates.sets().kind else { Issue.record("not a program"); return }
        let summary = ProgramSummary(sets)
        #expect(summary.work == 3 * 5 * 30)
        #expect(summary.rest == 3 * (5 * 15 + 90))
        #expect(summary.total == 180 + summary.work + summary.rest + 120)
        #expect(summary.steps == 1 + 3 * 11 + 1)
    }
}
