import Foundation
import Testing
@testable import TimerKit

@Suite struct LocalAlertPlanTests {
    private func run(_ definition: TimerDefinition) -> TimerRun {
        TimerRun(definition: definition, defaultCountIn: .off, startedAt: t0)
    }

    /// 10 s of work and 10 s of rest, `rounds` times.
    private func intervals(rounds: Int) -> TimerDefinition {
        let program = Program(nodes: [.segment(Segment(role: .work, duration: 10)), .segment(Segment(role: .rest, duration: 10))],
                              rounds: rounds)
        return TimerDefinition(name: "Intervals", kind: .program(program), countIn: .off)
    }

    private func dates(_ plan: LocalAlertPlan) -> [Date] { plan.alerts.map(\.date) }

    @Test func longProgramsShareTheTotalAndKeepTheirFinishes() {
        let runs = (0..<5).map { run(intervals(rounds: 50 + $0)) }
        let plan = LocalAlertPlanner.plan(runs.map { ($0, .recommended) }, now: at(1))
        #expect(plan.alerts.count == 60)
        let finishes = plan.alerts.filter { $0.alert.kind == .finish && $0.repeatIndex == 0 }
        #expect(finishes.map(\.runID) == runs.map(\.id))
        #expect(finishes.map(\.date) == [at(1000), at(1020), at(1040), at(1060), at(1080)])
        for run in runs {
            let others = plan.alerts.filter { $0.runID == run.id && $0.alert.kind != .finish }
            #expect(others.map(\.date) == (1...10).map { at(Double($0) * 10) })
        }
        #expect(plan.refillDate == at(70))
    }

    @Test func oneTimerMayUseTheWholeTotal() {
        let long = LocalAlertPlanner.plan([(run(intervals(rounds: 50)), .recommended)], now: at(1))
        let changes = (1...58).map { at(Double($0) * 10) }
        #expect(dates(long) == changes + [at(1000), at(1005)])
        #expect(long.refillDate == at(310))

        let short = LocalAlertPlanner.plan([(run(intervals(rounds: 12)), .recommended)], now: at(1))
        let changesAndFinish = (1...24).map { at(Double($0) * 10) }
        let reminders = (5...14).map { at(Double($0) * 60) }
        #expect(dates(short) == changesAndFinish + [at(245)] + reminders)
        #expect(short.refillDate == nil)
    }

    @Test func endlessRunsAreAlwaysPlannedAgain() {
        let everyMinute = LocalAlertPlanner.plan([(run(countdown(60, repeatMode: .forever)), .recommended)], now: at(1))
        #expect(dates(everyMinute) == (1...60).map { at(Double($0) * 60) })
        #expect(everyMinute.refillDate == at(31 * 60))

        // All of the next 24 hours fit, but not what follows.
        let hourly = LocalAlertPlanner.plan([(run(countdown(3600, repeatMode: .forever)), .recommended)], now: at(1))
        #expect(dates(hourly) == (1...24).map { at(Double($0) * 3600) })
        #expect(hourly.refillDate == at(13 * 3600))
    }

