import SwiftUI
import TimerKit

/// How timers without ring settings of their own ring at zero and after.
struct RingingSettingsPage: View {
    @Environment(TimerService.self) private var service

    var body: some View {
        let ring = ringDefault
        Form {
            Section("Timers that end at zero") {
                RingDurationRow(title: "Ring for", selection: ring.duration(\.ring),
                                identifier: AccessibilityID.settingsRingAtZero)
            }
            Section("Timers that keep counting after zero") {
                RingDurationRow(title: "Ring for", selection: ring.duration(\.overtimeRing),
                                identifier: AccessibilityID.settingsRingOvertime)
                RingReminderRows(reminders: ring.reminders)
            }
            Section("Interval programs") {
                RingDurationRow(title: "At each change", selection: ring.segmentRing, noneLabel: "Short sound")
            }
            Section {
                Toggle("Rising volume", isOn: ring.risingVolume)
                Toggle("Vibration only", isOn: ring.vibrationOnly)
            } header: {
                Text("All timers")
            } footer: {
                footer(ring.wrappedValue)
            }
        }
        .settingsPage("Ringing and Reminders", startsWithHeader: true)
    }

    private var ringDefault: Binding<RingSettings> {
        Binding(
            get: { service.settings.ringDefault ?? .legacy(AlertConfig()) },
            set: { service.settings.ringDefault = $0 }
        )
    }

    private func footer(_ ring: RingSettings) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Timers that end at zero: \(RingText.summary(ring, overcount: false))")
                Text("Timers that keep counting: \(RingText.summary(ring, overcount: true))")
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(AccessibilityID.settingsRingSummary)
            RingSystemNotes(settings: ring, kinds: [false, true])
        }
    }
}
