import SwiftUI

extension TimerFontStyle {
    /// Font for timer digits at `size` points (callers scale `size` for Dynamic Type).
    func font(size: CGFloat) -> Font {
        switch self {
        case .standard: .system(size: size, weight: .semibold, design: .default)
        case .rounded: .system(size: size, weight: .bold, design: .rounded)
        case .condensed: .system(size: size, weight: .bold, design: .default).width(.condensed)
        case .mono: .system(size: size, weight: .bold, design: .monospaced)
        case .serif: .system(size: size, weight: .bold, design: .serif)
        case .heavy: .system(size: size, weight: .heavy, design: .default)
        }
    }
}

extension View {
    /// Timer digit styling: chosen typeface, monospaced digits, tighter tracking at display sizes.
    func timerDigits(_ style: TimerFontStyle, size: CGFloat) -> some View {
        font(style.font(size: size)).monospacedDigit().tracking(size >= 40 ? -size * 0.02 : 0)
    }
}
