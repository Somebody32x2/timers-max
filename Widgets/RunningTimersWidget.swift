import SwiftData
import SwiftUI
import TimerKit
import WidgetKit

// MARK: - Model

/// One timer as shown by the widget at a given entry date.
struct WidgetTimer: Identifiable, Hashable, Sendable {
    var id: UUID
    var name: String
    var symbol: String
    var colorHex: String
    var kindLabel: String
    var canPause: Bool
    var canAddTime: Bool
    var state: TimerDisplayState
    /// Instant `state` was computed for (anchors self-updating progress).
    var computedAt: Date

    var tint: Color { Color(hex: state.colorHex) }
    var entity: TimerEntity { TimerEntity(id: id, name: name, symbol: symbol) }

    /// Phase / segment title / round, e.g. "Paused · Work · 3 / 8"; the kind when idle.
    var subtitle: Text {
        let line = state.statusLine(name: name)
        if state.phase == .idle {
            let kind = KindText.label(english: kindLabel)
            return Text(verbatim: line.isEmpty ? kind : "\(line) · \(kind)")
        }
        return Text(verbatim: line)
    }
}

struct RunningTimersEntry: TimelineEntry, Sendable {
    let date: Date
    let timers: [WidgetTimer]

    /// Timers in display order: overtime, then soonest to finish, then paused, then idle.
    var sorted: [WidgetTimer] {
        func rank(_ timer: WidgetTimer) -> Int {
            switch timer.state.phase {
            case .overtime: 0
            case .countIn, .running: 1
            case .paused: 2
            case .idle, .finished: 3
            }
        }
        return timers.enumerated().sorted { lhs, rhs in
            let (l, r) = (lhs.element, rhs.element)
            if rank(l) != rank(r) { return rank(l) < rank(r) }
            let lt = l.state.countdownTarget ?? .distantFuture
            let rt = r.state.countdownTarget ?? .distantFuture
            if lt != rt { return lt < rt }
            return lhs.offset < rhs.offset
        }.map { $0.element }
    }

    /// The timer finishing next among active ones.
    var nextActive: WidgetTimer? { sorted.first { $0.state.isActive } }
}

// MARK: - Data

/// Timer data for the widget. Reads definitions and runs from the shared
/// SwiftData store so future entries can be computed exactly (segment changes,
/// overtime, finish); falls back to the app-written `WidgetSnapshot`.
@MainActor
struct RunningTimersSource {
    private struct Stored {
        var id: UUID
        var definition: TimerDefinition
        var run: TimerRun?
    }

    private var stored: [Stored] = []
    private var snapshot: WidgetSnapshot?

    static func load() -> RunningTimersSource {
        var source = RunningTimersSource()
        let context = ModelContext(TimerService.shared.container)
        let descriptor = FetchDescriptor<TimerItem>(sortBy: [SortDescriptor(\.sortIndex), SortDescriptor(\.createdAt)])
        do {
            // An empty store is an answer: the snapshot only stands in for one that can't be read.
            if let error = TimerService.shared.storeError { throw error }
            let items = try context.fetch(descriptor).filter { !$0.isArchived }
            source.stored = items.map { Stored(id: $0.id, definition: $0.definition, run: $0.run) }
        } catch {
            source.snapshot = WidgetSnapshot.read()
        }
        return source
    }

    func timers(at date: Date) -> [WidgetTimer] {
        if let snapshot {
            return snapshot.timers.map { entry in
                let isAlarm = entry.kindLabel == TimerKind.alarm(ClockTime(hour: 0, minute: 0)).label
                let isStopwatch = entry.kindLabel == TimerKind.stopwatch.label
                return WidgetTimer(id: entry.id, name: entry.name, symbol: entry.symbol, colorHex: entry.colorHex,
                                   kindLabel: entry.kindLabel, canPause: !isAlarm, canAddTime: !isStopwatch,
                                   state: entry.state, computedAt: snapshot.updatedAt)
            }
        }
        return stored.map { item in
            let def = item.definition
            let canPause: Bool
            let canAddTime: Bool
            switch def.kind {
            case .alarm: (canPause, canAddTime) = (false, true)
            case .stopwatch: (canPause, canAddTime) = (true, false)
            case .countdown, .program: (canPause, canAddTime) = (true, true)
            }
            return WidgetTimer(id: item.id, name: def.name, symbol: def.symbol, colorHex: def.colorHex,
                               kindLabel: def.kind.label, canPause: canPause, canAddTime: canAddTime,
                               state: TimerDisplayState.make(definition: def, run: item.run, now: date),
                               computedAt: date)
        }
    }

