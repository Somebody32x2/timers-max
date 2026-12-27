import SwiftUI
import TimerKit
import UIKit

/// App settings, bound to `TimerService.settings` (saved on every change).
struct SettingsView: View {
    @Environment(TimerService.self) private var service
    @Environment(\.openURL) private var openURL
    @State private var alarmStatus: AlertPermissions.Status?
    @State private var requesting = false
    @ScaledMetric(relativeTo: .largeTitle) private var fontPreviewSize: CGFloat = 44

    var body: some View {
        @Bindable var service = service
        NavigationStack {
            Form {
                Section {
                    Stepper(value: $service.settings.defaultCountIn.seconds, in: 0...60) {
                        LabeledContent("Count-in", value: String(localized: "\(service.settings.defaultCountIn.seconds) s"))
                    }
                    if service.settings.defaultCountIn.seconds > 0 {
                        Toggle("Tick Sound", isOn: $service.settings.defaultCountIn.sound)
                        Toggle("Haptic", isOn: $service.settings.defaultCountIn.haptic)
                        Toggle("Spoken Countdown", isOn: $service.settings.defaultCountIn.spoken)
                    }
                    Picker("Countdown", selection: $service.settings.countdownVoice) {
                        Text("Beep").tag(CountdownVoice.beep)
                        Text("Voice").tag(CountdownVoice.voice)
                        Text("Both").tag(CountdownVoice.both)
                    }
                } header: {
                    Text("Default Count-in")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Used by timers set to the default count-in.")
                        Text("Countdown sets how count-ins and final seconds sound. Voice needs Speak Announcements.")
                    }
                }

                Section("Sound") {
                    NavigationLink {
                        SoundPickerView(selection: $service.settings.defaultSound)
                    } label: {
                        LabeledContent("Default Sound", value: SoundPickerView.displayName(service.settings.defaultSound))
                    }
                }

                RingSettingsSection(
                    settings: Binding(
                        get: { service.settings.ringDefault ?? .legacy(AlertConfig()) },
                        set: { service.settings.ringDefault = $0 }
                    ),
                    overcount: nil,
                    isProgram: true
                )

                Section("Board") {
                    Picker("Layout", selection: $service.settings.boardLayout) {
                        Label("Grid", systemImage: "square.grid.2x2").tag(AppSettings.BoardLayout.grid)
                        Label("List", systemImage: "list.bullet").tag(AppSettings.BoardLayout.list)
                    }
                }

                Section {
                    Toggle("System Alarms (AlarmKit)", isOn: $service.settings.useAlarmKit)
                    LabeledContent("Permission") {
                        if let alarmStatus {
                            Label(statusText(alarmStatus), systemImage: statusSymbol(alarmStatus))
                                .foregroundStyle(statusColor(alarmStatus))
                        } else {
                            ProgressView()
                        }
                    }
                    if alarmStatus == .notDetermined {
                        Button {
                            requestPermission()
                        } label: {
                            Label("Grant Permission", systemImage: "checkmark.shield")
                        }
                        .disabled(requesting)
                    } else if alarmStatus == .denied {
                        Button {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        } label: {
                            Label("Open Settings", systemImage: "gear")
                        }
                    }
                    Toggle("Speak Announcements", isOn: $service.settings.speakAnnouncements)
                    Toggle("Haptics", isOn: $service.settings.hapticsEnabled)
                } header: {
                    Text("Alerts")
                } footer: {
                    Text("System alarms ring even when the app is closed or your phone is silenced. Without them, Timers uses time-sensitive notifications.")
                }

                Section {
                    Picker("Timer Font", selection: $service.settings.timerFontStyle) {
                        ForEach(TimerFontStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .accessibilityIdentifier(AccessibilityID.settingsTimerFont)
                    Text(verbatim: "12:34")
                        .timerDigits(service.settings.timerFontStyle, size: fontPreviewSize)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(Text("Preview of \(service.settings.timerFontStyle.title) timer font"))
                    NavigationLink {
                        Form {
                            Section {
                                QuickAddChoicesPicker(selection: $service.settings.quickAddAmounts)
                            } footer: {
                                Text("Choose up to \(QuickAdd.maxCount) amounts. Timers can override them in their own settings.")
                            }
                        }
                        .navigationTitle("Quick Add Buttons")
                    } label: {
                        LabeledContent("Quick Add Buttons",
                                       value: service.settings.quickAddAmounts.map(QuickAdd.label).joined(separator: " "))
                    }
                    .accessibilityIdentifier(AccessibilityID.settingsQuickAdd)
                    NavigationLink {
                        Form {
                            Section {
                                Toggle("Same as Quick Add Buttons", isOn: $service.settings.startQuickAddFollowsQuickAdd)
                                    .accessibilityIdentifier(AccessibilityID.settingsStartQuickAddFollows)
                            } footer: {
                                Text("Start time buttons change a countdown's length before it starts.")
                            }
                            Section {
                                if service.settings.startQuickAddFollowsQuickAdd {
                                    ForEach(service.settings.quickAddAmounts, id: \.self) { amount in
                                        Text(QuickAdd.label(amount))
                                            .monospacedDigit()
                                            .foregroundStyle(.secondary)
                                            .accessibilityLabel(Text(TimeFormat.spoken(amount)))
                                    }
                                } else {
                                    QuickAddChoicesPicker(selection: $service.settings.customStartQuickAddAmounts,
                                                          identifier: AccessibilityID.startQuickAddChoice)
                                }
                            } footer: {
                                if service.settings.startQuickAddFollowsQuickAdd {
                                    Text("Uses your quick add buttons. Turn this off to choose a separate list.")
                                } else {
                                    Text("Choose up to \(QuickAdd.maxCount) amounts. Timers can override them in their own settings.")
                                }
                            }
                        }
                        .navigationTitle("Start Time Buttons")
                    } label: {
                        LabeledContent("Start Time Buttons",
                                       value: service.settings.startQuickAddAmounts.map(QuickAdd.label).joined(separator: " "))
                    }
                    .accessibilityIdentifier(AccessibilityID.settingsStartQuickAdd)
                } header: {
                    Text("Timer Display")
                } footer: {
                    Text("Quick add buttons extend a running timer by the chosen amount. Start time buttons change a countdown's length before it starts.")
                }

                Section {
                    Toggle("Keep Screen On", isOn: $service.settings.keepScreenOn)
                } header: {
                    Text("Display")
                } footer: {
                    Text("Prevents auto-lock while a timer is running.")
                }

                Section("Data") {
                    NavigationLink("Export and Import") { BackupView() }
                }

                Section("About") {
                    LabeledContent("Version", value: version)
                    Text("Timers runs any number of countdowns, stopwatches, alarms and interval programs side by side.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .task { alarmStatus = await AlertPermissions.currentStatus() }
            .onChange(of: service.settings.useAlarmKit) {
                Task { alarmStatus = await AlertPermissions.currentStatus() }
            }
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    private func requestPermission() {
        requesting = true
        Task {
            alarmStatus = await AlertPermissions.request()
            SystemServices.permissionsRequested(service)
            requesting = false
        }
    }

    private func statusText(_ status: AlertPermissions.Status) -> String {
        switch status {
        case .alarmKit: String(localized: "System alarms allowed")
        case .notifications: String(localized: "Notifications only")
        case .denied: String(localized: "Not allowed")
        case .notDetermined: String(localized: "Not requested")
        }
    }

    private func statusSymbol(_ status: AlertPermissions.Status) -> String {
        switch status {
        case .alarmKit: "alarm.fill"
        case .notifications: "bell.fill"
        case .denied: "xmark.octagon.fill"
        case .notDetermined: "questionmark.circle"
        }
    }

    private func statusColor(_ status: AlertPermissions.Status) -> Color {
        switch status {
        case .alarmKit: .green
        case .notifications: .orange
        case .denied: .red
        case .notDetermined: .secondary
        }
    }
}
