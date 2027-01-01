import AppIntents
import SwiftUI

/// What to say to Siri, and the way to the app's shortcuts.
struct SiriSettingsPage: View {
    @Environment(TimerService.self) private var service

    var body: some View {
        let timer = service.allItems().first?.name
        Form {
            Section("Start") {
                if let timer {
                    phrase("“Start \(timer) in Timers Max”", symbol: "play.fill")
                }
                phrase("“Start a \(PresetText.localizedName("Tabata")) in Timers Max”", symbol: "square.grid.2x2")
                phrase("“Start the stopwatch in Timers Max”", symbol: "stopwatch")
            }

            Section {
                phrase("“How long is left in Timers Max?”", symbol: "hourglass")
                phrase("“Pause the timer in Timers Max”", symbol: "pause.fill")
                phrase("“Add a minute in Timers Max”", symbol: "plus.circle")
                phrase("“Lap the stopwatch in Timers Max”", symbol: "flag")
            } header: {
                Text("While a timer runs")
            }

            Section {
                ShortcutsLink()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            } footer: {
                Text("Add widgets from the Home Screen, and buttons for your timers in Control Center.")
            }
        }
        .accessibilityIdentifier(AccessibilityID.settingsSiriPage)
        .settingsPage("Siri and Shortcuts", startsWithHeader: true)
    }

    private func phrase(_ text: LocalizedStringKey, symbol: String) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: symbol)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}
