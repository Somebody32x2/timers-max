import SwiftUI
import TimerKit

/// "On Apple Watch" at the top of the board: a list section or a block of tiles.
/// Empty without a watch or without runs on it. The runs are copies of the
/// watch's: they are only shown and sent commands, never stored in a `TimerItem`
/// or alerted here.
struct WatchRunsSection: View {
    let style: TimerCardView.Style
    /// The board's grid columns, for tiles.
    var columns: [GridItem] = []
    /// False while the board is filtered.
    var isShown = true

    /// When a run was last due to disappear; setting it redraws the section.
    @State private var expired = Date.distantPast

    var body: some View {
        if isShown, let link = SystemServices.watchLink, link.isAvailable {
            section(link, runs: link.peerRuns(now: max(expired, .now)))
        }
    }

    @ViewBuilder private func section(_ link: SyncLink, runs: [TimerRun]) -> some View {
        if !runs.isEmpty {
            // Just past the 60 s a finished countdown stays listed.
            let nextExpiry = runs.compactMap { run in
                run.definition.overcount ? nil : run.finishDate?.addingTimeInterval(61)
            }.min()
            let header = Text("On Apple Watch")
                .task(id: nextExpiry) {
                    guard let nextExpiry,
                          (try? await Task.sleep(for: .seconds(max(0, nextExpiry.timeIntervalSinceNow)))) != nil
                    else { return }
                    expired = .now
                }
            switch style {
            case .row:
                Section {
                    ForEach(runs) { WatchRunCard(run: $0, link: link, style: style) }
                } header: {
                    header
                } footer: {
                    if link.isPeerOutdated { Text("Update Timers Max on your watch") }
                }
            case .tile:
                VStack(alignment: .leading, spacing: 8) {
                    header
                        .font(.headline)
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                    if link.isPeerOutdated {
                        Text("Update Timers Max on your watch")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(runs) { WatchRunCard(run: $0, link: link, style: style) }
                    }
                }
                .padding([.horizontal, .top])
            }
        }
    }
}

/// One run owned by the watch, styled like `TimerCardView`. Its buttons only send
/// commands: the card changes when the watch's answer updates the mirror.
private struct WatchRunCard: View {
    let run: TimerRun
    let link: SyncLink
    let style: TimerCardView.Style

