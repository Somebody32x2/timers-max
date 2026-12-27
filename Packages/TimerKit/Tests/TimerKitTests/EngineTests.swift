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

    @Test func addTimeInOvertimeCountsDownFromNow() {
        var run = TimerRun(definition: countdown(60), defaultCountIn: .off, startedAt: t0)
        run.addTime(60, at: at(70))
        let s = run.snapshot(at: at(70))
        #expect(!s.isOvertime)
        #expect(s.remaining == 60)
        run.advance(to: at(200))
        #expect(run.events.filter { $0.kind == .finish }.count == 2)
        #expect(run.events.filter { $0.kind == .finish }.last?.date == at(130))
    }

    @Test func cancelBeforeZeroIsCancel() {
        var run = TimerRun(definition: countdown(60), defaultCountIn: .off, startedAt: t0)
        run.stop(at: at(20))
        #expect(run.endReason == .cancelled)
        #expect(run.events.last?.kind == .cancel)
        #expect(run.snapshot(at: at(999)).remaining == 40)
    }
}

@Suite struct AddTimeTests {
    @Test func remainingCanExceedTheOriginalDuration() {
        var run = TimerRun(definition: countdown(300), defaultCountIn: .off, startedAt: t0)
        run.addTime(300, at: at(10))
        let s = run.snapshot(at: at(10))
        #expect(s.remaining == 590)
        #expect(s.elapsed == 10)
        #expect(s.primaryText == "09:50")
        #expect(abs(s.progress - 10.0 / 600) < 1e-9)
        #expect(run.finishDate == at(600))
        // Time keeps running normally afterwards.
        #expect(run.snapshot(at: at(100)).remaining == 500)
    }

    @Test func addingDuringCountInKeepsTheCountIn() {
        var run = TimerRun(definition: countdown(60, countIn: 3), defaultCountIn: .off, startedAt: t0)
        run.addTime(30, at: at(1))
        #expect(run.snapshot(at: at(1)).position == .countIn(remaining: 2))
        #expect(run.snapshot(at: at(3)).remaining == 90)
        #expect(run.finishDate == at(93))
    }

    @Test func addingRightAfterTheCountInDoesNotRestartIt() {
        var run = TimerRun(definition: countdown(60, countIn: 3), defaultCountIn: .off, startedAt: t0)
        run.addTime(60, at: at(13))
        let s = run.snapshot(at: at(13))
        #expect(!s.isCountingIn)
        #expect(s.remaining == 110)
    }

    @Test func repeatedAddsAccumulate() {
        var run = TimerRun(definition: countdown(10), defaultCountIn: .off, startedAt: t0)
        for _ in 0..<5 { run.addTime(10, at: at(5)) }
        #expect(run.snapshot(at: at(5)).remaining == 55)
        #expect(run.events.filter { $0.kind == .addTime }.count == 5)
    }

    @Test func addingWhilePausedExtendsWithoutResuming() {
        var run = TimerRun(definition: countdown(60), defaultCountIn: .off, startedAt: t0)
        run.pause(at: at(20))
        run.addTime(60, at: at(30))
        #expect(run.isPaused)
        #expect(run.snapshot(at: at(40)).remaining == 100)
        run.resume(at: at(50))
        #expect(run.finishDate == at(150))
    }

    @Test func snoozeRestartsARunThatFinishedAtZero() {
        var run = TimerRun(definition: countdown(30, overcount: false), defaultCountIn: .off, startedAt: t0)
        run.advance(to: at(40))
        #expect(run.endReason == .finished)
        run.addTime(60, at: at(45))
        #expect(!run.isEnded)
        let s = run.snapshot(at: at(45))
        #expect(s.remaining == 60)
        #expect(!s.isOvertime)
        run.advance(to: at(200))
        #expect(run.endedAt == at(105))
        #expect(run.events.filter { $0.kind == .finish }.map(\.date) == [at(30), at(105)])
    }

