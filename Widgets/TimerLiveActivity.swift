import ActivityKit
import SwiftUI
import TimerKit
import WidgetKit

/// Live Activity + Dynamic Island for one running timer or interval program.
struct TimerLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TimerActivityAttributes.self) { context in
            TimerActivityContentView(attributes: context.attributes,
                                     state: context.state.displayed(isStale: context.isStale))
                .activitySystemActionForegroundColor(Color(hex: context.attributes.colorHex))
                .widgetURL(timerURL(context.attributes.timerID))
        } dynamicIsland: { context in
            let attributes = context.attributes
            // Every region reads this, so a stale activity moves on everywhere at once.
            let state = context.state.displayed(isStale: context.isStale)
            let tint = Color(hex: state.colorHex)
            let fontStyle = AppSettings.load().timerFontStyle
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        TimerBadge(symbol: attributes.symbol, tint: tint, size: 28)
                        Text(attributes.name)
                            .font(.headline)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .accessibilityElement(children: .combine)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    TimerTimeText(state: state, reference: .now)
                        .timerDigits(fontStyle, size: 24)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 120, alignment: .trailing)
                        .foregroundStyle(tint)
                }
                DynamicIslandExpandedRegion(.center) {
                    ActivityStatusLine(attributes: attributes, state: state)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        TimerProgressBar(state: state, computedAt: nil, tint: tint)
                        ActivityControls(attributes: attributes, state: state, compact: true)
                    }
                    .padding(.top, 4)
                }
            } compactLeading: {
                Image(systemName: attributes.symbol)
                    .foregroundStyle(tint)
                    .accessibilityLabel(Text(attributes.name))
            } compactTrailing: {
                TimerTimeText(state: state, reference: .now)
                    .timerDigits(fontStyle, size: 16)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 64)
                    .foregroundStyle(tint)
            } minimal: {
                ZStack {
                    TimerRing(state: state, computedAt: nil, tint: tint, lineWidth: 2.5)
                    Image(systemName: attributes.symbol)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(attributes.name))
            }
            .keylineTint(tint)
            .widgetURL(timerURL(attributes.timerID))
        }
        // The small family is what a paired watch shows in its Smart Stack.
        .supplementalActivityFamilies([.small])
    }
}

/// The activity outside the Dynamic Island, laid out for the family that shows it.
struct TimerActivityContentView: View {
    @Environment(\.activityFamily) private var family
    let attributes: TimerActivityAttributes
    let state: TimerDisplayState

    var body: some View {
        if family == .small {
            TimerActivitySmallView(attributes: attributes, state: state)
        } else {
            TimerActivityLockScreenView(attributes: attributes, state: state)
        }
    }
}

/// Name or segment, time and, where the height allows, progress; without buttons.
struct TimerActivitySmallView: View {
    let attributes: TimerActivityAttributes
    let state: TimerDisplayState

    private var tint: Color { Color(hex: state.colorHex) }

    var body: some View {
        // The 69.5 pt of a 40 mm watch only hold the name and the time; taller ones add the bar.
        ViewThatFits(in: .vertical) {
            content(showsProgress: true)
            content(showsProgress: false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func content(showsProgress: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: attributes.symbol)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(verbatim: [state.title, state.phaseLabel].compactMap { $0 }.joined(separator: " · "))
                    .lineLimit(1)
            }
            .font(.headline)
            TimerTimeText(state: state, reference: .now)
                .timerDigits(AppSettings.load().timerFontStyle, size: 30)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if showsProgress {
                TimerProgressBar(state: state, computedAt: nil, tint: tint)
            }
        }
    }
}

/// "Work · 3 / 8", "Paused", "Overtime"…
struct ActivityStatusLine: View {
    let attributes: TimerActivityAttributes
    let state: TimerDisplayState

    var body: some View {
        let line = state.statusLine(name: attributes.name)
        Text(verbatim: line.isEmpty ? String(localized: "Running") : line)
    }
}

