import Foundation
import Testing
@testable import TimerKit

let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

func countdown(_ seconds: TimeInterval, countIn: Int = 0, overcount: Bool = true, alerts: AlertConfig = AlertConfig(), repeatMode: RepeatMode = .once) -> TimerDefinition {
    TimerDefinition(name: "Test", kind: .countdown(seconds), countIn: CountIn(seconds: countIn), overcount: overcount, alerts: alerts, repeatMode: repeatMode)
}

@Suite struct CountInTests {
    @Test func countInPrecedesTimer() {
        let run = TimerRun(definition: countdown(60, countIn: 3), defaultCountIn: .off, startedAt: t0)
        #expect(run.snapshot(at: at(0)).position == .countIn(remaining: 3))
        #expect(run.snapshot(at: at(1.5)).primaryText == "2")
        let s = run.snapshot(at: at(13))
        #expect(s.remaining == 50)
        #expect(s.elapsed == 10)
        #expect(run.finishDate == at(63))
    }

    @Test func defaultCountInAppliesWhenUnset() {
        var def = countdown(10)
        def.countIn = nil
        let run = TimerRun(definition: def, defaultCountIn: CountIn(seconds: 5), startedAt: t0)
        #expect(run.timeline.countIn == 5)
        #expect(run.snapshot(at: at(4)).isCountingIn)
        #expect(!run.snapshot(at: at(5)).isCountingIn)
    }

    @Test func countInAlertsTickThenGo() {
        let run = TimerRun(definition: countdown(60, countIn: 3), defaultCountIn: .off, startedAt: t0)
        let alerts = AlertScheduler.crossed(for: run, from: nil, to: at(3))
        #expect(alerts.map(\.kind) == [.countIn(3), .countIn(2), .countIn(1), .start])
        #expect(alerts.map(\.message) == ["3", "2", "1", "Go"])
    }

    @Test func pausingDuringCountInDelaysStart() {
        var run = TimerRun(definition: countdown(10, countIn: 3), defaultCountIn: .off, startedAt: t0)
        run.pause(at: at(1))
        run.resume(at: at(11))
        #expect(run.snapshot(at: at(12)).position == .countIn(remaining: 1))
        #expect(run.finishDate == at(23))
    }
}

@Suite struct OvercountTests {
    @Test func overtimeCountsUpAfterZero() {
        var run = TimerRun(definition: countdown(60), defaultCountIn: .off, startedAt: t0)
        let s = run.snapshot(at: at(193))
        #expect(s.isOvertime)
        #expect(s.overtime == 133)
        #expect(s.primaryText == "+02:13")
        #expect(s.progress == 1)
        run.advance(to: at(193))
        #expect(run.events.map(\.kind) == [.start, .finish, .overtime])
        #expect(run.events[1].date == at(60))
        run.stop(at: at(193))
        #expect(run.events.last?.kind == .stop)
        #expect(run.events.last?.overtime == 133)
        #expect(RunSummary(run: run)?.overtime == 133)
    }

    @Test func withoutOvercountRunEndsAtZero() {
        var run = TimerRun(definition: countdown(30, overcount: false), defaultCountIn: .off, startedAt: t0)
        run.advance(to: at(500))
        #expect(run.isEnded)
        #expect(run.endReason == .finished)
        #expect(run.endedAt == at(30))
        #expect(run.snapshot(at: at(500)).position == .finished)
    }

    @Test func overtimeAlertsRepeatOnSchedule() {
        let def = countdown(60, alerts: AlertConfig(overtimeRepeat: 30, overtimeMaxRepeats: 3))
        let run = TimerRun(definition: def, defaultCountIn: .off, startedAt: t0)
        let alerts = AlertScheduler.crossed(for: run, from: at(59), to: at(1000))
        #expect(alerts.map(\.kind) == [.finish, .overtime(30), .overtime(60), .overtime(90)])
        #expect(alerts[1].message == "30 seconds over")
    }

    @Test func addTimeInOvertimeReturnsBeforeZero() {
        var run = TimerRun(definition: countdown(60), defaultCountIn: .off, startedAt: t0)
        run.addTime(60, at: at(70))
        let s = run.snapshot(at: at(70))
        #expect(!s.isOvertime)
        #expect(s.remaining == 50)
        run.advance(to: at(200))
        #expect(run.events.filter { $0.kind == .finish }.count == 2)
        #expect(run.events.filter { $0.kind == .finish }.last?.date == at(120))
    }

    @Test func cancelBeforeZeroIsCancel() {
        var run = TimerRun(definition: countdown(60), defaultCountIn: .off, startedAt: t0)
        run.stop(at: at(20))
        #expect(run.endReason == .cancelled)
        #expect(run.events.last?.kind == .cancel)
        #expect(run.snapshot(at: at(999)).remaining == 40)
    }
}

@Suite struct PauseResumeTests {
    @Test func pausesShiftFinishAndAreLogged() {
        var run = TimerRun(definition: countdown(100), defaultCountIn: .off, startedAt: t0)
        run.pause(at: at(10))
        #expect(run.finishDate == nil)
        #expect(run.snapshot(at: at(50)).remaining == 90)
        run.resume(at: at(50))
        run.pause(at: at(60))
        run.resume(at: at(70))
        #expect(run.finishDate == at(150))
        #expect(run.events.map(\.kind) == [.start, .pause, .resume, .pause, .resume])
        #expect(run.events[3].elapsed == 20)
    }

