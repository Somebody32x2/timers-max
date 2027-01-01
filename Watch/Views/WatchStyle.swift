import SwiftUI
import TimerKit

/// Pieces shared by the watch screens: live time, ring, rows and spoken values.
enum WatchStyle {
    /// "10s", "1m 30s" for narrow buttons: the units of other languages ("10 Sek.") don't
    /// fit there. VoiceOver needs `TimeFormat.spoken` instead.
    static func buttonTime(_ seconds: TimeInterval) -> String {
        TimeFormat.short(seconds, locale: Locale(identifier: "en"))
    }

    /// Time in words for VoiceOver.
    static func spokenTime(_ run: TimerRun, at date: Date) -> String {
        let snapshot = run.snapshot(at: date)
        switch snapshot.position {
        case .countIn(let remaining):
            return String(localized: "Starting in \(TimeFormat.spoken(remaining.rounded(.up)))")
        case .stopwatch(let elapsed):
            return String(localized: "\(TimeFormat.spoken(elapsed)) elapsed")
        case .overtime(let over):
            return String(localized: "Over by \(TimeFormat.spoken(over.rounded(.down)))")
        case .finished:
            return String(localized: "Finished")
        case .running:
            let left = (snapshot.isProgram ? snapshot.segmentRemaining : snapshot.remaining) ?? 0
            return String(localized: "\(TimeFormat.spoken(left.rounded(.up))) left")
        }
    }

    /// One-line description of an idle timer ("5m", "Stopwatch", "Alarm · 7:30 AM").
    static func summary(of definition: TimerDefinition) -> String {
        switch definition.kind {
        case .countdown(let duration):
            return TimeFormat.short(duration)
        case .program(let program):
            return String(localized: "Program · \(TimeFormat.short(program.totalDuration))")
        case .stopwatch:
            return String(localized: "Stopwatch")
        case .alarm(let time):
            let date = Calendar.current.date(from: DateComponents(hour: time.hour, minute: time.minute)) ?? .now
            return String(localized: "Alarm · \(date.formatted(date: .omitted, time: .shortened))")
        }
    }
}

extension TimerRun {
    /// Whether Stop asks first, by the iPhone's rule: past the first seconds and not yet
    /// at zero, where Stop only dismisses the timer.
    var asksBeforeStop: Bool {
        guard !isEnded else { return false }
        let snapshot = snapshot(at: .now)
        return switch snapshot.position {
        case .overtime, .finished: false
        case .countIn, .running, .stopwatch: snapshot.elapsed > 5
        }
    }
}

/// When a run's picture changes with time. Awake, that is on its whole-second boundaries,
/// so phase, segment and ring never lag the digits. With the wrist down updates are few:
/// the end of the count-in, every segment and zero, where self-updating digits would
/// stop at 0:00, and otherwise once a minute. Paused and ended runs barely refresh.
struct RunSchedule: TimelineSchedule {
    /// Lands just past a boundary in spite of rounding.
    private static let margin = 0.01

    let run: TimerRun

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
        guard !run.isEnded, !run.isPaused else {
            return AnySequence(sequence(first: startDate) { $0.addingTimeInterval(60) })
        }
        let timeline = run.timeline
        if mode == .lowFrequency {
            return AnySequence(sequence(first: startDate) { [run] date in
                let offset = run.offset(at: date)
                let segment = timeline.segmentBoundaries(in: offset.nextUp...(offset + 60), limit: 1).first?.offset
                let changes: [TimeInterval?] = [timeline.countIn, segment, timeline.finishOffset]
                let next = changes.compactMap(\.self).filter { $0 > offset }.min()
                return date.addingTimeInterval(min(60, next.map { $0 - offset + Self.margin } ?? 60))
            })
        }
        var fraction = ((timeline.finishOffset ?? 0) - run.offset(at: startDate)).truncatingRemainder(dividingBy: 1)
        if fraction < 0 { fraction += 1 }
        return AnySequence(sequence(first: startDate.addingTimeInterval(fraction - 1 + Self.margin)) {
            $0.addingTimeInterval(1)
        })
    }
}

/// Headline time of a display state, formatted as on the iPhone ("02:58"); its `RunSchedule`
/// updates it every second. Dimmed, updates are too few for that: there the system counts
/// ("2:58"). One `Text`, so it centers and scales.
struct WatchTimeText: View {
    let state: TimerDisplayState
    /// Lower bound of a countdown: the date `state` was made for.
    let reference: Date

    @Environment(\.isLuminanceReduced) private var isDimmed

    var body: some View {
        Group {
            if !isDimmed {
                Text(verbatim: awakeText)
            } else if let target = state.countdownTarget {
                Text(timerInterval: min(reference, target)...target, countsDown: true)
            } else if let start = state.countUpStart {
                if state.phase == .overtime {
                    Text("+\(Text(start, style: .timer))")
                } else {
                    Text(start, style: .timer)
                }
            } else {
                Text(verbatim: state.frozenText)
            }
        }
        .monospacedDigit()
        .foregroundStyle(state.overtime > 0 || state.phase == .overtime ? Color.overtime : Color.primary)
    }

    /// A running stopwatch without the tenths of `frozenText`, which would stand still for a second.
    private var awakeText: String {
        guard state.phase == .running, let start = state.countUpStart else { return state.frozenText }
        return TimeFormat.clock(reference.timeIntervalSince(start))
    }
}

