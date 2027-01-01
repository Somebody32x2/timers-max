import SwiftUI
import TimerKit

/// First page of the settings: one row per topic with its current value; the controls are one level down.
struct SettingsView: View {
    @Environment(TimerService.self) private var service
    @State private var access: AlertAccess?

    var body: some View {
        NavigationStack {
            Form {
                if access?.level == AlertAccess.Level.none { warningSection }
                timersSection
                displaySection
                aboutSection
            }
            .labeledContentStyle(.wrapping)
            .navigationTitle("Settings")
            .toolbarTitleDisplayMode(.inlineLarge)
            .readsAlertAccess(into: $access)
        }
    }

    private var warningSection: some View {
        Section {
            NavigationLink {
                AlarmsSettingsPage()
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Timers cannot alert you with the app closed")
                        // Alarms may also be switched off here, or missing before iOS 26.1.
                        Text(access?.alarms == .denied ? "Alarms and notifications are not allowed."
                                                       : "Notifications are not allowed.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private var timersSection: some View {
        Section("Timers") {
            NavigationLink {
                CountInSettingsPage()
            } label: {
                LabeledContent("Count-in",
                               value: CountInSettingsPage.valueText(service.settings.defaultCountIn.seconds))
            }
            .accessibilityIdentifier(AccessibilityID.settingsCountIn)
            NavigationLink {
                SoundsSettingsPage()
            } label: {
                LabeledContent("Sounds and Voice", value: SoundPickerView.displayName(service.settings.defaultSound))
            }
            .accessibilityIdentifier(AccessibilityID.settingsSounds)
            NavigationLink {
                RingingSettingsPage()
            } label: {
                LabeledContent("Ringing and Reminders",
                               value: RingText.label((service.settings.ringDefault ?? .legacy(AlertConfig())).ring))
            }
            .accessibilityIdentifier(AccessibilityID.settingsRinging)
            NavigationLink {
                AlarmsSettingsPage()
            } label: {
                LabeledContent("Alarm Permission") {
                    if let access {
                        AlertAccessLabel(access: access)
                    } else {
                        ProgressView()
                    }
                }
            }
            .accessibilityIdentifier(AccessibilityID.settingsAlarms)
        }
    }

    private var displaySection: some View {
        Section("Display and Buttons") {
            NavigationLink {
                DisplaySettingsPage()
            } label: {
                LabeledContent("Timer Display", value: service.settings.timerFontStyle.title)
            }
            .accessibilityIdentifier(AccessibilityID.settingsDisplay)
            NavigationLink {
                QuickAddSettingsPage()
            } label: {
                LabeledContent("Quick Add Buttons") { Self.amounts(service.settings.quickAddAmounts) }
            }
            .accessibilityIdentifier(AccessibilityID.settingsQuickAdd)
            NavigationLink {
                StartTimeSettingsPage()
            } label: {
                LabeledContent("Start Time Buttons") { Self.amounts(service.settings.startQuickAddAmounts) }
            }
            .accessibilityIdentifier(AccessibilityID.settingsStartQuickAdd)
        }
    }

    private var aboutSection: some View {
        Section("Data and About") {
            NavigationLink("Siri and Shortcuts") {
                SiriSettingsPage()
            }
            .accessibilityIdentifier(AccessibilityID.settingsSiri)
            NavigationLink("Export and Import") {
                BackupView()
                    .settingsPage("Export and Import")
            }
            .accessibilityIdentifier(AccessibilityID.settingsData)
            NavigationLink {
                AboutSettingsPage()
            } label: {
                LabeledContent("About", value: AboutSettingsPage.version)
            }
            .accessibilityIdentifier(AccessibilityID.settingsAbout)
        }
    }

    private static func amounts(_ amounts: [TimeInterval]) -> some View {
        Text(amounts.map(QuickAdd.label).joined(separator: " "))
            .accessibilityLabel(Text(amounts.map { TimeFormat.spoken($0) }.formatted(.list(type: .and))))
    }
}
