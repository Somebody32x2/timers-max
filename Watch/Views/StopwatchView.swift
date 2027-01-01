import SwiftUI
import TimerKit

/// Stopwatch in two vertical pages: the running time with a Lap button that can be hit
/// without looking, then the laps.
struct StopwatchView: View {
    let run: WatchRun

    @Environment(WatchModel.self) private var model
    @Environment(\.isLuminanceReduced) private var isDimmed
    /// Number of the lap just taken, while its result shows.
    @State private var flashedLap: Int?

    private var isEnded: Bool { run.run.isEnded }
    private var isPaused: Bool { run.run.isPaused }
    private var isRunning: Bool { !isEnded && !isPaused }

    var body: some View {
        TabView {
            timingPage
            lapsPage
        }
        .tabViewStyle(.verticalPage)
        .onChange(of: run.run.laps.count) { old, new in
            flashedLap = new > old ? new : nil
        }
        .task(id: flashedLap) {
            guard flashedLap != nil else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { flashedLap = nil }
        }
    }

    // MARK: Timing

    private var timingPage: some View {
        GeometryReader { proxy in
            VStack(spacing: 4) {
                TimelineView(.animation(minimumInterval: 0.1, paused: !isRunning || isDimmed)) { context in
                    // A paused schedule keeps an old date: frozen and dimmed values are read now.
                    readout(at: isRunning && !isDimmed ? context.date : .now, height: proxy.size.height)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                // Of the 153 pt on 40 mm: 64 for the buttons leaves 85 for 37 pt digits and two lines.
                buttons
                    .frame(height: proxy.size.height * 0.42)
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 4)
        .ignoresSafeArea(edges: .bottom)
        .toolbar {
            // Stop only shows next to Resume: an ended stopwatch can't go on, so it takes two taps.
            if isRunning {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.togglePause(run)
                    } label: {
                        Image(systemName: "pause.fill")
                    }
                    .disabled(model.isPending(run))
                    .accessibilityLabel(Text("Pause"))
                    .accessibilityIdentifier("watch.run.pause")
                }
            }
        }
    }

    private func readout(at date: Date, height: CGFloat) -> some View {
        let snapshot = run.run.snapshot(at: date)
        let laps = run.run.laps
        let split = max(0, snapshot.elapsed - (laps.last?.elapsed ?? 0))
        let countInLeft: TimeInterval = if case .countIn(let left) = snapshot.position { left } else { 0 }
        // When the total was or will be 0. Dimmed, times count from (or down to) their own zero.
        let zero = date.addingTimeInterval(countInLeft - snapshot.elapsed)
        let font = model.service.settings.timerFontStyle
        return VStack(spacing: 0) {
            total(snapshot, zero: zero)
                .timerDigits(font, size: min(44, height * 0.24))
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Total time"))
                .accessibilityValue(Text(verbatim: WatchStyle.spokenTime(run.run, at: date)))
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityIdentifier("watch.run.time")
                // With larger text the lines below give way, not the digits.
                .layoutPriority(1)
            Group {
                if let flashedLap, let lap = laps.first(where: { $0.index == flashedLap }) {
                    lapLine(lap.index) {
                        Text(verbatim: TimeFormat.clock(lap.split, fractional: true))
                    }
                    .foregroundStyle(.yellow)
                    // Against the laps before it, so a new best shows as faster.
                    difference(lap.split, to: laps.lazy.filter { $0.index < lap.index }.map(\.split).min())
                } else {
                    lapLine(laps.count + 1) {
                        if isDimmed, isRunning {
                            Text(zero.addingTimeInterval(laps.last?.elapsed ?? 0), style: .timer)
                        } else {
                            Text(verbatim: TimeFormat.clock(split, fractional: true))
                        }
                    }
                    if isEnded {
                        Text("Done")
                            .foregroundStyle(.secondary)
                    } else if !isDimmed {
                        difference(split, to: laps.lazy.map(\.split).min())
                    }
                }
            }
            .font(.headline)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        }
    }

    @ViewBuilder private func total(_ snapshot: RunSnapshot, zero: Date) -> some View {
        if isDimmed, isRunning {
            Text(zero, style: .timer)
        } else if snapshot.isCountingIn {
            Text(verbatim: snapshot.primaryText)
        } else {
            Text(verbatim: TimeFormat.clock(snapshot.elapsed, fractional: true))
        }
    }

