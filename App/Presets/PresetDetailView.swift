import SwiftUI
import TimerKit

/// Sheet showing a preset's settings and segment breakdown, with "Add to board" and "Start now".
struct PresetDetailView: View {
    let preset: TimerDefinition
    @Environment(TimerService.self) private var service
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric private var headerIcon: CGFloat = 56

    var body: some View {
        let color = Color(hex: preset.colorHex)
        let segments = program?.flattened() ?? []
        let buttons = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(spacing: 12))
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: preset.symbol)
                            .font(.title.weight(.semibold))
                            .foregroundStyle(color)
                            .frame(width: headerIcon, height: headerIcon)
                            .background(color.opacity(0.18), in: .rect(cornerRadius: 14))
                            .accessibilityHidden(true)
                        Text(preset.name)
                            .font(.title2.weight(.bold))
                        Text(PresetInfo.summary(preset))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if !preset.notes.isEmpty {
                            Text(preset.notes)
                                .font(.callout)
                                .multilineTextAlignment(.center)
                        }
                        if !segments.isEmpty {
                            PresetProgramStrip(segments: segments)
                                .padding(.top, 4)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .accessibilityElement(children: .combine)
                }

                Section("Settings") {
                    LabeledContent("Count-in") {
                        if let countIn = preset.countIn {
                            Text(countIn.seconds == 0 ? String(localized: "Off") : TimeFormat.spoken(TimeInterval(countIn.seconds)))
                        } else {
                            Text("App default")
                        }
                    }
                    LabeledContent("Overcount") {
                        Text(preset.overcount ? String(localized: "On") : String(localized: "Off"))
                    }
                    if let program {
                        LabeledContent("Total") {
                            Text(verbatim: TimeFormat.clock(program.totalDuration))
                                .monospacedDigit()
                                .accessibilityLabel(Text(TimeFormat.spoken(program.totalDuration)))
                        }
                    }
                }

                if !segments.isEmpty {
                    Section {
                        ForEach(segments, id: \.index) { PresetSegmentRow(flat: $0) }
                    } header: {
                        Text("Segments")
                    } footer: {
                        Text("\(segments.count) segments in order, repeats expanded.")
                    }
                }
            }
            .navigationTitle(preset.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                buttons {
                    Button {
                        service.create(preset.duplicated(name: preset.name))
                        dismiss()
                    } label: {
                        Label("Add to board", systemImage: "plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Button {
                        service.startPreset(preset)
                        dismiss()
                    } label: {
                        Label("Start now", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(color)
                }
                .controlSize(.large)
                .padding()
                .background(.bar)
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var program: Program? {
        if case .program(let program) = preset.kind { return program }
        return nil
    }
}

/// Proportional colored strip of a program's segments (decorative; the list carries the details).
private struct PresetProgramStrip: View {
    let segments: [FlatSegment]

    var body: some View {
        let total = max(1, segments.reduce(0) { $0 + $1.segment.duration })
        GeometryReader { proxy in
            let spacing: CGFloat = segments.count > 40 ? 0 : 1
            let usable = max(0, proxy.size.width - spacing * CGFloat(segments.count - 1))
            HStack(spacing: spacing) {
                ForEach(segments, id: \.index) { flat in
                    Color(hex: flat.segment.colorHex)
                        .frame(width: usable * CGFloat(flat.segment.duration / total))
                }
            }
        }
        .frame(height: 10)
        .clipShape(.capsule)
        .accessibilityHidden(true)
    }
}

private struct PresetSegmentRow: View {
    let flat: FlatSegment
    @ScaledMetric private var swatch: CGFloat = 12

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color(hex: flat.segment.colorHex))
                .frame(width: swatch, height: swatch)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(flat.segment.name)
                    .font(.body)
                Text("Starts at \(TimeFormat.clock(flat.start))\(roundText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .accessibilityLabel(Text("Starts at \(TimeFormat.spoken(flat.start))\(roundText)"))
            }
            Spacer(minLength: 8)
            Text(verbatim: TimeFormat.clock(flat.segment.duration))
                .monospacedDigit()
                .accessibilityLabel(Text(TimeFormat.spoken(flat.segment.duration)))
        }
        .accessibilityElement(children: .combine)
    }

    /// " · Round 2" (or " · Round 1.3" inside nested repeats).
    private var roundText: String {
        var path = flat.repeatPath.map { String($0 + 1) }
        if flat.round > 0 { path.insert(String(flat.round + 1), at: 0) }
        guard !path.isEmpty else { return "" }
        return " · " + String(localized: "Round \(path.joined(separator: "."))")
    }
}
