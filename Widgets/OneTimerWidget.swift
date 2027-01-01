import AppIntents
import SwiftUI
import TimerKit
import WidgetKit

/// Widget configuration: which of your timers the widget shows.
struct SelectTimerIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Timer"
    static let description: IntentDescription? = IntentDescription("Choose the timer this widget shows.")
    static let isDiscoverable = false

    @Parameter(title: "Timer")
    var timer: TimerEntity?
}

struct OneTimerEntry: TimelineEntry, Sendable {
    enum Content: Sendable {
        case timer(WidgetTimer)
        case noTimers
        case deleted
    }

    let date: Date
    let content: Content

    init(date: Date, content: Content) {
        self.date = date
        self.content = content
    }

    /// The chosen timer; with none chosen the current one, else the first.
    init(_ entry: RunningTimersEntry, chosen: UUID?) {
        date = entry.date
        if let chosen {
            content = entry.timers.first { $0.id == chosen }.map(Content.timer) ?? .deleted
        } else {
            content = (entry.nextActive ?? entry.timers.first).map(Content.timer) ?? .noTimers
        }
    }
}

struct OneTimerProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> OneTimerEntry {
        let tea = TimerDefinition(name: String(localized: "Tea"), colorHex: "#30A46C", symbol: "cup.and.saucer",
                                  kind: .countdown(180))
        let timer = WidgetTimer(id: tea.id, name: tea.name, symbol: tea.symbol, colorHex: tea.colorHex,
                                kindLabel: tea.kind.label, canPause: true, canAddTime: true,
                                state: TimerDisplayState.make(definition: tea, run: nil, now: .now), computedAt: .now)
        return OneTimerEntry(date: .now, content: .timer(timer))
    }

    func snapshot(for configuration: SelectTimerIntent, in context: Context) async -> OneTimerEntry {
        let isPreview = context.isPreview
        let chosen = configuration.timer?.id
        return await MainActor.run {
            if isPreview, chosen == nil { return OneTimerEntry(RunningTimersSource.sample, chosen: nil) }
            let now = Date.now
            let timers = RunningTimersSource.load().timers(at: now)
            return OneTimerEntry(RunningTimersEntry(date: now, timers: timers), chosen: chosen)
        }
    }

    func timeline(for configuration: SelectTimerIntent, in context: Context) async -> WidgetKit.Timeline<OneTimerEntry> {
        let chosen = configuration.timer?.id
        let (entries, reload) = await MainActor.run {
            let base = RunningTimersSource.entries(now: .now)
            return (base.entries.map { OneTimerEntry($0, chosen: chosen) }, base.reload)
        }
        return WidgetKit.Timeline(entries: entries, policy: reload.map { .after($0) } ?? .never)
    }
}

struct OneTimerWidget: Widget {
    static let kind = "OneTimerWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: Self.kind, intent: SelectTimerIntent.self, provider: OneTimerProvider()) { entry in
            OneTimerWidgetView(entry: entry)
        }
        .configurationDisplayName("One Timer")
        .description("Start one of your timers and watch it run.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

struct OneTimerWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: OneTimerEntry

    var body: some View {
        OneTimerFamilyView(entry: entry, family: family)
    }
}

/// The widget at a given size.
struct OneTimerFamilyView: View {
    let entry: OneTimerEntry
    let family: WidgetFamily

