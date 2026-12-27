import Foundation

/// What a program will run, computed from its expanded schedule.
public struct ProgramSummary: Hashable, Sendable {
    public var total: TimeInterval = 0
    public var work: TimeInterval = 0
    public var rest: TimeInterval = 0
    /// Steps that take time.
    public var steps = 0

    public init(_ program: Program) {
        for flat in program.flattened() where flat.segment.duration > 0 {
            total += flat.segment.duration
            steps += 1
            switch flat.segment.role {
            case .work: work += flat.segment.duration
            case .rest: rest += flat.segment.duration
            case .prepare, .coolDown, .custom: break
            }
        }
    }
}

/// Starting points for the program editor, beyond the built-in presets.
public enum ProgramTemplates {
    /// Rounds nested inside sets, with a warm-up and a cool-down.
    public static func sets() -> TimerDefinition {
        let rounds = ProgramNode.block(ProgramBlock(name: "Rounds", repeats: 5, children: [
            .segment(Segment(role: .work, duration: 30)),
            .segment(Segment(role: .rest, duration: 15)),
        ]))
        return definition("Sets", symbol: "square.stack.3d.up", program: Program(
            nodes: [.block(ProgramBlock(name: "Sets", repeats: 3, children: [
                rounds,
                .segment(Segment(name: "Set break", role: .rest, duration: 90)),
            ]))],
            warmUp: Segment(name: "Warm-up", role: .prepare, duration: 180),
            coolDown: Segment(role: .coolDown, duration: 120)
        ))
    }

    /// Work grows by 5 s each round.
    public static func ladder() -> TimerDefinition {
        definition("Ladder", symbol: "stairs", program: Program(
            nodes: [.block(ProgramBlock(name: "Rounds", repeats: 6, children: [
                .segment(Segment(role: .work, duration: 20, roundStep: 5)),
                .segment(Segment(role: .rest, duration: 15)),
            ]))],
            warmUp: Segment(name: "Warm-up", role: .prepare, duration: 60)
        ))
    }

    private static func definition(_ name: String, symbol: String, program: Program) -> TimerDefinition {
        TimerDefinition(name: name, symbol: symbol, kind: .program(program),
                        countIn: CountIn(seconds: 3), overcount: false)
    }
}
