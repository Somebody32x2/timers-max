import SwiftUI

/// Timer font, board layout and the screen lock.
struct DisplaySettingsPage: View {
    @Environment(TimerService.self) private var service
    @ScaledMetric(relativeTo: .largeTitle) private var fontPreviewSize: CGFloat = 44

    var body: some View {
        @Bindable var service = service
        Form {
            Section {
                Picker("Timer Font", selection: $service.settings.timerFontStyle) {
                    ForEach(TimerFontStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .wrappingPickerStyle()
                .accessibilityIdentifier(AccessibilityID.settingsTimerFont)
                Text(verbatim: "12:34")
                    .timerDigits(service.settings.timerFontStyle, size: fontPreviewSize)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(Text("Preview of \(service.settings.timerFontStyle.title) timer font"))
            }

            Section {
                Picker("Board Layout", selection: $service.settings.boardLayout) {
                    Text("Grid").tag(AppSettings.BoardLayout.grid)
                    Text("List").tag(AppSettings.BoardLayout.list)
                }
                .wrappingPickerStyle()
                .accessibilityIdentifier(AccessibilityID.settingsBoardLayout)
            }

            Section {
                Toggle("Keep Screen On", isOn: $service.settings.keepScreenOn)
                    .accessibilityIdentifier(AccessibilityID.settingsKeepScreenOn)
            } footer: {
                Text("Prevents auto-lock while a timer is running.")
            }
        }
        .settingsPage("Timer Display")
    }
}
