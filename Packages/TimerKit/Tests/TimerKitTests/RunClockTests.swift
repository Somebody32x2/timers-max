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

    @Test func clockChangeIsMeasuredAgainstMonotonicTime() {
        let before = ClockAnchor(wall: t0, monotonic: 1_000, boot: "A")
        // 60 s really passed, but the wall clock moved 3660 s: set one hour ahead.
        #expect(before.clockChange(to: ClockAnchor(wall: t0.addingTimeInterval(3_660), monotonic: 1_060, boot: "A")) == 3_600)
        #expect(before.clockChange(to: ClockAnchor(wall: t0.addingTimeInterval(-540), monotonic: 1_060, boot: "A")) == -600)
        // After a restart nothing can be compared.
        #expect(before.clockChange(to: ClockAnchor(wall: t0.addingTimeInterval(60), monotonic: 1_060, boot: "B")) == nil)
        #expect(before.clockChange(to: ClockAnchor(wall: t0.addingTimeInterval(60), monotonic: 10, boot: "A")) == nil)
    }

    @Test func liveAnchorsAgreeWithoutAClockChange() {
        let a = ClockAnchor.now()
        let b = ClockAnchor.now()
        #expect(abs(a.clockChange(to: b) ?? .infinity) < ClockAnchor.tolerance)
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