    @Test func finishedRunKeepsItsRepeatsUntilTheUserReacts() {
        let ring = RingSettings(ring: .untilStopped)
        var finished = run(countdown(60, overcount: false))
        let before = LocalAlertPlanner.plan([(finished, ring)], now: at(67))
        finished.advance(to: at(67))
        let after = LocalAlertPlanner.plan([(finished, ring)], now: at(67))
        #expect(dates(after) == [at(70), at(80), at(90), at(120)])
        // The same alerts whether or not the finish was logged.
        #expect(after == before)
        // The device clock was set back past the finish.
        #expect(LocalAlertPlanner.plan([(finished, ring)], now: at(30)).alerts.isEmpty)
        finished.addTime(60, at: at(70))
        #expect(dates(LocalAlertPlanner.plan([(finished, ring)], now: at(70)))
                == [at(130), at(135), at(140), at(150), at(160), at(190)])
    }

    @Test func finishStopsRepeatingWhenItsTimerStartsAgain() {
        let definition = countdown(10, overcount: false)
        let first = run(definition)
        let second = TimerRun(definition: definition, defaultCountIn: .off, startedAt: at(22))
        let plan = LocalAlertPlanner.plan([(first, .recommended), (second, .recommended)], now: t0)
        #expect(plan.alerts.filter { $0.runID == first.id }.map(\.date) == [at(10), at(15), at(20)])
        #expect(plan.alerts.filter { $0.runID == second.id }.map(\.date)
                == [at(32), at(37), at(42), at(52), at(62), at(92)])

        // Started right at the zero: the finish itself stays.
        let next = TimerRun(definition: definition, defaultCountIn: .off, startedAt: at(10))
        let seamless = LocalAlertPlanner.plan([(first, .recommended), (next, .recommended)], now: t0)
        #expect(seamless.alerts.filter { $0.runID == first.id }.map(\.date) == [at(10)])
    }

    @Test func repeatsOfRunsYetToStartDoNotCrowdOutARunningProgram() {
        let program = run(intervals(rounds: 15))
        let waiting = (0..<10).map {
            TimerRun(definition: countdown(60, overcount: false), defaultCountIn: .off, startedAt: at(1000 + 100 * Double($0)))
        }
        let plan = LocalAlertPlanner.plan(([program] + waiting).map { ($0, .recommended) }, now: at(1))
        #expect(plan.alerts.count == 60)
        let changesAndFinish = (1...30).map { at(Double($0) * 10) }
        let reminders = (6...15).map { at(Double($0) * 60) }
        #expect(plan.alerts.filter { $0.runID == program.id }.map(\.date) == changesAndFinish + [at(305)] + reminders)
        let later = plan.alerts.filter { $0.runID != program.id }
        #expect(later.filter { $0.repeatIndex == 0 }.map(\.date) == waiting.compactMap(\.finishDate))
        let repeats: [TimeInterval] = [1065, 1070, 1080, 1090, 1120, 1165, 1170, 1180, 1190]
        #expect(later.filter { $0.repeatIndex > 0 }.map(\.date) == repeats.map(at))
        #expect(plan.refillDate == at(305))
    }

    @Test func pausedAndStoppedRunsGiveNothing() {
        var paused = run(countdown(60))
        paused.pause(at: at(5))
        var stopped = run(countdown(60))
        stopped.stop(at: at(5))
        let plan = LocalAlertPlanner.plan([(paused, .recommended), (stopped, .recommended)], now: at(6))
        #expect(plan == LocalAlertPlan(alerts: []))
    }

    @Test func finishRepeatsFollowTheRingDuration() {
        #expect(LocalAlertPlanner.finishRepeats(for: .once) == [])
        #expect(LocalAlertPlanner.finishRepeats(for: .seconds(3)) == [])
        #expect(LocalAlertPlanner.finishRepeats(for: .seconds(5)) == [5])
        #expect(LocalAlertPlanner.finishRepeats(for: .seconds(300)) == [5, 10, 15])
        #expect(LocalAlertPlanner.finishRepeats(for: .untilStopped) == [5, 10, 20, 30, 60])
    }

    @Test func repeatsCarryTheFinishAndUseTheRingOfTheTimersKind() {
        let ring = RingSettings(ring: .untilStopped, overtimeRing: .seconds(10),
                                reminders: OvertimeReminders(interval: nil))
        let plain = LocalAlertPlanner.plan([(run(countdown(60, overcount: false)), ring)], now: t0)
        #expect(dates(plain) == [at(60), at(65), at(70), at(80), at(90), at(120)])
        #expect(plain.alerts.map(\.repeatIndex) == [0, 1, 2, 3, 4, 5])
        #expect(plain.alerts.allSatisfy { $0.alert == ScheduledAlert(offset: 60, kind: .finish) })
        #expect(plain.refillDate == nil)

        let overcounting = LocalAlertPlanner.plan([(run(countdown(60)), ring)], now: t0)
        #expect(dates(overcounting) == [at(60), at(65), at(70)])
    }

    @Test func everyFirstRepeatBeatsAnySecondAndRepeatsBeatReminders() {
        let ring = RingSettings(ring: .untilStopped)
        let runs = (0..<20).map { _ in run(countdown(60, overcount: false, alerts: AlertConfig(halfway: true))) }
        let plan = LocalAlertPlanner.plan(runs.map { ($0, ring) }, now: t0)
        #expect(dates(plan) == [60, 65, 70].flatMap { Array(repeating: at($0), count: 20) })
        #expect(plan.refillDate == at(65))
    }

    @Test func repeatOnAnOvertimeReminderIsDropped() {
        let ring = RingSettings(overtimeRing: .untilStopped, reminders: OvertimeReminders(interval: 60, maxCount: 1))
        let plan = LocalAlertPlanner.plan([(run(countdown(60)), ring)], now: t0)
        #expect(dates(plan) == [at(60), at(65), at(70), at(80), at(90), at(120)])
        #expect(plan.alerts.map(\.repeatIndex) == [0, 1, 2, 3, 4, 0])
        #expect(plan.alerts.last?.alert.kind == .overtime(60))
    }

    @Test func overtimeRunKeepsItsRemainingRepeatsAndReminders() {
        let ring = RingSettings(overtimeRing: .untilStopped, reminders: OvertimeReminders(interval: 60, maxCount: 1))
        var overtime = run(countdown(60))
        overtime.advance(to: at(72))
        let plan = LocalAlertPlanner.plan([(overtime, ring)], now: at(72))
        #expect(dates(plan) == [at(80), at(90), at(120)])
        #expect(plan.alerts.map(\.repeatIndex) == [3, 4, 0])
    }

    @Test func alertStaysPlannedUntilItIsDue() {
        let ring = RingSettings(ring: .once)
        let timer = run(countdown(60, overcount: false))
        #expect(dates(LocalAlertPlanner.plan([(timer, ring)], now: at(59.75))) == [at(60)])
        #expect(LocalAlertPlanner.plan([(timer, ring)], now: at(60)).alerts.isEmpty)
    }

    @Test func alertsSharingAMomentTapOnce() {
        let config = AlertConfig(halfway: true, every: 30, remainingMarks: [30])
        let plan = LocalAlertPlanner.plan([(run(countdown(60, overcount: false, alerts: config)), RingSettings(ring: .once))], now: t0)
        #expect(dates(plan) == [at(30), at(60)])
    }

    @Test func segmentChangeBeatsHalfway() {
        let program = Program(nodes: [.segment(Segment(role: .work, duration: 30)), .segment(Segment(role: .rest, duration: 30))])
        let definition = TimerDefinition(name: "Program", kind: .program(program), countIn: .off, overcount: false,
                                         alerts: AlertConfig(halfway: true))
        let plan = LocalAlertPlanner.plan([(run(definition), RingSettings(ring: .once))], now: t0)
        #expect(plan.alerts.map(\.alert.kind) == [.segment(name: "Rest", index: 1), .finish])
    }
}

