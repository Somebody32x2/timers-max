import SwiftUI
import TimerKit

/// Display state of one timer at an instant, derived from TimerKit values only
/// (definition + run evaluated at a date). Shared by board cards and the detail view.
struct TimerFace {
    enum Phase: Equatable { case idle, countIn, running, paused, overtime, finished }

    let phase: Phase
    let snapshot: RunSnapshot?
    /// Headline digits: count-in digit, remaining, "+mm:ss" overtime, stopwatch elapsed.
    let headline: String
    let progress: Double
    /// Current segment color for programs, else the timer color.
    let tintHex: String
    /// Current segment name (programs and repeating timers only).
    let segmentName: String?
    /// "3 / 16" position among the program's steps.
    let stepText: String?
    /// "2 / 3" (or "2" when repeating forever) for repeating timers.
    let cycleText: String?
    let isStopwatch: Bool
    let isOvertime: Bool

    init(definition: TimerDefinition, run: TimerRun?, at date: Date) {
        if case .stopwatch = definition.kind { isStopwatch = true } else { isStopwatch = false }
        guard let run else {
            phase = .idle
            snapshot = nil
            headline = Self.idleHeadline(for: definition)
            progress = 0
            tintHex = definition.colorHex
            segmentName = nil
            stepText = nil
            cycleText = nil
            isOvertime = false
            return
        }
        let snap = run.snapshot(at: date)
        snapshot = snap
        headline = snap.primaryText
        progress = Self.ringProgress(snap)
        isOvertime = snap.isOvertime
        if run.isEnded {
            phase = .finished
        } else if run.isPaused {
            phase = .paused
        } else {
            switch snap.position {
            case .countIn: phase = .countIn
            case .overtime: phase = .overtime
            case .finished: phase = .finished
            case .running, .stopwatch: phase = .running
            }
        }
        if snap.isProgram, case .running(let flat, let cycle, _) = snap.position {
            let timeline = run.timeline
            let steps = timeline.segments.filter { $0.segment.duration > 0 }
            let position = steps.filter { $0.index <= flat.index }.count
            segmentName = flat.segment.name.isEmpty ? SegmentEditorView.roleName(flat.segment.role) : flat.segment.name
            tintHex = flat.segment.colorHex
            stepText = steps.count > 1 ? "\(position) / \(steps.count)" : nil
            if let cycles = timeline.cycles {
                cycleText = cycles > 1 ? "\(cycle + 1) / \(cycles)" : nil
            } else {
                cycleText = "\(cycle + 1)"
            }
        } else {
            segmentName = nil
            tintHex = definition.colorHex
            stepText = nil
            cycleText = nil
        }
    }

    var isActive: Bool { phase != .idle && phase != .finished }

    static func ringProgress(_ snapshot: RunSnapshot) -> Double {
        snapshot.isOvertime ? 1 : snapshot.progress
    }

    /// Short state label ("Get ready", segment name, "Overtime", "Paused", "Done").
    var phaseLabel: String {
        switch phase {
        case .idle: String(localized: "Ready")
        case .countIn: String(localized: "Get ready")
        case .running: segmentName ?? String(localized: "Running")
        case .paused: String(localized: "Paused")
        case .overtime: String(localized: "Overtime")
        case .finished: String(localized: "Done")
        }
    }

    /// Time in words for VoiceOver.
    func spokenTime(definition: TimerDefinition) -> String {
        guard let snapshot else {
            switch definition.kind {
            case .countdown(let duration): return TimeFormat.spoken(duration)
            case .program(let program): return TimeFormat.spoken(program.totalDuration)
            case .stopwatch: return String(localized: "Stopwatch")
            case .alarm(let time): return String(localized: "Rings at \(Self.clockText(time))")
            }
        }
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

    static func idleHeadline(for definition: TimerDefinition) -> String {
        switch definition.kind {
        case .countdown(let duration): TimeFormat.clock(duration)
        case .program(let program): TimeFormat.clock(program.totalDuration)
        case .stopwatch: TimeFormat.clock(0, fractional: true)
        case .alarm(let time): clockText(time)
        }
    }

    /// Localized wall-clock text for an alarm time ("7:30 AM" / "07:30").
    static func clockText(_ time: ClockTime) -> String {
        var components = DateComponents()
        components.hour = time.hour
        components.minute = time.minute
        guard let date = Calendar.current.date(from: components) else {
            return String(format: "%02d:%02d", time.hour, time.minute)
        }
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// Refresh schedule aligned to the run's whole-second boundaries, so a 1 s
    /// period never lags the true time. Stopwatches tick every 0.1 s; idle,
    /// paused and ended runs barely refresh.
    static func schedule(for run: TimerRun?, now: Date, step: TimeInterval = 1) -> PeriodicTimelineSchedule {
        guard let run, !run.isEnded, !run.isPaused else { return .periodic(from: now, by: 60) }
        let timeline = run.timeline
        if timeline.isStopwatch { return .periodic(from: now, by: 0.1) }
        let toZero = (timeline.finishOffset ?? 0) - run.offset(at: now)
        var fraction = toZero.truncatingRemainder(dividingBy: 1)
        if fraction < 0 { fraction += 1 }
        return .periodic(from: now.addingTimeInterval(fraction - 1 + 0.01), by: step)
    }

    /// One-line summary of a definition for lists ("5m", "Alarm 7:30 AM").
    static func summary(of definition: TimerDefinition) -> String {
        switch definition.kind {
        case .countdown(let duration): TimeFormat.short(duration)
        case .program(let program): String(localized: "Program · \(TimeFormat.short(program.totalDuration))")
        case .stopwatch: String(localized: "Stopwatch")
        case .alarm(let time): String(localized: "Alarm · \(clockText(time))")
        }
    }
}

/// Circular progress ring; animates only when Reduce Motion is off.
struct ProgressRing: View {
    var progress: Double
    var tint: Color
    var lineWidth: CGFloat = 8
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.08), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0, min(1, progress)))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .linear(duration: 0.25), value: progress)
        }
        .accessibilityHidden(true)
    }
}

