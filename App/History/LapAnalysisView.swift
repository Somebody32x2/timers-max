import Charts
import CoreTransferable
import SwiftUI
import TimerKit
import UniformTypeIdentifiers

/// The laps of one run, afterwards: statistics, a chart of the splits, every lap against
/// the selected one, and export. A run of `List` sections.
struct LapAnalysisView: View {
    let laps: [Lap]
    /// The run's final elapsed time, for the lap it cut off; nil while it still runs.
    let endElapsed: TimeInterval?
    let timerName: String
    /// The lap whose name and note are being edited; the sheet belongs to the enclosing list.
    @Binding var labelling: LapStats.Entry?
    /// Stores changed laps; nil when the run cannot be edited.
    let save: (([Lap]) -> Void)?

    private enum SortOrder: Hashable { case number, split }

    /// Nil selects the best lap.
    @State private var chosen: Int?
    @State private var order = SortOrder.number
    @State private var countUnfinished = false

    var body: some View {
        let stats = LapStats(laps: laps, currentElapsed: endElapsed, countUnfinished: countUnfinished)
        let selected = chosen.flatMap { index in stats.entries.contains { $0.index == index } ? index : nil }
            ?? stats.best?.index
        Section("Lap summary") {
            summary(stats)
            if stats.current != nil {
                Toggle("Count unfinished lap", isOn: $countUnfinished)
            }
        }
        Section("Splits") {
            chart(stats, selected: selected)
        }
        Section("Laps") {
            Picker("Sort by", selection: $order) {
                Text("Lap number").tag(SortOrder.number)
                Text("Split time").tag(SortOrder.split)
            }
            .pickerStyle(.segmented)
            ForEach(sorted(stats.entries)) { entry in
                row(entry, stats: stats, selected: selected)
            }
        }
        Section {
            export(stats, format: .csv, title: "Export Laps as CSV", systemImage: "tablecells")
            export(stats, format: .json, title: "Export Laps as JSON", systemImage: "curlybraces")
        }
    }

    // MARK: Editing

    /// Merges the lap numbered `index` into the next one and renumbers, like
    /// `TimerRun.deleteLap`. A deleted last lap's time goes back into the unfinished one.
    static func deleting(_ index: Int, from laps: [Lap]) -> [Lap] {
        var laps = laps
        guard let position = laps.firstIndex(where: { $0.index == index }) else { return laps }
        let removed = laps.remove(at: position)
        if position < laps.count { laps[position].split += removed.split }
        for i in position..<laps.count { laps[i].index = i + 1 }
        return laps
    }

