import Foundation

/// Locale-independent clock formatting for timer faces ("05:00", "1:02:03", "+02:13").
public enum TimeFormat {
    public static func clock(_ seconds: TimeInterval, fractional: Bool = false) -> String {
        let value = max(0, seconds)
        let whole = Int(value.rounded(.down))
        let h = whole / 3600, m = (whole % 3600) / 60, s = whole % 60
        var text = h > 0
            ? "\(h):\(pad(m)):\(pad(s))"
            : "\(pad(m)):\(pad(s))"
        if fractional {
            let tenths = Int(((value - Double(whole)) * 10).rounded(.down))
            text += ".\(min(9, tenths))"
        }
        return text
    }

    public static func overtime(_ seconds: TimeInterval) -> String {
        "+" + clock(seconds)
    }

    /// Natural-language duration for speech and VoiceOver ("1 minute 30 seconds").
    public static func spoken(_ seconds: TimeInterval) -> String {
        let whole = Int(max(0, seconds).rounded())
        let h = whole / 3600, m = (whole % 3600) / 60, s = whole % 60
        var parts: [String] = []
        if h > 0 { parts.append(h == 1 ? "1 hour" : "\(h) hours") }
        if m > 0 { parts.append(m == 1 ? "1 minute" : "\(m) minutes") }
        if s > 0 || parts.isEmpty { parts.append(s == 1 ? "1 second" : "\(s) seconds") }
        return parts.joined(separator: " ")
    }

    /// Short summary for lists ("25m", "1h 30m", "45s").
    public static func short(_ seconds: TimeInterval) -> String {
        let whole = Int(max(0, seconds).rounded())
        let h = whole / 3600, m = (whole % 3600) / 60, s = whole % 60
        switch (h, m, s) {
        case (0, 0, _): return "\(s)s"
        case (0, _, 0): return "\(m)m"
        case (0, _, _): return "\(m)m \(s)s"
        case (_, 0, _): return "\(h)h"
        default: return "\(h)h \(m)m"
        }
    }

    private static func pad(_ v: Int) -> String { v < 10 ? "0\(v)" : "\(v)" }
}
