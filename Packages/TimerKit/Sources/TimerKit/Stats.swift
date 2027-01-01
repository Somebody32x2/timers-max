import Foundation

/// One finished (or stopped/cancelled) run, reduced from its log events.
public struct RunSummary: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var timerID: UUID
    public var timerName: String
    public var startedAt: Date
    public var endedAt: Date
    /// Active seconds of the timer proper, overtime included.
    public var activeDuration: TimeInterval
    public var overtime: TimeInterval
    public var completed: Bool

    public init(id: UUID, timerID: UUID, timerName: String, startedAt: Date, endedAt: Date,
                activeDuration: TimeInterval, overtime: TimeInterval, completed: Bool) {
        self.id = id
        self.timerID = timerID
        self.timerName = timerName
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.activeDuration = activeDuration
        self.overtime = overtime
        self.completed = completed
    }

    /// Summary of an ended run; nil while it is still running.
    public init?(run: TimerRun) {
        guard let endedAt = run.endedAt else { return nil }
        let snap = run.snapshot(at: endedAt)
        self.init(id: run.id, timerID: run.definition.id, timerName: run.definition.name,
                  startedAt: run.clock.startedAt, endedAt: endedAt,
                  activeDuration: snap.elapsed, overtime: snap.overtime,
                  completed: run.endReason != .cancelled)
    }
}

public struct TimerStats: Hashable, Sendable {
    public struct Day: Hashable, Sendable, Identifiable {
        public var id: Date { day }
        public var day: Date
        public var total: TimeInterval
        public var runs: Int
    }

    public var runCount: Int
    public var completedCount: Int
    public var totalActive: TimeInterval
    public var averageActive: TimeInterval
    public var totalOvertime: TimeInterval
    public var longestOvertime: TimeInterval
    /// Consecutive days with at least one completed run, ending today or yesterday.
    public var currentStreak: Int
    public var longestStreak: Int
    /// Per-day totals, oldest first, days without runs omitted.
    public var days: [Day]

    public static func compute(_ runs: [RunSummary], now: Date = .now, calendar: Calendar = .current) -> TimerStats {
        let completed = runs.filter(\.completed)
        let total = runs.reduce(0) { $0 + $1.activeDuration }
        var byDay: [Date: Day] = [:]
        for run in runs {
            let day = calendar.startOfDay(for: run.startedAt)
            byDay[day, default: Day(day: day, total: 0, runs: 0)].total += run.activeDuration
            byDay[day, default: Day(day: day, total: 0, runs: 0)].runs += 1
        }
        let completedDays = Set(completed.map { calendar.startOfDay(for: $0.startedAt) }).sorted()
        var longest = 0, streak = 0
        var previous: Date?
        for day in completedDays {
            if let previous, calendar.day(after: previous) == day {
                streak += 1
            } else {
                streak = 1
            }
            longest = max(longest, streak)
            previous = day
        }
        var current = 0
        if let last = completedDays.last {
            let today = calendar.startOfDay(for: now)
            // A last day after today happens after travelling west; the streak is still alive.
            if last >= today || calendar.day(after: last) == today { current = streak }
        }
        return TimerStats(
            runCount: runs.count,
            completedCount: completed.count,
            totalActive: total,
            averageActive: runs.isEmpty ? 0 : total / Double(runs.count),
            totalOvertime: runs.reduce(0) { $0 + $1.overtime },
            longestOvertime: runs.map(\.overtime).max() ?? 0,
            currentStreak: current,
            longestStreak: longest,
            days: byDay.values.sorted { $0.day < $1.day }
        )
    }
}

extension Calendar {
    /// Start of the day after `day`. Counting 24-hour spans between day starts is wrong where a
    /// DST change skips midnight, so this steps one calendar day and normalizes again.
    func day(after day: Date) -> Date? {
        date(byAdding: .day, value: 1, to: day).map { startOfDay(for: $0) }
    }
}
