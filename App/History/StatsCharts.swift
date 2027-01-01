import Charts
import SwiftUI
import TimerKit

/// One metric tile; read by VoiceOver as "title, value".
struct StatsCard: View {
    let title: LocalizedStringKey
    let systemImage: String
    let value: Text
    /// Spoken value when the visible one is abbreviated ("25m").
    var spokenValue: String?
    var tint: Color = .accentColor

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(title)
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
            value
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.fill.tertiary, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(spokenValue.map { Text($0) } ?? value)
    }
}

/// Adaptive grid of `StatsCard`s that reflows for Dynamic Type and iPad widths.
struct StatsGrid<Content: View>: View {
    @ScaledMetric(relativeTo: .title3) private var minimumWidth: CGFloat = 140
    @ViewBuilder let content: Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimumWidth), spacing: 10)], spacing: 10) {
            content
        }
    }
}

/// Total active time per calendar day.
struct StatsDayTotal: Identifiable, Hashable {
    var id: Date { day }
    let day: Date
    let total: TimeInterval
}

extension TimerStats {
    /// The last `count` days (oldest first, today last), days without runs as zero.
    func lastDays(_ count: Int, now: Date = .now, calendar: Calendar = .current) -> [StatsDayTotal] {
        let today = calendar.startOfDay(for: now)
        var totals: [Date: TimeInterval] = [:]
        for day in days { totals[day.day] = day.total }
        return (0..<count).reversed().compactMap { back in
            guard let day = calendar.date(byAdding: .day, value: -back, to: today).map({ calendar.startOfDay(for: $0) }) else { return nil }
            return StatsDayTotal(day: day, total: totals[day] ?? 0)
        }
    }
}

/// Bar chart of minutes per day.
struct DailyDurationChart: View {
    let days: [StatsDayTotal]
    var tint: Color = .accentColor
    @ScaledMetric private var height: CGFloat = 150

    var body: some View {
        let total = days.reduce(0) { $0 + $1.total }
        let activeDays = days.filter { $0.total > 0 }.count
        Chart(days) { day in
            BarMark(
                x: .value("Day", day.day, unit: .day),
                y: .value("Minutes", day.total / 60)
            )
            .foregroundStyle(tint.gradient)
            .cornerRadius(3)
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: days.count > 14 ? 7 : 3)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
            }
        }
        .chartYAxisLabel("min")
        .frame(height: height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Time per day, last \(days.count) days"))
        .accessibilityValue(Text("\(TimeFormat.spoken(total)) in total, active on \(activeDays) days"))
    }
}

/// Duration of each run over time (line + points).
struct RunDurationChart: View {
    let runs: [RunSummary]
    var tint: Color = .accentColor
    @ScaledMetric private var height: CGFloat = 150

    var body: some View {
        let longest = runs.map(\.activeDuration).max() ?? 0
        let shortest = runs.map(\.activeDuration).min() ?? 0
        Chart(runs) { run in
            LineMark(
                x: .value("Date", run.startedAt),
                y: .value("Minutes", run.activeDuration / 60)
            )
            .foregroundStyle(tint)
            .interpolationMethod(.monotone)
            PointMark(
                x: .value("Date", run.startedAt),
                y: .value("Minutes", run.activeDuration / 60)
            )
            .foregroundStyle(run.completed ? tint : Color.gray)
            .symbolSize(30)
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
            }
        }
        .chartYAxisLabel("min")
        .frame(height: height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Run durations, \(runs.count) runs"))
        .accessibilityValue(Text("Shortest \(TimeFormat.spoken(shortest)), longest \(TimeFormat.spoken(longest))"))
    }
}

/// Overtime per day, for runs that went past zero.
struct OvertimeChart: View {
    let runs: [RunSummary]
    @ScaledMetric private var height: CGFloat = 120

