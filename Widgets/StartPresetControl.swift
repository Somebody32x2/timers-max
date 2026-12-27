import AppIntents
import SwiftUI
import WidgetKit

/// Control configuration: which preset the Control Center button starts.
struct SelectPresetControlIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Preset"
    static let description: IntentDescription? = IntentDescription("Choose the preset this control starts.")
    static let isDiscoverable = false

    @Parameter(title: "Preset")
    var preset: PresetEntity?

    /// The configured preset, else Tea (or the first preset).
    var resolvedPreset: PresetEntity? { preset ?? PresetEntity.fallback }
}

/// Control Center / Lock Screen / Action button control that starts a preset.
struct StartPresetControl: ControlWidget {
    static let kind = "StartPresetControl"

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: Self.kind, intent: SelectPresetControlIntent.self) { configuration in
            let preset = configuration.resolvedPreset
            ControlWidgetButton(action: preset.map(StartPresetIntent.init(preset:)) ?? StartPresetIntent()) {
                Label(preset?.name ?? String(localized: "Start Preset"), systemImage: preset?.symbol ?? "timer")
            }
        }
        .displayName("Start Preset")
        .description("Starts a timer preset.")
    }
}
