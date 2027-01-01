import SwiftUI
import WidgetKit

@main
struct TimersWidgetBundle: WidgetBundle {
    var body: some Widget {
        RunningTimersWidget()
        OneTimerWidget()
        PresetsWidget()
        TimerLiveActivity()
        StartPresetControl()
        StartTimerControl()
        StopwatchControl()
    }
}
