import SwiftData
import SwiftUI
import TimerKit
import UIKit

@main
struct TimersApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var service = TimerService.shared

    init() {
        // UIKit sometimes leaves XCTest's animation counter unbalanced after keyboard/sheet
        // springs, so every later UI-test step waits 60 s for idle. Tests don't need UIKit animations.
        if AppGroup.isUITesting { UIView.setAnimationsEnabled(false) }
        SystemServices.install(on: TimerService.shared)
        TimerService.shared.refresh()
        TimerService.shared.reloadWidgets()
        TimersShortcuts.updateAppShortcutParameters()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(service)
                .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
                    service.handleClockChange()
                }
                .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)) { _ in
                    service.handleClockChange()
                }
        }
        .modelContainer(service.container)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { service.refresh() }
        }
    }
}
