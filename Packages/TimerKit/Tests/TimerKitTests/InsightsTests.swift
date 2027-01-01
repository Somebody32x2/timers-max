import Foundation
import Testing
@testable import TimerKit

@Suite struct InsightsTests {
    func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        c.firstWeekday = 2
        return c
    }

    func date(_ cal: Calendar, _ month: Int, _ day: Int, _ hour: Int = 9) -> Date {
        cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    func run(_ start: Date, timer: UUID = UUID(), active: TimeInterval = 60, overtime: TimeInterval = 0,
             completed: Bool = true) -> RunSummary {
        RunSummary(id: UUID(), timerID: timer, timerName: "T", startedAt: start,
                   endedAt: start.addingTimeInterval(active), activeDuration: active,
                   overtime: overtime, completed: completed)
    }

    /// Santiago springs forward at midnight, so 6 September 2026 starts at 01:00.
    @Test func streakAndDaysSurviveSkippedMidnight() {
        let cal = calendar("America/Santiago")
        let runs = [run(date(cal, 9, 5)), run(date(cal, 9, 6)), run(date(cal, 9, 7))]
        let result = Insights.compute(runs, lengths: [:], dayCount: 3, now: date(cal, 9, 7, 12), calendar: cal)
        #expect(result.currentStreak == 3)
        #expect(result.longestStreak == 3)
        #expect(result.days.map(\.runs) == [1, 1, 1])
    }

    @Test func weeksAcrossDSTAreZeroFilled() {
        let cal = calendar("Europe/Berlin")
        let runs = [run(date(cal, 10, 19), active: 100), run(date(cal, 11, 2), active: 200)]
        let result = Insights.compute(runs, lengths: [:], weekCount: 3, now: date(cal, 11, 3), calendar: cal)
        #expect(result.weeks.map(\.total) == [100, 0, 200])
    }

    @Test func timeZoneDecidesDayAndHour() {
        let utc = calendar("UTC"), tokyo = calendar("Asia/Tokyo")
        let runs = [run(date(utc, 3, 1, 20))]
        let now = date(utc, 3, 2, 12)
        let here = Insights.compute(runs, lengths: [:], dayCount: 2, now: now, calendar: utc)
        let there = Insights.compute(runs, lengths: [:], dayCount: 2, now: now, calendar: tokyo)
        #expect(here.days.map(\.runs) == [1, 0])
        #expect(there.days.map(\.runs) == [0, 1])
        #expect(here.bestHour == 20)
        #expect(there.bestHour == 5)
    }

    @Test func overrunAndSuggestion() {
        let cal = calendar("UTC")
        let id = UUID()
        // Planned 60 s: four runs 30 s over, one on time, one cancelled.
        var runs = (1...4).map { run(date(cal, 3, $0), timer: id, active: 90, overtime: 30) }
        runs.append(run(date(cal, 3, 5), timer: id, active: 60))
        runs.append(run(date(cal, 3, 6), timer: id, active: 10, completed: false))
        let result = Insights.compute(runs, lengths: [id: 60], now: date(cal, 3, 7), calendar: cal)
        #expect(result.overrun == Insights.Overrun(runs: 5, overRuns: 4, average: 24, fraction: 0.4))
        #expect(result.suggestions.map(\.suggested) == [90])
        // Once the length is changed, the same history no longer suggests anything.
        #expect(Insights.compute(runs, lengths: [id: 90], now: date(cal, 3, 7), calendar: cal).suggestions.isEmpty)
    }

    @Test func tooFewRunsOrNoPlannedLength() {
        let cal = calendar("UTC")
        let id = UUID()
        let runs = (1...4).map { run(date(cal, 3, $0), timer: id, active: 90, overtime: 30) }
        #expect(Insights.compute(runs, lengths: [id: 60], calendar: cal).suggestions.isEmpty)
        #expect(Insights.compute(runs, lengths: [:], calendar: cal).overrun == nil)
    }
}
