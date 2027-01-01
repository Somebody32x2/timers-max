import SwiftUI
import TimerKit

/// Editor section for a timer's last-ten countdown and cue points.
struct CuesEditorSection: View {
    @Binding var cues: CueSettings?
    /// False for stopwatches, which never reach zero.
    let hasEnd: Bool

    @State private var anchor = CuePoint.Anchor.percent
    @State private var amount = ""

    var body: some View {
        Section {
            if hasEnd {
                Toggle("Count Last 10 Seconds", isOn: finalCountdown)
            }
            ForEach(points, id: \.self) { point in
                Label(AlertCue.text(for: point), systemImage: "flag")
            }
            .onDelete { offsets in
                var updated = points
                updated.remove(atOffsets: offsets)
                update { $0.points = updated }
            }
            if hasEnd {
                Picker("Cue At", selection: $anchor) {
                    Text("Percent").tag(CuePoint.Anchor.percent)
                    Text("Time Left").tag(CuePoint.Anchor.remaining)
                    Text("Elapsed").tag(CuePoint.Anchor.elapsed)
                }
            }
            HStack {
                TextField(effectiveAnchor == .percent ? "Percent (1–99)" : "Seconds", text: $amount)
                    .keyboardType(.numberPad)
                Button("Add Cue") { add() }
                    .buttonStyle(.borderless)
                    .disabled(newPoint == nil)
            }
        } header: {
            Text("Cues")
        } footer: {
            Text("Spoken words, the countdown and vibration play only while the app is on screen. When it is in the background or the phone is locked, cue points arrive as notifications with a sound (if notifications are allowed), and the countdown is silent. Swipe a cue to remove it.")
        }
    }

    private var points: [CuePoint] { cues?.points ?? [] }

    private var effectiveAnchor: CuePoint.Anchor { hasEnd ? anchor : .elapsed }

    private var newPoint: CuePoint? {
        guard let value = Int(amount), value > 0, effectiveAnchor != .percent || value < 100 else { return nil }
        let point = CuePoint(anchor: effectiveAnchor, value: Double(value))
        return points.contains(point) ? nil : point
    }

    private var finalCountdown: Binding<Bool> {
        Binding(get: { cues?.finalCountdown ?? false }, set: { on in update { $0.finalCountdown = on } })
    }

    private func add() {
        guard let newPoint else { return }
        update { $0.points.append(newPoint) }
        amount = ""
    }

    /// Stores nil again once everything is off.
    private func update(_ change: (inout CueSettings) -> Void) {
        var value = cues ?? CueSettings()
        change(&value)
        cues = value == CueSettings() ? nil : value
    }
}
