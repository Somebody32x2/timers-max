import Foundation
import Testing
@testable import TimerKit

@Suite struct CueTests {
    private func cues(_ seconds: TimeInterval, _ settings: CueSettings, countIn: Int = 0, marks: [TimeInterval] = []) -> [ScheduledAlert] {
        let run = TimerRun(definition: countdown(seconds, countIn: countIn), defaultCountIn: .off, startedAt: t0)
        return CuePlanner.cues(timeline: run.timeline, settings: settings, remainingMarks: marks, in: 0...10_000)
            .sorted { $0.offset < $1.offset }
    }

    @Test func nothingByDefault() {
        #expect(cues(60, CueSettings()).isEmpty)
    }

    @Test func finalCountdownStaysInsideAShortTimerAndSkipsMarks() {
        let out = cues(4, CueSettings(finalCountdown: true), countIn: 3, marks: [2])
        #expect(out.map(\.kind) == [.finalCount(3), .finalCount(1)])
        #expect(out.map(\.offset) == [4, 6])
    }

    @Test func pointsByTimeAndPercent() {
        let points = [
            CuePoint(anchor: .percent, value: 25),
            CuePoint(anchor: .remaining, value: 10),
            CuePoint(anchor: .elapsed, value: 30),
        ]
        #expect(cues(100, CueSettings(points: points)).map(\.offset) == [25, 30, 90])
    }

    @Test func pointsOutsideTheTimerAreDropped() {
        let points = [
            CuePoint(anchor: .percent, value: 100),
            CuePoint(anchor: .remaining, value: 60),
            CuePoint(anchor: .elapsed, value: 61),
        ]
        #expect(cues(60, CueSettings(points: points)).isEmpty)
    }

    @Test func countdownTicksAreNotScheduledForTheBackground() {
        var alerts = AlertConfig()
        alerts.cues = CueSettings(finalCountdown: true, points: [CuePoint(anchor: .percent, value: 50)])
        let run = TimerRun(definition: countdown(60, alerts: alerts), defaultCountIn: .off, startedAt: t0)
        let kinds = AlertScheduler.upcoming(for: run, after: at(1)).map(\.alert.kind)
        #expect(kinds.contains(.cuePoint(CuePoint(anchor: .percent, value: 50))))
        #expect(!kinds.contains(.finalCount(5)))
    }
}
