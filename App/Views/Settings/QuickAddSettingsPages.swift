import SwiftUI
import TimerKit

/// Default amounts of the buttons that extend a running timer.
struct QuickAddSettingsPage: View {
    @Environment(TimerService.self) private var service

    var body: some View {
        @Bindable var service = service
        Form {
            Section {
                QuickAddChoicesPicker(selection: $service.settings.quickAddAmounts)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Quick add buttons extend a running timer by the chosen amount.")
                    Text("Choose up to \(QuickAdd.maxCount) amounts. Timers can override them in their own settings.")
                }
            }
        }
        .settingsPage("Quick Add Buttons")
    }
}

/// Default amounts of the buttons that change a countdown's length before it starts.
struct StartTimeSettingsPage: View {
    @Environment(TimerService.self) private var service

    var body: some View {
        @Bindable var service = service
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
        .settingsPage("Start Time Buttons")
    }
}
