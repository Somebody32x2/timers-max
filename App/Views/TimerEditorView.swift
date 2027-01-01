import SwiftUI
import TimerKit

/// Create or edit a timer (sheet). `item == nil` creates a new timer on `board`.
struct TimerEditorView: View {
    let item: TimerItem?
    let board: TimerBoard?

    @Environment(TimerService.self) private var service
    @Environment(\.dismiss) private var dismiss

    @State private var draft: TimerDefinition
    @State private var kindChoice: KindChoice
    @State private var hours: String
    @State private var minutes: String
    @State private var seconds: String
    @State private var alarmTime: Date
    @State private var program: Program
    @State private var repeatChoice: RepeatChoice
    @State private var repeatTimes: Int
    @State private var schedule: StartSchedule?
    /// What the editor would have saved when it opened, to tell whether anything changed.
    @State private var original: TimerDefinition?
    @State private var confirmingDiscard = false
    @FocusState private var focusedField: EditorField?

    enum KindChoice: Hashable, CaseIterable { case countdown, stopwatch, alarm, program }
    enum RepeatChoice: Hashable { case once, times, forever }
    enum EditorField: Hashable { case name, hours, minutes, seconds, notes }

    /// Duration used for a new countdown while all duration fields are left empty.
    private static let newCountdownDuration: TimeInterval = 5 * 60

