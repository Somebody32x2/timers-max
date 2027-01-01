import SwiftUI
import TimerKit

/// The timer editor's "Ringing" section: how this timer rings at zero and after, with a sentence
/// saying what that amounts to and where the system (app closed) does otherwise.
struct RingSettingsSection: View {
    @Binding var settings: RingSettings
    /// Whether the timer keeps counting after zero.
    var overcount: Bool
    var isProgram: Bool
    /// While on, only the outcome is shown.
    @Binding var useDefault: Bool

    var body: some View {
        Section {
            Toggle("Use default ringing", isOn: $useDefault)
            if !useDefault { controls }
        } header: {
            Text("Ringing")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text(RingText.summary(settings, overcount: overcount))
                RingSystemNotes(settings: settings, kinds: [overcount])
            }
        }
    }

    @ViewBuilder private var controls: some View {
        if overcount {
            RingDurationRow(title: "Ring for", selection: $settings.duration(\.overtimeRing),
                            identifier: AccessibilityID.settingsRingOvertime)
            RingReminderRows(reminders: $settings.reminders)
        } else {
            RingDurationRow(title: "Ring for", selection: $settings.duration(\.ring),
                            identifier: AccessibilityID.settingsRingAtZero)
        }
        if isProgram {
            RingDurationRow(title: "At each change", selection: $settings.segmentRing, noneLabel: "Short sound")
        }
        Toggle("Rising volume", isOn: $settings.risingVolume)
        Toggle("Vibration only", isOn: $settings.vibrationOnly)
    }
}

extension Binding where Value == RingSettings {
    /// A ring length for `RingDurationRow`, which can also hold nil; nil is never stored.
    @MainActor
    func duration(_ keyPath: WritableKeyPath<RingSettings, RingDuration> & Sendable) -> Binding<RingDuration?> {
        Binding<RingDuration?>(
            get: { wrappedValue[keyPath: keyPath] },
            set: { if let value = $0 { wrappedValue[keyPath: keyPath] = value } }
        )
    }
}

/// How often, how many times and how loud a timer reminds after zero.
struct RingReminderRows: View {
    @Binding var reminders: OvertimeReminders

    var body: some View {
        Picker("Remind me", selection: interval) {
            Text("Off").tag(TimeInterval?.none)
            ForEach(Self.including(reminders.interval, in: [30, 60, 120, 300, 600, 900]), id: \.self) { interval in
                Group {
                    if interval == 60 { Text("Every minute") } else { Text("Every \(TimeFormat.spoken(interval))") }
                }
                .tag(TimeInterval?.some(interval))
            }
        }
        .wrappingPickerStyle()
        if reminders.isActive {
            Picker("Up to", selection: $reminders.maxCount) {
                ForEach(Self.including(reminders.maxCount, in: [3, 5, 10, 20]), id: \.self) { count in
                    Text("\(count) times").tag(Int?.some(count))
                }
                Text("Until stopped").tag(Int?.none)
            }
            .wrappingPickerStyle()
            Toggle("Quieter reminders", isOn: $reminders.quietSound)
        }
    }

    /// nil = off. Turning reminders on also gives them a count if they had none.
    private var interval: Binding<TimeInterval?> {
        Binding(
            get: { reminders.isActive ? reminders.interval : nil },
            set: { interval in
                reminders.interval = interval
                if interval != nil, reminders.maxCount == 0 { reminders.maxCount = 10 }
            }
        )
    }

    /// The offered values plus the current one, so a picker can always show its selection.
    private static func including<Value: Comparable>(_ current: Value?, in values: [Value]) -> [Value] {
        guard let current, !values.contains(current) else { return values }
        return (values + [current]).sorted()
    }
}

/// Where the system rings differently while the app is closed; empty when it does not.
struct RingSystemNotes: View {
    let settings: RingSettings
    /// The kinds of timers covered: true = keeps counting after zero.
    let kinds: [Bool]

    @Environment(TimerService.self) private var service

    var body: some View {
        let notes = self.notes
        if !notes.isEmpty {
            Text("When the app is closed")
                .fontWeight(.semibold)
                .padding(.top, 4)
            ForEach(notes, id: \.self) { note in
                Label {
                    Text(note)
                } icon: {
                    Image(systemName: "info.circle")
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private var notes: [String] {
        let usesAlarmKit = AlertPermissions.usesAlarmKit(settings: service.settings)
        var notes: [String] = []
        for kind in kinds {
            for note in RingText.systemNotes(settings, overcount: kind, usesAlarmKit: usesAlarmKit)
            where !notes.contains(note) {
                notes.append(note)
            }
        }
        return notes
    }
}

/// A ring-length picker with the presets and "Custom…", which adds minute and second wheels.
struct RingDurationRow: View {
    let title: LocalizedStringKey
    @Binding var selection: RingDuration?
    /// Label of the nil choice; nil = there is none.
    let noneLabel: LocalizedStringKey?
    let identifier: String

    /// Keeps the wheels open while they pass over a preset value.
    @State private var choseCustom = false

    private enum Choice: Hashable { case unset, preset(RingDuration), custom }

    /// The longest custom ringing the wheels offer.
    private static let longest = 600

    init(title: LocalizedStringKey, selection: Binding<RingDuration?>, noneLabel: LocalizedStringKey? = nil,
         identifier: String = "") {
        self.title = title
        _selection = selection
        self.noneLabel = noneLabel
        self.identifier = identifier
    }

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
        .wrappingPickerStyle()
        .accessibilityIdentifier(identifier)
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
