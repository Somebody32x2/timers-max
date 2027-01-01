import AppIntents
import SwiftUI
import TimerKit
import WidgetKit

/// The presets the widget starts; an empty slot shows its default.
struct WatchStartPresetsConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Presets"
    static let description: IntentDescription? = IntentDescription("Choose the presets this widget starts.")
    static let isDiscoverable = false

    @Parameter(title: "First Preset")
    var first: WatchPresetEntity?

    @Parameter(title: "Second Preset")
    var second: WatchPresetEntity?

    @Parameter(title: "Third Preset")
    var third: WatchPresetEntity?

    var presets: [WatchPresetEntity] {
        zip([first, second, third], ["Tea", "Soft egg", "Tabata"]).compactMap { $0 ?? WatchPresetEntity.named($1) }
    }
}

struct StartPresetsEntry: TimelineEntry, Sendable {
    let date: Date
    let presets: [WatchPresetEntity]
}

struct StartPresetsProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> StartPresetsEntry {
        entry(WatchStartPresetsConfiguration())
    }

    func snapshot(for configuration: WatchStartPresetsConfiguration, in context: Context) async -> StartPresetsEntry {
        entry(configuration)
    }

    func timeline(for configuration: WatchStartPresetsConfiguration,
                  in context: Context) async -> WidgetKit.Timeline<StartPresetsEntry> {
        WidgetKit.Timeline(entries: [entry(configuration)], policy: .never)
    }

    /// Empty: the user chooses the presets on the watch.
    func recommendations() -> [AppIntentRecommendation<WatchStartPresetsConfiguration>] { [] }

    private func entry(_ configuration: WatchStartPresetsConfiguration) -> StartPresetsEntry {
        StartPresetsEntry(date: .now, presets: configuration.presets)
    }
}

/// Presets to start with one tap; the watch app opens and runs them.
struct StartPresetsWidget: Widget {
    static let kind = "StartPresetsWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: Self.kind, intent: WatchStartPresetsConfiguration.self,
                               provider: StartPresetsProvider()) { entry in
            StartPresetsWidgetView(entry: entry)
        }
        .configurationDisplayName("Start a Preset")
        .description("Start a preset with one tap.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}

private struct StartPresetsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: StartPresetsEntry

    var body: some View {
        StartPresetsView(family: family, presets: entry.presets)
            .containerBackground(for: .widget) { Color.clear }
    }
}

/// One family of the widget. Takes the family as a value, so the app's debug gallery can draw it.
struct StartPresetsView: View {
    let family: WidgetFamily
    let presets: [WatchPresetEntity]

    var body: some View {
        if family == .accessoryCircular {
            if let preset = presets.first {
                circular(preset)
            }
        } else {
            // At large text sizes the names go before the icons do.
            ViewThatFits(in: .vertical) {
                row(showsNames: true)
                row(showsNames: false)
            }
            .widgetURL(URL(string: "timers://library"))
        }
    }

    private func circular(_ preset: WatchPresetEntity) -> some View {
        Button(intent: WatchStartPresetIntent(preset: preset)) {
            ZStack {
                AccessoryWidgetBackground()
                icon(preset, size: 22)
            }
            .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Start \(preset.name)"))
        // A watch face may not run buttons: its tap opens the app with this, which starts the same.
        .widgetURL(URL(string: "timers://preset")?.appending(path: preset.id))
    }

    private func row(showsNames: Bool) -> some View {
        HStack(alignment: .top, spacing: 4) {
            // By position: the same preset may be chosen twice.
            ForEach(presets.indices, id: \.self) { index in
                let preset = presets[index]
                Button(intent: WatchStartPresetIntent(preset: preset)) {
                    VStack(spacing: 2) {
                        icon(preset, size: 17)
                            .frame(width: 38, height: 38)
                            .background(Color(hex: preset.colorHex).opacity(0.25), in: Circle())
                        if showsNames {
                            Text(preset.name)
                                .font(.caption2)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Start \(preset.name)"))
            }
        }
    }

    private func icon(_ preset: WatchPresetEntity, size: CGFloat) -> some View {
        Image(systemName: preset.symbol)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(Color(hex: preset.colorHex))
            .widgetAccentable()
    }
}