    init(item: TimerItem?, board: TimerBoard? = nil) {
        self.item = item
        self.board = board
        let definition = item?.definition ?? TimerDefinition(
            name: "",
            colorHex: TimerPalette.colors.randomElement() ?? "#FF8A00",
            symbol: "timer",
            sound: AppSettings.load().defaultSound,
            kind: .countdown(Self.newCountdownDuration),
            countIn: nil
        )
        _draft = State(initialValue: definition)
        _schedule = State(initialValue: item?.schedule)

        var kind = KindChoice.countdown
        var fields = (h: "", m: "", s: "")
        var alarm = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: .now) ?? .now
        var program = Program(nodes: [
            .segment(PresetText.segment(.work, duration: 30)),
            .segment(PresetText.segment(.rest, duration: 15)),
        ])
        switch definition.kind {
        case .countdown(let duration):
            if item != nil {
                let whole = Int(duration.rounded())
                fields = (whole >= 3600 ? "\(whole / 3600)" : "", "\((whole % 3600) / 60)", "\(whole % 60)")
            }
        case .stopwatch:
            kind = .stopwatch
        case .alarm(let time):
            kind = .alarm
            alarm = Calendar.current.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: .now) ?? alarm
        case .program(let existing):
            kind = .program
            program = existing
        }
        _kindChoice = State(initialValue: kind)
        _hours = State(initialValue: fields.h)
        _minutes = State(initialValue: fields.m)
        _seconds = State(initialValue: fields.s)
        _alarmTime = State(initialValue: alarm)
        _program = State(initialValue: program)
        switch definition.repeatMode {
        case .once:
            _repeatChoice = State(initialValue: .once)
            _repeatTimes = State(initialValue: 2)
        case .times(let n):
            _repeatChoice = State(initialValue: .times)
            _repeatTimes = State(initialValue: max(2, n))
        case .forever:
            _repeatChoice = State(initialValue: .forever)
            _repeatTimes = State(initialValue: 2)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                basicsSection
                switch kindChoice {
                case .countdown: durationSection
                case .stopwatch: stopwatchSection
                case .alarm: alarmSection
                case .program:
                    ProgramEditorView(program: $program) { applyPreset($0) }
                }
                if let validationMessage {
                    Section {
                        Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
                appearanceSection
                if kindChoice != .alarm { countInSection }
                if kindChoice != .stopwatch {
                    finishSection
                    RingSettingsSection(settings: ringSettings, overcount: draft.overcount,
                                        isProgram: kindChoice == .program, useDefault: useDefaultRinging)
                }
                if kindChoice != .stopwatch { quickAddSection }
                if kindChoice == .countdown { startQuickAddSection }
                alertsSection
                TimerChainSection(draft: $draft)
                ScheduleSection(schedule: $schedule, original: item?.schedule)
                CuesEditorSection(cues: $draft.alerts.cues, hasEnd: kindChoice != .stopwatch)
                Section("Notes") {
                    TextField("Notes", text: $draft.notes, prompt: Text("Optional notes"), axis: .vertical)
                        .lineLimit(3...8)
                        .focused($focusedField, equals: .notes)
                }
                if item?.isActive == true {
                    Section {
                        Text("Changes apply the next time this timer starts.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle(item == nil ? Text("New Timer") : Text("Edit Timer"))
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(hasChanges)
            .onAppear { if original == nil { original = builtDefinition } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasChanges { confirmingDiscard = true } else { dismiss() }
                    }
                    .accessibilityIdentifier(AccessibilityID.editorCancel)
                    .confirmationDialog("Discard changes?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                        Button("Discard Changes", role: .destructive) { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(validationMessage != nil)
                        .accessibilityIdentifier(AccessibilityID.editorSave)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focusedField = nil }
                        .accessibilityIdentifier("editor.keyboardDone")
                }
            }
        }
        .closesForOpenedTimer(holdingEdits: hasChanges)
    }

    // MARK: Sections

    private var basicsSection: some View {
        Section {
            TextField("Name", text: $draft.name, prompt: Text("Name"))
                .textInputAutocapitalization(.sentences)
                .submitLabel(.done)
                .focused($focusedField, equals: .name)
                .accessibilityIdentifier(AccessibilityID.editorName)
            Picker("Type", selection: $kindChoice) {
                Text("Countdown").tag(KindChoice.countdown)
                Text("Stopwatch").tag(KindChoice.stopwatch)
                Text("Alarm").tag(KindChoice.alarm)
                Text("Program").tag(KindChoice.program)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier(AccessibilityID.editorKind)
        }
    }

    private var durationSection: some View {
        Section {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                durationField(String(localized: "Hours"), unit: String(localized: "h"), text: $hours,
                              prompt: "0", field: .hours, identifier: nil)
                durationField(String(localized: "Minutes"), unit: String(localized: "min"), text: $minutes,
                              prompt: item == nil ? "5" : "0", field: .minutes, identifier: AccessibilityID.editorMinutes)
                durationField(String(localized: "Seconds"), unit: String(localized: "s"), text: $seconds,
                              prompt: "0", field: .seconds, identifier: AccessibilityID.editorSeconds)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach([60, 180, 300, 600, 900, 1500, 1800, 3600], id: \.self) { (value: Int) in
                        Button(TimeFormat.short(TimeInterval(value))) { setDuration(TimeInterval(value)) }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .controlSize(.small)
                    }
                }
            }
        } header: {
            Text("Duration")
        } footer: {
            Text("Total: \(TimeFormat.spoken(countdownDuration))")
        }
    }

    private func durationField(_ title: String, unit: String, text: Binding<String>, prompt: String,
                               field: EditorField, identifier: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            TextField(title, text: text, prompt: Text(verbatim: prompt))
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .font(.title2.monospacedDigit())
                .focused($focusedField, equals: field)
                .accessibilityLabel(Text(title))
                .accessibilityIdentifier(identifier ?? "editor.hours")
                .onChange(of: text.wrappedValue) { _, newValue in
                    // Any script's decimal digits (Arabic-Indic, Persian, …), stored as ASCII so
                    // `Double(_:)` reads them; other numerals (fractions, Roman) are dropped.
                    let digits = String(newValue.compactMap { $0.wholeNumberValue.flatMap { $0 < 10 ? Character(String($0)) : nil } }.prefix(4))
                    if digits != newValue { text.wrappedValue = digits }
                }
            Text(unit)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
    }

    private var stopwatchSection: some View {
        Section {
            Label("Counts up from zero. Record laps while it runs.", systemImage: "stopwatch")
                .foregroundStyle(.secondary)
        }
    }

    private var alarmSection: some View {
        Section {
            DatePicker("Time", selection: $alarmTime, displayedComponents: .hourAndMinute)
        } header: {
            Text("Alarm")
        } footer: {
            Text("Rings at the next occurrence of this time, in your current time zone.")
        }
    }

    private var appearanceSection: some View {
        Section("Appearance") {
            ColorSwatchPicker(hex: $draft.colorHex)
            NavigationLink {
                SymbolPickerView(selection: $draft.symbol, tint: Color(hex: draft.colorHex))
            } label: {
                LabeledContent {
                    Image(systemName: draft.symbol)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Color(hex: draft.colorHex))
                } label: {
                    Text("Symbol")
                }
            }
            NavigationLink {
                SoundPickerView(selection: $draft.sound)
            } label: {
                LabeledContent("Sound", value: SoundPickerView.displayName(draft.sound))
            }
        }
    }

    private var countInSection: some View {
        Section {
            Toggle("Use Default (\(service.settings.defaultCountIn.seconds) s)", isOn: useDefaultCountIn)
            Stepper(value: countIn.seconds, in: 0...60) {
                LabeledContent("Count-in", value: String(localized: "\(countIn.wrappedValue.seconds) s"))
            }
            .accessibilityIdentifier(AccessibilityID.editorCountIn)
            if draft.countIn != nil, countIn.wrappedValue.seconds > 0 {
                Toggle("Tick Sound", isOn: countIn.sound)
                Toggle("Vibrate", isOn: countIn.haptic)
                Toggle("Say the Numbers", isOn: countIn.spoken)
            }
        } header: {
            Text("Count-in")
        } footer: {
            Text("A short “get ready” countdown before the timer starts.")
        }
    }

    private var finishSection: some View {
        Section {
            Toggle("Count Overtime", isOn: $draft.overcount)
                .accessibilityIdentifier(AccessibilityID.editorOvercount)
            if kindChoice != .alarm {
                Picker("Repeat", selection: $repeatChoice) {
                    Text("Once").tag(RepeatChoice.once)
                    Text("Times").tag(RepeatChoice.times)
                    Text("Forever").tag(RepeatChoice.forever)
                }
                .pickerStyle(.segmented)
                if repeatChoice == .times {
                    Stepper(value: $repeatTimes, in: 2...99) {
                        LabeledContent("Runs", value: "\(repeatTimes)×")
                    }
                }
            }
        } header: {
            Text("When Time Is Up")
        } footer: {
            if repeatChoice == .forever, kindChoice != .alarm {
                Text("Restarts automatically until you stop it.")
            } else if draft.overcount {
                Text("Keeps counting past zero in red (“+mm:ss”) until you stop it.")
            }
        }
    }

    private var quickAddSection: some View {
        Section {
            QuickAddOverrideRows(amounts: $draft.quickAdd, defaults: service.settings.quickAddAmounts)
        } header: {
            Text("Quick Add Buttons")
        } footer: {
            Text("Buttons that add time while the timer runs. Choose up to \(QuickAdd.maxCount).")
        }
    }

    /// What this timer's start-time buttons are with `startQuickAdd == nil`.
    private var startQuickAddDefaults: [TimeInterval] {
        service.settings.startQuickAddFollowsQuickAdd ? timerQuickAddAmounts : service.settings.customStartQuickAddAmounts
    }

    private var timerQuickAddAmounts: [TimeInterval] {
        draft.quickAdd.map(QuickAdd.normalized) ?? service.settings.quickAddAmounts
    }

    private var startQuickAddSection: some View {
        Section {
            QuickAddOverrideRows(amounts: $draft.startQuickAdd,
                                 defaults: startQuickAddDefaults,
                                 defaultIdentifier: AccessibilityID.editorStartQuickAddDefault,
                                 choiceIdentifier: AccessibilityID.startQuickAddChoice)
            if draft.startQuickAdd != nil {
                Button("Copy Quick Add Buttons") {
                    draft.startQuickAdd = timerQuickAddAmounts
                }
                .disabled(draft.startQuickAdd == timerQuickAddAmounts)
            }
        } header: {
            Text("Start Time Buttons")
        } footer: {
            Text("Buttons that change the countdown's length before it starts. Choose up to \(QuickAdd.maxCount).")
        }
    }

    private var alertsSection: some View {
        Section {
            if kindChoice != .stopwatch {
                Toggle("Halfway", isOn: $draft.alerts.halfway)
            }
            Picker("Every", selection: $draft.alerts.every) {
                Text("Off").tag(TimeInterval?.none)
                ForEach([1, 2, 5, 10, 15, 30], id: \.self) { (value: Int) in
                    Text("\(value) min").tag(TimeInterval?.some(TimeInterval(value * 60)))
                }
            }
            if kindChoice != .stopwatch {
                ForEach(draft.alerts.remainingMarks.sorted(by: >), id: \.self) { mark in
                    Label("\(TimeFormat.short(mark)) left", systemImage: "bell")
                }
                .onDelete { offsets in
                    let sorted = draft.alerts.remainingMarks.sorted(by: >)
                    let removed = Set(offsets.map { sorted[$0] })
                    draft.alerts.remainingMarks.removeAll { removed.contains($0) }
                }
                Menu {
                    ForEach(availableMarks, id: \.self) { mark in
                        Button("\(TimeFormat.short(mark)) left") {
                            draft.alerts.remainingMarks.append(mark)
                            draft.alerts.remainingMarks.sort(by: >)
                        }
                    }
                } label: {
                    Label("Add “Time Left” Reminder", systemImage: "plus.circle")
                }
                .disabled(availableMarks.isEmpty)
            }
            if kindChoice == .program || repeatChoice != .once {
                Toggle("Announce Segments", isOn: $draft.alerts.announceSegments)
            }
            Toggle("Speak Alerts", isOn: $draft.alerts.speak)
            Toggle("Vibration", isOn: $draft.alerts.haptics)
        } header: {
            Text("Alerts")
        } footer: {
            if !draft.alerts.remainingMarks.isEmpty, kindChoice != .stopwatch {
                Text("Swipe a reminder to remove it.")
            }
        }
    }

    // MARK: Bindings and derived values

    private var useDefaultCountIn: Binding<Bool> {
        Binding(
            get: { draft.countIn == nil },
            set: { useDefault in draft.countIn = useDefault ? nil : service.settings.defaultCountIn }
        )
    }

    /// Effective count-in; editing it switches off "use default".
    private var countIn: Binding<CountIn> {
        Binding(
            get: { draft.countIn ?? service.settings.defaultCountIn },
            set: { draft.countIn = $0 }
        )
    }

    private var useDefaultRinging: Binding<Bool> {
        Binding(
            get: { draft.alerts.ring == nil },
            set: { useDefault in draft.alerts.ring = useDefault ? nil : service.settings.ring(for: draft) }
        )
    }

    /// Effective ringing; editing it gives the timer its own.
    private var ringSettings: Binding<RingSettings> {
        Binding(
            get: { service.settings.ring(for: draft) },
            set: { draft.alerts.ring = $0 }
        )
    }

    private var availableMarks: [TimeInterval] {
        let limit: TimeInterval? = switch kindChoice {
        case .countdown: countdownDuration
        case .program: program.totalDuration
        case .stopwatch, .alarm: nil
        }
        return [10, 30, 60, 120, 300, 600, 900].filter { mark in
            !draft.alerts.remainingMarks.contains(mark) && (limit.map { mark < $0 } ?? true)
        }
    }

    private var countdownDuration: TimeInterval {
        if hours.isEmpty, minutes.isEmpty, seconds.isEmpty {
            return item == nil ? Self.newCountdownDuration : 0
        }
        let h = Double(hours) ?? 0, m = Double(minutes) ?? 0, s = Double(seconds) ?? 0
        return h * 3600 + m * 60 + s
    }

    private var validationMessage: String? {
        if draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return String(localized: "Enter a name.")
        }
        switch kindChoice {
        case .countdown where countdownDuration <= 0:
            return String(localized: "Set a duration longer than zero.")
        case .program where !program.flattened().contains(where: { $0.segment.duration > 0 }):
            return String(localized: "Add at least one segment with a duration.")
        default:
            return nil
        }
    }

    private var builtKind: TimerKind {
        switch kindChoice {
        case .countdown: return .countdown(countdownDuration)
        case .stopwatch: return .stopwatch
        case .program: return .program(program)
        case .alarm:
            let parts = Calendar.current.dateComponents([.hour, .minute], from: alarmTime)
            return .alarm(ClockTime(hour: parts.hour ?? 7, minute: parts.minute ?? 0))
        }
    }

    private var hasChanges: Bool {
        guard let original else { return false }
        return original != builtDefinition || schedule != item?.schedule
    }

    /// The definition as Save would store it.
    private var builtDefinition: TimerDefinition {
        var definition = draft
        definition.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        definition.kind = builtKind
        if kindChoice == .stopwatch { definition.quickAdd = nil }
        if kindChoice != .countdown { definition.startQuickAdd = nil }
        if kindChoice == .alarm || kindChoice == .stopwatch {
            definition.repeatMode = .once
        } else {
            definition.repeatMode = switch repeatChoice {
            case .once: .once
            case .times: .times(repeatTimes)
            case .forever: .forever
            }
        }
        return definition
    }

    // MARK: Actions

    private func setDuration(_ duration: TimeInterval) {
        let whole = Int(duration)
        hours = whole >= 3600 ? "\(whole / 3600)" : ""
        minutes = "\((whole % 3600) / 60)"
        seconds = "\(whole % 60)"
    }

    private func applyPreset(_ preset: TimerDefinition) {
        if draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draft.name = preset.name }
        draft.colorHex = preset.colorHex
        draft.symbol = preset.symbol
        draft.alerts = preset.alerts
        draft.countIn = preset.countIn
        if draft.notes.isEmpty { draft.notes = preset.notes }
        draft.overcount = preset.overcount
    }

    private func save() {
        guard validationMessage == nil else { return }
        let definition = builtDefinition
        if let item {
            service.update(item, definition: definition)
            service.setSchedule(schedule, for: item)
        } else {
            service.setSchedule(schedule, for: service.create(definition, on: board))
        }
        dismiss()
    }
}

