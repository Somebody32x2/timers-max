import SwiftData
import SwiftUI
import TimerKit

/// Run history and raw event log, with overall statistics, filtering and export.
struct HistoryView: View {
    private enum Mode: Hashable { case runs, events }

    @Environment(TimerService.self) private var service
    @Query(sort: \RunRecord.endedAt, order: .reverse) private var runs: [RunRecord]
    @Query(sort: \LogEntry.date, order: .reverse) private var entries: [LogEntry]

    @State private var mode: Mode = .runs
    @State private var searchText = ""
    @State private var timerFilter: String?
    @State private var confirmingClear = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("History")
                .navigationDestination(for: UUID.self) { RunDetailView(runID: $0) }
                .searchable(text: $searchText, prompt: Text("Search timers"))
                .toolbar { toolbar }
                .confirmationDialog("Clear all history?", isPresented: $confirmingClear, titleVisibility: .visible) {
                    Button("Clear History", role: .destructive, action: clearHistory)
                } message: {
                    Text("All runs and events are deleted. Your timers are not affected.")
                }
        }
    }

    // MARK: Content

    private var content: some View {
        let runs = filteredRuns
        let entries = mode == .events ? filteredEntries : []
        let isEmpty = mode == .runs ? runs.isEmpty : entries.isEmpty
        return List {
            Section {
                Picker("Show", selection: $mode) {
                    Text("Runs").tag(Mode.runs)
                    Text("Events").tag(Mode.events)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            switch mode {
            case .runs:
                if !runs.isEmpty {
                    Section {
                        HistoryStatsHeader(runs: runs.map(\.summary))
                    }
                }
                ForEach(HistoryDaySection<RunRecord>.group(runs, by: \.endedAt)) { section in
                    Section {
                        ForEach(section.items) { run in
                            NavigationLink(value: run.id) { HistoryRunRow(run: run) }
                        }
                    } header: {
                        HistoryDayHeader(day: section.day)
                    }
                }
            case .events:
                ForEach(HistoryDaySection<LogEntry>.group(entries, by: \.date)) { section in
                    Section {
                        ForEach(section.items) { LogEventRow(entry: $0) }
                    } header: {
                        HistoryDayHeader(day: section.day)
                    }
                }
            }
        }
        .accessibilityIdentifier(AccessibilityID.historyList)
        .overlay {
            if isEmpty { emptyState.padding(.top, 60) }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !searchText.isEmpty {
            ContentUnavailableView.search(text: searchText)
        } else if timerFilter != nil {
            ContentUnavailableView(
                "Nothing for this timer",
                systemImage: "line.3.horizontal.decrease.circle",
                description: Text("Choose “All timers” in the filter menu to see everything.")
            )
        } else if mode == .runs {
            ContentUnavailableView(
                "No runs yet",
                systemImage: "clock.arrow.circlepath",
                description: Text("Finished and stopped timers show up here with their duration and overtime.")
            )
        } else {
            ContentUnavailableView(
                "No events yet",
                systemImage: "list.bullet.rectangle",
                description: Text("Starts, pauses, laps and segment changes are logged here.")
            )
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                Picker("Timer", selection: $timerFilter) {
                    Text("All timers").tag(String?.none)
                    ForEach(timerNames, id: \.self) { name in
                        Text(name).tag(Optional(name))
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Label("Filter", systemImage: timerFilter == nil
                      ? "line.3.horizontal.decrease.circle"
                      : "line.3.horizontal.decrease.circle.fill")
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu {
                ShareLink(item: ExportFile.historyCSV(service.container),
                          preview: SharePreview("Timers history (CSV)")) {
                    Label("Export CSV", systemImage: "tablecells")
                }
                .accessibilityIdentifier(AccessibilityID.historyExportCSV)
                ShareLink(item: ExportFile.historyJSON(service.container),
                          preview: SharePreview("Timers history (JSON)")) {
                    Label("Export JSON", systemImage: "curlybraces")
                }
                .accessibilityIdentifier(AccessibilityID.historyExportJSON)
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            Button("Clear History", systemImage: "trash", role: .destructive) {
                confirmingClear = true
            }
            .disabled(runs.isEmpty && entries.isEmpty)
        }
    }

    // MARK: Filtering

    private var timerNames: [String] {
        Array(Set(runs.map(\.timerName)).union(entries.map(\.timerName))).sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
    }

    private var filteredRuns: [RunRecord] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard timerFilter != nil || !query.isEmpty else { return runs }
        return runs.filter { run in
            (timerFilter == nil || run.timerName == timerFilter)
                && (query.isEmpty || run.timerName.localizedStandardContains(query))
        }
    }

    private var filteredEntries: [LogEntry] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard timerFilter != nil || !query.isEmpty else { return entries }
        return entries.filter { entry in
            (timerFilter == nil || entry.timerName == timerFilter)
                && (query.isEmpty
                    || entry.timerName.localizedStandardContains(query)
                    || (entry.detail?.localizedStandardContains(query) ?? false))
        }
    }

    // MARK: Actions

    private func clearHistory() {
        let context = service.context
        for entry in (try? context.fetch(FetchDescriptor<LogEntry>())) ?? [] { context.delete(entry) }
        for run in (try? context.fetch(FetchDescriptor<RunRecord>())) ?? [] { context.delete(run) }
        service.save()
        timerFilter = nil
    }
}

/// One ended run: symbol, name, time range, duration, overtime and status.
private struct HistoryRunRow: View {
    let run: RunRecord
    @ScaledMetric private var badgeSize: CGFloat = 36

    var body: some View {
        let color = Color(hex: run.colorHex)
        HStack(spacing: 12) {
            Image(systemName: run.symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: badgeSize, height: badgeSize)
                .background(color.opacity(0.18), in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(run.timerName)
                    .font(.headline)
                Text("\(run.startedAt, format: .dateTime.hour().minute()) – \(run.endedAt, format: .dateTime.hour().minute())")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                Text(verbatim: TimeFormat.short(run.activeDuration))
                    .font(.body.weight(.medium))
                    .monospacedDigit()
                    .accessibilityLabel(Text(TimeFormat.spoken(run.activeDuration)))
                if run.overtime > 0 {
                    Text("\(TimeFormat.overtime(run.overtime)) over")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.red)
                        .accessibilityLabel(Text("\(TimeFormat.spoken(run.overtime)) overtime"))
                }
                if !run.completed {
                    Text("Cancelled")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .foregroundStyle(.secondary)
                        .background(.fill.secondary, in: .capsule)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Overall totals, streaks and the last 14 days.
private struct HistoryStatsHeader: View {
    let runs: [RunSummary]

    var body: some View {
        let stats = TimerStats.compute(runs)
        VStack(alignment: .leading, spacing: 14) {
            StatsGrid {
                StatsCard(title: "Total time", systemImage: "hourglass",
                         value: Text(verbatim: TimeFormat.short(stats.totalActive)),
                         spokenValue: TimeFormat.spoken(stats.totalActive))
                StatsCard(title: "Runs", systemImage: "number",
                         value: Text("\(stats.runCount)"), tint: .blue)
                StatsCard(title: "Current streak", systemImage: "flame.fill",
                         value: Text("^[\(stats.currentStreak) day](inflect: true)"), tint: .orange)
                StatsCard(title: "Longest streak", systemImage: "trophy.fill",
                         value: Text("^[\(stats.longestStreak) day](inflect: true)"), tint: .yellow)
            }
            Text("Last 14 days")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            DailyDurationChart(days: stats.lastDays(14))
        }
        .padding(.vertical, 6)
    }
}