    var body: some View {
        let overtimeRuns = runs.filter { $0.overtime > 0 }
        let total = overtimeRuns.reduce(0) { $0 + $1.overtime }
        Chart(overtimeRuns) { run in
            BarMark(
                x: .value("Day", run.startedAt, unit: .day),
                y: .value("Minutes", run.overtime / 60)
            )
            .foregroundStyle(Color.red.gradient)
            .cornerRadius(3)
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
            }
        }
        .chartYAxisLabel("min")
        .frame(height: height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Overtime, \(overtimeRuns.count) runs went over"))
        .accessibilityValue(Text("\(TimeFormat.spoken(total)) of overtime in total"))
    }
}

/// Items grouped under the calendar day of `date`, in input order.
struct HistoryDaySection<Item>: Identifiable {
    var id: Date { day }
    let day: Date
    var items: [Item]

    static func group(_ items: [Item], by date: (Item) -> Date, calendar: Calendar = .current) -> [HistoryDaySection] {
        var sections: [HistoryDaySection] = []
        for item in items {
            let day = calendar.startOfDay(for: date(item))
            if sections.last?.day == day {
                sections[sections.count - 1].items.append(item)
            } else {
                sections.append(HistoryDaySection(day: day, items: [item]))
            }
        }
        return sections
    }
}

/// "Today", "Yesterday" or the full date.
struct HistoryDayHeader: View {
    let day: Date

    var body: some View {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) {
            Text("Today")
        } else if calendar.isDateInYesterday(day) {
            Text("Yesterday")
        } else {
            let format = Date.FormatStyle.dateTime.weekday(.wide).month(.wide).day()
            Text(day, format: calendar.isDate(day, equalTo: .now, toGranularity: .year) ? format : format.year())
        }
    }
}

extension RunLogEvent.Kind {
    var historyTitle: LocalizedStringResource {
        switch self {
        case .start: "Started"
        case .pause: "Paused"
        case .resume: "Resumed"
        case .lap: "Lap"
        case .segmentChange: "Next segment"
        case .finish: "Finished"
        case .overtime: "Overtime started"
        case .addTime: "Time added"
        case .stop: "Stopped"
        case .cancel: "Cancelled"
        }
    }

    var historySymbol: String {
        switch self {
        case .start: "play.circle.fill"
        case .pause: "pause.circle.fill"
        case .resume: "playpause.circle.fill"
        case .lap: "flag.circle.fill"
        case .segmentChange: "arrow.right.circle.fill"
        case .finish: "checkmark.circle.fill"
        case .overtime: "plus.circle.fill"
        case .addTime: "goforward.plus"
        case .stop: "stop.circle.fill"
        case .cancel: "xmark.circle.fill"
        }
    }

    var historyTint: Color {
        switch self {
        case .start, .resume, .finish: .green
        case .pause: .orange
        case .lap: .blue
        case .segmentChange: .purple
        case .overtime: .red
        case .addTime: .teal
        case .stop, .cancel: .gray
        }
    }
}

/// One log event: icon, title, detail, time, elapsed and overtime.
struct LogEventRow: View {
    let entry: LogEntry
    /// History list shows the timer name as the title; a run's detail shows the event kind.
    var showsTimerName = true
    @ScaledMetric private var iconWidth: CGFloat = 28

    var body: some View {
        let kind = entry.kind
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: kind.historySymbol)
                .foregroundStyle(kind.historyTint)
                .font(.title3)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                if showsTimerName {
                    Text(entry.timerName).font(.headline)
                    Text(kind.historyTitle).font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text(kind.historyTitle).font(.headline)
                }
                if let detail = entry.detail, !detail.isEmpty {
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(entry.date, format: .dateTime.hour().minute().second())
                    .font(.subheadline)
                    .monospacedDigit()
                Text(verbatim: TimeFormat.clock(entry.elapsed))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(Text("Elapsed \(TimeFormat.spoken(entry.elapsed))"))
                if let overtime = entry.overtime {
                    Text(verbatim: TimeFormat.overtime(overtime))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.red)
                        .accessibilityLabel(Text("Overtime \(TimeFormat.spoken(overtime))"))
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("\(AccessibilityID.historyEventRow).\(entry.kindRaw)")
    }
}
