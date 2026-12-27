import SwiftUI
import TimerKit
import WidgetKit

/// The next timer in one accessory family. Takes the family as a value, so the app's
/// debug gallery can draw every one without a widget host. No buttons: a tap opens the app.
struct ComplicationView: View {
    let family: WidgetFamily
    let entry: WatchTimersEntry

    var body: some View {
        content.widgetURL(entry.next.map { timerURL($0.timerID) } ?? URL(string: "timers://library"))
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryCorner: CornerComplication(timer: entry.next, reference: entry.date)
        case .accessoryInline: InlineComplication(timer: entry.next, reference: entry.date)
        case .accessoryRectangular: RectangularComplication(timer: entry.next, reference: entry.date)
        default: CircularComplication(timer: entry.next, reference: entry.date)
        }
    }
}

/// Ring draining to zero around the digits; symbol and time when nothing drains.
private struct CircularComplication: View {
    let timer: ComplicationTimer?
    let reference: Date

    var body: some View {
        if let timer {
            // The symbols carry the name: a label here would replace the time.
            running(timer)
                .accessibilityElement(children: .combine)
        } else {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "timer")
                    .font(.title3)
                    .widgetAccentable()
                    .accessibilityLabel(Text("No running timers"))
            }
        }
    }

    @ViewBuilder
    private func running(_ timer: ComplicationTimer) -> some View {
        let fontStyle = AppSettings.load().timerFontStyle
        let state = timer.state
        if let target = state.countdownTarget {
            let interval = min(reference, target)...target
            ProgressView(timerInterval: state.progressRange(computedAt: timer.computedAt) ?? interval, countsDown: true) {
                Image(systemName: timer.symbol)
                    .accessibilityLabel(Text(timer.name))
            } currentValueLabel: {
                Text(timerInterval: interval, countsDown: true)
                    .timerDigits(fontStyle, size: 13)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .progressViewStyle(.circular)
            .tint(timer.tint)
            .widgetAccentable()
        } else if state.phase == .paused {
            Gauge(value: state.remainingFraction) {
                Image(systemName: "pause.fill")
                    .accessibilityLabel(Text(verbatim: "\(timer.name), \(String(localized: "Paused"))"))
            } currentValueLabel: {
                Text(verbatim: state.frozenText)
                    .timerDigits(fontStyle, size: 13)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(timer.tint)
            .widgetAccentable()
        } else {
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: timer.symbol)
                        .font(.caption)
                        .foregroundStyle(timer.tint)
                        .widgetAccentable()
                        .accessibilityLabel(Text(timer.name))
                    TimerTimeText(state: state, reference: reference)
                        .timerDigits(fontStyle, size: 13)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .multilineTextAlignment(.center)
                }
                .padding(4)
            }
        }
    }
}

/// Symbol in the corner, the time along the bezel.
private struct CornerComplication: View {
    let timer: ComplicationTimer?
    let reference: Date

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            Image(systemName: timer?.symbol ?? "timer")
                .font(.title2)
                .foregroundStyle(timer?.tint ?? .primary)
                .widgetAccentable()
                .accessibilityLabel(timer.map { Text($0.name) } ?? Text("No running timers"))
        }
        .widgetLabel {
            ComplicationCornerLabel(timer: timer, reference: reference)
        }
    }
}

/// The corner family's `widgetLabel`, which only a widget host draws: the gallery places it itself.
struct ComplicationCornerLabel: View {
    let timer: ComplicationTimer?
    let reference: Date

    var body: some View {
        text.monospacedDigit()
    }

    private var text: Text {
        guard let state = timer?.state else { return Text("Timers") }
        if let target = state.countdownTarget {
            return Text(timerInterval: min(reference, target)...target, countsDown: true)
        }
        if let start = state.countUpStart {
            return state.phase == .overtime ? Text("+\(start, style: .timer)") : Text(start, style: .timer)
        }
        return Text(verbatim: state.phase == .finished ? state.phaseLabel ?? state.frozenText : state.frozenText)
    }
}

private struct InlineComplication: View {
    let timer: ComplicationTimer?
    let reference: Date

    var body: some View {
        if let timer {
            Label {
                if let target = timer.state.countdownTarget {
                    Text("\(timer.name) \(timerInterval: min(reference, target)...target, countsDown: true)")
                } else if let start = timer.state.countUpStart {
                    if timer.state.phase == .overtime {
                        Text("\(timer.name) +\(start, style: .timer)")
                    } else {
                        Text("\(timer.name) \(start, style: .timer)")
                    }
                } else {
                    Text("\(timer.name) \(timer.state.frozenText)")
                }
            } icon: {
                Image(systemName: timer.isRemote ? "iphone" : timer.symbol)
            }
        } else {
            Label("No running timers", systemImage: "timer")
        }
    }
}

/// Name, big time, and the segment and round, the lap or the phase.
private struct RectangularComplication: View {
    let timer: ComplicationTimer?
    let reference: Date

    var body: some View {
        if let timer {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Image(systemName: timer.symbol)
                        .foregroundStyle(timer.tint)
                        .widgetAccentable()
                        .accessibilityHidden(true)
                    Text(timer.name)
                        .lineLimit(1)
                        .widgetAccentable()
                    Spacer(minLength: 0)
                    if timer.isRemote {
                        Image(systemName: "iphone")
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(Text("On iPhone"))
                    }
                }
                .font(.headline)
                TimerTimeText(state: timer.state, reference: reference)
                    .timerDigits(AppSettings.load().timerFontStyle, size: 26)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                let detail = self.detail(timer)
                if !detail.isEmpty {
                    Text(verbatim: detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Label("Timers", systemImage: "timer")
                    .font(.headline)
                    .widgetAccentable()
                Text("No running timers")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }

    private func detail(_ timer: ComplicationTimer) -> String {
        guard timer.isStopwatch, timer.lapCount > 0 else { return timer.state.statusLine(name: timer.name) }
        // The lap under way.
        let lap = String(localized: "Lap \(timer.lapCount + 1)")
        return [timer.state.phaseLabel, lap].compactMap { $0 }.joined(separator: " · ")
    }
}
