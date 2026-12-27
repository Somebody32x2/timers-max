import SwiftUI
import TimerKit

/// Optional steps that run once, before the first round and after the last.
struct WarmUpCoolDownSection: View {
    @Binding var program: Program

    var body: some View {
        Section {
            row("Warm-up", segment: $program.warmUp,
                new: Segment(name: String(localized: "Warm-up"), role: .prepare, duration: 120))
            row("Cool-down", segment: $program.coolDown,
                new: Segment(name: String(localized: "Cool-down"), role: .coolDown, duration: 120))
        } header: {
            Text("Warm-up and Cool-down")
        } footer: {
            Text("These run once, outside the rounds.")
        }
    }

    @ViewBuilder private func row(_ title: LocalizedStringKey, segment: Binding<Segment?>, new: Segment) -> some View {
        Toggle(title, isOn: Binding(
            get: { segment.wrappedValue != nil },
            set: { segment.wrappedValue = $0 ? new : nil }
        ))
        if let current = segment.wrappedValue {
            NavigationLink {
                SegmentEditorView(segment: Binding(
                    get: { segment.wrappedValue ?? current },
                    // A late write from the pushed screen must not bring back a removed step.
                    set: { if segment.wrappedValue != nil { segment.wrappedValue = $0 } }
                ), showsRoundStep: false)
            } label: {
                LabeledContent(current.name, value: TimeFormat.clock(current.duration))
            }
        }
    }
}
