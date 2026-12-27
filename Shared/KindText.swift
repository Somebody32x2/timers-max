import Foundation
import TimerKit

/// Localized names of timer kinds. `TimerKind.label` stays English: widget snapshots
/// store it to identify the kind.
enum KindText {
    /// The localized name of a timer kind.
    static func label(_ kind: TimerKind) -> String {
        switch kind {
        case .countdown: String(localized: "Countdown")
        case .stopwatch: String(localized: "Stopwatch")
        case .alarm: String(localized: "Alarm")
        case .program: String(localized: "Interval program")
        }
    }

    /// The localized form of a stored English `TimerKind.label`; any other text unchanged.
    static func label(english: String) -> String {
        switch english {
        case "Countdown": String(localized: "Countdown")
        case "Stopwatch": String(localized: "Stopwatch")
        case "Alarm": String(localized: "Alarm")
        case "Interval program": String(localized: "Interval program")
        default: english
        }
    }
}
