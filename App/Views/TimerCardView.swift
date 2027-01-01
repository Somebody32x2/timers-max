import SwiftUI
import TimerKit

/// One timer on the board, as a grid tile or a list row. All values are
/// evaluated from the run at the `TimelineView` date.
struct TimerCardView: View {
    enum Style { case tile, row }

    let item: TimerItem
    var style: Style = .tile
    var onOpen: () -> Void
    /// Stop and Reset: the board asks first when that would lose a live run.
    var onEnd: (RunEndingAction.Kind) -> Void

    @Environment(TimerService.self) private var service
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .largeTitle) private var tileDigits: CGFloat = 38
    @ScaledMetric(relativeTo: .title) private var rowDigits: CGFloat = 28
    @ScaledMetric(relativeTo: .body) private var rowRing: CGFloat = 44

    var body: some View {
        let definition = item.definition
        let run = item.run
        // Read here, not in the timeline: each lookup decodes the definition.
        let amounts = Amounts(
            quickAdd: service.quickAddAmounts(for: item),
            startTime: service.canAdjustStartTime(item) ? service.startQuickAddAmounts(for: item) : [])
        TimelineView(TimerFace.schedule(for: run, now: .now)) { context in
            let face = TimerFace(definition: definition, run: run, at: context.date)
            Group {
                switch style {
                case .tile: tile(face, definition: definition, run: run, amounts: amounts)
                case .row: row(face, definition: definition, run: run, amounts: amounts)
                }
            }
        }
        .contentShape(.rect(cornerRadius: style == .tile ? 22 : 0))
        .onTapGesture(perform: onOpen)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(AccessibilityID.timerCell).\(item.name)")
    }

    // MARK: Layouts

    private struct Amounts {
        let quickAdd: [TimeInterval]
        /// Empty unless the start time can be changed.
        let startTime: [TimeInterval]
    }

    private func tile(_ face: TimerFace, definition: TimerDefinition, run: TimerRun?, amounts: Amounts) -> some View {
        let tint = Color(hex: face.tintHex)
        return VStack(alignment: .leading, spacing: 10) {
            summary(face, definition: definition, run: run, amounts: amounts) {
                HStack(alignment: .top) {
                    Image(systemName: definition.symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tint)
                        .frame(width: 30, height: 30)
                        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    Spacer(minLength: 4)
                    badge(face)
                }
                Text(definition.name)
                    .font(.headline)
                    .lineLimit(2)
                    .foregroundStyle(.primary)
                Text(caption(face, definition: definition))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            timeText(face, definition: definition, size: tileDigits)
            ProgressBar(progress: face.progress, tint: face.isOvertime ? .red : tint)
            HStack(spacing: 8) {
                quickAddButton(face, amounts: amounts.quickAdd)
                startTimeButton(face, amounts: amounts.startTime)
                Spacer(minLength: 0)
                secondaryButton(face, run: run)
                primaryButton(face, run: run)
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

    /// The time sits under the name, so the buttons never squeeze the name out;
    /// at accessibility text sizes the buttons move below both.
    private func row(_ face: TimerFace, definition: TimerDefinition, run: TimerRun?, amounts: Amounts) -> some View {
        let tint = Color(hex: face.tintHex)
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            HStack(spacing: 12) {
                ZStack {
                    ProgressRing(progress: face.progress, tint: face.isOvertime ? .red : tint, lineWidth: 4)
                    Image(systemName: definition.symbol)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(tint)
                }
                .frame(width: rowRing, height: rowRing)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    summary(face, definition: definition, run: run, amounts: amounts) {
                        Text(definition.name)
                            .font(.headline)
                            .lineLimit(2)
                        HStack(spacing: 6) {
                            Text(caption(face, definition: definition))
                                .lineLimit(stacked ? nil : 1)
                            badge(face)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    timeText(face, definition: definition, size: rowDigits)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                secondaryButton(face, run: run)
                primaryButton(face, run: run)
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: Pieces

    /// Name, symbol and state combined into one VoiceOver element with actions.
    /// The time is the next element.
    private func summary<Content: View>(_ face: TimerFace, definition: TimerDefinition, run: TimerRun?,
                                        amounts: Amounts, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6, content: content)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "\(definition.name), \(face.phaseLabel)"))
            .accessibilityHint(Text("Opens timer details"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, onOpen)
            .accessibilityActions { actions(face, run: run, amounts: amounts) }
    }

    @ViewBuilder private func actions(_ face: TimerFace, run: TimerRun?, amounts: Amounts) -> some View {
        switch face.phase {
        case .idle, .finished:
            Button("Start") { service.start(item) }
        case .paused:
            Button("Resume") { service.resume(item) }
            Button("Stop") { onEnd(.stop) }
        case .countIn, .running, .overtime:
            if run?.canPause ?? false {
                Button("Pause") { service.pause(item) }
            }
            Button("Stop") { onEnd(.stop) }
        }
        if face.isActive, !face.isStopwatch {
            ForEach(amounts.quickAdd, id: \.self) { amount in
                Button("Add \(TimeFormat.spoken(amount))") { service.addTime(item, seconds: amount) }
            }
        }
        if !face.isActive {
            ForEach(amounts.startTime, id: \.self) { amount in
                Button("Add \(TimeFormat.spoken(amount)) to start time") { service.adjustStartTime(item, by: amount) }
                Button("Remove \(TimeFormat.spoken(amount)) from start time") { service.adjustStartTime(item, by: -amount) }
            }
        }
        if face.phase == .finished {
            Button("Reset") { onEnd(.reset) }
        }
    }

    private func timeText(_ face: TimerFace, definition: TimerDefinition, size: CGFloat) -> some View {
        let animated = !reduceMotion && !face.isStopwatch
        return Text(face.headline)
            .timerDigits(service.settings.timerFontStyle, size: size)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .foregroundStyle(face.isOvertime ? Color.red : (face.phase == .finished ? Color.secondary : Color.primary))
            .contentTransition(animated ? .numericText(countsDown: !face.isOvertime) : .identity)
            .animation(animated ? .snappy : nil, value: face.headline)
            .accessibilityLabel(Text(face.spokenTime(definition: definition)))
            .accessibilityAddTraits(.updatesFrequently)
            .accessibilityIdentifier("\(AccessibilityID.timerCellTime).\(item.name)")
    }

    private func caption(_ face: TimerFace, definition: TimerDefinition) -> String {
        switch face.phase {
        case .idle:
            return TimerFace.summary(of: definition)
        case .countIn:
            return String(localized: "Get ready")
        case .running, .paused, .overtime:
            if let segment = face.segmentName {
                if let step = face.stepText { return "\(segment) · \(step)" }
                return segment
            }
            return face.phase == .running ? KindText.label(definition.kind) : face.phaseLabel
        case .finished:
            return String(localized: "Done")
        }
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

    // MARK: Buttons

    private func primaryButton(_ face: TimerFace, run: TimerRun?) -> some View {
        let (title, symbol) = primaryAppearance(face, run: run)
        return Button {
            primaryAction(face, run: run)
        } label: {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .frame(width: 30, height: 30)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.circle)
        .tint(face.isOvertime ? .red : (face.isActive ? Color.primary : Color(hex: face.tintHex)))
        .foregroundStyle(face.isActive && !face.isOvertime ? Color(uiColor: .systemBackground) : .white)
        .accessibilityLabel(Text(verbatim: "\(title) \(item.name)"))
        .accessibilityIdentifier("\(AccessibilityID.timerCellStart).\(item.name)")
    }

    @ViewBuilder private func secondaryButton(_ face: TimerFace, run: TimerRun?) -> some View {
        if face.phase == .finished {
            Button {
                onEnd(.reset)
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.body.weight(.semibold))
                    .frame(width: 24, height: 24)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .tint(.primary)
            .accessibilityLabel(Text("Reset \(item.name)"))
        } else if face.isActive, face.phase != .overtime, run?.canPause ?? false {
            Button {
                onEnd(.stop)
            } label: {
                Image(systemName: "stop.fill")
                    .font(.body.weight(.semibold))
                    .frame(width: 24, height: 24)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .tint(.primary)
            .accessibilityLabel(Text("Stop \(item.name)"))
        }
    }

    /// "+10s" capsule adding the first quick-add amount (touch and hold for all amounts);
    /// a compact "+" menu when the tile is too narrow.
    @ViewBuilder private func quickAddButton(_ face: TimerFace, amounts: [TimeInterval]) -> some View {
        let extendable = face.phase == .running || face.phase == .paused || face.phase == .overtime
        if extendable, !face.isStopwatch, let first = amounts.first {
            ViewThatFits(in: .horizontal) {
                Menu {
                    quickAddItems(amounts)
                } label: {
                    Text(QuickAdd.label(first))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .frame(minHeight: 24)
                } primaryAction: {
                    service.addTime(item, seconds: first)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .accessibilityLabel(Text("Add \(TimeFormat.spoken(first)) to \(item.name)"))
                .accessibilityHint(amounts.count > 1 ? Text("Touch and hold for more amounts") : Text(verbatim: ""))

                Menu {
                    quickAddItems(amounts)
                } label: {
                    Image(systemName: "plus")
                        .font(.body.weight(.semibold))
                        .frame(width: 24, height: 24)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .accessibilityLabel(Text("Add Time to \(item.name)"))
            }
            .tint(face.isOvertime ? .red : .primary)
        }
    }

    /// "+1m" capsule lengthening an idle or finished countdown's start time by the first
    /// start-time amount (touch and hold for every "+" and "−" amount).
    @ViewBuilder private func startTimeButton(_ face: TimerFace, amounts: [TimeInterval]) -> some View {
        if !face.isActive, let first = amounts.first {
            Menu {
                StartTimeMenuItems(item: item)
            } label: {
                Text(QuickAdd.label(first))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minHeight: 24)
            } primaryAction: {
                service.adjustStartTime(item, by: first)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(.primary)
            .accessibilityLabel(Text("Add \(TimeFormat.spoken(first)) to start time of \(item.name)"))
            .accessibilityHint(Text("Touch and hold for more amounts"))
            .accessibilityIdentifier("\(AccessibilityID.cardStartTime).\(item.name)")
        }
    }

    private func quickAddItems(_ amounts: [TimeInterval]) -> some View {
        ForEach(amounts, id: \.self) { amount in
            Button(QuickAdd.label(amount)) { service.addTime(item, seconds: amount) }
                .accessibilityLabel(Text("Add \(TimeFormat.spoken(amount))"))
        }
    }

    private func primaryAppearance(_ face: TimerFace, run: TimerRun?) -> (String, String) {
        switch face.phase {
        case .idle: (String(localized: "Start"), "play.fill")
        case .finished: (String(localized: "Restart"), "play.fill")
        case .paused: (String(localized: "Resume"), "play.fill")
        case .overtime: (String(localized: "Stop"), "stop.fill")
        case .countIn, .running:
            run?.canPause ?? false ? (String(localized: "Pause"), "pause.fill") : (String(localized: "Stop"), "stop.fill")
        }
    }

    private func primaryAction(_ face: TimerFace, run: TimerRun?) {
        switch face.phase {
        case .idle, .finished: service.start(item)
        case .paused: service.resume(item)
        case .overtime: onEnd(.stop)
        case .countIn, .running:
            if run?.canPause ?? false { service.pause(item) } else { onEnd(.stop) }
        }
    }
}