    /// Entries at `now` and at every upcoming zero / segment boundary, so the
    /// widget switches phase (next segment, overtime, done) on time.
    static func timeline(now: Date, limit: Int = 48) -> WidgetKit.Timeline<RunningTimersEntry> {
        let source = load()
        var entries: [RunningTimersEntry] = []
        var date = now
        while entries.count < limit {
            // Evaluate just past the boundary so the new phase is current.
            let timers = source.timers(at: date.addingTimeInterval(0.05))
            entries.append(RunningTimersEntry(date: date, timers: timers))
            // A target only just after this entry (near-simultaneous zeros) still gets an
            // entry, pushed back to the threshold, so that timer does not stick at 0:00.
            guard let next = timers.compactMap(\.state.countdownTarget).filter({ $0 > date }).min() else {
                return WidgetKit.Timeline(entries: entries, policy: .never)
            }
            date = max(next, date.addingTimeInterval(0.5))
        }
        return WidgetKit.Timeline(entries: entries, policy: .after(date))
    }

    static var sample: RunningTimersEntry {
        let now = Date.now
        let tea = TimerDefinition(name: String(localized: "Tea"), colorHex: "#30A46C", symbol: "cup.and.saucer",
                                  kind: .countdown(180))
        let run = TimerRun(definition: tea, defaultCountIn: .off, startedAt: now.addingTimeInterval(-48))
        let timer = WidgetTimer(id: tea.id, name: tea.name, symbol: tea.symbol, colorHex: tea.colorHex,
                                kindLabel: tea.kind.label, canPause: true, canAddTime: true,
                                state: TimerDisplayState.make(definition: tea, run: run, now: now), computedAt: now)
        return RunningTimersEntry(date: now, timers: [timer])
    }
}

struct RunningTimersProvider: TimelineProvider {
    func placeholder(in context: Context) -> RunningTimersEntry {
        RunningTimersEntry(date: .now, timers: [])
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (RunningTimersEntry) -> Void) {
        let isPreview = context.isPreview
        Task { @MainActor in
            if isPreview {
                completion(RunningTimersSource.sample)
            } else {
                let now = Date.now
                completion(RunningTimersEntry(date: now, timers: RunningTimersSource.load().timers(at: now)))
            }
        }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (WidgetKit.Timeline<RunningTimersEntry>) -> Void) {
        Task { @MainActor in
            completion(RunningTimersSource.timeline(now: .now))
        }
    }
}

// MARK: - Widget

struct RunningTimersWidget: Widget {
    static let kind = "RunningTimersWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: RunningTimersProvider()) { entry in
            RunningTimersWidgetView(entry: entry)
        }
        .configurationDisplayName("Timers")
        .description("Your running timers at a glance, with pause and resume.")
        .supportedFamilies([
            .systemSmall, .systemMedium, .systemLarge,
            .accessoryRectangular, .accessoryCircular, .accessoryInline,
        ])
    }
}

struct RunningTimersWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: RunningTimersEntry

    var body: some View {
        let timers = entry.sorted
        switch family {
        case .systemSmall:
            SmallTimerView(timer: timers.first, reference: entry.date)
        case .systemMedium:
            TimerListView(timers: Array(timers.prefix(3)), reference: entry.date, showsHeader: false)
                .containerBackground(.background, for: .widget)
        case .systemLarge:
            TimerListView(timers: Array(timers.prefix(6)), reference: entry.date, showsHeader: true)
                .containerBackground(.background, for: .widget)
        case .accessoryCircular:
            AccessoryCircularTimerView(timer: entry.nextActive, reference: entry.date)
                .containerBackground(for: .widget) { Color.clear }
        case .accessoryRectangular:
            AccessoryRectangularTimerView(timer: entry.nextActive, idleCount: timers.count, reference: entry.date)
                .containerBackground(for: .widget) { Color.clear }
        case .accessoryInline:
            AccessoryInlineTimerView(timer: entry.nextActive, reference: entry.date)
                .containerBackground(for: .widget) { Color.clear }
        default:
            SmallTimerView(timer: timers.first, reference: entry.date)
        }
    }
}