/// Pause/Resume, Lap (stopwatches), quick-add ("+N") and Stop buttons for the activity.
struct ActivityControls: View {
    let attributes: TimerActivityAttributes
    let state: TimerDisplayState
    let compact: Bool

    private var tint: Color { Color(hex: attributes.colorHex) }
    private var entity: TimerEntity {
        TimerEntity(id: attributes.timerID, name: attributes.name, symbol: attributes.symbol)
    }

    private var showsPauseResume: Bool {
        attributes.canPause && [.countIn, .running, .paused].contains(state.phase)
    }

    /// Only stopwatches can't have time added.
    private var showsLap: Bool { !attributes.canAddTime && state.phase == .running }

    /// Up to two "+N" amounts, shown while time can be added.
    private var addAmounts: [TimeInterval] {
        guard attributes.canAddTime, [.running, .paused, .overtime].contains(state.phase) else { return [] }
        return Array(attributes.quickAdd.prefix(2))
    }

    private var showsStop: Bool { state.isActive }

    var body: some View {
        let amounts = addAmounts
        // The Dynamic Island is narrow: with "+N" buttons, Pause/Resume/Stop show icons only.
        let iconsOnly = compact && !amounts.isEmpty
        HStack(spacing: 8) {
            if showsPauseResume {
                if state.phase == .paused {
                    Button(intent: ResumeTimerIntent(timer: entity)) {
                        label("Resume", systemImage: "play.fill", iconOnly: iconsOnly)
                    }
                    .tint(tint)
                } else {
                    Button(intent: PauseTimerIntent(timer: entity)) {
                        label("Pause", systemImage: "pause.fill", iconOnly: iconsOnly)
                    }
                    .tint(tint)
                }
            }
            if showsLap {
                Button(intent: LapTimerIntent(timer: entity)) {
                    label("Lap", systemImage: "flag.fill", iconOnly: iconsOnly)
                }
                .tint(.blue)
            }
            ForEach(amounts, id: \.self) { amount in
                Button(intent: AddTimeIntent(timerID: attributes.timerID, seconds: Int(amount))) {
                    Text(verbatim: QuickAdd.label(amount))
                        .monospacedDigit()
                        .frame(maxWidth: .infinity)
                }
                .tint(.gray)
                .accessibilityLabel(Text("Add \(TimeFormat.spoken(amount))"))
            }
            if showsStop {
                Button(intent: StopTimerIntent(timer: entity)) {
                    label("Stop", systemImage: "stop.fill", iconOnly: iconsOnly)
                }
                .tint(Color.overtime)
            }
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(compact ? .small : .regular)
        .font(.subheadline.weight(.semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    @ViewBuilder
    private func label(_ title: LocalizedStringKey, systemImage: String, iconOnly: Bool) -> some View {
        if iconOnly {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .frame(maxWidth: .infinity)
        } else {
            Label(title, systemImage: systemImage)
                .frame(maxWidth: .infinity)
        }
    }
}

/// Lock Screen / banner presentation.
struct TimerActivityLockScreenView: View {
    let attributes: TimerActivityAttributes
    let state: TimerDisplayState

    @ScaledMetric(relativeTo: .largeTitle) private var digitSize: CGFloat = 40

    private var tint: Color { Color(hex: state.colorHex) }

    var body: some View {
        let fontStyle = AppSettings.load().timerFontStyle
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                TimerBadge(symbol: attributes.symbol, tint: tint, size: 40, font: .title3.weight(.semibold))
                VStack(alignment: .leading, spacing: 2) {
                    Text(attributes.name)
                        .font(.headline)
                        .lineLimit(1)
                    ActivityStatusLine(attributes: attributes, state: state)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                TimerTimeText(state: state, reference: .now)
                    .timerDigits(fontStyle, size: digitSize)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 150, alignment: .trailing)
            }
            TimerProgressBar(state: state, computedAt: nil, tint: tint)
            ActivityControls(attributes: attributes, state: state, compact: false)
        }
        .padding(16)
        .background {
            LinearGradient(
                colors: [tint.opacity(0.32), tint.opacity(0.08)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
}
