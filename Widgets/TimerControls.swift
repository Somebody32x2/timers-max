import AppIntents
import SwiftUI
import TimerKit
import WidgetKit

/// Control configuration: which timer the control starts and stops.
struct SelectTimerControlIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Timer"
    static let description: IntentDescription? = IntentDescription("Choose the timer this control starts and stops.")
    static let isDiscoverable = false

    @Parameter(title: "Timer")
    var timer: TimerEntity?
}

/// What the timer control shows. `timer` is nil when none is chosen or the chosen one is gone.
struct TimerControlValue: Sendable {
    var timer: TimerEntity?
    var isOn = false
    /// Value text while on and while off; neither needs live updates.
    var onText = String(localized: "Running")
    var offText = String(localized: "control.off", defaultValue: "Off")
}

struct TimerControlProvider: AppIntentControlValueProvider {
    func previewValue(configuration: SelectTimerControlIntent) -> TimerControlValue {
        TimerControlValue(timer: configuration.timer
            ?? TimerEntity(id: UUID(), name: String(localized: "Tea"), symbol: "cup.and.saucer"))
    }

    func currentValue(configuration: SelectTimerControlIntent) async throws -> TimerControlValue {
        guard let id = configuration.timer?.id else { return TimerControlValue() }
        return await MainActor.run { Self.value(for: id) }
    }

    @MainActor
    private static func value(for id: UUID) -> TimerControlValue {
        guard let timer = RunningTimersSource.load().timers(at: .now).first(where: { $0.id == id }) else {
            return TimerControlValue()
        }
        var value = TimerControlValue(timer: timer.entity)
        let state = timer.state
        switch state.phase {
        case .countIn, .running:
            value.isOn = true
            if let target = state.countdownTarget, let remaining = state.remaining {
                let end = (state.phase == .countIn ? target : timer.computedAt).addingTimeInterval(remaining)
                value.onText = String(localized: "Ends \(end.formatted(date: .omitted, time: .shortened))")
            }
        case .overtime:
            value.isOn = true
            value.onText = String(localized: "Overtime")
        case .paused:
            value.offText = String(localized: "Paused")
        case .idle, .finished:
            break
        }
        return value
    }
}

/// Control Center / Lock Screen / Action button switch for one of your timers.
struct StartTimerControl: ControlWidget {
    static let kind = "StartTimerControl"

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: Self.kind, provider: TimerControlProvider()) { value in
            ControlWidgetToggle(isOn: value.isOn, action: SetTimerRunningIntent(timer: value.timer)) {
                Text(value.timer?.name ?? String(localized: "Choose a timer"))
            } valueLabel: { isOn in
                Label(isOn ? value.onText : value.offText, systemImage: value.timer?.symbol ?? "timer")
            }
            .disabled(value.timer == nil)
        }
        .displayName("Your Timer")
        .description("Starts and stops one of your timers.")
        .promptsForUserConfiguration()
    }
}

struct StopwatchControlValue: Sendable {
    var isOn = false
    var offText = String(localized: "control.off", defaultValue: "Off")
}

struct StopwatchControlProvider: ControlValueProvider {
    var previewValue: StopwatchControlValue { StopwatchControlValue() }

    func currentValue() async throws -> StopwatchControlValue {
        await MainActor.run {
            let phases = RunningTimersSource.load().timers(at: .now)
                .filter { $0.kindLabel == TimerKind.stopwatch.label }
                .map(\.state.phase)
            var value = StopwatchControlValue()
            value.isOn = phases.contains(.running) || phases.contains(.countIn)
            if phases.contains(.paused) { value.offText = String(localized: "Paused") }
            return value
        }
    }
}

/// Control Center / Lock Screen / Action button switch for the stopwatch.
struct StopwatchControl: ControlWidget {
    static let kind = "StopwatchControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind, provider: StopwatchControlProvider()) { value in
            ControlWidgetToggle(isOn: value.isOn, action: SetStopwatchRunningIntent()) {
                Text("Stopwatch")
            } valueLabel: { isOn in
                Label(isOn ? String(localized: "Running") : value.offText, systemImage: "stopwatch")
            }
        }
        .displayName("Stopwatch")
        .description("Starts and pauses a stopwatch.")
    }
}
