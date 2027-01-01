import Foundation
import Testing
@testable import TimerKit

@Suite struct EngineBacklogTests {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// 07:00 alarm started at 06:00 UTC.
    private func alarm(alerts: AlertConfig = AlertConfig()) -> (run: TimerRun, start: Date) {
        let start = utc.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: 6, minute: 0))!
        let definition = TimerDefinition(name: "Wake", kind: .alarm(ClockTime(hour: 7, minute: 0)), overcount: false, alerts: alerts)
        return (TimerRun(definition: definition, defaultCountIn: .off, startedAt: start, calendar: utc), start)
    }

    @Test func alarmHalfwayIsNotRepeatedAfterAddingTime() {
        var (run, start) = alarm(alerts: AlertConfig(halfway: true))
        run.addTime(3600, at: start.addingTimeInterval(2400)) // halfway was at 1800
        let alerts = AlertScheduler.crossed(for: run, from: start.addingTimeInterval(2400), to: start.addingTimeInterval(7200))
        #expect(!alerts.contains { $0.kind == .halfway })
        #expect(run.finishDate == start.addingTimeInterval(7200))
    }

    @Test func alarmHalfwayIsNotRepeatedAfterASnooze() {
        var (run, start) = alarm(alerts: AlertConfig(halfway: true))
        run.advance(to: start.addingTimeInterval(3610))
        run.addTime(7200, at: start.addingTimeInterval(3610))
        let alerts = AlertScheduler.crossed(for: run, from: start.addingTimeInterval(3610), to: start.addingTimeInterval(11_000))
        #expect(!alerts.contains { $0.kind == .halfway })
        #expect(alerts.contains { $0.kind == .finish })
        #expect(run.snapshot(at: start.addingTimeInterval(3610)).remaining == 7200)
    }

    @Test func backfillLogsEverySegmentChange() {
        var run = TimerRun(definition: countdown(10, overcount: false, repeatMode: .forever), defaultCountIn: .off, startedAt: t0)
        run.advance(to: at(20_000))
        let changes = run.events.filter { $0.kind == .segmentChange }
        #expect(changes.map(\.date) == (1...2000).map { at(Double($0) * 10) })
    }

    /// 07:00 +30 min; the clock jumps from 06:10 to 07:15 and is set back a minute later.
    @Test func alarmClockSetForwardPastItsTimeAndBackKeepsElapsedTime() {
        var (run, start) = alarm()
        run.addTime(1800, at: start.addingTimeInterval(60))
        run.shiftClock(by: 3900, at: start.addingTimeInterval(4500))
        run.shiftClock(by: -3900, at: start.addingTimeInterval(660))
        #expect(run.clock.startedAt == start)
        #expect(run.snapshot(at: start.addingTimeInterval(660)).elapsed == 660)
        #expect(run.finishDate == start.addingTimeInterval(5400))
    }

    @Test func overlappingPausesAreNotCountedTwice() {
        var clock = RunClock(startedAt: t0)
        clock.pause(at: at(100))
        clock.resume(at: at(200))
        clock.pause(at: at(150)) // the device clock went back across a restart
        #expect(clock.elapsed(at: at(150)) == 100)
        #expect(clock.elapsed(at: at(400)) == 100)
    }

    /// The end date is rounded, which must not leave a fraction of a second running.
    @Test(arguments: [0, 3]) func fractionalRunEndsFinished(countIn: Int) {
        var run = TimerRun(definition: countdown(0.3, countIn: countIn, overcount: false), defaultCountIn: .off, startedAt: t0)
        run.advance(to: at(5))
        #expect(run.isEnded)
        let snapshot = run.snapshot(at: at(5))
        #expect(snapshot.position == .finished)
        #expect(snapshot.primaryText == "00:00")
        #expect(AlertScheduler.crossed(for: run, from: at(0), to: at(5)).contains { $0.kind == .finish })
    }
}
