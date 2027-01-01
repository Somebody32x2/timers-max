import AppIntents
import SwiftUI
import WidgetKit

/// Widget configuration: which preset the Lock Screen variant starts (and which
/// one leads the Home Screen grid).
struct SelectPresetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Preset"
    static let description: IntentDescription? = IntentDescription("Choose the preset this widget starts.")
    static let isDiscoverable = false

    @Parameter(title: "Preset")
    var preset: PresetEntity?
}

struct PresetsEntry: TimelineEntry, Sendable {
    let date: Date
    /// Presets in display order (the configured one first).
    let presets: [WidgetSnapshot.Preset]
    let selected: WidgetSnapshot.Preset?
}

struct PresetsProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> PresetsEntry {
        entry(for: nil)
    }

    func snapshot(for configuration: SelectPresetIntent, in context: Context) async -> PresetsEntry {
        entry(for: configuration.preset)
    }

    func timeline(for configuration: SelectPresetIntent, in context: Context) async -> WidgetKit.Timeline<PresetsEntry> {
        WidgetKit.Timeline(entries: [entry(for: configuration.preset)], policy: .never)
    }

    private func entry(for preset: PresetEntity?) -> PresetsEntry {
        let all = WidgetSnapshot.read().presets
        let selectedID = preset?.id ?? PresetEntity.fallback?.id
        let selected = all.first { $0.id == selectedID } ?? all.first
        let ordered = selected.map { first in [first] + all.filter { $0.id != first.id } } ?? all
        return PresetsEntry(date: .now, presets: ordered, selected: selected)
    }
}

struct PresetsWidget: Widget {
    static let kind = "PresetsWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: Self.kind, intent: SelectPresetIntent.self, provider: PresetsProvider()) { entry in
            PresetsWidgetView(entry: entry)
        }
        .configurationDisplayName("Quick Start")
        .description("Start a preset with one tap.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular])
    }
}

struct PresetsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PresetsEntry

    var body: some View {
        PresetsFamilyView(entry: entry, family: family)
    }
}

/// The widget at a given size.
struct PresetsFamilyView: View {
    let entry: PresetsEntry
    let family: WidgetFamily

    var body: some View {
        content
            // The sizes are fixed: beyond this the tiles would be cut off.
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryCircular:
            AccessoryCircularPresetView(preset: entry.selected)
                .containerBackground(for: .widget) { Color.clear }
        case .accessoryRectangular:
            AccessoryRectangularPresetView(preset: entry.selected)
                .containerBackground(for: .widget) { Color.clear }
        case .systemLarge:
            PresetGrid(presets: Array(entry.presets.prefix(8)), columns: 2, showsHeader: true)
                .containerBackground(.background, for: .widget)
        case .systemMedium:
            PresetGrid(presets: Array(entry.presets.prefix(4)), columns: 2, showsHeader: false)
                .containerBackground(.background, for: .widget)
        default:
            PresetGrid(presets: Array(entry.presets.prefix(2)), columns: 1, showsHeader: false)
                .containerBackground(.background, for: .widget)
        }
    }
}

private extension WidgetSnapshot.Preset {
    var tint: Color { Color(hex: colorHex) }
    var intent: StartPresetIntent { StartPresetIntent(preset: PresetEntity(self)) }
}

struct PresetGrid: View {
    let presets: [WidgetSnapshot.Preset]
    let columns: Int
    let showsHeader: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsHeader {
                Label("Quick Start", systemImage: "bolt.fill")
                    .font(.headline)
                    .widgetAccentable()
            }
            if presets.isEmpty {
                Text("No presets")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let gridRows = rows
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(gridRows.indices, id: \.self) { index in
                        let row = gridRows[index]
                        GridRow {
                            ForEach(row) { preset in
                                PresetTile(preset: preset, compact: columns == 1)
                            }
                            if row.count < columns {
                                Color.clear
                            }
                        }
                    }
                }
            }
        }
    }

    private var rows: [[WidgetSnapshot.Preset]] {
        stride(from: 0, to: presets.count, by: columns).map { start in
            Array(presets[start..<min(start + columns, presets.count)])
        }
    }
}

struct PresetTile: View {
    let preset: WidgetSnapshot.Preset
    let compact: Bool

    var body: some View {
        Button(intent: preset.intent) {
            HStack(spacing: 8) {
                Image(systemName: preset.symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(preset.tint)
                    .widgetAccentable()
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(preset.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(preset.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Spacer(minLength: 0)
                if !compact {
                    Image(systemName: "play.fill")
                        .font(.caption)
                        .foregroundStyle(preset.tint)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(preset.tint.opacity(0.18)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Start \(preset.title)"))
        .accessibilityHint(Text(preset.summary))
    }
}

struct AccessoryCircularPresetView: View {
    let preset: WidgetSnapshot.Preset?

    var body: some View {
        if let preset {
            Button(intent: preset.intent) {
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 1) {
                        Image(systemName: preset.symbol)
                            .font(.title3)
                            .widgetAccentable()
                        Text(preset.summary)
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    .padding(4)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Start \(preset.title)"))
        } else {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "timer")
                    .font(.title3)
                    .accessibilityLabel(Text("No presets"))
            }
        }
    }
}

struct AccessoryRectangularPresetView: View {
    let preset: WidgetSnapshot.Preset?

    var body: some View {
        if let preset {
            Button(intent: preset.intent) {
                HStack(spacing: 6) {
                    Image(systemName: preset.symbol)
                        .font(.title3)
                        .widgetAccentable()
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Start")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(preset.title)
                            .font(.headline)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text(preset.summary)
                            .font(.caption)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Start \(preset.title)"))
        } else {
            Label("No presets", systemImage: "timer")
        }
    }
}