/// Thin horizontal progress bar for cards.
struct ProgressBar: View {
    var progress: Double
    var tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(tint.opacity(0.18))
                Capsule()
                    .fill(tint)
                    .frame(width: proxy.size.width * max(0, min(1, progress)))
                    .animation(reduceMotion ? nil : .linear(duration: 0.25), value: progress)
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

/// Small capsule badge ("Overtime", "Paused", "Done").
struct StateBadge: View {
    var text: String
    var tint: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .textCase(.uppercase)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(tint)
            .background(tint.opacity(0.16), in: Capsule())
    }
}

/// Large timer face for the detail view: phase label, big digits inside a
/// progress ring, plus overtime / step details.
struct TimerFaceView: View {
    let face: TimerFace
    let definition: TimerDefinition
    let run: TimerRun?

    @Environment(TimerService.self) private var service
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var digitSize: CGFloat = 76
    @ScaledMetric(relativeTo: .largeTitle) private var ringSize: CGFloat = 280

    private var tint: Color { face.isOvertime ? .red : Color(hex: face.tintHex) }

    var body: some View {
        VStack(spacing: 16) {
            Text(face.phaseLabel)
                .font(.title3.weight(.semibold))
                .foregroundStyle(face.isOvertime ? Color.red : Color(hex: face.tintHex))
                .accessibilityIdentifier(AccessibilityID.detailPhase)

            ZStack {
                ring
                VStack(spacing: 6) {
                    Text(face.headline)
                        .timerDigits(service.settings.timerFontStyle, size: digitSize)
                        .lineLimit(1)
                        .minimumScaleFactor(0.3)
                        .foregroundStyle(face.isOvertime ? Color.red : Color.primary)
                        .contentTransition(reduceMotion || face.isStopwatch ? .identity : .numericText(countsDown: !face.isOvertime))
                        .animation(reduceMotion || face.isStopwatch ? nil : .snappy, value: face.headline)
                        .accessibilityIdentifier(AccessibilityID.detailTime)
                        .accessibilityLabel(face.spokenTime(definition: definition))
                        .accessibilityAddTraits(.updatesFrequently)
                    if !typeSize.isAccessibilitySize { subtitle }
                }
                .padding(.horizontal, 28)
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: min(ringSize, 420))

            // Large text does not fit inside the ring.
            if typeSize.isAccessibilitySize { subtitle }

            if face.isOvertime, let over = face.snapshot?.overtime {
                Text("Over by \(TimeFormat.spoken(over.rounded(.down)))")
                    .font(.headline)
                    .foregroundStyle(.red)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// The ring moves at 10 Hz on its own timeline, so the rest of the face redraws
    /// only once a second.
    @ViewBuilder private var ring: some View {
        if let run, !face.isStopwatch, !reduceMotion, face.phase == .running || face.phase == .countIn {
            TimelineView(TimerFace.schedule(for: run, now: .now, step: 0.1)) { context in
                ProgressRing(progress: TimerFace.ringProgress(run.snapshot(at: context.date)), tint: tint, lineWidth: 8)
            }
        } else {
            ProgressRing(progress: face.progress, tint: tint, lineWidth: 8)
        }
    }

    private var subtitle: some View {
        phaseDetails
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
    }

    @ViewBuilder private var phaseDetails: some View {
        switch face.phase {
        case .countIn:
            Text("Starting soon")
        case .idle:
            if case .alarm = definition.kind {
                Text("Alarm")
            } else {
                Text(KindText.label(definition.kind))
            }
        default:
            VStack(spacing: 2) {
                if let step = face.stepText { Text("Step \(step)") }
                if let cycle = face.cycleText { Text("Round \(cycle)") }
                if let fire = run?.alarmFireDate, case .alarm = definition.kind, !face.isOvertime {
                    Text("Rings at \(fire.formatted(date: .omitted, time: .shortened))")
                } else if face.phase == .running, let finish = run?.finishDate, !face.isStopwatch {
                    Text("Ends at \(finish.formatted(date: .omitted, time: .shortened))")
                }
            }
        }
    }
}
