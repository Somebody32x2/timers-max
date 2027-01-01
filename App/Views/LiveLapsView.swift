import SwiftUI
import TimerKit

/// The stopwatch screen: the running lap large and live against the previous, best and
/// average lap, then every lap against a chosen reference. Lap sits in the controls row;
/// Undo Lap shows briefly beneath it.
struct LiveLapsView<Face: View, Controls: View, Footer: View>: View {
    let item: TimerItem
    let run: TimerRun?
    @ViewBuilder let face: Face
    @ViewBuilder let controls: Controls
    @ViewBuilder let footer: Footer

    @Environment(TimerService.self) private var service
    @State private var chosenReference = LapReference.best
    /// Lap count right after a new lap, while the Undo button shows.
    @State private var undoableCount: Int?
    @State private var labelling: LapStats.Entry?
    @ScaledMetric(relativeTo: .largeTitle) private var currentSize: CGFloat = 56

    var body: some View {
        let stats = LapStats(laps: run?.laps ?? [])
        let reference = effectiveReference(lapCount: stats.entries.count)
        // Laps of an ended run can no longer be changed.
        let editable = run.map { !$0.isEnded } ?? false
        List {
            Section {
                headerRow(face)
                if let run, !run.isEnded {
                    currentLap(run: run, stats: stats, reference: reference)
                }
                headerRow(controlsWithUndo)
            }
            if let last = stats.entries.last, let best = stats.best, let mean = stats.mean {
                Section {
                    summaryRow("Last", split: last.split, lap: last.index,
                               difference: stats.difference(of: last.index, to: reference))
                    summaryRow("Best", split: best.split, lap: best.index,
                               difference: stats.difference(of: best.index, to: reference))
                    summaryRow("Average", split: mean, lap: nil,
                               difference: stats.reference(reference).map { mean - $0 })
                }
                Section {
                    referencePicker(stats: stats, reference: reference)
                    ForEach(stats.entries.reversed()) { entry in
                        lapRow(entry, stats: stats, reference: reference, editable: editable)
                    }
                } header: {
                    Text("Laps")
                }
            }
            Section { headerRow(footer) }
        }
        .onAppear { chosenReference = storedReference() }
        .onChange(of: run?.laps.count ?? 0) { old, new in
            undoableCount = new > old ? new : nil
        }
        .task(id: undoableCount) {
            guard undoableCount != nil else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { undoableCount = nil }
        }
        .sheet(item: $labelling) { entry in
            LapLabelSheet(entry: entry) { name, note in
                service.setLapLabel(item, index: entry.index, name: name, note: note)
            }
        }
    }

    private func headerRow(_ content: some View) -> some View {
        content
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
    }

    // MARK: Current lap

