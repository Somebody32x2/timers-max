import XCTest

/// End-to-end tests. Each launches with `-uitest`, which gives an empty in-memory store.
final class TimersUITests: XCTestCase {
    @MainActor
    private func launch() -> AppDriver {
        continueAfterFailure = false
        let driver = AppDriver()
        driver.launch()
        return driver
    }

    @MainActor
    func testCreateTimer() {
        let driver = launch()
        driver.createCountdown(name: "Tea", minutes: 3, seconds: 0)
        XCTAssertTrue(driver.timerCell("Tea").exists)
    }

    @MainActor
    func testStartWithCountIn() {
        let driver = launch()
        // Start from the open detail so the 5 s count-in is observed from its first second.
        driver.createCountdown(name: "Eggs", minutes: 1, seconds: 0, countIn: 5)
        driver.openDetail("Eggs")
        driver.tap(AccessibilityID.detailStart)

        XCTAssertTrue(driver.wait(driver.detailPhase, until: "label == %@", ["Get ready"], timeout: 4),
                      "Count-in phase not shown, phase is \(driver.detailPhase.label)")
        XCTAssertTrue(driver.wait(driver.detailPhase, until: "label != %@", ["Get ready"], timeout: 15),
                      "Count-in did not end")
        driver.tap(AccessibilityID.detailStop)
    }

    @MainActor
    func testOvercount() {
        let driver = launch()
        driver.createCountdown(name: "Overcount", minutes: 0, seconds: 2, countIn: 0, overcount: true)
        driver.start("Overcount")
        driver.openDetail("Overcount")

        XCTAssertTrue(driver.wait(driver.detailTime, until: "label BEGINSWITH %@", ["+"], timeout: 20),
                      "Time did not switch to overtime, label is \(driver.detailTime.label)")
        XCTAssertTrue(driver.wait(driver.detailPhase, until: "label == %@", ["Overtime"], timeout: 5),
                      "Phase is \(driver.detailPhase.label)")
        // Quick-add "+5m" (default amounts +10s/+1m/+5m) brings the timer back before zero.
        driver.tap("\(AccessibilityID.detailAddTime).300")
        XCTAssertTrue(driver.wait(driver.detailTime, until: "NOT (label BEGINSWITH %@)", ["+"], timeout: 5),
                      "Quick add did not leave overtime, label is \(driver.detailTime.label)")
        driver.tap(AccessibilityID.detailStop)
    }

    @MainActor
    func testStartTimeQuickButtons() {
        let driver = launch()
        let app = driver.app
        driver.createCountdown(name: "Pasta", minutes: 1, seconds: 0, countIn: 0)
        driver.openDetail("Pasta")
        let time = driver.detailTime
        XCTAssertTrue(driver.wait(time, until: "label CONTAINS %@", ["01:00"], timeout: 5),
                      "Start time is \(time.label)")

        // Start-time buttons follow the quick-add amounts (+10s/+1m/+5m) by default.
        driver.tap("\(AccessibilityID.detailStartTime).60")
        XCTAssertTrue(driver.wait(time, until: "label CONTAINS %@", ["02:00"], timeout: 5),
                      "+1m did not lengthen the start time, label is \(time.label)")

        // "−10s": a visible button, or revealed by long-pressing "+10s".
        let minus = driver.element("\(AccessibilityID.detailStartTimeMinus).10")
        if !minus.waitForExistence(timeout: 2) {
            let plus = driver.element("\(AccessibilityID.detailStartTime).10")
            driver.reveal(plus)
            plus.press(forDuration: 1.2)
        }
        driver.tap("\(AccessibilityID.detailStartTimeMinus).10")
        XCTAssertTrue(driver.wait(time, until: "label CONTAINS %@", ["01:50"], timeout: 5),
                      "−10s did not shorten the start time, label is \(time.label)")

        // Running: the start-time buttons give way to the quick-add buttons.
        driver.tap(AccessibilityID.detailStart)
        XCTAssertTrue(driver.waitForDisappearance(driver.element("\(AccessibilityID.detailStartTime).60"), timeout: 5),
                      "Start-time buttons still shown while running")
        XCTAssertTrue(driver.element("\(AccessibilityID.detailAddTime).60").waitForExistence(timeout: 10),
                      "Quick-add buttons missing while running")
        driver.tap(AccessibilityID.detailStop)
        driver.pause(1)
        driver.closeDetail()

        // A separate list in Settings: stop following the quick-add buttons, add +1s.
        driver.open(.settings)
        driver.tap(AccessibilityID.settingsStartQuickAdd)
        var follows = app.switches[AccessibilityID.settingsStartQuickAddFollows].firstMatch
        if !follows.waitForExistence(timeout: 5) { follows = driver.element(AccessibilityID.settingsStartQuickAddFollows) }
        XCTAssertTrue(driver.reveal(follows), "Follow quick-add switch not found")
        driver.setSwitch(follows, on: false)
        XCTAssertTrue(driver.wait(follows, until: "value == %@", ["0"], timeout: 5),
                      "Follow switch still on, value is \(String(describing: follows.value))")
        driver.pause(0.5)
        driver.tap("\(AccessibilityID.startQuickAddChoice).1")
        driver.pause(0.5)

        driver.createCountdown(name: "Rice", minutes: 2, seconds: 0, countIn: 0)
        driver.openDetail("Rice")
        let plusOne = driver.element("\(AccessibilityID.detailStartTime).1")
        if !plusOne.waitForExistence(timeout: 5) { driver.reveal(plusOne) }
        XCTAssertTrue(plusOne.waitForExistence(timeout: 5), "Custom +1s start-time button missing")
    }

