import SwiftUI
import WidgetKit

@main
struct TimersWidgetBundle: WidgetBundle {
    var body: some Widget {
        RunningTimersWidget()
        PresetsWidget()
        TimerLiveActivity()
        StartPresetControl()
    }
}