    @Environment(TimerService.self) private var service
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .largeTitle) private var tileDigits: CGFloat = 38
    @ScaledMetric(relativeTo: .title) private var rowDigits: CGFloat = 28
    @ScaledMetric(relativeTo: .body) private var rowRing: CGFloat = 44
    /// The last command from this card did not reach the watch.
    @State private var notReachable = false
    @State private var confirmsStop = false

    var body: some View {
        TimelineView(TimerFace.schedule(for: run, now: .now)) { context in
            let face = TimerFace(definition: run.definition, run: run, at: context.date)
            switch style {
            case .tile: tile(face)
            case .row: row(face)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(AccessibilityID.watchRun).\(run.definition.name)")
        .onChange(of: link.isReachable) { _, reachable in
            if reachable { notReachable = false }
        }
        .confirmationDialog(Text("Stop “\(run.definition.name)”?"), isPresented: $confirmsStop,
                            titleVisibility: .visible) {
            Button("Stop Timer", role: .destructive) { send(.stop(runID: run.id)) }
        } message: {
            Text("The current run ends and can’t be resumed.")
        }
    }

    // MARK: Layouts

    private func tile(_ face: TimerFace) -> some View {
        let tint = Color(hex: face.tintHex)
        return VStack(alignment: .leading, spacing: 10) {
            summary(face) {
                HStack(alignment: .top) {
                    Image(systemName: run.definition.symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tint)
                        .frame(width: 30, height: 30)
                        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    Spacer(minLength: 4)
                    badge(face)
                }
                Text(run.definition.name)
                    .font(.headline)
                    .lineLimit(2)
                Text(caption(face))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                timeText(face, size: tileDigits)
            }
            ProgressBar(progress: face.progress, tint: face.isOvertime ? .red : tint)
            HStack(spacing: 8) {
                notes
                    .frame(maxWidth: .infinity, alignment: .leading)
                // The row of buttons has no room for it on a small iPhone.
                if link.pending.contains(run.id) { ProgressView().controlSize(.small) }
            }
            if showsControls {
                HStack(spacing: 8) {
                    extraButton(face)
                    Spacer(minLength: 0)
                    stopButton
                    pauseButton(face)
                }
                .disabled(link.pending.contains(run.id))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0 : 0.05), radius: 8, y: 2)
    }

    private func row(_ face: TimerFace) -> some View {
        let tint = Color(hex: face.tintHex)
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return VStack(alignment: .leading, spacing: 8) {
            layout {
                HStack(spacing: 12) {
                    ZStack {
                        ProgressRing(progress: face.progress, tint: face.isOvertime ? .red : tint, lineWidth: 4)
                        Image(systemName: run.definition.symbol)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(tint)
                    }
                    .frame(width: rowRing, height: rowRing)
                    .accessibilityHidden(true)
                    summary(face) {
                        Text(run.definition.name)
                            .font(.headline)
                            .lineLimit(2)
                        HStack(spacing: 6) {
                            Text(caption(face))
                                .lineLimit(stacked ? nil : 1)
                            badge(face)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        timeText(face, size: rowDigits)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if showsControls {
                    HStack(spacing: 8) {
                        if link.pending.contains(run.id) { ProgressView() }
                        extraButton(face)
                            .fixedSize()
                        stopButton
                        pauseButton(face)
                    }
                    .disabled(link.pending.contains(run.id))
                }
            }
            notes
        }
        .padding(.vertical, 4)
    }

    // MARK: Pieces

    /// A command under way keeps its spinner even if the watch drops out of reach.
    private var showsControls: Bool { link.isReachable || link.pending.contains(run.id) }

    /// Name, state and time as one VoiceOver element.
    private func summary<Content: View>(_ face: TimerFace, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4, content: content)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: [
                run.definition.name, face.phaseLabel, face.spokenTime(definition: run.definition),
            ].joined(separator: ", ")))
            .accessibilityAddTraits(.updatesFrequently)
    }

    private func timeText(_ face: TimerFace, size: CGFloat) -> some View {
        let animated = !reduceMotion && !face.isStopwatch
        return Text(face.headline)
            .timerDigits(service.settings.timerFontStyle, size: size)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .foregroundStyle(face.isOvertime ? Color.red : (face.phase == .finished ? Color.secondary : Color.primary))
            .contentTransition(animated ? .numericText(countsDown: !face.isOvertime) : .identity)
            .animation(animated ? .snappy : nil, value: face.headline)
    }

    /// Segment, step and round, or the kind of a plain timer.
    private func caption(_ face: TimerFace) -> String {
        let parts = [face.segmentName, face.stepText, face.cycleText.map { String(localized: "Round \($0)") }]
            .compactMap(\.self)
        return parts.isEmpty ? KindText.label(run.definition.kind) : parts.joined(separator: " · ")
    }

    @ViewBuilder private func badge(_ face: TimerFace) -> some View {
        switch face.phase {
        case .overtime: StateBadge(text: String(localized: "Overtime"), tint: .red)
        case .paused: StateBadge(text: String(localized: "Paused"), tint: .orange)
        case .finished: StateBadge(text: String(localized: "Done"), tint: .green)
        case .countIn: StateBadge(text: String(localized: "Get ready"), tint: .blue)
        case .idle, .running: EmptyView()
        }
    }

    /// Where the alerts happen, and why a command can't or didn't go through.
    private var notes: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(run.definition.neverAlerts ? "On Apple Watch" : "Alerts on Apple Watch", systemImage: "applewatch")
            if notReachable {
                Label("Apple Watch not reachable", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            if !showsControls {
                Text("Open Timers Max on your watch to control this timer")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    // MARK: Buttons

    private func send(_ action: SyncCommand.Action) {
        notReachable = false
        Task {
            // A refusal needs no note: the watch's answer already updated the card.
            if await !link.perform(action) { notReachable = link.failure == .notReachable }
        }
    }

    /// The rule of `RunEndingAction.needsConfirmation`, for a run without a timer here:
    /// past its first seconds and not yet at zero, where Stop only dismisses it.
    private func stop() {
        let snapshot = run.snapshot(at: .now)
        let isPastZero = switch snapshot.position {
        case .overtime, .finished: true
        case .countIn, .running, .stopwatch: false
        }
        if run.isEnded || isPastZero || snapshot.elapsed <= 5 {
            send(.stop(runID: run.id))
        } else {
            confirmsStop = true
        }
    }

    /// "Lap" for a running stopwatch, else "+10s" with the first quick-add amount; just
    /// the symbol when the tile is too narrow.
    @ViewBuilder private func extraButton(_ face: TimerFace) -> some View {
        if face.isStopwatch {
            if face.phase == .running {
                fittingButton(Text("Lap"), symbol: "flag.fill",
                              label: Text(verbatim: "\(String(localized: "Lap")) \(run.definition.name)")) {
                    send(.lap(runID: run.id))
                }
            }
        } else if face.phase == .running || face.phase == .paused || face.phase == .overtime,
                  let amount = (run.definition.quickAdd.map(QuickAdd.normalized) ?? service.settings.quickAddAmounts).first {
            fittingButton(Text(QuickAdd.label(amount)), symbol: "plus",
                          label: Text("Add \(TimeFormat.spoken(amount)) to \(run.definition.name)")) {
                send(.addTime(runID: run.id, seconds: amount))
            }
        }
    }

    private func fittingButton(_ title: Text, symbol: String, label: Text, action: @escaping () -> Void) -> some View {
        ViewThatFits(in: .horizontal) {
            Button(action: action) {
                title
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minHeight: 24)
            }
            .buttonBorderShape(.capsule)
            .accessibilityLabel(label)
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.body.weight(.semibold))
                    .frame(width: 24, height: 24)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
            .buttonBorderShape(.circle)
            .accessibilityLabel(label)
        }
        .buttonStyle(.bordered)
        .tint(.primary)
    }

    private var stopButton: some View {
        Button(action: stop) {
            Image(systemName: "stop.fill")
                .font(.body.weight(.semibold))
                .frame(width: 24, height: 24)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.circle)
        .tint(.primary)
        .accessibilityLabel(Text("Stop \(run.definition.name)"))
    }

    @ViewBuilder private func pauseButton(_ face: TimerFace) -> some View {
        if face.phase == .paused {
            prominent(String(localized: "Resume"), symbol: "play.fill") { send(.resume(runID: run.id)) }
        } else if face.phase == .running || face.phase == .countIn, run.canPause {
            prominent(String(localized: "Pause"), symbol: "pause.fill") { send(.pause(runID: run.id)) }
        }
    }

    private func prominent(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .frame(width: 30, height: 30)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.circle)
        .tint(.primary)
        .foregroundStyle(Color(uiColor: .systemBackground))
        .accessibilityLabel(Text(verbatim: "\(title) \(run.definition.name)"))
    }
}
