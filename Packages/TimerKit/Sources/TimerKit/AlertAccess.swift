/// What the system lets the app do to alert, and the one step that improves it.
public struct AlertAccess: Hashable, Sendable {
    /// AlarmKit alarms: missing on this system, turned off in the app's settings, or its authorization.
    public enum Alarms: String, Sendable, CaseIterable { case unavailable, turnedOff, notDetermined, denied, authorized }
    /// Local notifications; provisional and ephemeral authorization count as `authorized`.
    public enum Notifications: String, Sendable, CaseIterable { case notDetermined, denied, authorized }
    /// Which mechanisms work. `notRequested`: none yet, but the user can still be asked.
    public enum Level: Sendable { case full, alarmsOnly, notificationsOnly, notRequested, none }
    /// Ask for permission, turn alarms on in the app, or go to the system's Settings.
    public enum Step: Sendable { case ask, turnOnAlarms, openSettings }

    public var alarms: Alarms
    public var notifications: Notifications

    public init(alarms: Alarms, notifications: Notifications) {
        self.alarms = alarms
        self.notifications = notifications
    }

    public var level: Level {
        switch (alarms == .authorized, notifications == .authorized) {
        case (true, true): .full
        case (true, false): .alarmsOnly
        case (false, true): .notificationsOnly
        case (false, false): alarms == .notDetermined || notifications == .notDetermined ? .notRequested : .none
        }
    }

    /// nil when nothing more can be done.
    public var nextStep: Step? {
        switch level {
        case .full: nil
        case .alarmsOnly: notifications == .denied ? .openSettings : .ask
        case .notificationsOnly:
            switch alarms {
            case .turnedOff: .turnOnAlarms
            case .notDetermined: .ask
            case .denied: .openSettings
            case .unavailable, .authorized: nil
            }
        case .notRequested: .ask
        case .none: .openSettings
        }
    }
}
