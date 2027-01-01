import SwiftUI
import TimerKit

/// Type a timer ("pasta 9 min", "25/5 x4 then 15"), check what was understood, start it.
struct TextTimerView: View {
    var board: TimerBoard?

    @Environment(TimerService.self) private var service
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        let result = TimerTextParser.parse(text)
        let parsed = try? result.get()
        NavigationStack {
            Form {
                Section {
                    TextField("pasta 9 min", text: $text)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focused)
                        .submitLabel(.go)
                        .onSubmit { if let parsed { add(parsed, start: true) } }
                        .accessibilityIdentifier(AccessibilityID.textTimerField)
                } footer: {
                    Text("Examples: 3x 45s work 15s rest · 25/5 x4 then 15 · at 17:30 · 1h20")
                }
                if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                    Section {
                        switch result {
                        case .success(let timer):
                            VStack(alignment: .leading, spacing: 4) {
                                Text(timer.displayName).font(.headline)
                                Text(timer.summary).foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier(AccessibilityID.textTimerPreview)
                        case .failure(let error):
                            VStack(alignment: .leading, spacing: 4) {
                                Text(highlighted(error))
                                Text(error.message).foregroundStyle(.red)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier(AccessibilityID.textTimerPreview)
                        }
                    }
                }
                Section {
                    Button("Start", systemImage: "play.fill") { if let parsed { add(parsed, start: true) } }
                    Button("Add Without Starting", systemImage: "plus") { if let parsed { add(parsed, start: false) } }
                }
                .disabled(parsed == nil)
            }
            .navigationTitle("Type a Timer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear { focused = true }
        }
        .closesForOpenedTimer(holdingEdits: !text.isEmpty)
    }

    /// The typed text with the part that was not understood marked.
    private func highlighted(_ error: TimerTextError) -> AttributedString {
        var marked = AttributedString(error.excerpt(of: text))
        marked.backgroundColor = Color.red.opacity(0.25)
        marked.underlineStyle = .single
        return AttributedString(String(text.prefix(error.range.lowerBound)))
            + marked
            + AttributedString(String(text.dropFirst(error.range.upperBound)))
    }

    private func add(_ parsed: ParsedTimer, start: Bool) {
        let item = service.create(parsed.definition(), on: board)
        if start { service.start(item) }
        dismiss()
    }
}
