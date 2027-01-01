import SwiftUI

/// Version and what the app does.
struct AboutSettingsPage: View {
    var body: some View {
        Form {
            Section {
                LabeledContent("Version", value: Self.version)
                    .accessibilityElement(children: .combine)
            } footer: {
                Text("Timers runs any number of countdowns, stopwatches, alarms and interval programs side by side.")
            }
        }
        .settingsPage("About")
    }

    /// "1.3 (45)": version and build.
    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }
}
