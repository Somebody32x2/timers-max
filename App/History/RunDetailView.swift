import SwiftData
import SwiftUI
import TimerKit

/// One run: its summary and every logged event (segment changes, laps, pauses, overtime).
struct RunDetailView: View {
    let runID: UUID
    @Query private var events: [LogEntry]
    @Query private var records: [RunRecord]
    @Environment(\.modelContext) private var context
    @State private var labelling: LapStats.Entry?

    init(runID: UUID) {
        self.runID = runID
        _events = Query(filter: #Predicate<LogEntry> { $0.runID == runID }, sort: [SortDescriptor(\LogEntry.date)])
        _records = Query(filter: #Predicate<RunRecord> { $0.id == runID })
    }

    var body: some View {
        let record = records.first
        // Stored laps; runs saved before laps were stored (and running ones) have only log events.
        let laps = record?.laps ?? LapStats.laps(from: events.filter { $0.kind == .lap }.map(\.event))
        List {
            if let record {
                Section {
                    summary(record)
                    NavigationLink(value: HistoryRoute.statistics(timerID: record.timerID)) {
                        Label("Timer statistics", systemImage: "chart.bar.xaxis")
                    }
                }
            }
            if !laps.isEmpty {
                LapAnalysisView(laps: laps, endElapsed: record?.activeDuration,
                                timerName: record?.timerName ?? events.first?.timerName ?? "",
                                labelling: $labelling,
                                save: record.map { record in { store($0, in: record) } })
            }
            Section("Events") {
                ForEach(events) { LogEventRow(entry: $0, showsTimerName: false) }
            }
        }
        .navigationTitle(record?.timerName ?? events.first?.timerName ?? String(localized: "Run"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $labelling) { entry in
            LapEditSheet(entry: entry) { name, note in
                guard let record else { return }
                store(LapAnalysisView.naming(entry.index, name: name, note: note, in: laps), in: record)
            }
        }
        .overlay {
            if events.isEmpty && record == nil {
                ContentUnavailableView("Run not found", systemImage: "questionmark.circle",
                                       description: Text("This run was removed from the history."))
            }
        }
    }

    private func store(_ laps: [Lap], in record: RunRecord) {
        record.laps = laps
        // A failed save stays pending; autosave retries it.
        try? context.save()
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
