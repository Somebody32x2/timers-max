import SwiftUI
import TimerKit

/// Interval program editor, embedded as sections in the timer editor's `Form`.
/// Segments and nested repeat blocks are edited on pushed screens.
struct ProgramEditorView: View {
    @Binding var program: Program
    /// Called when a built-in preset is loaded, so the caller can adopt its name and look.
    var onPreset: (@MainActor (TimerDefinition) -> Void)?

    init(program: Binding<Program>, onPreset: (@MainActor (TimerDefinition) -> Void)? = nil) {
        _program = program
        self.onPreset = onPreset
    }

    var body: some View {
        Section {
            Menu {
                ForEach(Self.presets, id: \.name) { preset in
                    Button {
                        load(preset)
                    } label: {
                        Label(preset.name, systemImage: preset.symbol)
                    }
                }
            } label: {
                Label("Start from Preset", systemImage: "square.stack")
            }
            Stepper(value: $program.rounds, in: 1...99) {
                LabeledContent("Rounds", value: "\(program.rounds)")
            }
            LabeledContent("Total Duration", value: TimeFormat.short(program.totalDuration))
        } header: {
            Text("Program")
        }
        Section {
            ProgramNodeList(nodes: $program.nodes)
        } header: {
            HStack {
                Text("Segments")
                Spacer()
                EditButton()
                    .font(.footnote)
                    .textCase(nil)
            }
        } footer: {
            Text("Tap a segment or block to edit it. Blocks repeat their contents.")
        }
    }

    private static var presets: [TimerDefinition] {
        [Presets.pomodoro(), Presets.tabata(), Presets.emom(), Presets.hiit()]
    }

    private func load(_ preset: TimerDefinition) {
        guard case .program(let loaded) = preset.kind else { return }
        program = loaded
        onPreset?(preset)
    }
}

/// Rows for a list of program nodes, with add / delete / move / duplicate.
struct ProgramNodeList: View {
    @Binding var nodes: [ProgramNode]

    var body: some View {
        ForEach(nodes) { node in
            row(node)
                .contextMenu { menu(for: node) }
                .swipeActions(edge: .leading) {
                    Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(node.id) }
                        .tint(.blue)
                }
        }
        .onDelete { nodes.remove(atOffsets: $0) }
        .onMove { nodes.move(fromOffsets: $0, toOffset: $1) }
        Button {
            addSegment()
        } label: {
            Label("Add Segment", systemImage: "plus.circle.fill")
        }
        .accessibilityIdentifier(AccessibilityID.editorAddSegment)
        Button {
            nodes.append(.block(ProgramBlock(name: String(localized: "Block"), repeats: 2, children: [
                .segment(Segment(role: .work, duration: 30)),
                .segment(Segment(role: .rest, duration: 15)),
            ])))
        } label: {
            Label("Add Repeat Block", systemImage: "repeat")
        }
    }

    @ViewBuilder private func row(_ node: ProgramNode) -> some View {
        switch node {
        case .segment(let segment):
            NavigationLink {
                SegmentEditorView(segment: segmentBinding(segment))
            } label: {
                HStack(spacing: 12) {
                    Circle()
                        .fill(Color(hex: segment.colorHex))
                        .frame(width: 14, height: 14)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(segment.name.isEmpty ? SegmentEditorView.roleName(segment.role) : segment.name)
                        Text(SegmentEditorView.roleName(segment.role))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(TimeFormat.clock(segment.duration))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        case .block(let block):
            NavigationLink {
                ProgramBlockEditorView(block: blockBinding(block))
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "repeat")
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(block.name)
                        Text("\(block.children.count) items · \(TimeFormat.short(ProgramBlockEditorView.duration(of: block)))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(verbatim: "×\(block.repeats)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(Text("Repeats \(block.repeats) times"))
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private func menu(for node: ProgramNode) -> some View {
        let index = nodes.firstIndex { $0.id == node.id }
        Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(node.id) }
        if let index, index > 0 {
            Button("Move Up", systemImage: "arrow.up") { nodes.swapAt(index, index - 1) }
        }
        if let index, index < nodes.count - 1 {
            Button("Move Down", systemImage: "arrow.down") { nodes.swapAt(index, index + 1) }
        }
        Button("Delete", systemImage: "trash", role: .destructive) {
            nodes.removeAll { $0.id == node.id }
        }
    }

    // MARK: Editing

    private func addSegment() {
        var lastRole: SegmentRole?
        if case .segment(let last)? = nodes.last { lastRole = last.role }
        let segment = lastRole == .work
            ? Segment(role: .rest, duration: 15)
            : Segment(role: .work, duration: 30)
        nodes.append(.segment(segment))
    }

    private func duplicate(_ id: UUID) {
        guard let index = nodes.firstIndex(where: { $0.id == id }) else { return }
        nodes.insert(Self.freshCopy(nodes[index]), at: index + 1)
    }

    /// Deep copy with new identities, so duplicated rows stay distinct.
    nonisolated static func freshCopy(_ node: ProgramNode) -> ProgramNode {
        switch node {
        case .segment(var segment):
            segment.id = UUID()
            return .segment(segment)
        case .block(var block):
            block.id = UUID()
            block.children = block.children.map(freshCopy)
            return .block(block)
        }
    }

    private func segmentBinding(_ fallback: Segment) -> Binding<Segment> {
        let nodes = $nodes
        let id = fallback.id
        return Binding(
            get: {
                for node in nodes.wrappedValue {
                    if case .segment(let segment) = node, segment.id == id { return segment }
                }
                return fallback
            },
            set: { newValue in
                guard let index = nodes.wrappedValue.firstIndex(where: { $0.id == id }) else { return }
                nodes.wrappedValue[index] = .segment(newValue)
            }
        )
    }

    private func blockBinding(_ fallback: ProgramBlock) -> Binding<ProgramBlock> {
        let nodes = $nodes
        let id = fallback.id
        return Binding(
            get: {
                for node in nodes.wrappedValue {
                    if case .block(let block) = node, block.id == id { return block }
                }
                return fallback
            },
            set: { newValue in
                guard let index = nodes.wrappedValue.firstIndex(where: { $0.id == id }) else { return }
                nodes.wrappedValue[index] = .block(newValue)
            }
        )
    }
}

/// Edits a repeat block: name, repeat count and its (possibly nested) contents.
struct ProgramBlockEditorView: View {
    @Binding var block: ProgramBlock

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $block.name, prompt: Text("Block name"))
                Stepper(value: $block.repeats, in: 1...99) {
                    LabeledContent("Repeats", value: "\(block.repeats)×")
                }
                LabeledContent("Total Duration", value: TimeFormat.short(Self.duration(of: block)))
            }
            Section {
                ProgramNodeList(nodes: $block.children)
            } header: {
                Text("Contents")
            }
        }
        .navigationTitle(block.name.isEmpty ? String(localized: "Block") : block.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
    }

    nonisolated static func duration(of block: ProgramBlock) -> TimeInterval {
        Program(nodes: block.children).totalDuration * Double(block.repeats)
    }
}

