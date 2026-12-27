import SwiftUI
import TimerKit

/// One countdown, alarm or program. The first screenful is the ring and its buttons;
/// scrolling down reveals the next segment, more "+N" amounts and, for an iPhone run,
/// who alerts and "Alert on Watch".
struct RunView: View {
    let run: WatchRun

    @Environment(WatchModel.self) private var model
    @State private var confirmsStop = false

    var body: some View {
        TimelineView(RunSchedule(run: run.run)) { context in
            let definition = run.run.definition
            let state = TimerDisplayState.make(definition: definition, run: run.run, now: context.date)
            let isFinished = run.run.isEnded || state.phase == .finished
            let next = isFinished ? nil : nextSegment(at: context.date)
            let amounts = run.run.canAddTime ? model.quickAdd(for: run) : []
            ScrollView {
                VStack(spacing: 8) {
                    // On 40 mm 138 pt are visible: a 16 pt status and 44 pt buttons leave a program
                    // a 70 pt ring with 19 pt digits. Larger text must not take more from it.
                    VStack(spacing: 4) {
                        header(state, isFinished: isFinished)
                            .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        ring(state, at: context.date)
                        controls(state, isFinished: isFinished, amount: amounts.first)
                            .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    }
                    .containerRelativeFrame(.vertical)
                    details(next: next, amounts: amounts.dropFirst())
                }
            }
        }
        .navigationTitle(run.run.definition.name)
        .confirmationDialog(Text("Stop “\(run.run.definition.name)”?"), isPresented: $confirmsStop,
                            titleVisibility: .visible) {
            Button("Stop Timer", role: .destructive) { model.stop(run) }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: First screen

    @ViewBuilder private func header(_ state: TimerDisplayState, isFinished: Bool) -> some View {
        let status = isFinished ? String(localized: "Done") : state.statusLine(name: run.run.definition.name)
        if !status.isEmpty {
            Text(status)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(tint(state))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }

    private func ring(_ state: TimerDisplayState, at date: Date) -> some View {
        WatchRing(remaining: state.remainingFraction, tint: tint(state)) { diameter in
            WatchTimeText(state: state, reference: date)
                .timerDigits(model.service.settings.timerFontStyle, size: diameter * 0.27)
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: run.run.definition.name))
                .accessibilityValue(Text(verbatim: WatchStyle.spokenTime(run.run, at: date)))
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityIdentifier("watch.run.time")
        }
    }

    private func controls(_ state: TimerDisplayState, isFinished: Bool, amount: TimeInterval?) -> some View {
        let isPending = model.isPending(run)
        return HStack(spacing: 6) {
            if isFinished {
                Button {
                    // The iPhone clears its own runs when told to stop them.
                    if run.isRemote { model.stop(run) } else { model.dismiss(run) }
                } label: {
                    buttonLabel(isPending: isPending) { Text("Dismiss") }
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(hex: run.run.definition.colorHex))
                .handGestureShortcut(.primaryAction)
            } else if state.phase == .overtime {
                // A double tap silences a ringing timer; pausing its overtime would only keep it around.
                stopButton(isPending: isPending)
                    .buttonStyle(.borderedProminent)
                    .handGestureShortcut(.primaryAction)
            } else {
                stopButton(isPending: isPending && !run.run.canPause)
                if run.run.canPause {
                    Button {
                        model.togglePause(run)
                    } label: {
                        buttonLabel(isPending: isPending) {
                            Image(systemName: run.run.isPaused ? "play.fill" : "pause.fill")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(tint(state))
                    .handGestureShortcut(.primaryAction)
                    .accessibilityLabel(run.run.isPaused ? Text("Resume") : Text("Pause"))
                    .accessibilityIdentifier("watch.run.pause")
                }
            }
            if let amount {
                addButton(amount)
                    .accessibilityIdentifier("watch.run.add")
            }
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .disabled(isPending)
    }

    private func stopButton(isPending: Bool) -> some View {
        Button(role: .destructive) {
            if run.run.asksBeforeStop { confirmsStop = true } else { model.stop(run) }
        } label: {
            buttonLabel(isPending: isPending) { Image(systemName: "xmark") }
        }
        .tint(.red)
        .accessibilityLabel(Text("Stop"))
        .accessibilityIdentifier("watch.run.stop")
    }

    private func buttonLabel(isPending: Bool, @ViewBuilder content: () -> some View) -> some View {
        Group {
            if isPending {
                ProgressView()
            } else {
                content()
            }
        }
        .font(.body.weight(.semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity)
    }

    private func addButton(_ seconds: TimeInterval) -> some View {
        Button {
            model.addTime(seconds, to: run)
        } label: {
            Text(verbatim: "+" + WatchStyle.buttonTime(seconds))
                .font(.body.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity)
        }
        .accessibilityLabel(Text("Add \(TimeFormat.spoken(seconds))"))
    }

    // MARK: Below the fold

    @ViewBuilder private func details(next: FlatSegment?, amounts: ArraySlice<TimeInterval>) -> some View {
        if let next, !next.segment.name.isEmpty {
            HStack {
                Text("Next: \(next.segment.name)")
                    .lineLimit(2)
                Spacer(minLength: 4)
                Text(verbatim: TimeFormat.short(next.segment.duration))
                    .foregroundStyle(.secondary)
            }
            .font(.footnote)
            .accessibilityElement(children: .combine)
        }
        ForEach(amounts, id: \.self) { seconds in
            addButton(seconds)
                .buttonStyle(.bordered)
                .disabled(model.isPending(run))
        }
        if run.isRemote {
            Label("Alerts on iPhone", systemImage: "iphone")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        if run.isRemote, !isClockAlarm {
            Button {
                model.alertHere(run)
            } label: {
                Label("Alert on Watch", systemImage: "applewatch.radiowaves.left.and.right")
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity)
            }
            .disabled(model.isPending(run))
            .accessibilityIdentifier("watch.run.alertHere")
        }
    }

    // MARK: Values

    /// Clock-time alarms stay with the iPhone's system alarm.
    private var isClockAlarm: Bool {
        if case .alarm = run.run.definition.kind { true } else { false }
    }

    private func tint(_ state: TimerDisplayState) -> Color {
        state.overtime > 0 || state.phase == .overtime ? .overtime : Color(hex: state.colorHex)
    }

    /// The segment after the current one (or the first, during the count-in) of a
    /// program or repeating timer.
    private func nextSegment(at date: Date) -> FlatSegment? {
        let timeline = run.run.timeline
        guard timeline.segments.count > 1 || timeline.cycles != 1 else { return nil }
        let offset = run.run.offset(at: date)
        let left: TimeInterval
        switch timeline.position(at: offset) {
        case .countIn(let remaining): left = remaining
        case .running(let segment, _, let elapsed): left = segment.segment.duration - elapsed
        case .stopwatch, .overtime, .finished: return nil
        }
        guard case .running(let next, _, _) = timeline.position(at: offset + left + 0.001) else { return nil }
        return next
    }
}
