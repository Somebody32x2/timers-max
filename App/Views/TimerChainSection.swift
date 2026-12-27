import SwiftUI
import TimerKit

/// Editor section: which timer starts after this one, and a preview of the chain.
struct TimerChainSection: View {
    @Binding var draft: TimerDefinition

    @Environment(TimerService.self) private var service

    private static let delays: [TimeInterval] = [0, 5, 10, 30, 60, 300, 600, 900, 1800, 3600]

    var body: some View {
        let definitions = service.allItems().map(\.definition)
        Section {
            Picker("Then Start", selection: nextID) {
                Text("Nothing").tag(UUID?.none)
                ForEach(definitions) { definition in
                    Text(definition.name).tag(UUID?.some(definition.id))
                }
            }
            if let chain = draft.chain {
                Picker("Delay", selection: chainValue(\.delay, default: 0)) {
                    ForEach(Self.delays, id: \.self) { (delay: TimeInterval) in
                        Text(delay == 0 ? String(localized: "None") : TimeFormat.short(delay)).tag(delay)
                    }
                }
                Picker("When", selection: chainValue(\.trigger, default: .dismissed)) {
                    Text("Dismissed").tag(TimerChain.Trigger.dismissed)
                    Text("Reaches Zero").tag(TimerChain.Trigger.atZero)
                }
                Picker("Only If", selection: chainValue(\.condition, default: .completed)) {
                    Text("All Repeats Done").tag(TimerChain.Condition.completed)
                    Text("On Last Repeat").tag(TimerChain.Condition.lastRepeat)
                    Text("Always").tag(TimerChain.Condition.always)
                }
                preview(chain, definitions: definitions)
            }
        } header: {
            Text("Chain")
        }
    }

    @ViewBuilder
    private func preview(_ chain: TimerChain, definitions: [TimerDefinition]) -> some View {
        let preview = ChainPreview(from: draft) { id in definitions.first { $0.id == id } }
        Text(preview.steps.map { $0.name.isEmpty ? String(localized: "This timer") : $0.name }.joined(separator: " → "))
            .font(.footnote)
            .foregroundStyle(.secondary)
        if preview.loops {
            Label("This chain loops. It stops after \(TimerChain.maxHops) automatic starts.", systemImage: "repeat")
                .font(.footnote)
                .foregroundStyle(.orange)
        }
    }

    private var nextID: Binding<UUID?> {
        Binding(
            get: { draft.chain?.nextID },
            set: { id in
                guard let id else { return draft.chain = nil }
                if draft.chain == nil {
                    draft.chain = TimerChain(nextID: id)
                } else {
                    draft.chain?.nextID = id
                }
            }
        )
    }

    private func chainValue<Value: Sendable>(_ path: WritableKeyPath<TimerChain, Value> & Sendable, default fallback: Value) -> Binding<Value> {
        Binding(
            get: { draft.chain?[keyPath: path] ?? fallback },
            set: { draft.chain?[keyPath: path] = $0 }
        )
    }
}
