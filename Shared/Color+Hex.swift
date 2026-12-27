import SwiftUI

extension Color {
    /// `#RRGGBB` (or `RRGGBB`); invalid input yields orange.
    init(hex: String) {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else {
            self = .orange
            return
        }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    /// `#RRGGBB` in sRGB.
    var hexString: String {
        let resolved = resolve(in: EnvironmentValues())
        func byte(_ v: Float) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(resolved.red), byte(resolved.green), byte(resolved.blue))
    }
}

/// Curated timer palette (works in light and dark mode).
enum TimerPalette {
    static let colors: [String] = [
        "#E5484D", "#F76808", "#FFB224", "#F5B700", "#30A46C", "#12A594",
        "#0091FF", "#3E63DD", "#6E56CF", "#8E4EC6", "#D6409F", "#8D8D8D",
    ]
}
