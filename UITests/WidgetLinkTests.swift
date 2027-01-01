import XCTest

/// Opens the links of the widgets and the Live Activity as the system does, with the app in the background
/// (warm) and not running (cold). `timers://timer/<uuid>` is the only link the iPhone app takes; the controls
/// run intents and open none.
///
/// Uses the store on disk (no `-uitest`), since a cold link launches the app anew.
/// Run one test at a time on a fresh install: `scripts/uitest-each.sh WidgetLinkTests`.
final class WidgetLinkTests: XCTestCase {
    private enum Leaving { case background, terminated }

    @MainActor private lazy var host = HostedApp()
    @MainActor private var driver: AppDriver { host.driver }
    @MainActor private var app: XCUIApplication { host.app }

    @MainActor func testRunningTimerLinkWarm() async throws { try await openRunningTimer(.background) }
    @MainActor func testRunningTimerLinkCold() async throws { try await openRunningTimer(.terminated) }
    @MainActor func testDeletedTimerLinkWarm() { openDeletedTimer(.background) }
    @MainActor func testDeletedTimerLinkCold() { openDeletedTimer(.terminated) }

    @MainActor
    private func openRunningTimer(_ leaving: Leaving) async throws {
        // The app shows no timer's id; its entity has it.
        guard #available(iOS 27.0, *) else { throw XCTSkip("AppIntentsTesting needs iOS 27") }
        continueAfterFailure = false
        try await TestedApp.waitUntilKnown()
        try await TestedApp.start("Tea 20 min")
        let id = try await TestedApp.first("TimerEntity", named: "Tea").identifier.instanceIdentifier
        host.launch()
        // From another tab, so that the link has to bring the page up.
        driver.open(.settings)
        open(id, leaving)
        let shown = app.navigationBars["Tea"].waitForExistence(timeout: 10)
        screenshot("open")
        XCTAssertTrue(shown, "Tea is not open")
        XCTAssertTrue(driver.detailTime.isHittable, "Tea is covered")
    }

    /// A link left over from a timer that is gone: the board, not another timer's page or an empty one.
    @MainActor
    private func openDeletedTimer(_ leaving: Leaving) {
        continueAfterFailure = false
        host.launch()
        driver.createCountdown(name: "Other", minutes: 5, seconds: 0)
        driver.openDetail("Other")
        open(UUID().uuidString, leaving)
        let onBoard = driver.timerCell("Other").waitForExistence(timeout: 10)
        screenshot("board")
        XCTAssertTrue(onBoard, "Not on the board")
        XCTAssertFalse(driver.detailTime.exists, "Another timer's page is still open")
    }

    /// Leaves the app, opens the link of the timer `id` and checks that the app comes to the front and stays.
    @MainActor
    private func open(_ id: String, _ leaving: Leaving) {
        guard let url = URL(string: "timers://timer/\(id)") else { return XCTFail("No link for \(id)") }
        host.leave()
        if leaving == .terminated {
            // What the app saves ends in a background task; a person takes longer than this to end the app.
            driver.pause(1)
            host.terminate()
        }
        XCUIDevice.shared.system.open(url)
        let confirm = host.springboard.alerts.buttons["Open"]
        if confirm.waitForExistence(timeout: 3) { confirm.tap() }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20), "The app did not come to the front")
        driver.pause(3)
        XCTAssertEqual(app.state, .runningForeground, "The app did not stay in front")
    }

    @MainActor
    private func screenshot(_ step: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let name = self.name.split(separator: " ").last.map { $0.dropLast() } ?? ""
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "\(name)-\(step)"
        attachment.lifetime = .keepAlways
        add(attachment)
        // Also as a file: scripts/uitest-each.sh stops xcodebuild before it finishes the result bundle.
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], !dir.isEmpty {
            try? screenshot.pngRepresentation
                .write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name)-\(step).png"))
        }
    }
}