// MARK: - Home Screen

/// Pause / resume / start / stop button for one timer, by state.
struct TimerActionButton: View {
    let timer: WidgetTimer
    var size: CGFloat = 34

    var body: some View {
        let entity = timer.entity
        Group {
            switch timer.state.phase {
            case .paused:
                Button(intent: ResumeTimerIntent(timer: entity)) {
                    icon("play.fill")
                }
                .accessibilityLabel(Text("Resume \(timer.name)"))
            case .countIn, .running, .overtime:
                if timer.canPause, timer.state.phase != .overtime {
                    Button(intent: PauseTimerIntent(timer: entity)) {
                        icon("pause.fill")
                    }
                    .accessibilityLabel(Text("Pause \(timer.name)"))
                } else {
                    Button(intent: StopTimerIntent(timer: entity)) {
                        icon("stop.fill")
                    }
                    .accessibilityLabel(Text("Stop \(timer.name)"))
                }
            case .idle, .finished:
                Button(intent: StartTimerIntent(timer: entity)) {
                    icon("play.fill")
                }
                .accessibilityLabel(Text("Start \(timer.name)"))
            }
        }
        .buttonStyle(.plain)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.subheadline.weight(.bold))
            .foregroundStyle(timer.state.phase == .overtime ? Color.overtime : timer.tint)
            .frame(width: size, height: size)
            .background(Circle().fill((timer.state.phase == .overtime ? Color.overtime : timer.tint).opacity(0.18)))
            .widgetAccentable()
    }
}

struct SmallTimerView: View {
    let timer: WidgetTimer?
    let reference: Date

    @ScaledMetric(relativeTo: .largeTitle) private var digitSize: CGFloat = 34

    var body: some View {
        if let timer {
            content(timer)
                .widgetURL(timerURL(timer.id))
                .containerBackground(for: .widget) { TintedWidgetBackground(tint: timer.tint) }
        } else {
            EmptyTimersView(compact: true)
                .containerBackground(.background, for: .widget)
        }
    }

    private func content(_ timer: WidgetTimer) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top) {
                ZStack {
                    TimerRing(state: timer.state, computedAt: timer.computedAt, tint: timer.tint, lineWidth: 4)
                    Image(systemName: timer.symbol)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(timer.tint)
                        .widgetAccentable()
                        .accessibilityHidden(true)
                }
                .frame(width: 40, height: 40)
                Spacer(minLength: 4)
                TimerActionButton(timer: timer, size: 32)
            }
            Spacer(minLength: 2)
            Text(timer.name)
                .font(.headline)
                .lineLimit(1)
            timer.subtitle
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            TimerTimeText(state: timer.state, reference: reference)
                .timerDigits(AppSettings.load().timerFontStyle, size: digitSize)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .widgetAccentable()
        }
        .accessibilityElement(children: .contain)
    }
}

struct TimerListView: View {
    let timers: [WidgetTimer]
    let reference: Date
    let showsHeader: Bool

    var body: some View {
        if timers.isEmpty {
            EmptyTimersView(compact: false)
        } else {
            let fontStyle = AppSettings.load().timerFontStyle
            VStack(alignment: .leading, spacing: 6) {
                if showsHeader {
                    HStack {
                        Label("Timers", systemImage: "timer")
                            .font(.headline)
                            .widgetAccentable()
                        Spacer()
                        let running = timers.filter { $0.state.isActive }.count
                        if running > 0 {
                            Text("\(running) active")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.bottom, 2)
                }
                ForEach(timers) { timer in
                    TimerRowView(timer: timer, reference: reference, fontStyle: fontStyle)
                    if timer.id != timers.last?.id { Divider() }
                }
                if showsHeader { Spacer(minLength: 0) }
            }
            .frame(maxHeight: .infinity, alignment: showsHeader ? .top : .center)
        }
    }
}

struct TimerRowView: View {
    let timer: WidgetTimer
    let reference: Date
    /// Typeface of the digits, read once per list.
    let fontStyle: TimerFontStyle

