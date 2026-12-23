import Foundation
import Testing
@testable import TimerKit

@Suite struct ProgramTests {
    @Test func nestedBlocksFlatten() {
        let hiit = Presets.hiit()
        guard case .program(let program) = hiit.kind else { Issue.record("not a program"); return }
        let flat = program.flattened()
        // warm-up + 2 × (4 × (work, rest) + set break) + cool-down
        #expect(flat.count == 1 + 2 * (8 + 1) + 1)
        #expect(flat.map(\.segment.name).prefix(4) == ["Warm-up", "Work", "Rest", "Work"])
        #expect(flat[9].segment.name == "Set break")
        #expect(flat[10].repeatPath == [1, 0])
        #expect(program.totalDuration == 120 + 2 * (4 * 60 + 60) + 180)
        #expect(flat.last?.end == program.totalDuration)
    }

    @Test func roundsRepeatWholeProgram() {
        let program = Program(nodes: [.segment(Segment(role: .work, duration: 10)), .segment(Segment(role: .rest, duration: 5))], rounds: 3)
        let flat = program.flattened()
        #expect(flat.count == 6)
        #expect(flat.map(\.round) == [0, 0, 1, 1, 2, 2])
        #expect(flat[4].start == 30)
    }

    @Test func positionFindsSegment() {
        let run = TimerRun(definition: Presets.tabata(), defaultCountIn: .off, startedAt: t0)
        // count-in 3 + prepare 10 → first work at 13
        let s = run.snapshot(at: at(20))
        #expect(s.segment?.segment.name == "Work")
        #expect(s.segmentRemaining == 13)
        #expect(s.primaryText == "00:13")
        #expect(run.snapshot(at: at(34)).segment?.segment.role == .rest)
        let s34 = run.snapshot(at: at(34)); #expect(s34.remaining == 219, "\(s34)")
    }

    @Test func addedTimeLengthensTheCurrentSegmentOnly() {
        var run = TimerRun(definition: Presets.tabata(), defaultCountIn: .off, startedAt: t0)
        // First work runs 13..33; +15 s at 20 makes it run to 48.
        run.addTime(15, at: at(20))
        let s = run.snapshot(at: at(20))
        #expect(s.segment?.segment.name == "Work")
        #expect(s.segmentRemaining == 28)
        #expect(run.snapshot(at: at(47)).segment?.segment.role == .work)
        let rest = run.snapshot(at: at(49))
        #expect(rest.segment?.segment.role == .rest)
        #expect(rest.segmentRemaining == 9)
        #expect(run.snapshot(at: at(34)).remaining == 234)
        let boundary = run.timeline.segmentBoundaries(in: 21...60).first
        #expect(boundary?.offset == 48)
        #expect(boundary?.segment.segment.role == .rest)
        run.advance(to: at(60))
        // Rest at 48 (not 33), then the next work after its usual 10 s.
        #expect(run.events.filter { $0.kind == .segmentChange && $0.date > at(20) }.map(\.date) == [at(48), at(58)])
    }

    @Test func zeroLengthSegmentsAreSkipped() {
        let program = Program(nodes: [
            .segment(Segment(name: "A", duration: 10)),
            .segment(Segment(name: "Empty", duration: 0)),
            .segment(Segment(name: "B", duration: 10)),
        ])
        let def = TimerDefinition(name: "P", kind: .program(program), countIn: .off, overcount: false)
        let run = TimerRun(definition: def, defaultCountIn: .off, startedAt: t0)
        #expect(run.snapshot(at: at(10)).segment?.segment.name == "B")
        let alerts = AlertScheduler.crossed(for: run, from: nil, to: at(20))
        #expect(!alerts.contains { $0.message == "Empty" })
    }

    @Test func segmentAnnouncements() {
        let run = TimerRun(definition: Presets.tabata(), defaultCountIn: .off, startedAt: t0)
        let alerts = AlertScheduler.crossed(for: run, from: nil, to: at(43))
        let names = alerts.compactMap { if case .segment(let n, _) = $0.kind { n } else { nil } }
        #expect(names == ["Prepare", "Work", "Rest", "Work"])
    }

    @Test func repeatForeverCycles() {
        let def = countdown(10, overcount: false, repeatMode: .forever)
        var run = TimerRun(definition: def, defaultCountIn: .off, startedAt: t0)
        let s = run.snapshot(at: at(25))
        #expect(s.remaining == nil)
        #expect(s.segmentRemaining == 5)
        run.advance(to: at(35))
        #expect(!run.isEnded)
        #expect(run.events.filter { $0.kind == .segmentChange }.count == 3)
    }

    @Test func repeatTimesEndsAfterCycles() {
        var run = TimerRun(definition: countdown(10, overcount: false, repeatMode: .times(3)), defaultCountIn: .off, startedAt: t0)
        run.advance(to: at(100))
        #expect(run.endedAt == at(30))
    }

    @Test func programCodableShape() throws {
        let node = ProgramNode.block(ProgramBlock(name: "B", repeats: 2, children: [.segment(Segment(name: "S", duration: 5))]))
        let json = String(decoding: try JSONEncoder().encode(node), as: UTF8.self)
        #expect(json.contains("\"type\":\"block\""))
        #expect(try JSONDecoder().decode(ProgramNode.self, from: Data(json.utf8)) == node)
    }

    @Test func presetsAreValid() {
        #expect(Presets.all.count >= 8)
        for preset in Presets.all {
            if case .program(let p) = preset.kind { #expect(p.totalDuration > 0) }
        }
        guard case .program(let pomodoro) = Presets.pomodoro().kind else { return }
        #expect(pomodoro.flattened().filter { $0.segment.name == "Focus" }.count == 4)
        guard case .program(let tabata) = Presets.tabata().kind else { return }
        #expect(tabata.totalDuration == 250)
    }
}

@Suite struct AlertScheduleTests {
    @Test func halfwayAndRemainingMarks() {
        let def = countdown(600, alerts: AlertConfig(halfway: true, remainingMarks: [60, 300, 900], overtimeRepeat: nil))
        let run = TimerRun(definition: def, defaultCountIn: .off, startedAt: t0)
        let alerts = AlertScheduler.crossed(for: run, from: nil, to: at(10_000))
        #expect(alerts.map(\.kind) == [.halfway, .remaining(300), .remaining(60), .finish])
        #expect(alerts.map(\.offset) == [300, 300, 540, 600])
        #expect(alerts[2].message == "1 minute left")
    }

    @Test func everyNStopsBeforeFinish() {
        let def = countdown(600, alerts: AlertConfig(every: 120, overtimeRepeat: nil))
        let run = TimerRun(definition: def, defaultCountIn: .off, startedAt: t0)
        let kinds = AlertScheduler.crossed(for: run, from: nil, to: at(1000)).map(\.kind)
        #expect(kinds == [.interval(120), .interval(240), .interval(360), .interval(480), .finish])
    }

    @Test func upcomingDatesAccountForPauses() {
        var run = TimerRun(definition: countdown(60, alerts: AlertConfig(overtimeRepeat: nil)), defaultCountIn: .off, startedAt: t0)
        run.pause(at: at(10))
        #expect(AlertScheduler.upcoming(for: run, after: at(20)).isEmpty)
        run.resume(at: at(40))
        let upcoming = AlertScheduler.upcoming(for: run, after: at(41))
        #expect(upcoming.map(\.date) == [at(90)])
    }
}