    private func lapLine(_ number: Int, @ViewBuilder time: () -> some View) -> some View {
        HStack(spacing: 6) {
            if run.isRemote {
                Image(systemName: "iphone")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(Text("On iPhone"))
            }
            Text("Lap \(number)")
                .foregroundStyle(.secondary)
            time()
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("watch.lap.current")
    }

    private func difference(_ split: TimeInterval, to best: TimeInterval?) -> some View {
        Group {
            if let best {
                WatchDifferenceText(difference: split - best)
            } else {
                Text("First lap")
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("watch.lap.difference")
    }

    // MARK: Buttons

    @ViewBuilder private var buttons: some View {
        let isPending = model.isPending(run)
        let tint = Color(hex: run.run.definition.colorHex)
        if isEnded {
            Button {
                if run.isRemote { model.stop(run) } else { model.dismiss(run) }
            } label: {
                bigLabel("Dismiss", symbol: "checkmark", isPending: isPending)
            }
            .buttonStyle(WatchBlockButtonStyle(fill: tint))
            .handGestureShortcut(.primaryAction)
            .disabled(isPending)
        } else if isPaused {
            HStack(spacing: 4) {
                Button {
                    model.togglePause(run)
                } label: {
                    bigLabel("Resume", symbol: "play.fill", isPending: isPending)
                }
                .buttonStyle(WatchBlockButtonStyle(fill: .green))
                .handGestureShortcut(.primaryAction)
                .accessibilityIdentifier("watch.run.pause")
                Button {
                    model.stop(run)
                } label: {
                    bigLabel("Stop", symbol: "xmark", isPending: false)
                }
                .buttonStyle(WatchBlockButtonStyle(fill: .red))
                .accessibilityIdentifier("watch.run.stop")
            }
            .disabled(isPending)
        } else {
            lapButton(isPending: isPending)
        }
    }

    private func lapButton(isPending: Bool) -> some View {
        let now = Date.now
        let countInEnd = run.run.clock.date(forElapsed: run.run.timeline.countIn) ?? now
        // The end of a count-in changes nothing stored, so only a schedule can enable the button.
        return TimelineView(.explicit(countInEnd > now ? [now, countInEnd] : [now])) { context in
            Button {
                model.lap(run)
            } label: {
                bigLabel("Lap", symbol: "flag.fill", isPending: isPending)
            }
            .buttonStyle(WatchBlockButtonStyle(fill: .blue))
            .handGestureShortcut(.primaryAction)
            .disabled(isPending || context.date < countInEnd)
            .accessibilityIdentifier("watch.lap.button")
        }
    }

    private func bigLabel(_ title: LocalizedStringKey, symbol: String, isPending: Bool) -> some View {
        VStack(spacing: 2) {
            if isPending {
                ProgressView().fixedSize()
            } else {
                Image(systemName: symbol)
                    .accessibilityHidden(true)
            }
            Text(title)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .font(.title3.weight(.bold))
        // Half a 40 mm screen holds "Fortsetzen" up to here.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    // MARK: Laps

    private var lapsPage: some View {
        let stats = LapStats(laps: run.run.laps)
        return List {
            if stats.entries.isEmpty {
                Text("No laps yet")
                    .foregroundStyle(.secondary)
            }
            ForEach(stats.entries.reversed()) { entry in
                lapRow(entry, stats: stats)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if !run.isRemote, !isEnded, entry.index == stats.entries.last?.index {
                            Button("Undo Lap", systemImage: "arrow.uturn.backward", role: .destructive) {
                                model.undoLap(run)
                            }
                        }
                    }
            }
            if let best = stats.best, let mean = stats.mean {
                Section {
                    summaryRow("Best", split: best.split)
                    summaryRow("Average", split: mean)
                }
            }
            if run.isRemote, !isEnded {
                Button("Alert on Watch", systemImage: "applewatch.radiowaves.left.and.right") {
                    model.alertHere(run)
                }
                .disabled(model.isPending(run))
                .accessibilityIdentifier("watch.run.alertHere")
            }
        }
        .navigationTitle("Laps")
        .toolbar {
            // Laps go on while reading them. With a first lap taken, no count-in is left to wait for.
            if isRunning, !stats.entries.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.lap(run)
                    } label: {
                        Image(systemName: "flag.fill")
                    }
                    .handGestureShortcut(.primaryAction)
                    .disabled(model.isPending(run))
                    .accessibilityLabel(Text("Lap"))
                    .accessibilityIdentifier("watch.lap.listButton")
                }
            }
        }
    }

    private func lapRow(_ entry: LapStats.Entry, stats: LapStats) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text("Lap \(entry.index)")
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                switch stats.rank(of: entry.index) {
                case .best: Text("Best").foregroundStyle(.green)
                case .slowest: Text("Slowest").foregroundStyle(.red)
                case LapStats.Rank.none: EmptyView()
                }
            }
            .font(.caption2)
            ViewThatFits(in: .horizontal) {
                HStack {
                    split(entry.split)
                    Spacer(minLength: 4)
                    lapDifference(entry, stats: stats)
                }
                VStack(alignment: .leading, spacing: 0) {
                    split(entry.split)
                    lapDifference(entry, stats: stats)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("watch.lap.row.\(entry.index)")
    }

    private func split(_ seconds: TimeInterval) -> some View {
        Text(verbatim: TimeFormat.clock(seconds, fractional: true))
            .font(.headline)
            .monospacedDigit()
            .lineLimit(1)
    }

    @ViewBuilder private func lapDifference(_ entry: LapStats.Entry, stats: LapStats) -> some View {
        if let difference = stats.difference(of: entry.index, to: .best) {
            WatchDifferenceText(difference: difference)
                .font(.footnote)
                .lineLimit(1)
        }
    }

    private func summaryRow(_ title: LocalizedStringKey, split seconds: TimeInterval) -> some View {
        HStack {
            Text(title)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            split(seconds)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A button that fills all the space it is given, so it is hit without looking.
private struct WatchBlockButtonStyle: ButtonStyle {
    let fill: Color

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isLuminanceReduced) private var isDimmed

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        configuration.label
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(isDimmed ? fill : .white)
            .background(fill.opacity(isDimmed ? 0.15 : (configuration.isPressed ? 0.6 : 0.85)), in: shape)
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(shape)
    }
}