/// Edits one segment: name, role, duration, color and sound override.
struct SegmentEditorView: View {
    @Binding var segment: Segment

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $segment.name, prompt: Text("Segment name"))
                Picker("Role", selection: role) {
                    ForEach(SegmentRole.allCases, id: \.self) { role in
                        Text(Self.roleName(role)).tag(role)
                    }
                }
            }
            Section {
                HStack(spacing: 0) {
                    Picker("Minutes", selection: minutes) {
                        ForEach(0...180, id: \.self) { value in
                            Text("\(value) min").tag(value)
                        }
                    }
                    .pickerStyle(.wheel)
                    Picker("Seconds", selection: seconds) {
                        ForEach(0...59, id: \.self) { value in
                            Text("\(value) s").tag(value)
                        }
                    }
                    .pickerStyle(.wheel)
                }
                .frame(maxHeight: 160)
            } header: {
                Text("Duration")
            } footer: {
                Text(TimeFormat.spoken(segment.duration))
            }
            Section("Color") {
                ColorSwatchPicker(hex: $segment.colorHex)
            }
            Section("Sound") {
                NavigationLink {
                    SoundPickerView(optionalSelection: $segment.sound)
                } label: {
                    LabeledContent("Segment Start",
                                   value: segment.sound.map(SoundPickerView.displayName) ?? String(localized: "Timer Sound"))
                }
            }
        }
        .navigationTitle(segment.name.isEmpty ? Self.roleName(segment.role) : segment.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Changing the role adopts its default name and color unless they were customized.
    private var role: Binding<SegmentRole> {
        Binding(
            get: { segment.role },
            set: { newRole in
                let old = segment.role
                if segment.name.isEmpty || segment.name == old.defaultName { segment.name = newRole.defaultName }
                if segment.colorHex.caseInsensitiveCompare(old.defaultColorHex) == .orderedSame {
                    segment.colorHex = newRole.defaultColorHex
                }
                segment.role = newRole
            }
        )
    }

    private var minutes: Binding<Int> {
        Binding(
            get: { Int(segment.duration.rounded()) / 60 },
            set: { segment.duration = TimeInterval($0 * 60 + Int(segment.duration.rounded()) % 60) }
        )
    }

    private var seconds: Binding<Int> {
        Binding(
            get: { Int(segment.duration.rounded()) % 60 },
            set: { segment.duration = TimeInterval(Int(segment.duration.rounded()) / 60 * 60 + $0) }
        )
    }

    nonisolated static func roleName(_ role: SegmentRole) -> String {
        switch role {
        case .prepare: String(localized: "Prepare")
        case .work: String(localized: "Work")
        case .rest: String(localized: "Rest")
        case .coolDown: String(localized: "Cool-down")
        case .custom: String(localized: "Custom")
        }
    }
}
