import SwiftUI
import TimerKit

/// Picks an alert sound from `SoundLibrary.all`; tapping a row previews it.
/// With `allowsInherit`, a "Timer sound" row maps to `nil` (segment overrides).
struct SoundPickerView: View {
    @Binding var selection: String?
    var allowsInherit = false

    init(selection: Binding<String>) {
        _selection = Binding(get: { selection.wrappedValue }, set: { if let value = $0 { selection.wrappedValue = value } })
        allowsInherit = false
    }

    init(optionalSelection: Binding<String?>) {
        _selection = optionalSelection
        allowsInherit = true
    }

    var body: some View {
        List {
            if allowsInherit {
                row(title: String(localized: "Timer Sound"), value: nil)
            }
            ForEach(SoundLibrary.all, id: \.self) { sound in
                row(title: Self.displayName(sound), value: sound)
            }
        }
        .navigationTitle("Sound")
        .onDisappear { SoundPlayer.shared.stop() }
    }

    private func row(title: String, value: String?) -> some View {
        Button {
            selection = value
            if let value { SoundPlayer.shared.play(value) }
        } label: {
            HStack {
                Label(title, systemImage: value == "none" ? "speaker.slash" : "speaker.wave.2")
                    .foregroundStyle(.primary)
                Spacer()
                if selection == value {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityAddTraits(selection == value ? .isSelected : [])
    }

    nonisolated static func displayName(_ sound: String) -> String {
        switch sound {
        case "chime": String(localized: "Chime")
        case "bell": String(localized: "Bell")
        case "beep": String(localized: "Beep")
        case "pulse": String(localized: "Pulse")
        case "gong": String(localized: "Gong")
        case "none": String(localized: "None")
        default: sound.capitalized
        }
    }
}
