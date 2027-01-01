import Darwin
import Foundation

/// A wall-clock reading paired with a monotonic one, to tell when the device
/// clock was set. Runs store wall-clock dates (they must survive a restart), so
/// a clock set by hand or by the network would otherwise make running timers
/// jump. The monotonic clock keeps counting through sleep and is never set.
public struct ClockAnchor: Codable, Hashable, Sendable {
    public var wall: Date
    /// Seconds since boot, sleep included.
    public var monotonic: TimeInterval
    /// Identifies the boot session; monotonic readings compare only within one.
    public var boot: String

    /// Smaller differences are clock-rate noise, not a clock change.
    public static let tolerance: TimeInterval = 1

    public init(wall: Date, monotonic: TimeInterval, boot: String) {
        self.wall = wall
        self.monotonic = monotonic
        self.boot = boot
    }

    public static func now() -> ClockAnchor {
        let monotonic = TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000
        return ClockAnchor(wall: Date(), monotonic: monotonic, boot: bootSession)
    }

    /// Seconds the wall clock moved beyond the real time that passed since `self`
    /// (positive: set forward). Nil across a restart, where nothing can be compared.
    public func clockChange(to current: ClockAnchor) -> TimeInterval? {
        guard current.boot == boot, current.monotonic >= monotonic else { return nil }
        return current.wall.timeIntervalSince(wall) - (current.monotonic - monotonic)
    }

    /// The kernel's boot session UUID. Without it, the boot time in whole seconds: setting
    /// the clock moves that too, which then reads as a restart (no correction), never as a
    /// false clock change. Failing both, a value unique to this process (no correction).
    static let bootSession: String = {
        var size = 0
        if sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1 {
            var buffer = [CChar](repeating: 0, count: size)
            if sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 {
                return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            }
        }
        var boottime = timeval()
        size = MemoryLayout<timeval>.size
        if sysctlbyname("kern.boottime", &boottime, &size, nil, 0) == 0 {
            return "boottime:\(boottime.tv_sec)"
        }
        return UUID().uuidString
    }()
}
