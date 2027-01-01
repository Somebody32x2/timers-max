import SwiftData
import SwiftUI
import TimerKit

/// Statistics for one timer: totals, streaks, overtime and charts of its runs.
struct TimerStatsView: View {
    let timerID: UUID
    @Environment(TimerService.self) private var service
    @Query private var records: [RunRecord]
    @Query private var lapEntries: [LogEntry]

    init(timerID: UUID) {
        self.timerID = timerID
        _records = Query(filter: #Predicate<RunRecord> { $0.timerID == timerID },
                         sort: [SortDescriptor(\RunRecord.startedAt)])
        _lapEntries = Query(LapRun.entries(timerID: timerID))
    }

    /// Stored laps decide (two bytes is the empty array left by deleting them all);
    /// older runs have only their log entries.
    private var hasLaps: Bool {
        let logged = Set(lapEntries.map(\.runID))
        return records.contains { record in record.lapsData.map { $0.count > 2 } ?? logged.contains(record.id) }
    }

    var body: some View {
        let definition = service.item(id: timerID)?.definition
        let name = definition?.name ?? records.last?.timerName ?? String(localized: "Statistics")
        let tint = Color(hex: definition?.colorHex ?? records.last?.colorHex ?? "#FF8A00")
        Group {
            if records.isEmpty {
                ContentUnavailableView(
                    "No runs yet",
                    systemImage: "chart.bar.xaxis",
                    description: Text("Statistics appear after this timer has finished or been stopped.")
                )
            } else {
                content(runs: records.map(\.summary), tint: tint)
            }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func content(runs: [RunSummary], tint: Color) -> some View {
        let stats = TimerStats.compute(runs)
        let cancelled = stats.runCount - stats.completedCount
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                StatsGrid {
                    StatsCard(title: "Total time", systemImage: "hourglass",
                             value: Text(verbatim: TimeFormat.short(stats.totalActive)),
                             spokenValue: TimeFormat.spoken(stats.totalActive), tint: tint)
                    StatsCard(title: "Runs", systemImage: "number",
                             value: Text("\(stats.completedCount) done · \(cancelled) cancelled"),
                             tint: tint)
                    StatsCard(title: "Average", systemImage: "divide",
                             value: Text(verbatim: TimeFormat.short(stats.averageActive)),
                             spokenValue: TimeFormat.spoken(stats.averageActive), tint: tint)
                    StatsCard(title: "Current streak", systemImage: "flame.fill",
                             value: Text("\(stats.currentStreak) days"), tint: .orange)
                    StatsCard(title: "Longest streak", systemImage: "trophy.fill",
                             value: Text("\(stats.longestStreak) days"), tint: .yellow)
                    StatsCard(title: "Total overtime", systemImage: "plus.circle",
                             value: Text(verbatim: TimeFormat.short(stats.totalOvertime)),
                             spokenValue: TimeFormat.spoken(stats.totalOvertime), tint: .red)
                    StatsCard(title: "Longest overtime", systemImage: "exclamationmark.circle",
                             value: Text(verbatim: TimeFormat.short(stats.longestOvertime)),
                             spokenValue: TimeFormat.spoken(stats.longestOvertime), tint: .red)
                }

                if hasLaps {
                    StatsChartSection(title: "Lap times") {
                        NavigationLink(value: HistoryRoute.laps(timerID: timerID)) {
                            HStack {
                                Label("Laps", systemImage: "flag.fill")
                                Spacer()
                                Image(systemName: "chevron.forward")
                                    .foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                    }
                }

                StatsChartSection(title: "Last 30 days") {
                    DailyDurationChart(days: stats.lastDays(30), tint: tint)
                }
                StatsChartSection(title: "Run durations") {
                    RunDurationChart(runs: runs, tint: tint)
                }
                if stats.totalOvertime > 0 {
                    StatsChartSection(title: "Overtime") {
                        OvertimeChart(runs: runs)
                    }
                }
            }
            .padding()
        }
    }
}

/// Titled card holding one chart.
private struct StatsChartSection<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .padding()
        .background(.fill.quaternary, in: .rect(cornerRadius: 16))
    }
}
