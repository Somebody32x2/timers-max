import Charts
import SwiftData
import SwiftUI
import TimerKit

/// Trends over the whole history: days, weeks, timers, streaks, overrun and best hours.
struct InsightsView: View {
    @Environment(TimerService.self) private var service
    @Query(sort: \RunRecord.startedAt) private var records: [RunRecord]
    @Query private var items: [TimerItem]

    var body: some View {
        Group {
            if records.isEmpty {
                ContentUnavailableView(
                    "No runs yet",
                    systemImage: "chart.bar.xaxis",
                    description: Text("Insights appear after a timer has finished or been stopped.")
                )
            } else {
                content(insights)
            }
        }
        .navigationTitle("Insights")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var insights: Insights {
        var lengths: [UUID: TimeInterval] = [:]
        for item in items {
            let definition = item.definition
            if case .countdown(let duration) = definition.kind, definition.repeatMode == .once {
                lengths[item.id] = duration
            }
        }
        return Insights.compute(records.map(\.summary), lengths: lengths)
    }

    private func content(_ insights: Insights) -> some View {
        List {
            Section {
                StatsGrid {
                    StatsCard(title: "Current streak", systemImage: "flame.fill",
                              value: Text("\(insights.currentStreak) days"), tint: .orange)
                    StatsCard(title: "Longest streak", systemImage: "trophy.fill",
                              value: Text("\(insights.longestStreak) days"), tint: .yellow)
                    if let overrun = insights.overrun {
                        StatsCard(title: "Average overrun", systemImage: "plus.circle",
                                  value: Text(verbatim: TimeFormat.short(overrun.average)),
                                  spokenValue: TimeFormat.spoken(overrun.average), tint: .red)
                    }
                }
                if let overrun = insights.overrun {
                    Text("\(overrun.overRuns) of \(overrun.runs) countdown runs went over, on average \(overrun.fraction.formatted(.percent.precision(.fractionLength(0)))) of the planned length.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            if !insights.suggestions.isEmpty {
                Section("Suggested lengths") {
                    ForEach(insights.suggestions) { suggestionRow($0) }
                }
            }

            Section("Last 14 days") {
                DailyDurationChart(days: insights.days.map { StatsDayTotal(day: $0.start, total: $0.total) })
            }

            Section("Last 8 weeks") {
                WeeklyDurationChart(weeks: insights.weeks)
            }

            Section("Time of day") {
                HourChart(hours: insights.hours)
                if let best = insights.bestHour {
                    Text("Most runs are completed when started around \(hourName(best)).")
                        .font(.subheadline)
                }
            }

            Section("By timer") {
                ForEach(insights.timers) { timer in
                    LabeledContent {
                        Text(verbatim: TimeFormat.short(timer.total))
                            .monospacedDigit()
                            .accessibilityLabel(Text(TimeFormat.spoken(timer.total)))
                    } label: {
                        Text(timer.name)
                        Text("\(timer.runs) runs")
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func suggestionRow(_ suggestion: Insights.Suggestion) -> some View {
        let item = service.item(id: suggestion.timerID)
        return VStack(alignment: .leading, spacing: 6) {
            Text(suggestion.name).font(.headline)
            Text("Ran over in \(suggestion.overRuns) of the last \(suggestion.sampleRuns) runs. Try \(TimeFormat.spoken(suggestion.suggested)) instead of \(TimeFormat.spoken(suggestion.current)).")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("Use \(TimeFormat.short(suggestion.suggested))") {
                guard let item else { return }
                var definition = item.definition
                definition.kind = .countdown(suggestion.suggested)
                service.update(item, definition: definition)
            }
            .buttonStyle(.borderless)
            .disabled(item?.isActive ?? true)
            .accessibilityLabel(Text("Set \(suggestion.name) to \(TimeFormat.spoken(suggestion.suggested))"))
        }
    }
}

/// "9 AM" or "09", following the locale.
private func hourName(_ hour: Int) -> String {
    let date = Calendar.current.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: hour)) ?? .now
    return date.formatted(.dateTime.hour())
}

/// Total active time per week.
private struct WeeklyDurationChart: View {
    let weeks: [Insights.Period]
    @ScaledMetric private var height: CGFloat = 150

    var body: some View {
        let total = weeks.reduce(0) { $0 + $1.total }
        Chart(weeks) { week in
            BarMark(
                x: .value("Week", week.start, unit: .weekOfYear),
                y: .value("Minutes", week.total / 60)
            )
            .foregroundStyle(Color.accentColor.gradient)
            .cornerRadius(3)
            .accessibilityLabel(Text("Week of \(week.start.formatted(.dateTime.month(.wide).day()))"))
            .accessibilityValue(Text(TimeFormat.spoken(week.total)))
        }
        .chartYAxisLabel("min")
        .frame(height: height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Time per week, last \(weeks.count) weeks"))
        .accessibilityValue(Text("\(TimeFormat.spoken(total)) in total"))
    }
}

/// Runs by the local hour they started in, completed ones highlighted.
private struct HourChart: View {
    let hours: [Insights.Hour]
    @ScaledMetric private var height: CGFloat = 130

    var body: some View {
        let runs = hours.reduce(0) { $0 + $1.runs }
        let completed = hours.reduce(0) { $0 + $1.completed }
        Chart(hours) { hour in
            BarMark(
                x: .value("Hour", hour.hour),
                y: .value("Completed runs", hour.completed)
            )
            .foregroundStyle(Color.accentColor.gradient)
            .accessibilityLabel(Text(hourName(hour.hour)))
            .accessibilityValue(Text("\(hour.completed) of \(hour.runs) runs completed"))
        }
        .chartXScale(domain: -1...24)
        .chartXAxis {
            AxisMarks(values: [0, 6, 12, 18]) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let hour = value.as(Int.self) { Text(hourName(hour)) }
                }
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Completed runs by hour of day"))
        .accessibilityValue(Text("\(completed) of \(runs) runs completed"))
    }
}
