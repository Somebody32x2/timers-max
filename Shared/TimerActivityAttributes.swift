import ActivityKit
import Foundation

/// Live Activity for one running timer or interval program.
struct TimerActivityAttributes: ActivityAttributes {
    typealias ContentState = TimerDisplayState

    var timerID: UUID
    var name: String
    var symbol: String
    var colorHex: String
    /// Whether the timer can be paused (clock alarms cannot).
    var canPause: Bool
    /// Whether "+1 min" applies (not for stopwatches).
    var canAddTime: Bool
    /// "+N" buttons (seconds) shown on the activity; at most 2 are used there.
    var quickAdd: [TimeInterval]
}
