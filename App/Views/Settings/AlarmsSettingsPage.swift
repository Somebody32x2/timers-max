import SwiftUI
import TimerKit
import UIKit

/// Whether timers can alert with the app closed, the one step that improves it, and the system alarms switch.
struct AlarmsSettingsPage: View {
    @Environment(TimerService.self) private var service
    @Environment(\.openURL) private var openURL
    @State private var access: AlertAccess?
    @State private var requesting = false

    var body: some View {
        @Bindable var service = service
        Form {
            Section("With the App Closed") {
                if let access {
                    AlertAccessLabel(access: access)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier(AccessibilityID.settingsAccessState)
                    Text(access.meaning)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if let step = access.nextStep { stepRows(step, access: access) }
                } else {
                    ProgressView()
                }
            }

            Section {
                Toggle("System Alarms", isOn: $service.settings.useAlarmKit)
                    .disabled(access?.alarms == .unavailable)
                    .accessibilityIdentifier(AccessibilityID.settingsUseAlarmKit)
            } footer: {
                if access?.alarms == .unavailable {
                    Text("System alarms need iOS 26.1 or later. Until then, timers use notifications.")
                } else {
                    Text("System alarms ring even when the app is closed or your phone is silenced. When this is off, timers use notifications.")
                }
            }
        }
        .settingsPage("Alarm Permission", startsWithHeader: true)
        .readsAlertAccess(into: $access)
    }

    @ViewBuilder private func stepRows(_ step: AlertAccess.Step, access: AlertAccess) -> some View {
        switch step {
        case .ask:
            Button("Allow Alerts", systemImage: "checkmark.shield", action: requestPermission)
                .disabled(requesting)
                .accessibilityIdentifier(AccessibilityID.settingsAccessStep)
        case .turnOnAlarms:
            Button("Turn On System Alarms", systemImage: "alarm") { service.settings.useAlarmKit = true }
                .accessibilityIdentifier(AccessibilityID.settingsAccessStep)
        case .openSettings:
            Text(switchesToTurnOn(access))
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button("Open iPhone Settings", systemImage: "gear") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .accessibilityIdentifier(AccessibilityID.settingsAccessStep)
        }
    }

    private func switchesToTurnOn(_ access: AlertAccess) -> String {
        switch (access.alarms == .denied, access.notifications == .denied) {
        case (true, true):
            String(localized: "In iPhone Settings, turn on the switch for alarms, then tap Notifications and turn on Allow Notifications.")
        case (true, false):
            String(localized: "In iPhone Settings, turn on the switch for alarms.")
        default:
            String(localized: "In iPhone Settings, tap Notifications and turn on Allow Notifications.")
        }
    }

    private func requestPermission() {
        requesting = true
        Task {
            access = await AlertPermissions.request()
            SystemServices.permissionsRequested(service)
            requesting = false
        }
    }
}
