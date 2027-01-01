import SwiftUI
import TimerKit

/// The count-in of timers without their own.
struct CountInSettingsPage: View {
    @Environment(TimerService.self) private var service

    var body: some View {
        @Bindable var service = service
        let settings = service.settings
        Form {
            Section {
                Stepper(value: $service.settings.defaultCountIn.seconds, in: 0...60) {
                    LabeledContent("Seconds before the start", value: Self.valueText(settings.defaultCountIn.seconds))
                }
                .accessibilityIdentifier(AccessibilityID.settingsCountInSeconds)
            } footer: {
                Text("Counted down before a timer starts. 0 turns the count-in off.")
            }

            Section {
                if settings.defaultCountIn.seconds > 0 {
                    Toggle("Tick Sound", isOn: $service.settings.defaultCountIn.sound)
                        .accessibilityIdentifier(AccessibilityID.settingsCountInTick)
                    if settings.defaultCountIn.sound, settings.defaultCountIn.spoken,
                       settings.speakAnnouncements, settings.countdownVoice == .voice {
                        SettingHint(text: "Ticks are silent while Last Seconds is set to Spoken numbers.",
                                    button: "Use Beeps and Numbers",
                                    identifier: AccessibilityID.settingsTickTurnOn) {
                            service.settings.countdownVoice = .both
                        }
                    }
                    Toggle("Vibrate", isOn: $service.settings.defaultCountIn.haptic)
                        .accessibilityIdentifier(AccessibilityID.settingsCountInHaptic)
                    if settings.defaultCountIn.haptic, !settings.hapticsEnabled {
                        SettingHint(text: "Vibration is off for all timers.", button: "Turn On Vibration",
                                    identifier: AccessibilityID.settingsHapticsTurnOn) {
                            service.settings.hapticsEnabled = true
                        }
                    }
                    Toggle("Say the Numbers", isOn: $service.settings.defaultCountIn.spoken)
                        .accessibilityIdentifier(AccessibilityID.settingsCountInSpoken)
                    if settings.defaultCountIn.spoken { speechHint(settings) }
                }
            } footer: {
                Text("Used by timers without a count-in of their own.")
            }
        }
        .settingsPage("Count-in")
    }

    /// Numbers are spoken only with "Speak Announcements" on and "Last seconds" not set to beeps.
    @ViewBuilder private func speechHint(_ settings: AppSettings) -> some View {
        if !settings.speakAnnouncements {
            SettingHint(text: "Numbers are not spoken while Speak Announcements is off.", button: "Turn On Speech",
                        identifier: AccessibilityID.settingsSpeakTurnOn, action: turnOnSpeech)
        } else if settings.countdownVoice == .beep {
            SettingHint(text: "Numbers are not spoken while Last Seconds is set to Beeps.",
                        button: "Use Beeps and Numbers",
                        identifier: AccessibilityID.settingsSpeakTurnOn, action: turnOnSpeech)
        }
    }

    private func turnOnSpeech() {
        service.settings.speakAnnouncements = true
        if service.settings.countdownVoice == .beep { service.settings.countdownVoice = .both }
    }

    /// "3 s", or "Off" for no count-in.
    static func valueText(_ seconds: Int) -> String {
        seconds > 0 ? String(localized: "\(seconds) s") : String(localized: "Off")
    }
}
