import Foundation
import Testing
@testable import TimerKit

@Suite struct StartScheduleTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    private func date(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test func weeklyPicksAllowedDaysAndSkipsOne() {
        // 2026-01-05 is a Monday.
        var schedule = StartSchedule(hour: 7, minute: 30, weekdays: [2, 4], handledThrough: date(1, 5, 8))
        #expect(schedule.nextOccurrence(after: date(1, 5, 8), calendar: calendar) == date(1, 7, 7, 30))
        schedule.skipped = date(1, 7, 7, 30)
        #expect(schedule.nextOccurrence(after: date(1, 5, 8), calendar: calendar) == date(1, 12, 7, 30))
    }

    @Test func oneTimeIsUsedUp() {
        let schedule = StartSchedule(hour: 7, minute: 0, handledThrough: date(1, 5, 8))
        #expect(schedule.nextOccurrence(after: date(1, 5, 8), calendar: calendar) == date(1, 6, 7))
        #expect(schedule.nextOccurrence(after: date(1, 6, 7), calendar: calendar) == nil)
        #expect(schedule.handled(through: date(1, 6, 7), calendar: calendar) == nil)
    }

    @Test func pauseUntilIncludesThatMoment() {
        let schedule = StartSchedule(hour: 7, minute: 0, weekdays: Set(1...7),
                                     pausedUntil: date(1, 10, 7), handledThrough: date(1, 5))
        #expect(schedule.nextOccurrence(after: date(1, 5), calendar: calendar) == date(1, 10, 7))
    }

    @Test func missedStartHonorsGraceAndReplaysOnlyTheLatest() {
        let schedule = StartSchedule(hour: 7, minute: 0, weekdays: Set(1...7), handledThrough: date(1, 1))
        #expect(schedule.due(at: date(1, 20, 7, 10), calendar: calendar) == .start(date(1, 20, 7)))
        #expect(schedule.due(at: date(1, 20, 9), calendar: calendar) == .missed(date(1, 20, 7)))
    }

    @Test func springGapStartsAfterTheGap() {
        // 2:30 does not exist on 2026-03-08 in New York.
        let schedule = StartSchedule(hour: 2, minute: 30, weekdays: Set(1...7), handledThrough: date(3, 8))
        #expect(schedule.nextOccurrence(after: date(3, 8), calendar: calendar) == date(3, 8, 3))
    }

    @Test func autumnOverlapStartsOnce() throws {
        // 1:30 happens twice on 2026-11-01 in New York.
        let schedule = StartSchedule(hour: 1, minute: 30, weekdays: Set(1...7), handledThrough: date(11, 1))
        let first = try #require(schedule.nextOccurrence(after: date(11, 1), calendar: calendar))
        #expect(first.timeIntervalSince(date(11, 1)) == 5400)
        #expect(schedule.nextOccurrence(after: first, calendar: calendar) == date(11, 2, 1, 30))
    }
}