    @ScaledMetric(relativeTo: .title3) private var digitSize: CGFloat = 20

    var body: some View {
        HStack(spacing: 10) {
            Link(destination: timerURL(timer.id)) {
                HStack(spacing: 10) {
                    ZStack {
                        TimerRing(state: timer.state, computedAt: timer.computedAt, tint: timer.tint, lineWidth: 3)
                        Image(systemName: timer.symbol)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(timer.tint)
                            .widgetAccentable()
                            .accessibilityHidden(true)
                    }
                    .frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(timer.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        timer.subtitle
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    TimerTimeText(state: timer.state, reference: reference)
                        .timerDigits(fontStyle, size: digitSize)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 96, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
            TimerActionButton(timer: timer, size: 30)
        }
    }
}

struct EmptyTimersView: View {
    let compact: Bool

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "timer")
                .font(compact ? .title2 : .title)
                .foregroundStyle(.tint)
                .widgetAccentable()
                .accessibilityHidden(true)
            Text("No timers")
                .font(.headline)
            Text("Add a timer in the app.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Lock Screen

struct AccessoryCircularTimerView: View {
    let timer: WidgetTimer?
    let reference: Date

    @ScaledMetric(relativeTo: .caption2) private var digitSize: CGFloat = 12

    var body: some View {
        let fontStyle = AppSettings.load().timerFontStyle
        if let timer, let target = timer.state.countdownTarget {
            let range = timer.state.progressRange(computedAt: timer.computedAt) ?? min(reference, target)...target
            ProgressView(timerInterval: range, countsDown: true) {
                Image(systemName: timer.symbol)
                    .accessibilityHidden(true)
            } currentValueLabel: {
                Text(timerInterval: min(reference, target)...target, countsDown: true)
                    .timerDigits(fontStyle, size: digitSize)
                    .minimumScaleFactor(0.5)
            }
            .progressViewStyle(.circular)
            .widgetAccentable()
            .widgetURL(timerURL(timer.id))
            .accessibilityLabel(Text(timer.name))
        } else {
            ZStack {
                AccessoryWidgetBackground()
                if let timer {
                    VStack(spacing: 0) {
                        Image(systemName: timer.symbol)
                            .font(.caption)
                            .widgetAccentable()
                            .accessibilityHidden(true)
                        TimerTimeText(state: timer.state, reference: reference)
                            .timerDigits(fontStyle, size: digitSize)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    }
                    .padding(4)
                    .widgetURL(timerURL(timer.id))
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text(timer.name))
                } else {
                    Image(systemName: "timer")
                        .font(.title3)
                        .widgetAccentable()
                        .accessibilityLabel(Text("No running timers"))
                }
            }
        }
    }
}

struct AccessoryRectangularTimerView: View {
    let timer: WidgetTimer?
    let idleCount: Int
    let reference: Date

    @ScaledMetric(relativeTo: .title3) private var digitSize: CGFloat = 20

    var body: some View {
        if let timer {
            VStack(alignment: .leading, spacing: 1) {
                Label(timer.name, systemImage: timer.symbol)
                    .font(.headline)
                    .lineLimit(1)
                    .widgetAccentable()
                TimerTimeText(state: timer.state, reference: reference)
                    .timerDigits(AppSettings.load().timerFontStyle, size: digitSize)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                timer.subtitle
                    .font(.caption)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(timerURL(timer.id))
            .accessibilityElement(children: .combine)
        } else {
            VStack(alignment: .leading, spacing: 1) {
                Label("Timers", systemImage: "timer")
                    .font(.headline)
                    .widgetAccentable()
                Text("No running timers")
                    .font(.caption)
                if idleCount > 0 {
                    Text("\(idleCount) ready")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
}

struct AccessoryInlineTimerView: View {
    let timer: WidgetTimer?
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
                Image(systemName: timer.symbol)
            }
            .widgetURL(timerURL(timer.id))
        } else {
            Label("No running timers", systemImage: "timer")
        }
    }
}
