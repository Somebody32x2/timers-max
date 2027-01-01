import SwiftUI

/// Label and value side by side when both fit on one line, else the value below the label.
struct WrappingLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                configuration.label
                Spacer(minLength: 12)
                configuration.content
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                configuration.label
                configuration.content
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension LabeledContentStyle where Self == WrappingLabeledContentStyle {
    static var wrapping: WrappingLabeledContentStyle { WrappingLabeledContentStyle() }
}

extension View {
    /// Title and row style shared by the pages pushed from the settings. A form reserves room for a header above
    /// its first section; `startsWithHeader: false` drops that empty room.
    func settingsPage(_ title: LocalizedStringKey, startsWithHeader: Bool = false) -> some View {
        labeledContentStyle(.wrapping)
            .contentMargins(.top, startsWithHeader ? nil : 12, for: .scrollContent)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

extension View {
    /// For pickers in a form: a menu, or a page of choices at the accessibility text sizes, where a menu cuts off
    /// the chosen value.
    func wrappingPickerStyle() -> some View { modifier(WrappingPickerStyle()) }
}

private struct WrappingPickerStyle: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            content.pickerStyle(.navigationLink)
        } else {
            content.pickerStyle(.menu)
        }
    }
}

/// Says that another setting keeps this one from working, with a button that changes it.
struct SettingHint: View {
    let text: LocalizedStringKey
    let button: LocalizedStringKey
    let identifier: String
    let action: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(text)
            } icon: {
                Image(systemName: "info.circle")
                    .accessibilityHidden(true)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            Button(button, action: action)
                .buttonStyle(.bordered)
                .accessibilityIdentifier(identifier)
        }
    }
}
