import SwiftUI
import TimerKit

/// Default sound, speech and the general vibration switch.
struct SoundsSettingsPage: View {
    @Environment(TimerService.self) private var service

    var body: some View {
        @Bindable var service = service
        let settings = service.settings
        Form {
            Section {
                NavigationLink {
                    SoundPickerView(selection: $service.settings.defaultSound)
                        .navigationBarTitleDisplayMode(.inline)
                } label: {
                    LabeledContent("Default Sound", value: SoundPickerView.displayName(settings.defaultSound))
                }
                .accessibilityIdentifier(AccessibilityID.settingsDefaultSound)
            }

            Section {
                Toggle("Speak Announcements", isOn: $service.settings.speakAnnouncements)
                    .accessibilityIdentifier(AccessibilityID.settingsSpeak)
            } footer: {
                Text("While the app is open: names of finished timers and of segments, time left, cues and reminders. Each timer can turn its own off.")
            }

            Section {
                Picker("Last Seconds", selection: $service.settings.countdownVoice) {
                    Text("Beeps").tag(CountdownVoice.beep)
                    Text("Spoken numbers").tag(CountdownVoice.voice)
                    Text("Both").tag(CountdownVoice.both)
                }
                .wrappingPickerStyle()
                .accessibilityIdentifier(AccessibilityID.settingsCountdownVoice)
                if settings.countdownVoice != .beep, !settings.speakAnnouncements {
                    SettingHint(text: "Numbers stay beeps until Speak Announcements is on.", button: "Turn On",
                                identifier: AccessibilityID.settingsSpeakTurnOn) {
                        service.settings.speakAnnouncements = true
                    }
                }
            } footer: {
                Text("How the last seconds before zero and the count-in sound.")
            }

            Section {
                Toggle("Vibration", isOn: $service.settings.hapticsEnabled)
                    .accessibilityIdentifier(AccessibilityID.settingsHaptics)
            } footer: {
                Text("For the count-in and alerts of all timers. A ring set to Vibration only always vibrates.")
            }
        }
        .settingsPage("Sounds and Voice")
    }
}
