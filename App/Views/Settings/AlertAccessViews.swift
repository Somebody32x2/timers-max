import SwiftUI
import TimerKit

extension AlertAccess {
    /// Short state for a settings row.
    var title: String {
        switch level {
        case .full, .alarmsOnly: String(localized: "System alarms")
        case .notificationsOnly: String(localized: "Notifications only")
        case .notRequested: String(localized: "Not asked yet")
        case .none: String(localized: "Not allowed")
        }
    }

    var symbol: String {
        switch level {
        case .full, .alarmsOnly: "alarm.fill"
        case .notificationsOnly: "bell.fill"
        case .notRequested: "questionmark.circle"
        case .none: "xmark.octagon.fill"
        }
    }

    var color: Color {
        switch level {
        case .full, .alarmsOnly: .green
        case .notificationsOnly: .orange
        case .notRequested: .secondary
        case .none: .red
        }
    }

    /// What the state means for timers while the app is closed.
    var meaning: String {
        switch level {
        case .full:
            String(localized: "Timers ring even when the app is closed or your phone is silenced.")
        case .alarmsOnly:
            String(localized: "Timers ring at zero even when the app is closed. Alerts before and after zero need notifications, which are not allowed.")
        case .notificationsOnly:
            String(localized: "With the app closed, timers alert you with a notification. Its sound is short and silent mode mutes it.")
        case .notRequested:
            String(localized: "Timers can alert you with the app closed once you allow it.")
        case .none:
            String(localized: "Timers cannot alert you with the app closed. They only ring while the app is open.")
        }
    }
}

/// The state in words with its symbol; only the symbol is coloured.
struct AlertAccessLabel: View {
    let access: AlertAccess

    var body: some View {
        Label {
            Text(access.title)
        } icon: {
            Image(systemName: access.symbol)
                .foregroundStyle(access.color)
                .accessibilityHidden(true)
        }
    }
}

extension View {
    /// Reads the alert access on appear, when the app becomes active and when "System Alarms" changes.
    func readsAlertAccess(into access: Binding<AlertAccess?>) -> some View {
        modifier(AlertAccessReader(access: access))
    }
}

private struct AlertAccessReader: ViewModifier {
    @Binding var access: AlertAccess?
    @Environment(TimerService.self) private var service
    @Environment(\.scenePhase) private var scenePhase

    private struct Trigger: Equatable {
        var isActive: Bool
        var useAlarmKit: Bool
    }

    func body(content: Content) -> some View {
        content
            .task(id: Trigger(isActive: scenePhase == .active, useAlarmKit: service.settings.useAlarmKit)) {
                let current = await AlertPermissions.currentAccess()
                if !Task.isCancelled { access = current }
            }
    }
}