    var body: some View {
        Group {
            switch entry.content {
            case .timer(let timer):
                switch family {
                case .accessoryCircular:
                    OneTimerCircularView(timer: timer, reference: entry.date)
                        .containerBackground(for: .widget) { Color.clear }
                case .accessoryRectangular:
                    OneTimerRectangularView(timer: timer, reference: entry.date)
                        .containerBackground(for: .widget) { Color.clear }
                default:
                    OneTimerSmallView(timer: timer, reference: entry.date)
                }
            case .noTimers:
                OneTimerMessageView(family: family, message: "Add a timer in the app", symbol: "timer")
            case .deleted:
                OneTimerMessageView(family: family, message: "Timer not available. Choose another.",
                                    symbol: "questionmark")
            }
        }
        // The sizes are fixed: beyond this the time and the buttons would be cut off.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

private struct OneTimerSmallView: View {
    let timer: WidgetTimer
    let reference: Date

    @ScaledMetric(relativeTo: .largeTitle) private var digitSize: CGFloat = 34

    var body: some View {
        ViewThatFits(in: .vertical) {
            content(showsSubtitle: true)
            content(showsSubtitle: false)
        }
        .widgetURL(timerURL(timer.id))
        .containerBackground(for: .widget) { TintedWidgetBackground(tint: timer.tint) }
    }

    private func content(showsSubtitle: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: timer.symbol)
                    .font(.headline)
                    .foregroundStyle(timer.tint)
                    .widgetAccentable()
                    .accessibilityHidden(true)
                Text(timer.name)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            if showsSubtitle {
                timer.subtitle
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 2)
            TimerTimeText(state: timer.state, reference: reference)
                .timerDigits(AppSettings.load().timerFontStyle, size: digitSize)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .widgetAccentable()
            Spacer(minLength: 2)
            buttons
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            switch timer.state.phase {
            case .idle, .finished:
                Button(intent: StartTimerIntent(timer: timer.entity)) {
                    capsule(Label("Start", systemImage: "play.fill"))
                }
                .accessibilityLabel(Text("Start \(timer.name)"))
            case .countIn, .running, .paused, .overtime:
                TimerActionButton(timer: timer, size: 32)
                if let amount = timer.offeredAmount {
                    Button(intent: AddTimeIntent(timer: timer.entity, seconds: Int(amount))) {
                        capsule(Text(verbatim: QuickAdd.label(amount)).monospacedDigit())
                    }
                    .accessibilityLabel(Text("Add \(TimeFormat.spoken(amount))"))
                } else if timer.state.phase == .paused {
                    Button(intent: StopTimerIntent(timer: timer.entity)) {
                        capsule(Label("Stop", systemImage: "stop.fill"))
                    }
                    .accessibilityLabel(Text("Stop \(timer.name)"))
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func capsule(_ label: some View) -> some View {
        label
            .font(.subheadline.weight(.bold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(Capsule().fill(timer.tint.opacity(0.18)))
            .widgetAccentable()
    }
}

private struct OneTimerRectangularView: View {
    let timer: WidgetTimer
    let reference: Date

    var body: some View {
        HStack(spacing: 6) {
            AccessoryRectangularTimerView(timer: timer, idleCount: 0, reference: reference)
            VStack(spacing: 4) {
                TimerActionButton(timer: timer, size: 28)
                if let amount = timer.offeredAmount {
                    Button(intent: AddTimeIntent(timer: timer.entity, seconds: Int(amount))) {
                        Text(verbatim: QuickAdd.label(amount))
                            .font(.caption2.weight(.bold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .padding(.horizontal, 2)
                            .frame(width: 36, height: 28)
                            .background(Capsule().fill(.fill.tertiary))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Add \(TimeFormat.spoken(amount))"))
                }
            }
        }
    }
}

/// A running timer shows its ring and opens on a tap; an idle one starts on a tap.
private struct OneTimerCircularView: View {
    let timer: WidgetTimer
    let reference: Date

    var body: some View {
        switch timer.state.phase {
        case .idle, .finished:
            Button(intent: StartTimerIntent(timer: timer.entity)) {
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 1) {
                        Image(systemName: "play.fill")
                            .font(.title3)
                            .widgetAccentable()
                        TimerTimeText(state: timer.state, reference: reference)
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    }
                    .padding(4)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Start \(timer.name)"))
        case .countIn, .running, .paused, .overtime:
            AccessoryCircularTimerView(timer: timer, reference: reference)
        }
    }
}

private struct OneTimerMessageView: View {
    let family: WidgetFamily
    let message: LocalizedStringKey
    let symbol: String

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: symbol)
                    .font(.title3)
                    .widgetAccentable()
                    .accessibilityLabel(Text(message))
            }
            .containerBackground(for: .widget) { Color.clear }
        case .accessoryRectangular:
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .widgetAccentable()
                    .accessibilityHidden(true)
                Text(message)
                    .font(.headline)
                    .lineLimit(3)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .containerBackground(for: .widget) { Color.clear }
        default:
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .widgetAccentable()
                    .accessibilityHidden(true)
                Text(message)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
            .containerBackground(.background, for: .widget)
        }
    }
}

private extension WidgetTimer {
    /// The "+N" amount the widget offers now; nil when time can't be added.
    var offeredAmount: TimeInterval? {
        switch state.phase {
        case .running, .paused, .overtime: canAddTime ? addAmount : nil
        case .idle, .countIn, .finished: nil
        }
    }
}
