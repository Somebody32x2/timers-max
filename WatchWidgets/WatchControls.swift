import AppIntents
import SwiftUI
import WidgetKit

/// Control configuration: which preset the button starts.
struct WatchSelectPresetControlIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Preset"
    static let description: IntentDescription? = IntentDescription("Choose the preset this control starts.")
    static let isDiscoverable = false

    @Parameter(title: "Preset")
    var preset: WatchPresetEntity?
}

/// Opens the watch app and starts a preset there.
struct WatchStartPresetControl: ControlWidget {
    static let kind = "WatchStartPresetControl"

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: Self.kind, intent: WatchSelectPresetControlIntent.self) { configuration in
            let preset = configuration.preset ?? WatchPresetEntity.fallback
            ControlWidgetButton(action: preset.map(WatchStartPresetIntent.init(preset:)) ?? WatchStartPresetIntent()) {
                Label(preset?.name ?? String(localized: "Start Preset"), systemImage: preset?.symbol ?? "timer")
            }
        }
        .displayName("Start Preset")
        .description("Starts a timer preset.")
    }
}

/// Opens the watch app and starts the stopwatch there.
struct WatchStartStopwatchControl: ControlWidget {
    static let kind = "WatchStartStopwatchControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: WatchStartStopwatchIntent()) {
                Label("Start Stopwatch", systemImage: "stopwatch")
            }
        }
        .displayName("Start Stopwatch")
        .description("Starts a stopwatch.")
    }
}
