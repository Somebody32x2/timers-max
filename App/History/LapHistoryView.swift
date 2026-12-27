import Charts
import SwiftData
import SwiftUI
import TimerKit

/// A run of a stopwatch that has laps.
struct LapRun: Identifiable {
    var id: UUID { record.id }
    let record: RunRecord
    let stats: LapStats

    /// The runs with laps, in the records' order. Runs saved before laps were stored get
    /// them from their `.lap` log entries.
    static func runs(_ records: [RunRecord], entries: [LogEntry]) -> [LapRun] {
        let logged = Dictionary(grouping: entries, by: \.runID)
        return records.compactMap { record in
            let laps = record.laps ?? LapStats.laps(from: logged[record.id, default: []].map(\.event))
            return laps.isEmpty ? nil : LapRun(record: record, stats: LapStats(laps: laps))
        }
    }

    /// The `.lap` log entries of one timer.
    static func entries(timerID: UUID) -> FetchDescriptor<LogEntry> {
        let kind = RunLogEvent.Kind.lap.rawValue
        return FetchDescriptor<LogEntry>(predicate: #Predicate { $0.timerID == timerID && $0.kindRaw == kind })
    }
}

/// Laps across the runs of one stopwatch: best and average over time, personal bests and
/// two runs side by side.
struct LapHistoryView: View {
    @Query private var records: [RunRecord]
    @Query private var entries: [LogEntry]

    /// Nil stands for the run before the latest.
    @State private var firstID: UUID?
    /// Nil stands for the latest run.
    @State private var secondID: UUID?
    @ScaledMetric private var chartHeight: CGFloat = 180

    init(timerID: UUID) {
        _records = Query(filter: #Predicate<RunRecord> { $0.timerID == timerID },
                         sort: [SortDescriptor(\RunRecord.startedAt)])
        _entries = Query(LapRun.entries(timerID: timerID))
    }

    var body: some View {
        let runs = LapRun.runs(records, entries: entries)
        List {
            if !runs.isEmpty {
                Section("Best and average lap") {
                    chart(runs)
                }
                Section("Personal bests") {
                    bests(runs)
                }
                if runs.count > 1 {
                    comparison(runs)
                }
            }
        }
        .navigationTitle("Laps")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if runs.isEmpty {
                ContentUnavailableView("No laps yet", systemImage: "flag",
                                       description: Text("Laps appear after a run with laps has ended."))
            }
        }
    }

    // MARK: Over time

    private func chart(_ runs: [LapRun]) -> some View {
        let best = String(localized: "Best lap")
        let average = String(localized: "Average lap")
        return Chart(runs) { run in
            if let split = run.stats.best?.split {
                line(run.record.startedAt, split, series: best)
            }
            if let mean = run.stats.mean {
                line(run.record.startedAt, mean, series: average)
            }
        }
        .chartForegroundStyleScale([best: Color.green, average: Color.blue])
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
            }
        }
        .chartYAxisLabel("s")
        .frame(height: chartHeight)
        .padding(.vertical, 4)
    }

    @ChartContentBuilder
    private func line(_ date: Date, _ seconds: TimeInterval, series: String) -> some ChartContent {
        LineMark(x: .value("Date", date), y: .value("Seconds", seconds))
            .foregroundStyle(by: .value("Lap", series))
        PointMark(x: .value("Date", date), y: .value("Seconds", seconds))
            .foregroundStyle(by: .value("Lap", series))
            .symbolSize(30)
            .accessibilityLabel(Text(verbatim: series))
            .accessibilityValue(Text(TimeFormat.spoken(seconds)))
    }

    // MARK: Personal bests

    @ViewBuilder
    private func bests(_ runs: [LapRun]) -> some View {
        if let run = runs.min(by: { ($0.stats.best?.split ?? .infinity) < ($1.stats.best?.split ?? .infinity) }),
           let split = run.stats.best?.split {
            bestRow("Best lap ever", value: Text(verbatim: TimeFormat.clock(split, fractional: true)), run: run)
        }
        if let run = runs.min(by: { ($0.stats.mean ?? .infinity) < ($1.stats.mean ?? .infinity) }),
           let mean = run.stats.mean {
            bestRow("Best average", value: Text(verbatim: TimeFormat.clock(mean, fractional: true)), run: run)
        }
        if let run = runs.max(by: { $0.stats.count < $1.stats.count }) {
            bestRow("Most laps", value: Text(run.stats.count, format: .number), run: run)
        }
    }

    private func bestRow(_ title: LocalizedStringKey, value: Text, run: LapRun) -> some View {
        NavigationLink(value: HistoryRoute.run(run.id)) {
            LabeledContent {
                value.monospacedDigit()
            } label: {
                Text(title)
                Text(run.record.startedAt, format: .dateTime.month().day().hour().minute())
            }
        }
    }

    // MARK: Comparison

    @ViewBuilder
    private func comparison(_ runs: [LapRun]) -> some View {
        let first = runs.first { $0.id == firstID } ?? runs[runs.count - 2]
        let second = runs.first { $0.id == secondID } ?? runs[runs.count - 1]
        let firstSplits = first.stats.entries.map(\.split)
        let secondSplits = second.stats.entries.map(\.split)
        Section {
            runPicker("First run", runs: runs, selection: Binding(get: { first.id }, set: { firstID = $0 }))
            runPicker("Second run", runs: runs, selection: Binding(get: { second.id }, set: { secondID = $0 }))
            columns(Text("Lap"), Text("First"), Text("Second"), Text("Difference"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(0..<max(firstSplits.count, secondSplits.count), id: \.self) { position in
                let a = position < firstSplits.count ? firstSplits[position] : nil
                let b = position < secondSplits.count ? secondSplits[position] : nil
                columns(Text(position + 1, format: .number), split(a), split(b),
                        LapDifferenceText(difference: a.flatMap { a in b.map { $0 - a } }))
                    .monospacedDigit()
                    .accessibilityElement(children: .combine)
            }
        } header: {
            Text("Compare two runs")
        } footer: {
            Text("Difference is the second run minus the first.")
        }
    }

    private func runPicker(_ title: LocalizedStringKey, runs: [LapRun], selection: Binding<UUID>) -> some View {
        Picker(title, selection: selection) {
            ForEach(runs.reversed()) { run in
                Text("\(run.record.startedAt.formatted(.dateTime.month().day().hour().minute())) · \(run.stats.count) laps")
                    .tag(run.id)
            }
        }
        .pickerStyle(.menu)
    }

    private func split(_ seconds: TimeInterval?) -> Text {
        Text(verbatim: seconds.map { TimeFormat.clock($0, fractional: true) } ?? "—")
    }

    private func columns(_ number: Text, _ first: Text, _ second: Text, _ difference: some View) -> some View {
        HStack(spacing: 8) {
            number.frame(width: 36, alignment: .leading)
            first.frame(maxWidth: .infinity, alignment: .trailing)
            second.frame(maxWidth: .infinity, alignment: .trailing)
            difference.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
}
