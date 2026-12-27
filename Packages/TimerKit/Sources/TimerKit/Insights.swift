import Foundation

/// Trends derived from run history. Days, weeks and hours are read in the calendar passed in,
/// so after a time-zone change the whole history is regrouped in the new local time.
public struct Insights: Hashable, Sendable {
    public struct Period: Hashable, Sendable, Identifiable {
        public var id: Date { start }
        /// Start of the day or week.
        public var start: Date
        public var total: TimeInterval
        public var runs: Int
    }

    public struct TimerTotal: Hashable, Sendable, Identifiable {
        public var id: UUID
        /// Name at the most recent run.
        public var name: String
        public var total: TimeInterval
        public var runs: Int
    }

    public struct Hour: Hashable, Sendable, Identifiable {
        public var id: Int { hour }
        /// Local hour of the day, 0...23, in which runs started.
        public var hour: Int
        public var runs: Int
        public var completed: Int
    }

    /// How far completed countdowns went past their planned length.
    public struct Overrun: Hashable, Sendable {
        public var runs: Int
        public var overRuns: Int
        /// Mean over all counted runs, including those that did not run over.
        public var average: TimeInterval
        /// `average` as a fraction of the mean planned length.
        public var fraction: Double
    }

    public struct Suggestion: Hashable, Sendable, Identifiable {
        public var id: UUID { timerID }
        public var timerID: UUID
        public var name: String
        public var current: TimeInterval
        public var suggested: TimeInterval
        public var overRuns: Int
        public var sampleRuns: Int
    }

    /// Last `dayCount` days, oldest first, today last, empty days as zero.
    public var days: [Period]
    /// Last `weekCount` weeks, oldest first, this week last, empty weeks as zero.
    public var weeks: [Period]
    /// Most total time first.
    public var timers: [TimerTotal]
    /// All 24 hours.
    public var hours: [Hour]
    /// Hour with the most completed runs; nil without any.
    public var bestHour: Int?
    public var currentStreak: Int
    public var longestStreak: Int
    public var overrun: Overrun?
    public var suggestions: [Suggestion]

    /// Runs needed before a length is suggested, and how many recent ones are looked at.
    public static let minimumSample = 5
    public static let sampleSize = 10

    /// - Parameter lengths: current length of each timer that has a single planned one
    ///   (countdowns that do not repeat). Only these count towards overrun and suggestions.
    public static func compute(_ runs: [RunSummary], lengths: [UUID: TimeInterval], dayCount: Int = 14,
                               weekCount: Int = 8, now: Date = .now, calendar: Calendar = .current) -> Insights {
        var dayTotals: [Date: Period] = [:]
        var weekTotals: [Date: Period] = [:]
        var timers: [UUID: TimerTotal] = [:]
        var hours = (0..<24).map { Hour(hour: $0, runs: 0, completed: 0) }
        var completedByTimer: [UUID: [RunSummary]] = [:]
        var counted = 0, overRuns = 0
        var overtime: TimeInterval = 0, planned: TimeInterval = 0

        for run in runs.sorted(by: { $0.startedAt < $1.startedAt }) {
            let day = calendar.startOfDay(for: run.startedAt)
            dayTotals[day, default: Period(start: day, total: 0, runs: 0)].add(run)
            let week = calendar.startOfWeek(for: run.startedAt)
            weekTotals[week, default: Period(start: week, total: 0, runs: 0)].add(run)

            var timer = timers[run.timerID] ?? TimerTotal(id: run.timerID, name: run.timerName, total: 0, runs: 0)
            timer.name = run.timerName
            timer.total += run.activeDuration
            timer.runs += 1
            timers[run.timerID] = timer

            let hour = calendar.component(.hour, from: run.startedAt)
            hours[hour].runs += 1
            guard run.completed else { continue }
            hours[hour].completed += 1
            guard lengths[run.timerID] != nil else { continue }
            completedByTimer[run.timerID, default: []].append(run)
            counted += 1
            if run.overtime > 0 { overRuns += 1 }
            overtime += run.overtime
            // The length the run actually had, "+N" included.
            planned += max(0, run.activeDuration - run.overtime)
        }

        var days: [Period] = []
        let today = calendar.startOfDay(for: now)
        for back in (0..<max(0, dayCount)).reversed() {
            guard let date = calendar.date(byAdding: .day, value: -back, to: today) else { continue }
            let day = calendar.startOfDay(for: date)
            days.append(dayTotals[day] ?? Period(start: day, total: 0, runs: 0))
        }
        var weeks: [Period] = []
        let thisWeek = calendar.startOfWeek(for: now)
        for back in (0..<max(0, weekCount)).reversed() {
            guard let date = calendar.date(byAdding: .weekOfYear, value: -back, to: thisWeek) else { continue }
            let week = calendar.startOfWeek(for: date)
            weeks.append(weekTotals[week] ?? Period(start: week, total: 0, runs: 0))
        }

        let best = hours.filter { $0.completed > 0 }
            .max { ($0.completed, -$0.runs, -$0.hour) < ($1.completed, -$1.runs, -$1.hour) }
        let streaks = TimerStats.compute(runs, now: now, calendar: calendar)
        let suggestions = completedByTimer.compactMap { id, completed -> Suggestion? in
            guard let current = lengths[id], let name = timers[id]?.name else { return nil }
            return suggestion(timerID: id, name: name, current: current, completed: completed)
        }

        return Insights(
            days: days,
            weeks: weeks,
            timers: timers.values.sorted { ($0.total, $1.name) > ($1.total, $0.name) },
            hours: hours,
            bestHour: best?.hour,
            currentStreak: streaks.currentStreak,
            longestStreak: streaks.longestStreak,
            overrun: counted == 0 ? nil : Overrun(
                runs: counted, overRuns: overRuns, average: overtime / Double(counted),
                fraction: planned > 0 ? overtime / planned : 0),
            suggestions: suggestions.sorted { $0.name < $1.name }
        )
    }

    /// Suggests the median recent length when most recent completed runs (oldest first) lasted
    /// clearly longer than `current`, by overtime or added time.
    static func suggestion(timerID: UUID, name: String, current: TimeInterval,
                           completed: [RunSummary]) -> Suggestion? {
        let recent = completed.suffix(sampleSize)
        guard recent.count >= minimumSample else { return nil }
        let threshold = current + max(5, current * 0.05)
        let over = recent.filter { $0.activeDuration > threshold }.count
        guard Double(over) >= Double(recent.count) * 0.6 else { return nil }
        // The median ignores the odd run someone forgot to stop.
        let sorted = recent.map(\.activeDuration).sorted()
        let middle = sorted.count / 2
        let median = sorted.count % 2 == 0 ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        let step: TimeInterval = median < 120 ? 5 : median < 600 ? 15 : median < 3600 ? 60 : 300
        let suggested = min((median / step).rounded(.up) * step, QuickAdd.startTimeRange.upperBound)
        guard suggested > current else { return nil }
        return Suggestion(timerID: timerID, name: name, current: current, suggested: suggested,
                          overRuns: over, sampleRuns: recent.count)
    }
}

extension Insights.Period {
    fileprivate mutating func add(_ run: RunSummary) {
        total += run.activeDuration
        runs += 1
    }
}

extension Calendar {
    fileprivate func startOfWeek(for date: Date) -> Date {
        startOfDay(for: dateInterval(of: .weekOfYear, for: date)?.start ?? date)
    }
}
