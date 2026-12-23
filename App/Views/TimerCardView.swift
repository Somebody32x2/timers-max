import SwiftUI
import TimerKit

/// One timer on the board, as a grid tile or a list row. All values are
/// evaluated from the run at the `TimelineView` date.
struct TimerCardView: View {
    enum Style { case tile, row }

    let item: TimerItem
    var style: Style = .tile
    var onOpen: () -> Void

    @Environment(TimerService.self) private var service
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .largeTitle) private var tileDigits: CGFloat = 38
    @ScaledMetric(relativeTo: .title) private var rowDigits: CGFloat = 28
    @ScaledMetric(relativeTo: .body) private var rowRing: CGFloat = 44

    var body: some View {
        let definition = item.definition
        let run = item.run
        TimelineView(TimerFace.schedule(for: run, now: .now)) { context in
            let face = TimerFace(definition: definition, run: run, at: context.date)
            Group {
                switch style {
                case .tile: tile(face, definition: definition, run: run)
                case .row: row(face, definition: definition, run: run)
                }
            }
        }
        .contentShape(.rect(cornerRadius: style == .tile ? 22 : 0))
        .onTapGesture(perform: onOpen)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(AccessibilityID.timerCell).\(item.name)")
    }

    // MARK: Layouts

    private func tile(_ face: TimerFace, definition: TimerDefinition, run: TimerRun?) -> some View {
        let tint = Color(hex: face.tintHex)
        return VStack(alignment: .leading, spacing: 10) {
            summary(face, definition: definition) {
                HStack(alignment: .top) {
                    Image(systemName: definition.symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tint)
                        .frame(width: 30, height: 30)
                        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
            timeText(face, size: tileDigits)
            ProgressBar(progress: face.progress, tint: face.isOvertime ? .red : tint)
            HStack(spacing: 8) {
                quickAddButton(face)
                startTimeButton(face)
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

    private func row(_ face: TimerFace, definition: TimerDefinition, run: TimerRun?) -> some View {
        let tint = Color(hex: face.tintHex)
        return HStack(spacing: 12) {
            summary(face, definition: definition) {
                HStack(spacing: 12) {
                    ZStack {
                        ProgressRing(progress: face.progress, tint: face.isOvertime ? .red : tint, lineWidth: 4)
                        Image(systemName: definition.symbol)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(tint)
                    }
                    .frame(width: rowRing, height: rowRing)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(definition.name)
                            .font(.headline)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Text(caption(face, definition: definition))
                                .lineLimit(1)
                            badge(face)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 4)
            timeText(face, size: rowDigits)
                .layoutPriority(1)
            secondaryButton(face, run: run)
            primaryButton(face, run: run)
        }
        .padding(.vertical, 4)
    }

    // MARK: Pieces

    /// Name, symbol and state combined into one VoiceOver element with actions.
    private func summary<Content: View>(_ face: TimerFace, definition: TimerDefinition,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6, content: content)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "\(definition.name), \(face.phaseLabel), \(face.spokenTime(definition: definition))"))
            .accessibilityHint(Text("Opens timer details"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, onOpen)
            .accessibilityActions { actions(face) }
    }

    @ViewBuilder private func actions(_ face: TimerFace) -> some View {
        switch face.phase {
        case .idle, .finished:
            Button("Start") { service.start(item) }
        case .paused:
            Button("Resume") { service.resume(item) }
            Button("Stop") { service.stop(item) }
        case .countIn, .running, .overtime:
            if item.run?.canPause ?? false {
                Button("Pause") { service.pause(item) }
            }
            Button("Stop") { service.stop(item) }
        }
        if face.isActive, !face.isStopwatch {
            ForEach(service.quickAddAmounts(for: item), id: \.self) { amount in
                Button("Add \(TimeFormat.spoken(amount))") { service.addTime(item, seconds: amount) }
            }
        }
        if !face.isActive, service.canAdjustStartTime(item) {
            ForEach(service.startQuickAddAmounts(for: item), id: \.self) { amount in
                Button("Add \(TimeFormat.spoken(amount)) to start time") { service.adjustStartTime(item, by: amount) }
                Button("Remove \(TimeFormat.spoken(amount)) from start time") { service.adjustStartTime(item, by: -amount) }
            }
        }
        if face.phase == .finished {
            Button("Reset") { service.reset(item) }
        }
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
            return face.phase == .running ? TimerFace.kindLabel(definition.kind) : face.phaseLabel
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
                service.reset(item)
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.body.weight(.semibold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .accessibilityLabel(Text("Reset \(item.name)"))
        } else if face.isActive, face.phase != .overtime, run?.canPause ?? false {
            Button {
                service.stop(item)
            } label: {
                Image(systemName: "stop.fill")
                    .font(.body.weight(.semibold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .accessibilityLabel(Text("Stop \(item.name)"))
        }
    }

    /// "+10s" capsule adding the first quick-add amount (touch and hold for all amounts);
    /// a compact "+" menu when the tile is too narrow.
    @ViewBuilder private func quickAddButton(_ face: TimerFace) -> some View {
        let amounts = service.quickAddAmounts(for: item)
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
    @ViewBuilder private func startTimeButton(_ face: TimerFace) -> some View {
        if !face.isActive, service.canAdjustStartTime(item),
           let first = service.startQuickAddAmounts(for: item).first {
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
        case .overtime: service.stop(item)
        case .countIn, .running:
            if run?.canPause ?? false { service.pause(item) } else { service.stop(item) }
        }
    }
}