/// "Use default" toggle plus an amount picker for a timer's own quick-add
/// amounts (`nil` = the app default from Settings). Rows for a `Form` section.
struct QuickAddOverrideRows: View {
    @Binding var amounts: [TimeInterval]?
    let defaults: [TimeInterval]
    var defaultIdentifier = AccessibilityID.editorQuickAddDefault
    var choiceIdentifier = AccessibilityID.quickAddChoice

    var body: some View {
        Toggle(isOn: Binding(
            get: { amounts == nil },
            set: { useDefault in amounts = useDefault ? nil : defaults }
        )) {
            Text("Use Default (\(defaults.map(QuickAdd.label).joined(separator: ", ")))")
        }
        .accessibilityIdentifier(defaultIdentifier)
        if amounts != nil {
            QuickAddChoicesPicker(selection: Binding(
                get: { amounts ?? defaults },
                set: { amounts = $0 }
            ), identifier: choiceIdentifier)
        }
    }
}

/// Checkmark rows over `QuickAdd.choices`: at most `QuickAdd.maxCount`, at least one.
/// Rows for a `Form` section.
struct QuickAddChoicesPicker: View {
    @Binding var selection: [TimeInterval]
    /// Row identifier prefix; each row appends ".<seconds>".
    var identifier = AccessibilityID.quickAddChoice

