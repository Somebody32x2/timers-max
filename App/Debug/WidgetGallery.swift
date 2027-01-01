#if DEBUG
import SwiftUI
import TimerKit
import WidgetKit

/// The Home Screen and Lock Screen widgets in every state, at their sizes on an iPhone, for
/// screenshots: a test can't place a widget. Opened with `-uitest -widgetGallery`;
/// `-galleryPage <n>` picks the first page shown.
///
/// Outside a widget nothing draws `containerBackground`, content margins or the system's tinting,
/// so each cell adds the background and margins itself.
struct WidgetGallery: View {
    private static let pageCount = 7

    @State private var page = min(max(UserDefaults.standard.integer(forKey: "galleryPage"), 1), WidgetGallery.pageCount)

    var body: some View {
        VStack(spacing: 4) {
            Button {
                page = page % Self.pageCount + 1
            } label: {
                Text(verbatim: "Page \(page) of \(Self.pageCount)")
                    .font(.footnote)
                    .frame(maxWidth: .infinity)
                    .frame(height: 24)
            }
            .accessibilityIdentifier("widgetGallery.next")
            pageContent(Samples(now: .now))
                .id(page)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .background(Color(.systemGray5))
    }

    @ViewBuilder private func pageContent(_ samples: Samples) -> some View {
        switch page {
        case 1: statesPage(samples)
        case 2: moreStatesPage(samples)
        case 3: lockScreenPage(samples)
        case 4: textSizeAndDarkPage(samples)
        case 5: runningTimersPage(samples)
        case 6: presetsPage(samples)
        default: renderingModesPage(samples)
        }
    }

    // MARK: Pages

    private func statesPage(_ samples: Samples) -> some View {
        pairs(samples.mainStates) { state in
            oneTimer(state.caption, samples.entry(state.timer), .systemSmall)
        }
    }

    private func moreStatesPage(_ samples: Samples) -> some View {
        let cells: [(caption: String, entry: OneTimerEntry)] = [
            ("stopwatch paused", samples.entry(samples.stopwatchPaused)),
            ("alarm idle", samples.entry(samples.alarmIdle)),
            ("alarm on", samples.entry(samples.alarmOn)),
            ("no timers", OneTimerEntry(RunningTimersEntry(date: samples.now, timers: []), chosen: nil)),
            ("deleted choice", OneTimerEntry(RunningTimersEntry(date: samples.now, timers: [samples.idle]),
                                             chosen: UUID())),
            ("long name, over an hour", samples.entry(samples.longName)),
        ]
        return pairs(cells) { oneTimer($0.caption, $0.entry, .systemSmall) }
    }

    private func lockScreenPage(_ samples: Samples) -> some View {
        VStack(spacing: 2) {
            ForEach(samples.mainStates) { state in
                accessoryRow(state, samples: samples, mode: .vibrant)
            }
        }
    }

    private func textSizeAndDarkPage(_ samples: Samples) -> some View {
        let states = [Sample(caption: "idle", timer: samples.idle), Sample(caption: "running", timer: samples.running),
                      Sample(caption: "overtime", timer: samples.overtime)]
        return VStack(spacing: 4) {
            ForEach(states) { state in
                HStack(spacing: 16) {
                    // The widget caps the text size itself.
                    oneTimer("\(state.caption), accessibility 5", samples.entry(state.timer), .systemSmall)
                        .dynamicTypeSize(.accessibility5)
                    oneTimer("\(state.caption), dark", samples.entry(state.timer), .systemSmall, dark: true)
                }
            }
        }
    }

    private func runningTimersPage(_ samples: Samples) -> some View {
        let full = RunningTimersEntry(date: samples.now, timers: [samples.running, samples.paused,
                                                                 samples.overtime, samples.idle])
        let empty = RunningTimersEntry(date: samples.now, timers: [])
        return VStack(spacing: 4) {
            HStack(spacing: 16) {
                runningTimers("running timers", full, .systemSmall)
                runningTimers("running timers, empty", empty, .systemSmall)
            }
            runningTimers("running timers medium", full, .systemMedium)
            runningTimers("running timers medium, empty", empty, .systemMedium)
        }
    }

    private func presetsPage(_ samples: Samples) -> some View {
        let presets = WidgetSnapshot.presetEntries
        let full = PresetsEntry(date: samples.now, presets: presets, selected: presets.first)
        let empty = PresetsEntry(date: samples.now, presets: [], selected: nil)
        return VStack(spacing: 4) {
            HStack(spacing: 16) {
                quickStart("presets", full, .systemSmall)
                quickStart("presets, empty", empty, .systemSmall)
            }
            quickStart("presets medium", full, .systemMedium)
            quickStart("presets medium, empty", empty, .systemMedium)
        }
    }

    /// Only what the views themselves do in these modes; the system's tinting is not applied.
    private func renderingModesPage(_ samples: Samples) -> some View {
        let states = [Sample(caption: "running", timer: samples.running), Sample(caption: "idle", timer: samples.idle)]
        return VStack(spacing: 4) {
            ForEach([WidgetRenderingMode.accented, .vibrant], id: \.description) { mode in
                HStack(spacing: 16) {
                    ForEach(states) { state in
                        oneTimer("\(state.caption), \(mode == .accented ? "accented" : "vibrant")",
                                 samples.entry(state.timer), .systemSmall, glass: true)
                            .environment(\.widgetRenderingMode, mode)
                    }
                }
            }
            // The vibrant Lock Screen sizes are page 3.
            ForEach(states) { state in
                accessoryRow(Sample(caption: "\(state.caption), accented", timer: state.timer),
                             samples: samples, mode: .accented)
            }
        }
    }

    // MARK: Cells

    private func pairs<Item>(_ items: [Item], @ViewBuilder cell: @escaping (Item) -> some View) -> some View {
        VStack(spacing: 4) {
            ForEach(Array(stride(from: 0, to: items.count, by: 2)), id: \.self) { index in
                HStack(spacing: 16) {
                    cell(items[index])
                    if index + 1 < items.count { cell(items[index + 1]) }
                }
            }
        }
    }

    private func accessoryRow(_ state: Sample, samples: Samples, mode: WidgetRenderingMode) -> some View {
        HStack(spacing: 16) {
            oneTimer(state.caption, samples.entry(state.timer), .accessoryRectangular)
            oneTimer(state.caption, samples.entry(state.timer), .accessoryCircular)
        }
        .environment(\.widgetRenderingMode, mode)
    }

    private func oneTimer(_ caption: String, _ entry: OneTimerEntry, _ family: WidgetFamily,
                          dark: Bool = false, glass: Bool = false) -> some View {
        var tint: Color?
        if case .timer(let timer) = entry.content { tint = timer.tint }
        return cell(caption, family, tint: tint, dark: dark, glass: glass) {
            OneTimerFamilyView(entry: entry, family: family)
        }
    }

    private func runningTimers(_ caption: String, _ entry: RunningTimersEntry, _ family: WidgetFamily) -> some View {
        cell(caption, family, tint: family == .systemSmall ? entry.sorted.first?.tint : nil) {
            RunningTimersFamilyView(entry: entry, family: family)
        }
    }

    private func quickStart(_ caption: String, _ entry: PresetsEntry, _ family: WidgetFamily) -> some View {
        cell(caption, family) {
            PresetsFamilyView(entry: entry, family: family)
        }
    }

    /// One widget at its size. `tint` is the timer's tinted background, else the plain one;
    /// Lock Screen sizes and `glass` get a dark, blurred-looking one.
    private func cell(_ caption: String, _ family: WidgetFamily, tint: Color? = nil, dark: Bool = false,
                      glass: Bool = false, @ViewBuilder widget: () -> some View) -> some View {
        let size: CGSize
        let margin: CGFloat
        let radius: CGFloat
        switch family {
        case .systemMedium: (size, margin, radius) = (CGSize(width: 364, height: 170), 16, 24)
        case .accessoryRectangular: (size, margin, radius) = (CGSize(width: 172, height: 76), 0, 14)
        case .accessoryCircular: (size, margin, radius) = (CGSize(width: 76, height: 76), 0, 38)
        default: (size, margin, radius) = (CGSize(width: 170, height: 170), 16, 24)
        }
        let lockScreen = glass || family == .accessoryRectangular || family == .accessoryCircular
        return VStack(spacing: 2) {
            Text(verbatim: caption)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: size.width, height: 12)
            widget()
                .padding(margin)
                .frame(width: size.width, height: size.height)
                .background {
                    if lockScreen {
                        LinearGradient(colors: [Color(white: 0.28), Color(red: 0.08, green: 0.1, blue: 0.18)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    } else if let tint {
                        TintedWidgetBackground(tint: tint)
                    } else {
                        Rectangle().fill(.background)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                // The widget extension has no accent color of its own.
                .tint(.blue)
                .environment(\.colorScheme, dark || lockScreen ? .dark : .light)
                .allowsHitTesting(false)
        }
    }
}

private struct Sample: Identifiable {
    let caption: String
    let timer: WidgetTimer
    var id: String { caption }
}

/// Timers made as the widget provider makes them, from runs started fixed times before `now`.
@MainActor
private struct Samples {
    let now: Date
    let idle, running, countIn, segment, paused, overtime, finished: WidgetTimer
    let stopwatch, stopwatchPaused, alarmIdle, alarmOn, longName: WidgetTimer

    var mainStates: [Sample] {
        [Sample(caption: "idle", timer: idle), Sample(caption: "running", timer: running),
         Sample(caption: "count-in", timer: countIn), Sample(caption: "program segment", timer: segment),
         Sample(caption: "paused", timer: paused), Sample(caption: "overtime", timer: overtime),
         Sample(caption: "finished", timer: finished), Sample(caption: "stopwatch running", timer: stopwatch)]
    }

    init(now: Date) {
        self.now = now
        let amount = AppSettings.load().quickAddAmounts.first
        func timer(_ name: String, _ symbol: String, _ colorHex: String, _ kind: TimerKind,
                   countIn: CountIn = .off, overcount: Bool = true,
                   startedAgo: TimeInterval? = nil, pausedAgo: TimeInterval? = nil) -> WidgetTimer {
            let definition = TimerDefinition(name: name, colorHex: colorHex, symbol: symbol, kind: kind,
                                             countIn: countIn, overcount: overcount)
            let run = startedAgo.map { ago in
                var run = TimerRun(definition: definition, defaultCountIn: .off,
                                   startedAt: now.addingTimeInterval(-ago))
                if let pausedAgo { run.pause(at: now.addingTimeInterval(-pausedAgo)) }
                run.advance(to: now)
                return run
            }
            return RunningTimersSource.timer(id: definition.id, definition: definition, run: run, at: now,
                                             defaultAmount: amount)
        }

        idle = timer("Tea", "cup.and.saucer", "#30A46C", .countdown(180))
        running = timer("Pasta", "fork.knife", "#F76808", .countdown(600), startedAgo: 132)
        countIn = timer("Plank", "figure.core.training", "#6E56CF", .countdown(90),
                        countIn: CountIn(seconds: 60), startedAgo: 5)
        let intervals = Program(nodes: [.segment(Segment(role: .work, duration: 300)),
                                        .segment(Segment(role: .rest, duration: 120))], rounds: 4)
        segment = timer("Intervals", "flame", "#E5484D", .program(intervals), startedAgo: 450)
        paused = timer("Laundry", "washer", "#0091FF", .countdown(2700), startedAgo: 900, pausedAgo: 60)
        overtime = timer("Eggs", "frying.pan", "#FFB224", .countdown(360), startedAgo: 395)
        finished = timer("Break", "bell", "#12A594", .countdown(60), overcount: false, startedAgo: 90)
        stopwatch = timer("Run", "stopwatch", "#3E63DD", .stopwatch, startedAgo: 754)
        stopwatchPaused = timer("Run", "stopwatch", "#3E63DD", .stopwatch, startedAgo: 754, pausedAgo: 30)
        alarmIdle = timer("Wake up", "alarm", "#8E4EC6", .alarm(ClockTime(hour: 7, minute: 30)))
        let later = Calendar.current.dateComponents([.hour, .minute], from: now.addingTimeInterval(2 * 3600))
        alarmOn = timer("Wake up", "alarm", "#8E4EC6",
                        .alarm(ClockTime(hour: later.hour ?? 0, minute: later.minute ?? 0)), startedAgo: 60)
        longName = timer("Sourdough bread, second rise", "oven", "#D6409F", .countdown(7200), startedAgo: 600)
    }

    /// The entry of a widget set to `timer`.
    func entry(_ timer: WidgetTimer) -> OneTimerEntry {
        OneTimerEntry(RunningTimersEntry(date: now, timers: [timer]), chosen: timer.id)
    }
}
#endif