    @Test func stoppedRunsAndStopwatchesTakeNoTime() {
        var stopped = TimerRun(definition: countdown(30), defaultCountIn: .off, startedAt: t0)
        stopped.stop(at: at(10))
        stopped.addTime(60, at: at(20))
        #expect(stopped.isEnded)
        var watch = TimerRun(definition: TimerDefinition(name: "SW", kind: .stopwatch), defaultCountIn: .off, startedAt: t0)
        watch.addTime(60, at: at(5))
        #expect(watch.snapshot(at: at(5)).elapsed == 5)
    }

    @Test func extendsOnlyTheCurrentCycleOfARepeat() {
        var run = TimerRun(definition: countdown(10, repeatMode: .times(3)), defaultCountIn: .off, startedAt: t0)
        run.addTime(5, at: at(12)) // cycle 2, 2 s in
        #expect(run.snapshot(at: at(12)).segmentRemaining == 13)
        // Cycle 3 starts at 25 with its normal length.
        let third = run.snapshot(at: at(26))
        #expect(third.segmentRemaining == 9)
        if case .running(_, let cycle, _) = third.position { #expect(cycle == 2) } else { Issue.record("\(third.position)") }
        #expect(run.finishDate == at(35))
    }

    @Test func halfwayIsNotAnnouncedAgainAfterAddingTime() {
        var run = TimerRun(definition: countdown(60, alerts: AlertConfig(halfway: true)), defaultCountIn: .off, startedAt: t0)
        run.addTime(120, at: at(40))
        let alerts = AlertScheduler.crossed(for: run, from: at(40), to: at(200))
        #expect(!alerts.contains { $0.kind == .halfway })
        #expect(alerts.last?.kind == .finish)
        #expect(alerts.last?.offset == 180)
    }

    @Test func clockShiftKeepsRemainingTime() {
        var run = TimerRun(definition: countdown(600), defaultCountIn: .off, startedAt: t0)
        run.pause(at: at(100))
        run.resume(at: at(160))
        // The device clock is set one hour ahead at 200 s.
        run.shiftClock(by: 3600, at: at(3800))
        #expect(run.snapshot(at: at(3800)).remaining == 460)
        #expect(run.finishDate == at(4260))
    }

    @Test func runsSavedBeforeAddedTimeStillDecode() throws {
        var run = TimerRun(definition: countdown(60), defaultCountIn: .off, startedAt: t0)
        run.pause(at: at(50))
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(run)) as! [String: Any]
        json.removeValue(forKey: "addedTime")
        var clock = json["clock"] as! [String: Any]
        clock["adjustment"] = 30 // "+30 s" stored the old way
        json["clock"] = clock
        let decoded = try JSONDecoder().decode(TimerRun.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.snapshot(at: at(50)).remaining == 40)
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

@Suite struct EngineFixTests {
    var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

    /// 07:00 alarm started at 06:00 UTC.
    private func alarm(overcount: Bool = false) -> (run: TimerRun, start: Date) {
        let start = utc.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: 6, minute: 0))!
        let definition = TimerDefinition(name: "Wake", kind: .alarm(ClockTime(hour: 7, minute: 0)), overcount: overcount)
        return (TimerRun(definition: definition, defaultCountIn: .off, startedAt: start, calendar: utc), start)
    }

    @Test func retargetKeepsTimeAddedToAnAlarm() {
        var (run, start) = alarm()
        run.addTime(300, at: start.addingTimeInterval(60))
        run.retargetAlarm(now: start.addingTimeInterval(120), calendar: utc)
        #expect(run.finishDate == start.addingTimeInterval(3900))
        // Between 07:00 and 07:05 it still fires today.
        run.retargetAlarm(now: start.addingTimeInterval(3720), calendar: utc)
        #expect(run.finishDate == start.addingTimeInterval(3900))
    }

    @Test func retargetKeepsASnoozedAlarm() {
        var (run, start) = alarm()
        run.advance(to: start.addingTimeInterval(3610))
        #expect(run.endReason == .finished)
        run.addTime(300, at: start.addingTimeInterval(3610))
        run.retargetAlarm(now: start.addingTimeInterval(3620), calendar: utc)
        #expect(run.finishDate == start.addingTimeInterval(3910))
    }

