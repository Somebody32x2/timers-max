import SwiftUI
import TimerKit

/// Full-screen view of one timer: big face, controls, laps / program segments, notes.
struct TimerDetailView: View {
    let item: TimerItem

    @Environment(TimerService.self) private var service
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editing = false
    @State private var editingQuickAdd = false

    var body: some View {
        if item.isDeleted || item.modelContext == nil {
            ContentUnavailableView("Timer Deleted", systemImage: "trash")
        } else {
            detail
        }
    }

    private var detail: some View {
        let definition = item.definition
        let run = item.run
        return ScrollView {
            VStack(spacing: 28) {
                TimelineView(TimerFace.schedule(for: run, now: .now, step: reduceMotion ? 1 : 0.1)) { context in
                    let face = TimerFace(definition: definition, run: run, at: context.date)
                    TimerFaceView(face: face, definition: definition, run: run)
                }
                VStack(spacing: 16) {
                    controls(definition: definition, run: run)
                    quickAddRow(definition: definition, run: run)
                    startTimeRow(definition: definition)
                }
                details(definition: definition, run: run)
                if !definition.notes.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Notes").font(.headline)
                        Text(definition.notes)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .timerCardBackground()
                }
            }
            .padding()
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(definition.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar(definition: definition) }
        .sheet(isPresented: $editing) { TimerEditorView(item: item) }
        .sheet(isPresented: $editingQuickAdd) { QuickAddSheet(item: item) }
    }

    // MARK: Controls

