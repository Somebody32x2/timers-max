import SwiftData
import SwiftUI
import TimerKit

/// One run: its summary and every logged event (segment changes, laps, pauses, overtime).
struct RunDetailView: View {
    let runID: UUID
    @Query private var events: [LogEntry]
    @Query private var records: [RunRecord]

    init(runID: UUID) {
        self.runID = runID
        _events = Query(filter: #Predicate<LogEntry> { $0.runID == runID }, sort: [SortDescriptor(\LogEntry.date)])
        _records = Query(filter: #Predicate<RunRecord> { $0.id == runID })
    }

    var body: some View {
        let record = records.first
        let laps = events.filter { $0.kind == .lap }
        List {
            if let record {
                Section {
                    summary(record)
                    NavigationLink {
                        TimerStatsView(timerID: record.timerID)
                    } label: {
                        Label("Timer statistics", systemImage: "chart.bar.xaxis")
                    }
                }
            }
            if !laps.isEmpty {
                Section("Laps") {
                    ForEach(laps) { lap in
                        LabeledContent {
                            Text(verbatim: TimeFormat.clock(lap.elapsed, fractional: true))
                                .monospacedDigit()
                        } label: {
                            Text(verbatim: lap.detail ?? "")
                        }
                    }
                }
            }
            Section("Events") {
                ForEach(events) { LogEventRow(entry: $0, showsTimerName: false) }
            }
        }
        .navigationTitle(record?.timerName ?? events.first?.timerName ?? String(localized: "Run"))
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if events.isEmpty && record == nil {
                ContentUnavailableView("Run not found", systemImage: "questionmark.circle",
                                       description: Text("This run was removed from the history."))
            }
        }
    }

    @ViewBuilder
    private func summary(_ record: RunRecord) -> some View {
        LabeledContent("Started") {
            Text(record.startedAt, format: .dateTime.weekday().month().day().hour().minute().second())
        }
        LabeledContent("Ended") {
            Text(record.endedAt, format: .dateTime.hour().minute().second())
        }
        LabeledContent("Duration") {
            Text(verbatim: TimeFormat.clock(record.activeDuration))
                .monospacedDigit()
                .accessibilityLabel(Text(TimeFormat.spoken(record.activeDuration)))
        }
        if record.overtime > 0 {
            LabeledContent("Overtime") {
                Text(verbatim: TimeFormat.overtime(record.overtime))
                    .monospacedDigit()
                    .foregroundStyle(.red)
                    .accessibilityLabel(Text(TimeFormat.spoken(record.overtime)))
            }
        }
        LabeledContent("Result") {
            if record.completed {
                Label("Completed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Label("Cancelled", systemImage: "xmark.circle.fill").foregroundStyle(.secondary)
            }
        }
    }
}
