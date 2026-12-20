import Foundation
import Testing
@testable import TimerKit

@Suite struct RunClockTests {
    let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)

    @Test func elapsedIsDerivedFromDates() {
        let clock = RunClock(startedAt: t0)
        #expect(clock.elapsed(at: t0.addingTimeInterval(90)) == 90)
    }

    @Test func pauseAndResumeExcludePausedTime() {
        var clock = RunClock(startedAt: t0)
        clock.pause(at: t0.addingTimeInterval(10))
        #expect(clock.isPaused)
        #expect(clock.elapsed(at: t0.addingTimeInterval(50)) == 10)
        clock.resume(at: t0.addingTimeInterval(40))
        #expect(!clock.isPaused)
        #expect(clock.elapsed(at: t0.addingTimeInterval(60)) == 30)
    }

    @Test func doublePauseIsIgnored() {
        var clock = RunClock(startedAt: t0)
        clock.pause(at: t0.addingTimeInterval(5))
        clock.pause(at: t0.addingTimeInterval(8))
        #expect(clock.pauses.count == 1)
    }

    @Test func addTimeReducesElapsed() {
        var clock = RunClock(startedAt: t0)
        clock.addTime(60)
        #expect(clock.elapsed(at: t0.addingTimeInterval(30)) == -30)
    }

    @Test func clockSetBackwardsNeverGoesNegative() {
        let clock = RunClock(startedAt: t0)
        #expect(clock.elapsed(at: t0.addingTimeInterval(-3600)) == 0)
    }

    @Test func survivesCodableRoundTrip() throws {
        var clock = RunClock(startedAt: t0)
        clock.pause(at: t0.addingTimeInterval(3))
        let data = try JSONEncoder().encode(clock)
        let decoded = try JSONDecoder().decode(RunClock.self, from: data)
        #expect(decoded == clock)
        #expect(decoded.elapsed(at: t0.addingTimeInterval(100)) == 3)
    }
}
