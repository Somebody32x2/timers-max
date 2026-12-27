import SwiftUI
import TimerKit

/// The "Ringing" form section: how a timer rings at zero and after, with a sentence saying
/// what that amounts to and where the system (app closed) does otherwise.
struct RingSettingsSection: View {
    @Binding var settings: RingSettings
    /// Whether the timer counts overtime; nil = show both kinds (app defaults).
    var overcount: Bool?
    var isProgram: Bool
    /// A timer's "Use default ringing" toggle; while on, only the outcome is shown.
    var useDefault: Binding<Bool>?

    @Environment(TimerService.self) private var service

    var body: some View {
        Section {
            if let useDefault {
                Toggle("Use default ringing", isOn: useDefault)
            }
            if useDefault?.wrappedValue != true {
                controls
            }
        } header: {
            Text("Ringing")
        } footer: {
            footer
        }
    }

    @ViewBuilder private var controls: some View {
        if overcount != true {
            RingDurationRow(title: "At zero", selection: duration(\.ring))
        }
        if overcount != false {
            RingDurationRow(title: "At zero (overtime)", selection: duration(\.overtimeRing))
            reminderRows
        }
        if isProgram {
            RingDurationRow(title: "Segment changes", selection: $settings.segmentRing, noneLabel: "Short cue")
        }
        Toggle("Rising volume", isOn: $settings.risingVolume)
        Toggle("Vibration only", isOn: $settings.vibrationOnly)
    }

    @ViewBuilder private var reminderRows: some View {
        let reminders = settings.reminders
        Picker("Reminders", selection: reminderInterval) {
            Text("Off").tag(TimeInterval?.none)
            ForEach(Self.including(reminders.interval, in: [30, 60, 120, 300, 600, 900]), id: \.self) { interval in
                Text("Every \(TimeFormat.spoken(interval))").tag(TimeInterval?.some(interval))
            }
        }
        if reminders.isActive {
            Picker("Up to", selection: $settings.reminders.maxCount) {
                ForEach(Self.including(reminders.maxCount, in: [3, 5, 10, 20]), id: \.self) { count in
                    Text("\(count) times").tag(Int?.some(count))
                }
                Text("Until stopped").tag(Int?.none)
            }
            Toggle("Quieter reminder sound", isOn: $settings.reminders.quietSound)
        }
    }

    private var footer: some View {
        let usesAlarmKit = AlertPermissions.usesAlarmKit(settings: service.settings)
        let kinds = overcount.map { [$0] } ?? [false, true]
        var notes: [String] = []
        for kind in kinds {
            for note in RingText.systemNotes(settings, overcount: kind, usesAlarmKit: usesAlarmKit) where !notes.contains(note) {
                notes.append(note)
            }
        }
        return VStack(alignment: .leading, spacing: 6) {
            if let overcount {
                Text(RingText.summary(settings, overcount: overcount))
            } else {
                Text("Timers: \(RingText.summary(settings, overcount: false))")
                Text("Overtime timers: \(RingText.summary(settings, overcount: true))")
            }
            if !notes.isEmpty {
                Text("When the app is closed")
                    .fontWeight(.semibold)
                    .padding(.top, 4)
                ForEach(notes, id: \.self) { note in
                    Label {
                        Text(note)
                    } icon: {
                        Image(systemName: "info.circle")
                    }
                }
            }
        }
    }

    private func duration(_ keyPath: WritableKeyPath<RingSettings, RingDuration>) -> Binding<RingDuration?> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { if let value = $0 { settings[keyPath: keyPath] = value } }
        )
    }

    /// nil = off. Turning reminders on also gives them a count if they had none.
    private var reminderInterval: Binding<TimeInterval?> {
        Binding(
            get: { settings.reminders.isActive ? settings.reminders.interval : nil },
            set: { interval in
                settings.reminders.interval = interval
                if interval != nil, settings.reminders.maxCount == 0 { settings.reminders.maxCount = 10 }
            }
        )
    }

    /// The offered values plus the current one, so a picker can always show its selection.
    private static func including<Value: Comparable>(_ current: Value?, in values: [Value]) -> [Value] {
        guard let current, !values.contains(current) else { return values }
        return (values + [current]).sorted()
    }
}

/// A ring-length picker with the presets and "Custom…", which adds minute and second wheels.
private struct RingDurationRow: View {
    let title: LocalizedStringKey
    @Binding var selection: RingDuration?
    /// Label of the nil choice; nil = there is none.
    var noneLabel: LocalizedStringKey?

    /// Keeps the wheels open while they pass over a preset value.
    @State private var choseCustom = false

    private enum Choice: Hashable { case unset, preset(RingDuration), custom }

    /// The longest custom ringing the wheels offer.
    private static let longest = 600

    var body: some View {
        Picker(title, selection: choice) {
            if let noneLabel {
                Text(noneLabel).tag(Choice.unset)
            }
            ForEach(RingDuration.presets, id: \.self) { preset in
                Text(RingText.label(preset)).tag(Choice.preset(preset))
            }
            Text("Custom…").tag(Choice.custom)
        }
        if choice.wrappedValue == .custom, let length = selection?.length {
            let total = Int(length.rounded())
            HStack(spacing: 0) {
                wheel("Minutes", unit: "min", values: 0...max(Self.longest, total) / 60,
                      value: Binding(get: { total / 60 }, set: { set($0 * 60 + total % 60) }))
                wheel("Seconds", unit: "s", values: 0...59,
                      value: Binding(get: { total % 60 }, set: { set(total / 60 * 60 + $0) }))
            }
            .frame(height: 120)
        }
    }

    private var choice: Binding<Choice> {
        Binding(
            get: {
                guard let selection else { return .unset }
                if selection.length != nil, choseCustom || !RingDuration.presets.contains(selection) { return .custom }
                return .preset(selection)
            },
            set: { choice in
                choseCustom = choice == .custom
                switch choice {
                case .unset: selection = nil
                case .preset(let preset): selection = preset
                case .custom: if selection?.length == nil { selection = .seconds(10) }
                }
            }
        )
    }

    private func set(_ seconds: Int) {
        selection = .seconds(TimeInterval(min(max(seconds, 1), Self.longest)))
    }

    private func wheel(_ title: LocalizedStringKey, unit: LocalizedStringKey, values: ClosedRange<Int>,
                       value: Binding<Int>) -> some View {
        HStack(spacing: 4) {
            Picker(title, selection: value) {
                ForEach(values, id: \.self) { number in
                    Text(verbatim: "\(number)").tag(number)
                }
            }
            .pickerStyle(.wheel)
            .labelsHidden()
            // Without this the two wheels' touch areas overlap.
            .clipped()
            Text(unit)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
    }
}