    @Test func dateForElapsedInvertsPauses() {
        var clock = RunClock(startedAt: t0)
        clock.pause(at: at(10))
        clock.resume(at: at(30))
        #expect(clock.date(forElapsed: 5) == at(5))
        #expect(clock.date(forElapsed: 10) == at(10))
        #expect(clock.date(forElapsed: 15) == at(35))
        clock.pause(at: at(40))
        #expect(clock.date(forElapsed: 25) == nil)
    }

    @Test func alarmsCannotBePaused() {
        var run = TimerRun(definition: TimerDefinition(name: "A", kind: .alarm(ClockTime(hour: 7, minute: 30))),
                           defaultCountIn: .off, startedAt: t0)
        run.pause(at: at(1))
        #expect(!run.isPaused)
    }

    @Test func runSurvivesPersistenceRoundTrip() throws {
        var run = TimerRun(definition: Presets.tabata(), defaultCountIn: .off, startedAt: t0)
        run.pause(at: at(20))
        let restored = try JSONDecoder().decode(TimerRun.self, from: JSONEncoder().encode(run))
        #expect(restored == run)
        #expect(restored.snapshot(at: at(9999)) == run.snapshot(at: at(9999)))
    }
}

@Suite struct StopwatchTests {
    @Test func lapsAndSplits() {
        var run = TimerRun(definition: TimerDefinition(name: "SW", kind: .stopwatch, countIn: .off),
                           defaultCountIn: .off, startedAt: t0)
        run.lap(at: at(12.5))
        run.pause(at: at(20))
        run.resume(at: at(40))
        let lap2 = run.lap(at: at(45))
        #expect(lap2?.elapsed == 25)
        #expect(lap2?.split == 12.5)
        #expect(run.laps.map(\.index) == [1, 2])
        #expect(run.snapshot(at: at(45)).primaryText == "00:25.0")
        run.stop(at: at(50))
        #expect(run.endReason == .stopped)
        #expect(run.events.filter { $0.kind == .lap }.count == 2)
    }

    @Test func everyNAlertsForStopwatch() {
        let def = TimerDefinition(name: "SW", kind: .stopwatch, countIn: .off, alerts: AlertConfig(every: 300))
        let run = TimerRun(definition: def, defaultCountIn: .off, startedAt: t0)
        let alerts = AlertScheduler.crossed(for: run, from: at(0), to: at(1000))
        #expect(alerts.map(\.kind) == [.interval(300), .interval(600), .interval(900)])
        #expect(alerts[0].message == "5 minutes elapsed")
    }
}

@Suite struct ClockAndTimeZoneTests {
    var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

    @Test func timeZoneChangeDoesNotAffectCountdown() {
        let run = TimerRun(definition: countdown(3600), defaultCountIn: .off, startedAt: t0)
        // Durations come from absolute dates; time zones only affect display.
        #expect(run.snapshot(at: at(1800)).remaining == 1800)
    }

    @Test func wallClockSetBackwardsFreezesInsteadOfGoingNegative() {
        let run = TimerRun(definition: countdown(60), defaultCountIn: .off, startedAt: t0)
        let s = run.snapshot(at: at(-500))
        #expect(s.remaining == 60)
        #expect(s.elapsed == 0)
    }

    @Test func clockAlarmFiresAtNextLocalOccurrence() {
        let start = utc.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: 6, minute: 0))!
        let run = TimerRun(definition: TimerDefinition(name: "Wake", kind: .alarm(ClockTime(hour: 7, minute: 30))),
                           defaultCountIn: CountIn(seconds: 5), startedAt: start, calendar: utc)
        #expect(run.timeline.countIn == 0)
        #expect(run.finishDate == start.addingTimeInterval(5400))
        let late = utc.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: 8, minute: 0))!
        let next = ClockTime(hour: 7, minute: 30).nextOccurrence(after: late, calendar: utc)
        #expect(next.timeIntervalSince(late) == 23.5 * 3600)
    }

    @Test func alarmRetargetsAfterTimeZoneChange() {
        let start = utc.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: 6, minute: 0))!
        var run = TimerRun(definition: TimerDefinition(name: "Wake", kind: .alarm(ClockTime(hour: 7, minute: 30))),
                           defaultCountIn: .off, startedAt: start, calendar: utc)
        // Travel to UTC+1: it's now 07:00 local, the alarm should fire at 07:30 local = 06:30 UTC.
        var plusOne = utc
        plusOne.timeZone = TimeZone(secondsFromGMT: 3600)!
        run.retargetAlarm(now: start, calendar: plusOne)
        #expect(run.finishDate == start.addingTimeInterval(1800))
    }

    @Test func eventsBackfilledAfterAppWasKilled() {
        var run = TimerRun(definition: Presets.tabata(), defaultCountIn: .off, startedAt: t0)
        // App killed for an hour; on relaunch advance back-fills every event with real dates.
        run.advance(to: at(3600))
        let changes = run.events.filter { $0.kind == .segmentChange }
        #expect(changes.count == 16)
        #expect(changes.first?.date == at(13))
        #expect(changes.first?.detail == "Work")
        #expect(run.isEnded)
        #expect(run.endedAt == at(253))
    }
}