@Suite struct LocalAlertSlotsTests {
    private func update(_ slots: inout LocalAlertSlots<Date>, to planned: [Date], now: Date) -> LocalAlertSlots<Date>.Change {
        slots.update(to: planned, now: now) { $0 }
    }

    @Test func replanningAnUnchangedRunTouchesNothing() {
        let ring = RingSettings(ring: .seconds(10))
        var timer = TimerRun(definition: countdown(60, overcount: false), defaultCountIn: .off, startedAt: t0)
        var slots = LocalAlertSlots<LocalAlert>()
        func replan(at now: Date) -> LocalAlertSlots<LocalAlert>.Change {
            slots.update(to: LocalAlertPlanner.plan([(timer, ring)], now: now).alerts, now: now) { $0.date }
        }
        #expect(replan(at: at(1)).added.map { $0.request.date } == [at(60), at(65), at(70)])
        #expect(replan(at: at(59.75)).isEmpty)
        #expect(replan(at: at(60.25)).isEmpty)
        timer.advance(to: at(61))
        #expect(replan(at: at(61)).isEmpty)
        #expect(replan(at: at(67)).isEmpty)
    }

    @Test func movedAlertsReuseTheirSlots() {
        var slots = LocalAlertSlots<Date>()
        let first = update(&slots, to: [at(60), at(65), at(70)], now: t0)
        #expect(first.added.map { $0.slot } == [0, 1, 2])
        let moved = update(&slots, to: [at(65), at(120)], now: at(10))
        #expect(moved.added.map { $0.slot } == [0])
        #expect(moved.added.map { $0.request } == [at(120)])
        #expect(moved.removed == [2])
        #expect(slots.requests == [0: at(120), 1: at(65)])
        let cleared = update(&slots, to: [], now: at(20))
        #expect(cleared.removed == [0, 1])
        #expect(slots.requests.isEmpty)
    }

