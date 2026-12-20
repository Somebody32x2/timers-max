import Foundation

/// The role of a program segment. Drives default colors and spoken cues.
public enum SegmentRole: String, Codable, CaseIterable, Hashable, Sendable {
    case prepare, work, rest, coolDown, custom

    public var defaultName: String {
        switch self {
        case .prepare: "Prepare"
        case .work: "Work"
        case .rest: "Rest"
        case .coolDown: "Cool-down"
        case .custom: "Segment"
        }
    }

    public var defaultColorHex: String {
        switch self {
        case .prepare: "#F5B700"
        case .work: "#E5484D"
        case .rest: "#30A46C"
        case .coolDown: "#0091FF"
        case .custom: "#8E4EC6"
        }
    }
}

/// One timed step of an interval program.
public struct Segment: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var role: SegmentRole
    public var duration: TimeInterval
    public var colorHex: String
    /// Sound identifier played when the segment starts; nil uses the timer's sound.
    public var sound: String?

    public init(
        id: UUID = UUID(),
        name: String? = nil,
        role: SegmentRole = .work,
        duration: TimeInterval,
        colorHex: String? = nil,
        sound: String? = nil
    ) {
        self.id = id
        self.name = name ?? role.defaultName
        self.role = role
        self.duration = max(0, duration)
        self.colorHex = colorHex ?? role.defaultColorHex
        self.sound = sound
    }
}

/// A repeated group of nodes. Blocks nest arbitrarily.
public struct ProgramBlock: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var repeats: Int
    public var children: [ProgramNode]

    public init(id: UUID = UUID(), name: String = "Block", repeats: Int = 1, children: [ProgramNode]) {
        self.id = id
        self.name = name
        self.repeats = max(1, repeats)
        self.children = children
    }
}

/// Program tree node, encoded as `{"type":"segment",...}` / `{"type":"block",...}`.
public indirect enum ProgramNode: Hashable, Sendable, Identifiable {
    case segment(Segment)
    case block(ProgramBlock)

    public var id: UUID {
        switch self {
        case .segment(let s): s.id
        case .block(let b): b.id
        }
    }
}

extension ProgramNode: Codable {
    private enum CodingKeys: String, CodingKey { case type, segment, block }
    private enum Kind: String, Codable { case segment, block }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(Kind.self, forKey: .type) {
        case .segment: self = .segment(try c.decode(Segment.self, forKey: .segment))
        case .block: self = .block(try c.decode(ProgramBlock.self, forKey: .block))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .segment(let s):
            try c.encode(Kind.segment, forKey: .type)
            try c.encode(s, forKey: .segment)
        case .block(let b):
            try c.encode(Kind.block, forKey: .type)
            try c.encode(b, forKey: .block)
        }
    }
}

/// An interval program: a tree of segments and repeated blocks, run `rounds` times.
public struct Program: Codable, Hashable, Sendable {
    public var nodes: [ProgramNode]
    public var rounds: Int

    public init(nodes: [ProgramNode], rounds: Int = 1) {
        self.nodes = nodes
        self.rounds = max(1, rounds)
    }

    /// Expands rounds and nested block repeats into a linear schedule.
    public func flattened() -> [FlatSegment] {
        var result: [FlatSegment] = []
        var offset: TimeInterval = 0
        func walk(_ nodes: [ProgramNode], round: Int, repeatPath: [Int]) {
            for node in nodes {
                switch node {
                case .segment(let segment):
                    result.append(FlatSegment(
                        index: result.count,
                        segment: segment,
                        start: offset,
                        round: round,
                        repeatPath: repeatPath
                    ))
                    offset += segment.duration
                case .block(let block):
                    for r in 0..<block.repeats {
                        walk(block.children, round: round, repeatPath: repeatPath + [r])
                    }
                }
            }
        }
        for round in 0..<rounds {
            walk(nodes, round: round, repeatPath: [])
        }
        return result
    }

    public var totalDuration: TimeInterval {
        flattened().reduce(0) { $0 + $1.segment.duration }
    }
}

/// A segment placed on the program timeline.
public struct FlatSegment: Hashable, Sendable {
    /// Position in the flattened schedule (0-based).
    public var index: Int
    public var segment: Segment
    /// Offset from the start of the program (after count-in).
    public var start: TimeInterval
    /// 0-based program round.
    public var round: Int
    /// 0-based repeat index of each enclosing block, outermost first.
    public var repeatPath: [Int]

    public var end: TimeInterval { start + segment.duration }
}