    var body: some View {
        ForEach(QuickAdd.choices, id: \.self) { amount in
            let selected = selection.contains(amount)
            let locked = selected ? selection.count <= 1 : selection.count >= QuickAdd.maxCount
            Button {
                selection = QuickAdd.normalized(selected ? selection.filter { $0 != amount } : selection + [amount])
            } label: {
                HStack {
                    Text(QuickAdd.label(amount))
                        .monospacedDigit()
                        .foregroundStyle(locked && !selected ? Color.secondary : Color.primary)
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark")
                            .fontWeight(.semibold)
                            .foregroundStyle(.tint)
                    }
                }
                .contentShape(.rect)
            }
            .disabled(locked)
            .accessibilityLabel(Text(TimeFormat.spoken(amount)))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("\(identifier).\(Int(amount))")
        }
    }
}

/// Palette swatches plus a custom `ColorPicker`, bound to a `#RRGGBB` string.
struct ColorSwatchPicker: View {
    @Binding var hex: String

    private static let names: [String] = [
        String(localized: "Red"), String(localized: "Orange"), String(localized: "Amber"),
        String(localized: "Yellow"), String(localized: "Green"), String(localized: "Teal"),
        String(localized: "Blue"), String(localized: "Indigo"), String(localized: "Violet"),
        String(localized: "Purple"), String(localized: "Pink"), String(localized: "Gray"),
    ]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 36), spacing: 10)], spacing: 10) {
            ForEach(Array(TimerPalette.colors.enumerated()), id: \.element) { index, swatch in
                let selected = swatch.caseInsensitiveCompare(hex) == .orderedSame
                Button {
                    hex = swatch
                } label: {
                    Circle()
                        .fill(Color(hex: swatch))
                        .frame(width: 32, height: 32)
                        .overlay {
                            if selected {
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .padding(2)
                        .overlay {
                            Circle().strokeBorder(selected ? Color.primary.opacity(0.6) : .clear, lineWidth: 2)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(index < Self.names.count ? Self.names[index] : swatch))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
        ColorPicker("Custom Color", selection: Binding(
            get: { Color(hex: hex) },
            set: { hex = $0.hexString }
        ), supportsOpacity: false)
    }
}