    /// The system may deliver an alert a moment late: reusing its slot would replace it.
    @Test func slotOfAnAlertJustDueIsLeftAlone() {
        var slots = LocalAlertSlots<Date>()
        _ = update(&slots, to: [at(60), at(65)], now: t0)
        let justDue = update(&slots, to: [at(65), at(90)], now: at(60))
        #expect(justDue.added.map { $0.slot } == [2])
        let later = update(&slots, to: [at(80), at(90)], now: at(65))
        #expect(later.added.map { $0.slot } == [0])
        #expect(slots.requests == [0: at(80), 1: at(65), 2: at(90)])
    }

    @Test func fullSlotsGiveUpTheOldestJustDue() {
        var slots = LocalAlertSlots<Date>()
        _ = update(&slots, to: (1...60).map { at(Double($0)) }, now: t0)
        let change = update(&slots, to: (4...62).map { at(Double($0)) }, now: at(3))
        #expect(change.added.map { $0.slot } == [0, 1])
        #expect(change.removed.isEmpty)
        #expect(slots.requests[0] == at(61))
        #expect(slots.requests[2] == at(3))
    }
}

@Suite struct FinishRingTests {
    private let ring = RingSettings(ring: .untilStopped, overtimeRing: .seconds(5))

    private func run(_ definition: TimerDefinition) -> TimerRun {
        TimerRun(definition: definition, defaultCountIn: .off, startedAt: t0)
    }

    @Test func lastsTheRingDurationFromZeroHoweverLateItIsAsked() {
        var plain = run(countdown(60, overcount: false))
        #expect(FinishRing.end(for: plain, ring: ring, now: at(59)) == nil)
        plain.advance(to: at(100))
        #expect(FinishRing.end(for: plain, ring: ring, now: at(61)) == at(120))
        #expect(FinishRing.end(for: plain, ring: ring, now: at(100)) == at(120))
        #expect(FinishRing.end(for: plain, ring: ring, now: at(120)) == nil)
        #expect(FinishRing.end(for: plain, ring: RingSettings(ring: .once), now: at(60)) == nil)

        let overtime = run(countdown(60))
        #expect(FinishRing.end(for: overtime, ring: ring, now: at(61)) == at(65))
        #expect(FinishRing.end(for: overtime, ring: ring, now: at(67)) == nil)
    }

    @Test func endsWhenTheUserReacts() {
        var snoozed = run(countdown(60, overcount: false))
        snoozed.advance(to: at(61))
        snoozed.addTime(60, at: at(62))
        #expect(FinishRing.end(for: snoozed, ring: ring, now: at(62)) == nil)

        var stopped = run(countdown(60))
        stopped.stop(at: at(61))
        #expect(FinishRing.end(for: stopped, ring: ring, now: at(62)) == nil)

        var paused = run(countdown(60))
        paused.pause(at: at(61))
        #expect(FinishRing.end(for: paused, ring: ring, now: at(62)) == nil)
    }
}
