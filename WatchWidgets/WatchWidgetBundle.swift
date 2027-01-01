import SwiftUI
import WidgetKit

@main
struct WatchWidgetBundle: WidgetBundle {
    var body: some Widget {
        WatchTimersWidget()
        RelevantTimerWidget()
        StartPresetsWidget()
        WatchStartPresetControl()
        WatchStartStopwatchControl()
    }
}