/// Draining ring with content inside, as large as the space it is given. The content
/// receives the diameter, to size digits that fit every watch.
struct WatchRing<Content: View>: View {
    /// Fraction still to drain (1 = full).
    let remaining: Double
    let tint: Color
    @ViewBuilder let content: (CGFloat) -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var isDimmed
    /// `remaining` as drawn. Animated by its own state change: an animation on the circle
    /// itself would also delay its size and place, and part it from the track.
    @State private var drawn: Double?

    var body: some View {
        GeometryReader { proxy in
            let diameter = min(proxy.size.width, proxy.size.height)
            let line = max(4, diameter * 0.065)
            ZStack {
                Group {
                    Circle().stroke(tint.opacity(0.22), lineWidth: line)
                    Circle()
                        .trim(from: 0, to: min(1, max(0, drawn ?? remaining)))
                        .stroke(tint, style: StrokeStyle(lineWidth: line, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .padding(line / 2)
                .accessibilityHidden(true)
                content(diameter)
                    .frame(width: max(0, diameter - 4 * line), height: max(0, diameter - 4 * line))
            }
            .frame(width: diameter, height: diameter)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: remaining, initial: true) { old, new in
            withAnimation(old == new || reduceMotion || isDimmed ? nil : .linear(duration: 1)) { drawn = new }
        }
    }
}

/// A started timer in a list: name, live time, segment and, for the iPhone's runs,
/// who alerts.
struct WatchRunRow: View {
    let run: WatchRun
    let font: TimerFontStyle

    @ScaledMetric(relativeTo: .title3) private var digitSize: CGFloat = 24

    var body: some View {
        let definition = run.run.definition
        TimelineView(RunSchedule(run: run.run)) { context in
            let state = TimerDisplayState.make(definition: definition, run: run.run, now: context.date)
            let status = state.statusLine(name: definition.name)
            HStack(spacing: 8) {
                TimerBadge(symbol: definition.symbol, tint: Color(hex: state.colorHex), size: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text(definition.name)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    WatchTimeText(state: state, reference: context.date)
                        .timerDigits(font, size: digitSize)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if !status.isEmpty {
                        Text(status)
                            .font(.caption2)
                            .foregroundStyle(Color(hex: state.colorHex))
                            .lineLimit(1)
                    }
                    if run.isRemote {
                        Label(definition.neverAlerts ? "On iPhone" : "Alerts on iPhone", systemImage: "iphone")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: definition.name))
            .accessibilityValue(Text(verbatim: spoken(status: status, at: context.date)))
        }
    }

    private func spoken(status: String, at date: Date) -> String {
        var parts = [WatchStyle.spokenTime(run.run, at: date)]
        if !status.isEmpty { parts.append(status) }
        if run.isRemote {
            parts.append(run.run.definition.neverAlerts ? String(localized: "On iPhone") : String(localized: "Alerts on iPhone"))
        }
        return parts.joined(separator: ", ")
    }
}

/// A timer or preset that can be started: tapping starts it at once, or opens the
/// run it already has.
struct WatchTimerRow: View {
    let definition: TimerDefinition
    /// The active run to open instead of starting.
    let live: WatchRun?
    var isPending = false
    let start: () -> Void

    @Environment(WatchModel.self) private var model

    var body: some View {
        if let live {
            NavigationLink(value: WatchRoute.run(live.id)) {
                WatchRunRow(run: live, font: model.service.settings.timerFontStyle)
            }
        } else {
            Button(action: start) {
                HStack(spacing: 8) {
                    TimerBadge(symbol: definition.symbol, tint: Color(hex: definition.colorHex), size: 28)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(definition.name)
                            .font(.headline)
                            .lineLimit(2)
                        Text(WatchStyle.summary(of: definition))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if isPending {
                        Spacer(minLength: 0)
                        ProgressView().fixedSize()
                    }
                }
                .accessibilityElement(children: .combine)
            }
            .disabled(isPending)
        }
    }
}

/// "+00:01.2" (slower, red) or "−00:00.4" (faster, green), as on the iPhone; the sign
/// carries the meaning without the colour.
struct WatchDifferenceText: View {
    let difference: TimeInterval

    var body: some View {
        let tenths = (abs(difference) * 10).rounded()
        let sign = tenths == 0 ? "±" : (difference > 0 ? "+" : "−")
        // The nudge keeps `clock`, which truncates, from losing a tenth to rounding error.
        Text(verbatim: sign + TimeFormat.clock(tenths / 10 + 0.001, fractional: true))
            .monospacedDigit()
            .foregroundStyle(tenths == 0 ? Color.secondary : (difference > 0 ? Color.red : Color.green))
            .accessibilityLabel(Text(verbatim: Self.spoken(difference)))
    }

    static func spoken(_ difference: TimeInterval) -> String {
        let tenths = (abs(difference) * 10).rounded()
        if tenths == 0 { return String(localized: "Same time") }
        let amount = (tenths / 10).formatted(.number.precision(.fractionLength(1)))
        return difference > 0
            ? String(localized: "\(amount) seconds slower")
            : String(localized: "\(amount) seconds faster")
    }
}