    @MainActor
    func testIntervalProgram() {
        let driver = launch()
        driver.startPreset("Tabata")
        driver.openDetail("Tabata")

        // Tabata: 3 s count-in, 10 s "Prepare", then 20 s "Work" / 10 s "Rest" rounds.
        // The detail may open late on a slow simulator, so accept any Tabata phase,
        // then require a segment change.
        let phase = driver.detailPhase
        XCTAssertTrue(driver.wait(phase, until: "label == %@ OR label BEGINSWITH %@ OR label BEGINSWITH %@ OR label BEGINSWITH %@",
                                  ["Get ready", "Prepare", "Work", "Rest"], timeout: 15),
                      "Program did not start, phase is \(phase.label)")
        let initial = phase.label
        XCTAssertTrue(driver.wait(phase, until: "label != %@", [initial], timeout: 35),
                      "Phase stayed \(initial)")
        driver.tap(AccessibilityID.detailStop)
    }

    @MainActor
    func testHistory() {
        let driver = launch()
        let name = "Reading"
        driver.createCountdown(name: name, minutes: 1, seconds: 0)
        driver.start(name)
        driver.openDetail(name)
        driver.pause(1)
        driver.tap(AccessibilityID.detailStop)
        driver.closeDetail()

        driver.open(.history)
        let list = driver.element(AccessibilityID.historyList)
        XCTAssertTrue(list.waitForExistence(timeout: 10), "History list missing")
        let row = list.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "No history row for \(name)")

