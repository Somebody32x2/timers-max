import AlarmKit
import Foundation
import TimerKit
import UserNotifications

/// Which system mechanism can alert the user while the app is not in the foreground.
@MainActor
enum AlertPermissions {
    /// AlarmKit is used from iOS 26.1 on (the system-provided stop button presentation).
    static var isAlarmKitAvailable: Bool {
        if #available(iOS 26.1, *) { return true }
        return false
    }

    /// Whether finish alerts should go through AlarmKit with these settings.
    static func usesAlarmKit(settings: AppSettings) -> Bool {
        isAlarmKitAvailable && settings.useAlarmKit && AlarmManager.shared.authorizationState == .authorized
    }

    /// What is allowed now; under `-uitest` the value of `-access`, when given.
    static func currentAccess() async -> AlertAccess {
        if AppGroup.isUITesting, let access = launchAccess { return access }
        return AlertAccess(alarms: alarmAccess, notifications: await notificationAccess())
    }

    /// Asks for AlarmKit (when enabled in settings) and notification permission,
    /// prompting only for what is still undetermined. Never prompts under `-uitest`.
    static func request() async -> AlertAccess {
        guard !AppGroup.isUITesting else { return await currentAccess() }
        if alarmAccess == .notDetermined {
            await requestAlarmKit()
        }
        // Notifications also carry the intermediate alerts when AlarmKit handles the finish.
        if await notificationAccess() == .notDetermined {
            await requestNotifications()
        }
        return await currentAccess()
    }

    /// AlarmKit authorization, or why it does not apply.
    private static var alarmAccess: AlertAccess.Alarms {
        guard isAlarmKitAvailable else { return .unavailable }
        guard TimerService.shared.settings.useAlarmKit else { return .turnedOff }
        return switch AlarmManager.shared.authorizationState {
        case .notDetermined: .notDetermined
        case .denied: .denied
        case .authorized: .authorized
        @unknown default: .notDetermined
        }
    }

    /// `-access <alarms>,<notifications>`, with the raw values of `AlertAccess`.
    private static var launchAccess: AlertAccess? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-access"), flag + 1 < arguments.endIndex else { return nil }
        let values = arguments[flag + 1].split(separator: ",").map(String.init)
        guard values.count == 2,
              let alarms = AlertAccess.Alarms(rawValue: values[0]),
              let notifications = AlertAccess.Notifications(rawValue: values[1]) else { return nil }
        return AlertAccess(alarms: alarms, notifications: notifications)
    }

    nonisolated static func notificationAccess() async -> AlertAccess.Notifications {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: .authorized
        case .denied: .denied
        case .notDetermined: .notDetermined
        @unknown default: .notDetermined
        }
    }

    private nonisolated static func requestNotifications() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }

    private nonisolated static func requestAlarmKit() async {
        _ = try? await AlarmManager.shared.requestAuthorization()
    }
}
