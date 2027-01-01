import Foundation
import Testing
@testable import TimerKit

@Suite struct ShortenTests {
    let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)

    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    private func run(_ kind: TimerKind = .countdown(600), countIn: Int = 0,
                     repeatMode: RepeatMode = .once) -> TimerRun {
        let definition = TimerDefinition(name: "Tea", kind: kind, countIn: CountIn(seconds: countIn),
                                         repeatMode: repeatMode)
        return TimerRun(definition: definition, defaultCountIn: CountIn(seconds: 0), startedAt: t0)
    }

    @Test func runningKeepsElapsedAndIdentity() {
        var run = run()
        let id = run.id
        run.lap(at: at(40))
        let laps = run.laps

        let shortened = run.shorten(to: 300, at: at(100))

        #expect(shortened)
        #expect(run.id == id)
        #expect(run.clock.startedAt == t0)
        #expect(run.laps == laps)
        #expect(run.timeline.duration == 300)
        #expect(run.snapshot(at: at(100)).elapsed == 100)
        #expect(run.snapshot(at: at(100)).remaining == 200)
        #expect(run.finishDate == at(300))
    }

    @Test func pausedStaysPaused() {
        var run = run()
        run.pause(at: at(100))
        let pauses = run.clock.pauses

        let shortened = run.shorten(to: 200, at: at(500))

        #expect(shortened)
        #expect(run.isPaused)
        #expect(run.clock.pauses == pauses)
        #expect(run.snapshot(at: at(500)).remaining == 100)
        run.resume(at: at(600))
        #expect(run.finishDate == at(700))
    }

    @Test func addedTimeIsPartOfTheNewLength() {
        var run = run()
        run.addTime(60, at: at(10))

        let shortened = run.shorten(to: 400, at: at(20))

        #expect(shortened)
        #expect(run.timeline.duration == 400)
        #expect(run.finishDate == at(400))
        run.addTime(30, at: at(30))
        #expect(run.timeline.duration == 430)
    }

    @Test func duringTheCountInTheCountInStays() {
        var run = run(countIn: 5)

        let toNothing = run.shorten(to: 0, at: at(2))
        let shortened = run.shorten(to: 10, at: at(2))

        #expect(!toNothing)
        #expect(shortened)
        #expect(run.snapshot(at: at(2)).isCountingIn)
        #expect(run.finishDate == at(15))
    }

    @Test func notAboveTheElapsedTimeIsRefused() {
        var run = run(countIn: 5)
        let before = run

        let equal = run.shorten(to: 100, at: at(105))
        let below = run.shorten(to: 50, at: at(105))

        #expect(!equal)
        #expect(!below)
        #expect(run == before)
    }

    @Test func pastZeroOrEndedIsRefused() {
        var overtime = run()
        let before = overtime
        let pastZero = overtime.shorten(to: 900, at: at(700))
        #expect(!pastZero)
        #expect(overtime == before)

        var stopped = run()
        stopped.stop(at: at(10))
        let ended = stopped.shorten(to: 300, at: at(20))
        #expect(!ended)
        #expect(stopped.timeline.duration == 600)
    }

    @Test(arguments: [
        TimerKind.stopwatch,
        .alarm(ClockTime(hour: 7, minute: 0)),
        .program(Program(nodes: [.segment(Segment(duration: 600))])),
    ])
    func otherKindsAreRefused(kind: TimerKind) {
        var run = run(kind)
        let before = run

        let shortened = run.shorten(to: 60, at: at(1))

        #expect(!shortened)
        #expect(run == before)
    }

    @Test func aRepeatingCountdownEndsAfterTheNewLength() {
        var run = run(.countdown(60), repeatMode: .times(3))

        let shortened = run.shorten(to: 100, at: at(70))

        #expect(shortened)
        #expect(run.timeline.duration == 100)
        #expect(run.finishDate == at(100))

        var endless = self.run(.countdown(60), repeatMode: .forever)
        let refused = endless.shorten(to: 100, at: at(10))
        #expect(!refused)
    }

    @Test func theSyncedCopyShowsAnOlderAppTheNewLength() throws {
        var run = run(.countdown(60), repeatMode: .times(3))
        run.shorten(to: 100, at: at(70))
        run.addTime(30, at: at(80))

        let copy = run.strippingLog()

        #expect(copy.snapshot(at: at(90)) == run.snapshot(at: at(90)))
        #expect(copy.finishDate == run.finishDate)
        let encoded = try JSONEncoder().encode(copy)
        var json = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        json["newLength"] = nil
        let old = try JSONDecoder().decode(TimerRun.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.timeline.duration == 130)
        #expect(old.finishDate == at(130))
    }

    @Test func anEditedLengthReplacesTheShortenedOneOfAWaitingMember() {
        let long = TimerDefinition(name: "Rice", kind: .countdown(600))
        var short = TimerDefinition(name: "Tea", kind: .countdown(300))
        var run = FinishTogether.start([long, short], defaultCountIn: CountIn(seconds: 0), at: t0)[1]
        run.shorten(to: 200, at: at(10))

        short.name = "Green tea"
        run.updateWaitingDefinition(short, at: at(20))
        #expect(run.timeline.duration == 200)

        short.kind = .countdown(400)
        run.updateWaitingDefinition(short, at: at(30))
        #expect(run.timeline.duration == 400)
    }

    @Test func survivesEncoding() throws {
        var run = run()
        run.shorten(to: 300, at: at(100))

        let decoded = try JSONDecoder().decode(TimerRun.self, from: JSONEncoder().encode(run))

        #expect(decoded == run)
        #expect(decoded.timeline.duration == 300)
        #expect(decoded.finishDate == at(300))
    }
}
