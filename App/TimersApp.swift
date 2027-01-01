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
        // `-noAnimations` alone keeps the store on disk, for tests that relaunch the app.
        if AppGroup.isUITesting || ProcessInfo.processInfo.arguments.contains("-noAnimations") {
            UIView.setAnimationsEnabled(false)
        }
        guard TimerService.shared.storeError == nil else { return }
        // Before the alarms are resynced: they must be planned for this zone's times.
        TimerService.shared.followTimeZoneChange()
        SystemServices.install(on: TimerService.shared)
        TimerService.shared.refresh()
        TimerService.shared.reloadWidgets()
        TimersShortcuts.updateAppShortcutParameters()
        TimerSpotlight.setNeedsUpdate()
        // Timer names are Siri phrase parameters and Spotlight entries: refresh both when the library changes.
        TimerService.shared.onTimersListChanged = {
            TimersShortcuts.updateAppShortcutParameters()
            TimerSpotlight.setNeedsUpdate()
        }
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if AppGroup.isUITesting, ProcessInfo.processInfo.arguments.contains("-widgetGallery") {
                WidgetGallery()
            } else {
                content
            }
            #else
            content
            #endif
        }
        .modelContainer(service.container)
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                service.followTimeZoneChange()
                SystemServices.recheckPermissions(service)
                // Before the refresh, so a finish it discovers already knows the app is open.
                SystemServices.appBecameActive(service)
                service.refresh()
            } else if phase == .background {
                // Only on background (also when locked): Control Center or a system sheet over
                // the app (`.inactive`) must not move a ring out of the app.
                SystemServices.appWillResignActive(service)
            }
        }
    }

    private var content: some View {
        Group {
            if let error = service.storeError {
                StoreRecoveryView(error: error)
            } else {
                RootView()
                    .overlay(alignment: .top) { RingingBanner() }
                    .safeAreaInset(edge: .top) {
                        if service.saveFailed {
                            Label("Changes aren't being saved. Check free storage.", systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .padding(8)
                        }
                    }
            }
        }
        .environment(service)
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            service.followTimeZoneChange()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)) { _ in
            service.handleClockChange()
        }
    }
}
