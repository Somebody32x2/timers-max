import Foundation
import Testing
@testable import TimerKit

/// Expected results are written compactly: "name|kind", with program intervals as
/// "seconds:role" and repeats as "4x(...)".
private func describe(_ parsed: ParsedTimer) -> String {
    func node(_ n: ProgramNode) -> String {
        switch n {
        case .segment(let s): "\(Int(s.duration)):\(s.role.rawValue)"
        case .block(let b): "\(b.repeats)x(\(b.children.map(node).joined(separator: " ")))"
        }
    }
    let kind = switch parsed.kind {
    case .countdown(let d): "down \(Int(d))"
    case .stopwatch: "stopwatch"
    case .alarm(let t): "at \(t.hour):\(t.minute)"
    case .program(let p): p.nodes.map(node).joined(separator: " ")
    }
    return "\(parsed.name ?? "-")|\(kind)"
}

@Suite struct TimerTextParserTests {
    @Test(arguments: [
        ("9 min", "-|down 540"),
        ("9", "-|down 540"),
        ("pasta 9 min", "Pasta|down 540"),
        ("pasta 9", "Pasta|down 540"),
        ("9 min pasta", "Pasta|down 540"),
        ("soft boiled eggs 6m", "Soft boiled eggs|down 360"),
        ("set a timer for 5 minutes", "-|down 300"),
        ("Tom's tea for 3 min.", "Tom's tea|down 180"),
        ("1h20", "-|down 4800"),
        ("1h 20m", "-|down 4800"),
        ("1h 20m 30s", "-|down 4830"),
        ("1 hour and 30 minutes", "-|down 5400"),
        ("5m30", "-|down 330"),
        ("1.5h", "-|down 5400"),
        ("90s", "-|down 90"),
        ("5:00", "-|down 300"),
        ("1:02:03", "-|down 3723"),
        ("focus 25 min", "Focus|down 1500"),
        ("at 17:30", "-|at 17:30"),
        ("at 7", "-|at 7:0"),
        ("at 5pm", "-|at 17:0"),
        ("at 12:15 a.m.", "-|at 0:15"),
        ("alarm 6:45", "-|at 6:45"),
        ("school run at 15:10", "School run|at 15:10"),
        ("at 15:10 school run", "School run|at 15:10"),
        ("stopwatch", "-|stopwatch"),
        ("run stopwatch", "Run|stopwatch"),
        ("3x 45s work 15s rest", "-|3x(45:work 15:rest)"),
        ("45s work 15s rest x3", "-|3x(45:work 15:rest)"),
        ("work 45s rest 15s 3 rounds", "-|3x(45:work 15:rest)"),
        ("3 rounds of 45s work, 15s rest", "-|3x(45:work 15:rest)"),
        ("tabata 8x 20s/10s", "Tabata|8x(20:work 10:rest)"),
        ("40/20s x5", "-|5x(40:work 20:rest)"),
        ("25/5", "-|1500:work 300:rest"),
        ("25/5 x4 then 15", "-|4x(1500:work 300:rest) 900:rest"),
        ("10s prepare then 8 × 20s work 10s rest then 1m cool down", "-|10:prepare 8x(20:work 10:rest) 60:coolDown"),
        ("2m warm up + 4x 30s", "-|120:prepare 4x(30:work)"),
        ("10 min then 5 min", "-|600:work 300:work"),
    ] as [(String, String)])
    func understands(_ text: String, _ expected: String) throws {
        #expect(describe(try TimerTextParser.parse(text).get()) == expected)
    }

    /// The second value is the part the error points at.
    @Test(arguments: [
        ("pasta", "pasta"),
        ("9 parsecs", "parsecs"),
        ("pasta 9 mni", "mni"),
        ("pasta 9 min now", "now"),
        ("9 20 min", "9"),
        ("0s", "0s"),
        ("200h", "200h"),
        ("at 25:00", "25:00"),
        ("at 13pm", "13pm"),
        ("1:75", "1:75"),
        ("0x 45s", "0x"),
        ("45s x0", "x0"),
        ("45s x", "x"),
        ("x3", "x3"),
        ("25/", "/"),
        ("45s then", "then"),
        ("45s work rest", "rest"),
        ("at 17:30 and 5 min", "and 5 min"),
    ] as [(String, String)])
    func pointsAtTheProblem(_ text: String, _ part: String) {
        guard case .failure(let error) = TimerTextParser.parse(text) else {
            Issue.record("“\(text)” was accepted")
            return
        }
        #expect(error.excerpt(of: text) == part)
    }

    @Test func emptyTextFails() {
        #expect((try? TimerTextParser.parse("  ").get()) == nil)
    }

    @Test func intervalOverflowIsRejected() {
        #expect((try? TimerTextParser.parse("999x 1s/1s then 999x 1s/1s").get()) == nil)
    }

    @Test func definitionUsesNameOrDerivesOne() throws {
        #expect(try TimerTextParser.parse("pasta 9 min").get().definition().name == "Pasta")
        #expect(try TimerTextParser.parse("9 min").get().definition().name == "9m timer")
        #expect(try TimerTextParser.parse("at 7:05").get().definition().name == "Alarm 7:05")
    }
}
