import Foundation

/// "Start this timer at 7:30", once or on chosen weekdays.
///
/// - Missed start: found no later than `grace` after its time, the timer starts as of
///   that time; later than that it is dropped. Older missed starts are never replayed.
/// - DST gap: a time that does not exist that day starts at the first instant after the gap.
/// - DST overlap: a time that happens twice starts once, the first time.
public struct StartSchedule: Codable, Hashable, Sendable {
    public var hour: Int
    public var minute: Int
    /// `Calendar` weekdays (1 = Sunday). Empty means once.
    public var weekdays: Set<Int>
    /// Nothing starts before this moment.
    public var pausedUntil: Date?
    /// One upcoming occurrence to pass over.
    public var skipped: Date?
    /// Occurrences up to this moment are done (started, skipped, missed or older than the schedule).
    public var handledThrough: Date

    public static let grace: TimeInterval = 15 * 60

    public init(hour: Int, minute: Int, weekdays: Set<Int> = [], pausedUntil: Date? = nil,
                skipped: Date? = nil, handledThrough: Date) {
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
        self.weekdays = weekdays
        self.pausedUntil = pausedUntil
        self.skipped = skipped
        self.handledThrough = handledThrough
    }

    public var repeats: Bool { !weekdays.isEmpty }

    /// The first start strictly after `date`; `nil` when a one-time schedule is used up.
    public func nextOccurrence(after date: Date, calendar: Calendar = .current) -> Date? {
        var lower = max(date, handledThrough)
        // Occurrences are whole minutes, so one at `pausedUntil` itself still counts.
        if let pausedUntil { lower = max(lower, pausedUntil.addingTimeInterval(-1)) }
        // A one-time schedule has a single occurrence: the first after it was set.
        if !repeats {
            var from = handledThrough
            if let pausedUntil { from = max(from, pausedUntil.addingTimeInterval(-1)) }
            guard let only = occurrence(after: from, calendar: calendar),
                  only > date, only != skipped else { return nil }
            return only
        }
        var found = occurrence(after: lower, calendar: calendar)
        if let candidate = found, candidate == skipped {
            found = occurrence(after: candidate, calendar: calendar)
        }
        return found
    }

    /// At most one start per calendar day, on an allowed weekday.
    private func occurrence(after date: Date, calendar: Calendar) -> Date? {
        let time = DateComponents(hour: hour, minute: minute, second: 0)
        var day = calendar.startOfDay(for: date)
        for _ in 0..<16 {
            if weekdays.isEmpty || weekdays.contains(calendar.component(.weekday, from: day)),
               let candidate = calendar.nextDate(after: day.addingTimeInterval(-1), matching: time,
                                                 matchingPolicy: .nextTime, repeatedTimePolicy: .first,
                                                 direction: .forward),
               candidate > date {
                return candidate
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            day = calendar.startOfDay(for: next)
        }
        return nil
    }

    public enum Due: Hashable, Sendable {
        case start(Date)
        case missed(Date)
    }

    /// What became due since `handledThrough`: the latest such occurrence, if any.
    public func due(at now: Date, calendar: Calendar = .current) -> Due? {
        guard handledThrough < now else { return nil }
        // Looking back further than a bit over a week cannot find a later occurrence.
        var cursor = repeats ? max(handledThrough, now.addingTimeInterval(-9 * 86_400)) : handledThrough
        var latest: Date?
        while let next = nextOccurrence(after: cursor, calendar: calendar), next <= now {
            latest = next
            cursor = next
        }
        guard let latest else { return nil }
        return now.timeIntervalSince(latest) <= Self.grace ? .start(latest) : .missed(latest)
    }

    /// Marks everything up to `date` done; `nil` when nothing is left to do.
    public func handled(through date: Date, calendar: Calendar = .current) -> StartSchedule? {
        var copy = self
        if copy.nextOccurrence(after: date, calendar: calendar) == nil { return nil }
        // A one-time start still ahead keeps its anchor.
        if !repeats { return copy }
        copy.handledThrough = max(handledThrough, date)
        if let skipped, skipped <= date { copy.skipped = nil }
        return copy
    }

    /// The edited schedule to store over `old`: keeps what is already done unless the
    /// time, days or pause changed, in which case only starts after `now` count.
    public func replacing(_ old: StartSchedule?, at now: Date) -> StartSchedule {
        var copy = self
        if let old, old.hour == hour, old.minute == minute, old.weekdays == weekdays,
           old.pausedUntil == pausedUntil {
            copy.handledThrough = old.handledThrough
        } else {
            copy.handledThrough = now
        }
        // A pause that has ended must not reach back before `now`.
        if let pausedUntil, pausedUntil <= now {
            copy.pausedUntil = nil
            copy.handledThrough = max(copy.handledThrough, min(pausedUntil, now))
        }
        return copy
    }
}
