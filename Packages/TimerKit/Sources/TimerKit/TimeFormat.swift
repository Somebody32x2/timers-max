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

    /// Natural-language duration for speech and VoiceOver ("1 minute, 30 seconds").
    public static func spoken(_ seconds: TimeInterval, locale: Locale = .autoupdatingCurrent) -> String {
        Duration.seconds(Int(max(0, seconds).rounded()))
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(locale))
    }

    /// Short summary for lists ("25m", "1h 30m", "1h 30s").
    public static func short(_ seconds: TimeInterval, locale: Locale = .autoupdatingCurrent) -> String {
        Duration.seconds(Int(max(0, seconds).rounded()))
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow).locale(locale))
    }

    private static func pad(_ v: Int) -> String { v < 10 ? "0\(v)" : "\(v)" }
}