    /// Names or annotates the lap numbered `index`; blank text clears the field.
    static func naming(_ index: Int, name: String, note: String, in laps: [Lap]) -> [Lap] {
        var laps = laps
        guard let position = laps.firstIndex(where: { $0.index == index }) else { return laps }
        func cleaned(_ text: String) -> String? {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        laps[position].name = cleaned(name)
        laps[position].note = cleaned(note)
        return laps
    }

    private func delete(_ index: Int) {
        // Later laps move up a number: keep pointing at the same lap.
        if let current = chosen, current >= index {
            chosen = current == index ? nil : current - 1
        }
        save?(Self.deleting(index, from: laps))
    }

    // MARK: Summary

    private func summary(_ stats: LapStats) -> some View {
        StatsGrid {
            StatsCard(title: "Laps", systemImage: "flag.fill", value: Text(stats.count, format: .number))
            timeCard("Best", systemImage: "hare.fill", stats.best?.split, tint: .green)
            timeCard("Slowest", systemImage: "tortoise.fill", stats.slowest?.split, tint: .red)
            timeCard("Average", systemImage: "divide", stats.mean)
            timeCard("Median", systemImage: "arrow.up.and.down", stats.median)
            timeCard("Std dev", systemImage: "plusminus", stats.standardDeviation)
            StatsCard(title: "Consistency", systemImage: "metronome",
                      value: stats.consistency.map { Text($0, format: .percent.precision(.fractionLength(0))) }
                        ?? Text(verbatim: "—"))
            StatsCard(title: "Trend", systemImage: "chart.line.uptrend.xyaxis", value: trend(stats.trend))
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    private func timeCard(_ title: LocalizedStringKey, systemImage: String, _ time: TimeInterval?,
                          tint: Color = .accentColor) -> StatsCard {
        StatsCard(title: title, systemImage: systemImage,
                  value: Text(verbatim: time.map { TimeFormat.clock($0, fractional: true) } ?? "—"),
                  tint: tint)
    }

    private func trend(_ trend: LapStats.Trend?) -> Text {
        switch trend {
        case .faster(let amount)?: Text("Getting faster by \(TimeFormat.clock(amount, fractional: true))")
        case .slower(let amount)?: Text("Slower by \(TimeFormat.clock(amount, fractional: true))")
        case .steady?: Text("Steady")
        case nil: Text(verbatim: "—")
        }
    }

    // MARK: Chart

    private func chart(_ stats: LapStats, selected: Int?) -> some View {
        let count = stats.entries.count
        let longest = stats.entries.map(\.split).max() ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            if let entry = stats.entries.first(where: { $0.index == selected }) {
                Text("Lap \(entry.index) selected · \(TimeFormat.clock(entry.split, fractional: true))")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }
            Chart {
                ForEach(stats.entries) { entry in
                    let rank = stats.rank(of: entry.index)
                    RectangleMark(
                        xStart: .value("Lap", Double(entry.index) - 0.4),
                        xEnd: .value("Lap", Double(entry.index) + 0.4),
                        yStart: .value("Seconds", 0),
                        yEnd: .value("Seconds", entry.split)
                    )
                    .foregroundStyle(color(rank))
                    .opacity(entry.index == selected ? 1 : (entry.isUnfinished ? 0.2 : 0.5))
                    .annotation(position: .top, spacing: 2) {
                        switch rank {
                        case .best: Text("Best").font(.caption2.weight(.bold)).foregroundStyle(.green)
                        case .slowest: Text("Slowest").font(.caption2.weight(.bold)).foregroundStyle(.red)
                        case LapStats.Rank.none: EmptyView()
                        }
                    }
                    .accessibilityLabel(Text("Lap \(entry.index)"))
                    .accessibilityValue(Text(TimeFormat.spoken(entry.split)))
                }
                if let mean = stats.mean {
                    RuleMark(y: .value("Average", mean))
                        .foregroundStyle(.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .annotation(position: .top, alignment: .trailing) {
                            Text("Average").font(.caption2).foregroundStyle(.secondary)
                        }
                }
            }
            .chartXScale(domain: 0.5...(Double(count) + 0.5))
            // Room above the tallest bar for its label.
            .chartYScale(domain: 0...max(longest * 1.15, 0.1))
            .chartXAxis {
                AxisMarks(values: Array(stride(from: 1, through: count, by: max(1, (count + 7) / 8)))) { _ in
                    AxisValueLabel()
                }
            }
            .chartYAxisLabel("s")
            // A tap, not a drag, so the list still scrolls from the chart.
            .chartXSelection(value: Binding<Double?>(get: { nil }, set: { x in
                if let x { chosen = min(max(Int(x.rounded()), 1), count) }
            }))
            .chartGesture { proxy in
                SpatialTapGesture().onEnded { proxy.selectXValue(at: $0.location.x) }
            }
            .frame(height: 200)
        }
        .padding(.vertical, 4)
    }

    private func color(_ rank: LapStats.Rank) -> Color {
        switch rank {
        case .best: .green
        case .slowest: .red
        case LapStats.Rank.none: .blue
        }
    }

    // MARK: List

    private func sorted(_ entries: [LapStats.Entry]) -> [LapStats.Entry] {
        switch order {
        case .number: entries
        case .split: entries.sorted { ($0.split, $0.index) < ($1.split, $1.index) }
        }
    }

    private func row(_ entry: LapStats.Entry, stats: LapStats, selected: Int?) -> some View {
        let rank = stats.rank(of: entry.index)
        let isSelected = entry.index == selected
        let editable = save != nil && !entry.isUnfinished
        return Button {
            chosen = entry.index
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Lap \(entry.index)")
                        switch rank {
                        case .best: Text("Best").font(.caption2.weight(.bold)).foregroundStyle(.green)
                        case .slowest: Text("Slowest").font(.caption2.weight(.bold)).foregroundStyle(.red)
                        case LapStats.Rank.none: EmptyView()
                        }
                        if entry.isUnfinished {
                            Text("Unfinished").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    if let name = entry.name {
                        Text(verbatim: name).font(.subheadline.weight(.semibold))
                    }
                    if let note = entry.note {
                        Text(verbatim: note).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(TimeFormat.clock(entry.split, fractional: true))
                        .font(.body.weight(.semibold))
                    Text(TimeFormat.clock(entry.elapsed, fractional: true))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .monospacedDigit()
                Group {
                    if isSelected {
                        Label("Selected", systemImage: "scope").labelStyle(.iconOnly)
                    } else {
                        LapDifferenceText(difference: selected.flatMap { stats.difference(of: entry.index, to: .lap($0)) })
                    }
                }
                .font(.subheadline)
                .frame(minWidth: 76, alignment: .trailing)
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .listRowBackground(isSelected ? Color.accentColor.opacity(0.14) : nil)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu {
            if editable {
                Button("Name and Note", systemImage: "pencil") { labelling = entry }
                Button("Delete Lap", systemImage: "trash", role: .destructive) { delete(entry.index) }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if editable {
                Button("Delete Lap", systemImage: "trash", role: .destructive) { delete(entry.index) }
                Button("Name and Note", systemImage: "pencil") { labelling = entry }
                    .tint(.blue)
            }
        }
    }

    // MARK: Export

    private func export(_ stats: LapStats, format: LapsExport.Format, title: LocalizedStringKey,
                        systemImage: String) -> some View {
        let file = LapsExport(format: format, stats: stats, timerName: timerName)
        return ShareLink(item: file, preview: SharePreview(file.filename)) {
            Label(title, systemImage: systemImage)
        }
    }
}

/// "+00:01.2" (slower, red) or "−00:00.4" (faster, green); the sign carries the meaning
/// without the colour.
struct LapDifferenceText: View {
    let difference: TimeInterval?

    var body: some View {
        if let difference {
            let tenths = (abs(difference) * 10).rounded()
            let sign = tenths == 0 ? "±" : (difference > 0 ? "+" : "−")
            // The nudge keeps `clock`, which truncates, from losing a tenth to rounding error.
            Text(verbatim: sign + TimeFormat.clock(tenths / 10 + 0.001, fractional: true))
                .monospacedDigit()
                .foregroundStyle(tenths == 0 ? Color.secondary : (difference > 0 ? Color.red : Color.green))
        } else {
            Text(verbatim: "—")
                .foregroundStyle(.secondary)
                .accessibilityLabel(Text("No comparison"))
        }
    }
}

/// Sheet naming one lap.
struct LapEditSheet: View {
    let entry: LapStats.Entry
    let save: (_ name: String, _ note: String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var note: String

    init(entry: LapStats.Entry, save: @escaping (_ name: String, _ note: String) -> Void) {
        self.entry = entry
        self.save = save
        _name = State(initialValue: entry.name ?? "")
        _note = State(initialValue: entry.note ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                TextField("Note", text: $note, axis: .vertical)
                    .lineLimit(2...5)
            }
            .navigationTitle("Lap \(entry.index)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save(name, note)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
        .closesForOpenedTimer(holdingEdits: name != entry.name ?? "" || note != entry.note ?? "")
    }
}

/// A run's laps and statistics as a shareable CSV or JSON file, produced when asked for.
private struct LapsExport: Transferable {
    enum Format: Sendable { case csv, json }

    let format: Format
    let stats: LapStats
    let timerName: String

    var filename: String {
        switch format {
        case .csv: "Timers-laps.csv"
        case .json: "Timers-laps.json"
        }
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { try $0.temporaryFile() }
            .exportingCondition { $0.format == .csv }
        FileRepresentation(exportedContentType: .json) { try $0.temporaryFile() }
            .exportingCondition { $0.format == .json }
    }

    /// Writes the file into a fresh temporary folder so the shared name is exactly `filename`.
    private func temporaryFile() throws -> SentTransferredFile {
        let data = switch format {
        case .csv: Data(LogExporter.lapsCSV(stats, timerName: timerName).utf8)
        case .json: try LogExporter.lapsJSON(stats, timerName: timerName)
        }
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "Export-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: filename, directoryHint: .notDirectory)
        try data.write(to: url, options: .atomic)
        return SentTransferredFile(url)
    }
}