    @Test func snoozeAfterClockSetBackRunsOnlyTheAddedTime() {
        var run = TimerRun(definition: countdown(300, overcount: false), defaultCountIn: .off, startedAt: t0)
        run.advance(to: at(300))
        run.addTime(60, at: at(-3300))
        #expect(run.finishDate == at(-3240))
        #expect(run.snapshot(at: at(-3300)).remaining == 60)
    }

    @Test func waitBeforeSnoozeIsNotActiveTime() {
        var run = TimerRun(definition: countdown(300, overcount: false), defaultCountIn: .off, startedAt: t0)
        run.advance(to: at(300))
        run.addTime(60, at: at(29_100))
        run.advance(to: at(30_000))
        #expect(run.endedAt == at(29_160))
        #expect(RunSummary(run: run)?.activeDuration == 360)
    }

    @Test func alarmTimeLeftGrowsWhenClockIsSetBack() {
        var (run, start) = alarm()
        run.shiftClock(by: -7200, at: start.addingTimeInterval(-7200))
        #expect(run.snapshot(at: start.addingTimeInterval(-7200)).remaining == 10_800)
        #expect(run.finishDate == start.addingTimeInterval(3600))
    }

    /// Rang at 07:00 while the app was suspended (nothing logged yet); at 07:10 the clock
    /// is set back an hour. It must keep its 10 minutes of overtime, not ring again at 07:00.
    @Test func alarmThatRangKeepsItsOvertimeWhenClockIsSetBack() {
        var (run, start) = alarm(overcount: true)
        let setBackAt = start.addingTimeInterval(4200 - 3600) // 07:10 shown as 06:10
        run.shiftClock(by: -3600, at: setBackAt)
        run.retargetAlarm(now: setBackAt, calendar: utc)
        let snap = run.snapshot(at: setBackAt)
        #expect(snap.isOvertime)
        #expect(snap.overtime == 600)
        #expect(run.finishDate == start)
        run.advance(to: setBackAt)
        #expect(run.events.filter { $0.kind == .finish }.map(\.date) == [start])
        // An hour later on the new clock it has rung 70 minutes ago, once.
        run.advance(to: setBackAt.addingTimeInterval(3600))
        #expect(run.events.filter { $0.kind == .finish }.count == 1)
        #expect(run.snapshot(at: setBackAt.addingTimeInterval(3600)).overtime == 4200)
    }

    @Test func alarmThatRangKeepsItsOvertimeWhenClockIsSetForward() {
        var (run, start) = alarm(overcount: true)
        run.advance(to: start.addingTimeInterval(3660))
        let now = start.addingTimeInterval(4200 + 3600) // 07:10 shown as 08:10
        run.shiftClock(by: 3600, at: now)
        run.retargetAlarm(now: now, calendar: utc)
        #expect(run.snapshot(at: now).overtime == 600)
        #expect(run.finishDate == start.addingTimeInterval(7200))
    }

    /// Rang and ended at 07:00, snoozed for 5 minutes at 07:01, clock set back an hour at 07:02:
    /// 4 minutes are still left.
    @Test func snoozedAlarmKeepsTimeLeftWhenClockIsSetBack() {
        var (run, start) = alarm()
        run.advance(to: start.addingTimeInterval(3630))
        #expect(run.isEnded)
        run.addTime(300, at: start.addingTimeInterval(3660))
        let now = start.addingTimeInterval(3720 - 3600)
        run.shiftClock(by: -3600, at: now)
        run.retargetAlarm(now: now, calendar: utc)
        #expect(run.snapshot(at: now).remaining == 240)
        #expect(run.finishDate == start.addingTimeInterval(3960 - 3600))
    }

