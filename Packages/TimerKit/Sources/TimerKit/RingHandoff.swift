import Foundation

/// Decides who rings a timer's finish: the system alarm/notification or the open app.
/// The system alarm is only cancelled when the app rings instead or the user acted,
/// so a killed app never loses an alarm.
public struct RingHandoff: Hashable, Sendable {
    public enum Owner: Hashable, Sendable { case system, app }

    public enum Event: Hashable, Sendable {
        case appActive
        /// Background, locked, or about to be killed.
        case appInactive
        case reachedZero, stopped, timeAdded, snoozed, systemRang
    }

    public enum Action: Hashable, Sendable {
        /// (Re)schedule the system alarm at the fire date.
        case scheduleSystemAlarm
        case cancelSystemAlarm
        case ringInApp
        case stopRingInApp
        /// Hand a ringing alarm back: schedule it to fire immediately.
        case ringSystemNow
        case clearDelivered
    }

    public private(set) var appActive: Bool
    /// Who is ringing; nil before zero and after the ringing was stopped.
    public private(set) var ringing: Owner?

    public init(appActive: Bool) {
        self.appActive = appActive
    }

    /// Applies `event` and returns what to do, in order. Before zero the system alarm
    /// stays scheduled whether or not the app is active.
    public mutating func handle(_ event: Event) -> [Action] {
        switch event {
        case .appActive:
            appActive = true
            // The system is ringing: the app takes over. Otherwise just tidy up.
            if ringing == .system { return takeOver() }
            return [.clearDelivered]

        case .appInactive:
            appActive = false
            // The app can't keep ringing: hand the alarm back to the system.
            guard ringing == .app else { return [] }
            ringing = .system
            return [.stopRingInApp, .ringSystemNow]

        case .reachedZero:
            // Already ringing (the system was first): don't start twice.
            guard ringing == nil else { return [] }
            // Active: the app rings instead of the system. Inactive: the system rings.
            if appActive { return takeOver() }
            ringing = .system
            return []

        case .systemRang:
            guard appActive else {
                ringing = .system
                return []
            }
            // A cancel that came too late: silence the system, the app is already ringing.
            if ringing == .app { return [.cancelSystemAlarm, .clearDelivered] }
            // The app was too slow: take over.
            return takeOver()

        case .stopped:
            // Stop whichever rings, and drop the scheduled alarm.
            let stop: [Action] = ringing == .app ? [.stopRingInApp] : []
            ringing = nil
            return stop + [.cancelSystemAlarm, .clearDelivered]

        case .timeAdded, .snoozed:
            // Stop ringing and schedule the system alarm for the new fire date.
            let stop: [Action] = switch ringing {
            case .app?: [.stopRingInApp]
            case .system?: [.cancelSystemAlarm]
            case nil: []
            }
            ringing = nil
            return stop + [.scheduleSystemAlarm]
        }
    }

    private mutating func takeOver() -> [Action] {
        ringing = .app
        return [.cancelSystemAlarm, .ringInApp, .clearDelivered]
    }
}