        let events = driver.firstAppearing([
            driver.app.segmentedControls.buttons["Events"],
            driver.app.buttons["Events"],
        ], timeout: 5)
        XCTAssertNotNil(events, "Runs | Events picker missing")
        events?.tap()
        XCTAssertTrue(driver.element("\(AccessibilityID.historyEventRow).start").waitForExistence(timeout: 10),
                      "Start event not listed")
    }

    @MainActor
    func testExport() {
        let driver = launch()
        let app = driver.app
        driver.open(.history)

        let exportCSV = driver.element(AccessibilityID.historyExportCSV)
        if !exportCSV.waitForExistence(timeout: 2) {
            let menu = driver.firstAppearing([
                app.navigationBars.buttons["Export"],
                app.buttons["Export"],
            ], timeout: 10)
            XCTAssertNotNil(menu, "Export menu missing")
            menu?.tap()
        }
        let csvItem = driver.firstAppearing([exportCSV, app.buttons["Export CSV"]], timeout: 10)
        XCTAssertNotNil(csvItem, "Export CSV missing")
        csvItem?.tap()

        let shareSheet = driver.firstAppearing([
            app.otherElements["ActivityListView"],
            app.navigationBars["UIActivityContentView"],
            app.buttons["Copy"],
            app.cells["Copy"],
            app.buttons["Save to Files"],
            app.cells["Save to Files"],
        ], timeout: 20)
        XCTAssertNotNil(shareSheet, "Share sheet did not appear")

        // Best-effort dismissal: Close button, else swipe the sheet down, else tap outside (iPad popover).
        if let close = driver.firstHittable([
            app.navigationBars["UIActivityContentView"].buttons["Close"],
            app.buttons["Close"],
        ]) {
            close.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        }
        if let shareSheet, !driver.waitForDisappearance(shareSheet, timeout: 3) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap()
        }
    }

    /// App Store style screenshots of the app and the system surfaces (Dynamic Island,
    /// Lock Screen Live Activity); runs only with `TIMERS_SCREENSHOTS=1`
    /// (xcodebuild: `TEST_RUNNER_TIMERS_SCREENSHOTS=1`).
    @MainActor
    func testScreenshots() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TIMERS_SCREENSHOTS"] == "1",
                          "Set TIMERS_SCREENSHOTS=1 to capture screenshots")
        let driver = launch()
        let app = driver.app
        continueAfterFailure = true

        // Seed: Tea running, a stopwatch with laps, a 2 s overcount timer, Tabata running.
        driver.startPreset("Tea")
        driver.startPreset("Stopwatch")
        driver.openDetail("Stopwatch")
        for _ in 0..<3 {
            driver.pause(1.2)
            driver.tap(AccessibilityID.detailLap)
        }
        driver.closeDetail()
        driver.createCountdown(name: "Laundry", minutes: 0, seconds: 2, countIn: 0, overcount: true)
        driver.start("Laundry")
        driver.startPreset("Tabata")

        // Board once everything has run a few seconds and Laundry shows red +mm:ss.
        driver.open(.timers)
        driver.wait(driver.element("\(AccessibilityID.timerCellTime).Laundry"),
                    until: "label BEGINSWITH %@", ["+"], timeout: 15)
        driver.pause(3)
        snapshot(driver, "01-board")

        // Tabata detail with its segment list.
        driver.openDetail("Tabata")
        driver.pause(1.5)
        snapshot(driver, "02-program")
        driver.closeDetail()

        // System surfaces while Tabata's Live Activity runs.
        XCUIDevice.shared.press(.home)
        driver.pause(2)
        screenSnapshot("09-dynamic-island")
        let lock = NSSelectorFromString("pressLockButton")
        if XCUIDevice.shared.responds(to: lock) {
            _ = XCUIDevice.shared.perform(lock)
            driver.pause(2)
            // Tap to wake so the Lock Screen is fully lit (not the dimmed always-on view).
            XCUIApplication(bundleIdentifier: "com.apple.springboard")
                .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).tap()
            driver.pause(2)
            screenSnapshot("10-lock-screen")
            _ = XCUIDevice.shared.perform(lock)
            driver.pause(1)
            XCUIDevice.shared.press(.home)
            driver.pause(1)
        }
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "App did not come back")
        driver.pause(1)

        // Overtime detail, then stop it and show its statistics.
        driver.openDetail("Laundry")
        driver.wait(driver.detailTime, until: "label BEGINSWITH %@", ["+"], timeout: 15)
        snapshot(driver, "03-overtime")
        driver.tap(AccessibilityID.detailStop)
        driver.pause(1)
        let stats = driver.element(AccessibilityID.detailStats)
        if stats.waitForExistence(timeout: 3) {
            driver.reveal(stats)
            stats.tap()
            driver.pause(1.5)
            snapshot(driver, "05-stats")
            if !driver.detailTime.exists, let back = driver.firstHittable([
                app.navigationBars.buttons.element(boundBy: 0),
                app.buttons["Done"],
            ]) {
                back.tap()
            }
        }
        driver.closeDetail()

        driver.open(.history)
        driver.pause(1)
        snapshot(driver, "04-history")

        driver.open(.presets)
        driver.pause(1)
        snapshot(driver, "06-presets")

        // Editor, showing the program editor.
        driver.open(.timers)
        driver.tap(AccessibilityID.addTimerButton)
        _ = driver.element(AccessibilityID.editorName).waitForExistence(timeout: 5)
        if let program = driver.firstAppearing([
            app.segmentedControls[AccessibilityID.editorKind].buttons["Program"],
            app.buttons["Program"],
        ], timeout: 3), program.isHittable {
            program.tap()
        }
        driver.pause(1)
        snapshot(driver, "07-editor")
        driver.tap(AccessibilityID.editorCancel)
        if let discard = driver.firstAppearing([app.buttons["Discard Changes"], app.buttons["Discard"]], timeout: 2) {
            discard.tap()
        }

        driver.open(.settings)
        driver.pause(1)
        snapshot(driver, "08-settings")
    }

    @MainActor
    private func snapshot(_ driver: AppDriver, _ name: String) {
        attach(driver.app.screenshot(), name)
    }

    /// Whole-screen capture, for system surfaces outside the app.
    @MainActor
    private func screenSnapshot(_ name: String) {
        attach(XCUIScreen.main.screenshot(), name)
    }

    @MainActor
    private func attach(_ screenshot: XCUIScreenshot, _ name: String) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