    /// Not rung yet at 06:50; the clock is set forward past 07:00. An alarm follows the
    /// wall clock, so it is due now.
    @Test func alarmNotYetRungFollowsWallClockSetForward() {
        var (run, start) = alarm()
        run.advance(to: start.addingTimeInterval(3000))
        let now = start.addingTimeInterval(3000 + 1800) // 06:50 shown as 07:20
        run.shiftClock(by: 1800, at: now)
        run.advance(to: now)
        #expect(run.endReason == .finished)
        #expect(run.endedAt == start.addingTimeInterval(3600))
    }

    /// Started 07:05 (rings tomorrow 07:00), +10 min: a retarget keeps it tomorrow at 07:10.
    @Test func retargetKeepsAnAlarmStartedJustAfterItsTimeOnTheNextDay() {
        let start = utc.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: 7, minute: 5))!
        let definition = TimerDefinition(name: "Wake", kind: .alarm(ClockTime(hour: 7, minute: 0)), overcount: false)
        var run = TimerRun(definition: definition, defaultCountIn: .off, startedAt: start, calendar: utc)
        run.addTime(600, at: start.addingTimeInterval(60))
        let tomorrow = start.addingTimeInterval(86_400 + 300)
        #expect(run.finishDate == tomorrow)
        run.retargetAlarm(now: start.addingTimeInterval(120), calendar: utc)
        #expect(run.finishDate == tomorrow)
    }

    /// Set back two hours at 06:30, then forward again a minute later: start, elapsed and
    /// fire date are as before.
    @Test func alarmClockSetBackThenForwardRestoresItsStart() {
        var (run, start) = alarm()
        run.shiftClock(by: -7200, at: start.addingTimeInterval(1800 - 7200))
        run.shiftClock(by: 7200, at: start.addingTimeInterval(1860))
        #expect(run.clock.startedAt == start)
        #expect(run.snapshot(at: start.addingTimeInterval(1860)).elapsed == 1860)
        #expect(run.finishDate == start.addingTimeInterval(3600))
    }

    /// Set back two hours at 06:30 across a reboot (not corrected), then forward again at
    /// 04:36: the start must not move past now, so it still rings at 07:00.
    @Test func alarmClockSetForwardAfterUncorrectedSetBackKeepsItsStart() {
        var (run, start) = alarm()
        run.advance(to: start.addingTimeInterval(1800))
        let now = start.addingTimeInterval(2160)
        run.shiftClock(by: 7200, at: now)
        #expect(run.clock.startedAt == start)
        #expect(run.finishDate == start.addingTimeInterval(3600))
        #expect(run.snapshot(at: now).remaining == 1440)
    }

    /// 07:00 +30 min, clock set forward from 06:10 to 07:15 (past 07:00, not past 07:30):
    /// it still rings at 07:30, also after a retarget.
    @Test func alarmWithAddedTimeKeepsItsDayWhenClockJumpsPastItsTime() {
        var (run, start) = alarm()
        run.addTime(1800, at: start.addingTimeInterval(60))
        let now = start.addingTimeInterval(4500)
        run.shiftClock(by: 3900, at: now)
        run.retargetAlarm(now: now, calendar: utc)
        #expect(run.finishDate == start.addingTimeInterval(5400))
    }

    /// "+N" on a run whose zero passed since the last tick snoozes it instead of
    /// extending a run that then ends straight away.
    @Test func addTimeCatchesUpBeforeSnoozing() {
        var run = TimerRun(definition: countdown(60, overcount: false), defaultCountIn: .off, startedAt: t0)
        run.addTime(30, at: at(70))
        #expect(!run.isEnded)
        #expect(run.snapshot(at: at(70)).remaining == 30)
        #expect(run.finishDate == at(100))
        #expect(run.events.filter { $0.kind == .finish }.map(\.date) == [at(60)])
    }

    @Test func zeroLengthRunFinishesAtItsStart() {
        var run = TimerRun(definition: countdown(0, overcount: false), defaultCountIn: .off, startedAt: t0)
        run.advance(to: at(5))
        #expect(run.endedAt == t0)
        #expect(run.endReason == .finished)
    }
}