    @ViewBuilder private func controls(definition: TimerDefinition, run: TimerRun?) -> some View {
        let buttons = controlButtons(definition: definition, run: run)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { buttons }
            VStack(spacing: 10) { buttons }
        }
    }

    @ViewBuilder private func controlButtons(definition: TimerDefinition, run: TimerRun?) -> some View {
        let isStopwatch = definition.kind == .stopwatch
        if let run, !run.isEnded {
            if run.isPaused {
                ControlButton(title: "Resume", symbol: "play.fill", tint: .green, prominent: true) { service.resume(item) }
                    .accessibilityIdentifier(AccessibilityID.detailResume)
            } else if run.canPause {
                ControlButton(title: "Pause", symbol: "pause.fill", tint: .orange, prominent: true) { service.pause(item) }
                    .accessibilityIdentifier(AccessibilityID.detailPause)
            }
            if isStopwatch, !run.isPaused {
                ControlButton(title: "Lap", symbol: "flag.fill", tint: .blue) { service.lap(item) }
                    .accessibilityIdentifier(AccessibilityID.detailLap)
            }
            ControlButton(title: "Stop", symbol: "stop.fill", tint: .red, prominent: !run.canPause) { service.stop(item) }
                .accessibilityIdentifier(AccessibilityID.detailStop)
        } else {
            ControlButton(title: run == nil ? "Start" : "Restart", symbol: "play.fill", tint: .green, prominent: true) {
                service.start(item)
            }
            .accessibilityIdentifier(AccessibilityID.detailStart)
            if run != nil {
                ControlButton(title: "Reset", symbol: "arrow.counterclockwise", tint: .gray) { service.reset(item) }
            }
        }
    }

    /// Capsule "+N" buttons extending a running timer, plus a button to edit its amounts.
    @ViewBuilder private func quickAddRow(definition: TimerDefinition, run: TimerRun?) -> some View {
        if let run, !run.isEnded, definition.kind != .stopwatch {
            let amounts = service.quickAddAmounts(for: item)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { quickAddButtons(amounts) }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) { quickAddButtons(amounts) }
                        .padding(.horizontal, 2)
                }
            }
        }
    }

    @ViewBuilder private func quickAddButtons(_ amounts: [TimeInterval]) -> some View {
        ForEach(amounts, id: \.self) { amount in
            Button {
                service.addTime(item, seconds: amount)
            } label: {
                Text(QuickAdd.label(amount))
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minWidth: 44, minHeight: 30)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(.primary)
            .accessibilityLabel(Text("Add \(TimeFormat.spoken(amount))"))
            .accessibilityIdentifier("\(AccessibilityID.detailAddTime).\(Int(amount))")
        }
        Button {
            editingQuickAdd = true
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.body.weight(.semibold))
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.circle)
        .tint(.secondary)
        .accessibilityLabel(Text("Edit Quick Add Buttons"))
        .accessibilityIdentifier(AccessibilityID.detailQuickAddEdit)
    }

    /// Capsule "+N" buttons changing an idle or ended countdown's start time, with a "−N"
    /// capsule for the smallest amount; touch and hold a "+N" button to subtract it instead.
    @ViewBuilder private func startTimeRow(definition: TimerDefinition) -> some View {
        let amounts = service.startQuickAddAmounts(for: item)
        if service.canAdjustStartTime(item), case .countdown(let duration) = definition.kind,
           let smallest = amounts.min() {
            VStack(spacing: 8) {
                Text("Adjust start time")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { startTimeButtons(amounts, smallest: smallest, duration: duration) }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) { startTimeButtons(amounts, smallest: smallest, duration: duration) }
                            .padding(.horizontal, 2)
                    }
                }
            }
        }
    }

    @ViewBuilder private func startTimeButtons(_ amounts: [TimeInterval], smallest: TimeInterval,
                                               duration: TimeInterval) -> some View {
        let range = QuickAdd.startTimeRange
        Button {
            service.adjustStartTime(item, by: -smallest)
        } label: {
            startTimeLabel(QuickAdd.minusLabel(smallest))
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .tint(.primary)
        .disabled(duration <= range.lowerBound)
        .accessibilityLabel(Text("Remove \(TimeFormat.spoken(smallest)) from start time"))
        .accessibilityIdentifier("\(AccessibilityID.detailStartTimeMinus).\(Int(smallest))")
        ForEach(amounts, id: \.self) { amount in
            Button {
                service.adjustStartTime(item, by: amount)
            } label: {
                startTimeLabel(QuickAdd.label(amount))
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(.primary)
            .disabled(duration >= range.upperBound)
            .contextMenu {
                Button("Subtract \(QuickAdd.minusLabel(amount))", systemImage: "minus") {
                    service.adjustStartTime(item, by: -amount)
                }
                .disabled(duration <= range.lowerBound)
            }
            .accessibilityLabel(Text("Add \(TimeFormat.spoken(amount)) to start time"))
            .accessibilityAction(named: Text("Remove \(TimeFormat.spoken(amount)) from start time")) {
                service.adjustStartTime(item, by: -amount)
            }
            .accessibilityIdentifier("\(AccessibilityID.detailStartTime).\(Int(amount))")
        }
    }

    private func startTimeLabel(_ title: String) -> some View {
        Text(title)
            .font(.body.weight(.semibold))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .frame(minWidth: 44, minHeight: 30)
    }

    // MARK: Kind-specific details

    @ViewBuilder private func details(definition: TimerDefinition, run: TimerRun?) -> some View {
        switch definition.kind {
        case .stopwatch:
            if let run, !run.laps.isEmpty {
                LapsList(run: run)
            }
        case .program(let program):
            SegmentsList(program: program, run: run)
        case .alarm(let time):
            VStack(alignment: .leading, spacing: 6) {
                Label("Alarm", systemImage: "alarm").font(.headline)
                if let fire = run?.alarmFireDate, !(run?.isEnded ?? true) {
                    Text("Rings \(fire.formatted(date: .abbreviated, time: .shortened))")
                } else {
                    Text("Rings at \(TimerFace.clockText(time))")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .timerCardBackground()
        case .countdown(let duration):
            VStack(alignment: .leading, spacing: 6) {
                LabeledContent("Duration", value: TimeFormat.short(duration))
                switch definition.repeatMode {
                case .once: EmptyView()
                case .times(let n): LabeledContent("Repeats", value: "\(n)×")
                case .forever: LabeledContent("Repeats", value: String(localized: "Forever"))
                }
                if definition.overcount {
                    LabeledContent("After zero", value: String(localized: "Counts overtime"))
                }
            }
            .timerCardBackground()
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private func toolbar(definition: TimerDefinition) -> some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            NavigationLink {
                TimerStatsView(timerID: item.id)
            } label: {
                Label("Statistics", systemImage: "chart.bar.xaxis")
            }
            .accessibilityIdentifier(AccessibilityID.detailStats)
            Menu {
                Button("Duplicate", systemImage: "plus.square.on.square") { service.duplicate(item) }
                TimerExportLink(definition: definition)
            } label: {
                Label("More", systemImage: "ellipsis")
            }
            Button("Edit") { editing = true }
        }
    }
}

/// Small sheet editing one timer's quick-add amounts; changes save immediately.
private struct QuickAddSheet: View {
    let item: TimerItem

    @Environment(TimerService.self) private var service
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    QuickAddOverrideRows(amounts: amounts, defaults: service.settings.quickAddAmounts)
                } footer: {
                    Text("Choose up to \(QuickAdd.maxCount) amounts to add to this timer while it runs.")
                }
            }
            .navigationTitle("Quick Add Buttons")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var amounts: Binding<[TimeInterval]?> {
        Binding(
            get: { item.definition.quickAdd },
            set: { newValue in
                var definition = item.definition
                definition.quickAdd = newValue.map(QuickAdd.normalized)
                service.update(item, definition: definition)
            }
        )
    }
}

/// Large labelled round button used for timer controls.
private struct ControlButton: View {
    let title: LocalizedStringKey
    let symbol: String
    let tint: Color
    var prominent = false
    let action: () -> Void

    @ScaledMetric(relativeTo: .title) private var size: CGFloat = 64

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.title3.weight(.semibold))
                    .frame(width: size, height: size)
                    .foregroundStyle(prominent ? tint : Color.primary)
                    .background(prominent ? tint.opacity(0.16) : Color.primary.opacity(0.07), in: Circle())
                    .overlay(Circle().strokeBorder(prominent ? tint.opacity(0.35) : Color.primary.opacity(0.1), lineWidth: 1))
                Text(title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.primary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// Stopwatch laps: newest first, fastest/slowest highlighted, live current lap.
private struct LapsList: View {
    let run: TimerRun

    var body: some View {
        let laps = run.laps
        let splits = laps.map(\.split)
        let fastest = laps.count > 1 ? splits.min() : nil
        let slowest = laps.count > 1 ? splits.max() : nil
        VStack(spacing: 0) {
            header
            if !run.isEnded {
                TimelineView(TimerFace.schedule(for: run, now: .now)) { context in
                    let elapsed = run.snapshot(at: context.date).elapsed
                    let last = laps.last?.elapsed ?? 0
                    lapRow(number: laps.count + 1, split: elapsed - last, total: elapsed, color: .secondary)
                }
                Divider()
            }
            ForEach(laps.reversed()) { lap in
                let color: Color = lap.split == fastest ? .green : (lap.split == slowest ? .red : .primary)
                lapRow(number: lap.index, split: lap.split, total: lap.elapsed, color: color)
                Divider()
            }
        }
        .timerCardBackground()
    }

    private var header: some View {
        HStack {
            Text("Lap").frame(maxWidth: .infinity, alignment: .leading)
            Text("Split").frame(maxWidth: .infinity, alignment: .trailing)
            Text("Total").frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.bottom, 6)
        .accessibilityHidden(true)
    }

    private func lapRow(number: Int, split: TimeInterval, total: TimeInterval, color: Color) -> some View {
        HStack {
            Text("Lap \(number)").frame(maxWidth: .infinity, alignment: .leading)
            Text(TimeFormat.clock(split, fractional: true)).frame(maxWidth: .infinity, alignment: .trailing)
            Text(TimeFormat.clock(total, fractional: true)).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .monospacedDigit()
        .foregroundStyle(color)
        .padding(.vertical, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Lap \(number), split \(TimeFormat.spoken(split)), total \(TimeFormat.spoken(total))"))
    }
}

/// Program schedule: every flattened segment, with done / current / upcoming state.
private struct SegmentsList: View {
    let program: Program
    let run: TimerRun?

    var body: some View {
        let segments = program.flattened().filter { $0.segment.duration > 0 }
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Segments").font(.headline)
                Spacer()
                Text(TimeFormat.short(program.totalDuration))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.bottom, 8)
            TimelineView(TimerFace.schedule(for: run, now: .now)) { context in
                let current = currentIndex(at: context.date)
                ForEach(segments, id: \.index) { flat in
                    row(flat, current: current)
                }
            }
        }
        .timerCardBackground()
    }

    /// Index of the running segment; `Int.max` once the run is over (all done), nil when idle.
    private func currentIndex(at date: Date) -> Int? {
        guard let run else { return nil }
        let snapshot = run.snapshot(at: date)
        switch snapshot.position {
        case .running(let flat, _, _): return flat.index
        case .overtime, .finished: return Int.max
        case .countIn, .stopwatch: return run.isEnded ? Int.max : -1
        }
    }

    private func row(_ flat: FlatSegment, current: Int?) -> some View {
        let isCurrent = current == flat.index
        let isDone = current.map { flat.index < $0 } ?? false
        let color = Color(hex: flat.segment.colorHex)
        return HStack(spacing: 12) {
            Image(systemName: isDone ? "checkmark.circle.fill" : (isCurrent ? "play.circle.fill" : "circle"))
                .foregroundStyle(color)
                .symbolRenderingMode(.hierarchical)
            Text(flat.segment.name)
                .fontWeight(isCurrent ? .bold : .regular)
            Spacer()
            Text(TimeFormat.clock(flat.segment.duration))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .background(isCurrent ? Color.primary.opacity(0.06) : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .leading) {
            if isCurrent {
                Capsule().fill(color).frame(width: 3).padding(.vertical, 6)
            }
        }
        .opacity(isDone ? 0.55 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(flat.segment.name), \(TimeFormat.spoken(flat.segment.duration))"))
        .accessibilityValue(Text(isCurrent ? "Current" : (isDone ? "Done" : "Upcoming")))
    }
}

extension View {
    /// Rounded card background used across the app.
    func timerCardBackground() -> some View {
        padding()
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}