    private func currentLap(run: TimerRun, stats: LapStats, reference: LapReference) -> some View {
        let number = stats.entries.count + 1
        let lastElapsed = stats.entries.last?.elapsed ?? 0
        return TimelineView(TimerFace.schedule(for: run, now: .now)) { context in
            let split = max(0, run.snapshot(at: context.date).elapsed - lastElapsed)
            VStack(spacing: 8) {
                VStack(spacing: 2) {
                    Text("Lap \(number)")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Text(TimeFormat.clock(split, fractional: true))
                        .timerDigits(service.settings.timerFontStyle, size: currentSize)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(AccessibilityID.lapCurrent)
                if !stats.entries.isEmpty {
                    HStack(alignment: .top) {
                        comparison("vs Previous", stats.entries.last.map { split - $0.split },
                                   selected: reference == .previous)
                        comparison("vs Best", stats.best.map { split - $0.split }, selected: reference == .best)
                        comparison("vs Average", stats.mean.map { split - $0 }, selected: reference == .average)
                        if case .lap(let index) = reference {
                            comparison("vs Lap \(index)", stats.reference(reference).map { split - $0 }, selected: true)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
    }

    private func comparison(_ title: LocalizedStringKey, _ difference: TimeInterval?, selected: Bool) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.caption.weight(selected ? .bold : .regular))
                .foregroundStyle(selected ? .primary : .secondary)
                .underline(selected)
            DifferenceText(difference: difference)
                .font(.title3.weight(.semibold))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Summary and list

    private func summaryRow(_ title: LocalizedStringKey, split: TimeInterval, lap: Int?,
                            difference: TimeInterval?) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                if let lap {
                    Text("Lap \(lap)").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(TimeFormat.clock(split, fractional: true))
                .font(.title3.weight(.semibold))
                .monospacedDigit()
            DifferenceText(difference: difference)
                .font(.subheadline)
                .frame(minWidth: 76, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private func referencePicker(stats: LapStats, reference: LapReference) -> some View {
        Picker("Compare to", selection: Binding(get: { reference }, set: { select($0) })) {
            Text("Best").tag(LapReference.best)
            Text("Previous").tag(LapReference.previous)
            Text("Average").tag(LapReference.average)
            Section {
                ForEach(stats.entries.reversed()) { entry in
                    Text("Lap \(entry.index)").tag(LapReference.lap(entry.index))
                }
            }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier(AccessibilityID.lapReference)
    }

    private func lapRow(_ entry: LapStats.Entry, stats: LapStats, reference: LapReference,
                        editable: Bool) -> some View {
        let rank = stats.rank(of: entry.index)
        let isReference = reference == .lap(entry.index)
        let difference = stats.difference(of: entry.index, to: reference)
        let isLast = entry.index == stats.entries.count
        return Button {
            select(isReference ? .best : .lap(entry.index))
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Lap \(entry.index)")
                        switch rank {
                        case .best: badge("Best", color: .green)
                        case .slowest: badge("Slowest", color: .red)
                        case LapStats.Rank.none: EmptyView()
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
                    if isReference {
                        Label("Reference", systemImage: "scope").labelStyle(.iconOnly)
                    } else {
                        DifferenceText(difference: difference)
                    }
                }
                .font(.subheadline)
                .frame(minWidth: 76, alignment: .trailing)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(isReference ? Color.accentColor.opacity(0.14) : nil)
        .contextMenu {
            Button("Compare to This Lap", systemImage: "scope") { select(.lap(entry.index)) }
            if editable {
                Button("Name and Note", systemImage: "pencil") { labelling = entry }
                if isLast {
                    Button("Undo Lap", systemImage: "arrow.uturn.backward", role: .destructive) { undo() }
                }
                Button("Delete Lap", systemImage: "trash", role: .destructive) { delete(entry.index) }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if editable {
                if isLast {
                    Button("Undo Lap", systemImage: "arrow.uturn.backward", role: .destructive) { undo() }
                }
                Button("Name and Note", systemImage: "pencil") { labelling = entry }
                    .tint(.blue)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel(entry, rank: rank, difference: difference))
        .accessibilityAddTraits(isReference ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(Text("Compares every lap to this one"))
        .accessibilityAction { select(isReference ? .best : .lap(entry.index)) }
        .accessibilityIdentifier("\(AccessibilityID.lapRow).\(entry.index)")
    }

    private func badge(_ title: LocalizedStringKey, color: Color) -> some View {
        Text(title)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.15), in: Capsule())
    }

    private func accessibilityLabel(_ entry: LapStats.Entry, rank: LapStats.Rank, difference: TimeInterval?) -> Text {
        var parts = [String(localized: "Lap \(entry.index), split \(TimeFormat.spoken(entry.split)), total \(TimeFormat.spoken(entry.elapsed))")]
        switch rank {
        case .best: parts.append(String(localized: "Best"))
        case .slowest: parts.append(String(localized: "Slowest"))
        case LapStats.Rank.none: break
        }
        if let difference { parts.append(DifferenceText.spoken(difference)) }
        parts += [entry.name, entry.note].compactMap(\.self)
        return Text(verbatim: parts.joined(separator: ", "))
    }

    // MARK: Undo Lap

    /// The controls row, with Undo Lap below it so showing Undo never moves the Lap button.
    private var controlsWithUndo: some View {
        VStack(spacing: 10) {
            controls
            if undoableCount != nil {
                Button("Undo Lap", systemImage: "arrow.uturn.backward") { undo() }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .tint(.secondary)
                    .transition(.opacity)
                    .accessibilityIdentifier(AccessibilityID.lapUndo)
            }
        }
        .animation(.default, value: undoableCount != nil)
    }

    private func undo() {
        undoableCount = nil
        service.undoLastLap(item)
    }

    private func delete(_ index: Int) {
        // Later laps move up a number: keep pointing at the same lap.
        if case .lap(let chosen) = chosenReference, chosen >= index {
            select(chosen == index ? .best : .lap(chosen - 1))
        }
        service.deleteLap(item, index: index)
    }

    // MARK: Reference

    private var referenceKey: String { "lapReference.\(item.id.uuidString)" }

    /// The chosen reference, or best while the chosen lap does not exist (after an undo or restart).
    private func effectiveReference(lapCount: Int) -> LapReference {
        if case .lap(let index) = chosenReference, index > lapCount { return .best }
        return chosenReference
    }

    private func storedReference() -> LapReference {
        AppGroup.defaults.data(forKey: referenceKey)
            .flatMap { try? JSONDecoder().decode(LapReference.self, from: $0) } ?? .best
    }

    private func select(_ reference: LapReference) {
        chosenReference = reference
        AppGroup.defaults.set(try? JSONEncoder().encode(reference), forKey: referenceKey)
    }
}

/// "+00:01.2" (slower, red) or "−00:00.4" (faster, green); the sign carries the meaning
/// without the colour.
private struct DifferenceText: View {
    let difference: TimeInterval?

    var body: some View {
        if let difference {
            let tenths = (abs(difference) * 10).rounded()
            let sign = tenths == 0 ? "±" : (difference > 0 ? "+" : "−")
            // The nudge keeps `clock`, which truncates, from losing a tenth to rounding error.
            Text(verbatim: sign + TimeFormat.clock(tenths / 10 + 0.001, fractional: true))
                .monospacedDigit()
                .foregroundStyle(tenths == 0 ? Color.secondary : (difference > 0 ? Color.red : Color.green))
                .accessibilityLabel(Text(verbatim: Self.spoken(difference)))
        } else {
            Text(verbatim: "—")
                .foregroundStyle(.secondary)
                .accessibilityLabel(Text("No comparison"))
        }
    }

    static func spoken(_ difference: TimeInterval) -> String {
        let tenths = (abs(difference) * 10).rounded()
        if tenths == 0 { return String(localized: "Same time") }
        let amount = (tenths / 10).formatted(.number.precision(.fractionLength(1)))
        return difference > 0
            ? String(localized: "\(amount) seconds slower")
            : String(localized: "\(amount) seconds faster")
    }
}

/// Sheet naming one lap.
private struct LapLabelSheet: View {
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
