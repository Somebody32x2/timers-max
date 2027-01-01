import SwiftUI
import TimerKit
import WidgetKit

// MARK: - Display helpers

extension TimerDisplayState {
    /// Zero date of a live countdown (count-in, countdown or current segment).
    var countdownTarget: Date? {
        phase == .running || phase == .countIn ? targetDate : nil
    }

    /// Reference date of a live count-up (stopwatch or overtime).
    var countUpStart: Date? {
        phase == .running || phase == .overtime ? countUpFrom : nil
    }

    /// Running, counting in, paused or in overtime.
    var isActive: Bool {
        switch phase {
        case .countIn, .running, .paused, .overtime: true
        case .idle, .finished: false
        }
    }

    /// Date range over which the whole timer drains, for self-updating
    /// `ProgressView(timerInterval:)`. `computedAt` is the instant this state was
    /// made for; without it only single countdowns (no rounds) are derivable.
    func progressRange(computedAt: Date?) -> ClosedRange<Date>? {
        guard phase == .running, let target = targetDate, let remaining, progress < 1 else { return nil }
        let end: Date
        if let computedAt {
            end = computedAt.addingTimeInterval(remaining)
        } else if roundText == nil {
            end = target
        } else {
            return nil
        }
        let start = end.addingTimeInterval(-remaining / (1 - progress))
        return start < end ? start...end : nil
    }

    /// Fraction of the ring still to drain (1 = full).
    var remainingFraction: Double {
        switch phase {
        case .idle, .countIn, .overtime: 1
        case .finished: 0
        case .running, .paused: min(1, max(0, 1 - progress))
        }
    }

    /// Short status for subtitles, or nil while simply running.
    var phaseLabel: String? {
        switch phase {
        case .idle: String(localized: "Ready")
        case .countIn, .running: nil
        case .paused: String(localized: "Paused")
        case .overtime: String(localized: "Overtime")
        case .finished: String(localized: "Done")
        }
    }

    /// "Paused · Work · 3 / 8": phase, segment title (when not `name`) and round.
    func statusLine(name: String) -> String {
        var parts: [String] = []
        if let phaseLabel { parts.append(phaseLabel) }
        if title != name { parts.append(title) }
        if let roundText { parts.append(roundText) }
        return parts.joined(separator: " · ")
    }
}

extension Color {
    /// Overtime accent, readable in light and dark mode.
    static let overtime = Color.red
}

/// Deep link into the app's timer detail.
func timerURL(_ id: UUID) -> URL {
    var components = URLComponents()
    components.scheme = "timers"
    components.host = "timer"
    components.path = "/" + id.uuidString
    return components.url ?? URL(filePath: "/")
}

// MARK: - Time text

/// Headline time that keeps itself current: counts down to `targetDate`, counts
/// up from `countUpFrom` (red "+" in overtime), or shows the frozen text.
struct TimerTimeText: View {
    @Environment(\.widgetRenderingMode) var renderingMode
    let state: TimerDisplayState
    /// The lower bound for countdowns (entry date in widgets, now in Live Activities).
    let reference: Date

    /// The Lock Screen keeps only brightness, where red would be faint.
    private var overtimeColor: Color { renderingMode == .vibrant ? .primary : .overtime }

    var body: some View {
        if let target = state.countdownTarget {
            Text(timerInterval: min(reference, target)...target, countsDown: true)
                .monospacedDigit()
        } else if let start = state.countUpStart {
            if state.phase == .overtime {
                HStack(spacing: 0) {
                    Text(verbatim: "+")
                    Text(start, style: .timer)
                }
                .monospacedDigit()
                .foregroundStyle(overtimeColor)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text("Overtime"))
                .accessibilityValue(Text(start, style: .timer))
            } else {
                Text(start, style: .timer)
                    .monospacedDigit()
            }
        } else {
            if state.phase == .overtime {
                Text(verbatim: state.frozenText)
                    .monospacedDigit()
                    .foregroundStyle(overtimeColor)
            } else {
                Text(verbatim: state.frozenText)
                    .monospacedDigit()
            }
        }
    }
}

// MARK: - Progress

/// Draining ring: live via `ProgressView(timerInterval:)` when the end date is
/// known, otherwise a static ring for the current progress.
struct TimerRing: View {
    let state: TimerDisplayState
    let computedAt: Date?
    let tint: Color
    var lineWidth: CGFloat = 4

    var body: some View {
        ZStack {
            Circle()
                .stroke(tint.opacity(0.22), lineWidth: lineWidth)
            if let range = state.progressRange(computedAt: computedAt) {
                ProgressView(timerInterval: range, countsDown: true) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
                .progressViewStyle(.circular)
                .tint(tint)
            } else {
                Circle()
                    .trim(from: 0, to: state.remainingFraction)
                    .stroke(state.phase == .overtime ? Color.overtime : tint,
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Linear progress: live for derivable countdowns, static otherwise.
struct TimerProgressBar: View {
    let state: TimerDisplayState
    let computedAt: Date?
    let tint: Color

    var body: some View {
        Group {
            if let range = state.progressRange(computedAt: computedAt) {
                ProgressView(timerInterval: range, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
            } else {
                ProgressView(value: state.phase == .overtime || state.phase == .finished ? 1 : state.progress)
            }
        }
        .progressViewStyle(.linear)
        .tint(state.phase == .overtime ? Color.overtime : tint)
        .accessibilityHidden(true)
    }
}

/// Symbol inside a tinted circle.
struct TimerBadge: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 30
    var font: Font = .footnote.weight(.semibold)

    var body: some View {
        Image(systemName: symbol)
            .font(font)
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(Circle().fill(tint.opacity(0.18)))
            .widgetAccentable()
            .accessibilityHidden(true)
    }
}

/// Tinted widget background, readable in light and dark mode.
struct TintedWidgetBackground: View {
    let tint: Color

    var body: some View {
        ZStack {
            Rectangle().fill(.background)
            LinearGradient(
                colors: [tint.opacity(0.28), tint.opacity(0.06)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
}
