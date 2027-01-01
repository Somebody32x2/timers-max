import XCTest

/// Taps the app's real notifications, system alarms and Live Activity in SpringBoard, as a person does.
/// Passes when the app comes to the front, is still there 3 s later and shows the right timer.
///
/// Uses the store on disk (no `-uitest`), since "cold" means that the tap launches the app anew.
/// Run one test at a time on a fresh install: `scripts/uitest-each.sh NotificationTapTests`.
final class NotificationTapTests: XCTestCase {
    private enum Leaving { case background, terminated }

    @MainActor private lazy var driver = AppDriver()
    @MainActor private var app: XCUIApplication { driver.app }
    @MainActor private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    // MARK: Each kind of notification, warm and cold

    @MainActor func testFinishWarm() { tapFinish(.background) }
    @MainActor func testFinishCold() { tapFinish(.terminated) }
    @MainActor func testSegmentWarm() { tapSegment(.background) }
    @MainActor func testSegmentCold() { tapSegment(.terminated) }
    @MainActor func testOvertimeReminderWarm() { tapOvertimeReminder(.background) }
    @MainActor func testOvertimeReminderCold() { tapOvertimeReminder(.terminated) }
    @MainActor func testScheduledStartWarm() { tapScheduledStart(.background) }
    @MainActor func testScheduledStartCold() { tapScheduledStart(.terminated) }
    @MainActor func testHalfwayWarm() { tapHalfway(.background) }
    @MainActor func testHalfwayCold() { tapHalfway(.terminated) }
    @MainActor func testDeletedTimerWarm() { tapDeletedTimer(.background) }
    @MainActor func testDeletedTimerCold() { tapDeletedTimer(.terminated) }

    @MainActor
    private func tapFinish(_ leaving: Leaving) {
        launch()
        startByText("Tea 25 sec")
        leave(leaving)
        tapBanner("Tea", "Time's up")
        expectOpen("Tea")
    }

    @MainActor
    private func tapSegment(_ leaving: Leaving) {
        launch()
        startByText("Sets 3x 25s work 25s rest")
        leave(leaving)
        tapBanner("Sets", "Rest")
        expectOpen("Sets")
    }

    @MainActor
    private func tapOvertimeReminder(_ leaving: Leaving) {
        launch()
        startByText("Tea 10 sec")
        leave(leaving)
        tapBanner("Tea", " over", timeout: 120)
        expectOpen("Tea")
    }

    /// Halfway, time-left and every-N reminders are one kind of notification.
    @MainActor
    private func tapHalfway(_ leaving: Leaving) {
        launch()
        driver.createCountdown(name: "Roast", minutes: 1, seconds: 0)
        driver.openDetail("Roast")
        app.buttons["Edit"].firstMatch.tap()
        let toggle = app.switches["Halfway"].firstMatch
        XCTAssertTrue(driver.reveal(toggle, attempts: 20), "No Halfway switch")
        driver.setSwitch(toggle, on: true)
        driver.tap(AccessibilityID.editorSave)
        driver.closeDetail()
        driver.start("Roast")
        leave(leaving)
        tapBanner("Roast", "Halfway")
        expectOpen("Roast")
    }

    @MainActor
    private func tapScheduledStart(_ leaving: Leaving) {
        launch()
        scheduleStretch()
        leave(leaving)
        tapBanner("Stretch", "Scheduled start", timeout: 180)
        expectOpen("Stretch")
    }

    /// "Stretch", five minutes, set to start about two minutes from now.
    @MainActor
    private func scheduleStretch() {
        driver.createCountdown(name: "Stretch", minutes: 5, seconds: 0)
        driver.openDetail("Stretch")
        app.buttons["Edit"].firstMatch.tap()
        let toggle = app.switches["Scheduled start"].firstMatch
        XCTAssertTrue(driver.reveal(toggle, attempts: 20), "No Scheduled start switch")
        driver.setSwitch(toggle, on: true)
        // Far enough ahead for the wheels, the save and leaving the app.
        let start = Date.now.addingTimeInterval(120)
        let picker = app.datePickers.firstMatch
        XCTAssertTrue(driver.reveal(picker), "No start time")
        picker.buttons.firstMatch.tap()
        let wheels = app.pickerWheels
        XCTAssertTrue(wheels.element(boundBy: 2).waitForExistence(timeout: 5), "No time wheels")
        let parts = Calendar.current.dateComponents([.hour, .minute], from: start)
        let hour = parts.hour ?? 0
        wheels.element(boundBy: 0).adjust(toPickerWheelValue: String((hour + 11) % 12 + 1))
        wheels.element(boundBy: 1).adjust(toPickerWheelValue: String(format: "%02d", parts.minute ?? 0))
        wheels.element(boundBy: 2).adjust(toPickerWheelValue: hour < 12 ? "AM" : "PM")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        driver.tap(AccessibilityID.editorSave)
        driver.closeDetail()
    }

    /// A notification left over from a timer that is gone: the board, not a crash or an empty page.
    @MainActor
    private func tapDeletedTimer(_ leaving: Leaving) {
        launch()
        driver.openDetail("Other")
        leave(leaving)
        askHost("push", """
            {"aps": {"alert": {"title": "Gone", "body": "Time's up"}}, "timerID": "\(UUID().uuidString)"}
            """)
        tapBanner("Gone", "Time's up")
        expectInFront()
        XCTAssertTrue(driver.timerCell("Other").waitForExistence(timeout: 5), "Not on the board")
        XCTAssertFalse(driver.detailTime.exists, "Another timer's page is still open")
        screenshot("deleted")
    }

    // MARK: From wherever the app was

    @MainActor
    func testFinishFromOtherPages() {
        launch()

        driver.openDetail("Other")
        finishAndTap("Tea", startedBefore: false)

        driver.open(.settings)
        finishAndTap("Egg", startedBefore: false)

        driver.startPreset("Stopwatch")
        driver.openDetail("Stopwatch")
        for _ in 0..<2 {
            driver.pause(1.2)
            driver.tap(AccessibilityID.detailLap)
        }
        driver.tap(AccessibilityID.detailStop)
        driver.closeDetail()
        startByText("Rice 45 sec")
        driver.openDetail("Stopwatch")
        driver.tap(AccessibilityID.detailStats)
        let laps = app.buttons["Laps"].firstMatch
        XCTAssertTrue(laps.waitForExistence(timeout: 10), "No Laps button in the statistics")
        driver.reveal(laps)
        laps.tap()
        XCTAssertTrue(app.navigationBars["Laps"].waitForExistence(timeout: 10), "The lap times did not open")
        finishAndTap("Rice", startedBefore: true)
    }

    @MainActor
    func testFinishFromSheets() {
        launch()

        // Nothing typed: the sheet closes.
        startByText("Tea 30 sec")
        driver.tap(AccessibilityID.textTimerButton)
        XCTAssertTrue(driver.element(AccessibilityID.textTimerField).waitForExistence(timeout: 5))
        finishAndTap("Tea", startedBefore: true)

        startByText("Egg 30 sec")
        driver.open(.presets)
        driver.tap("\(AccessibilityID.presetRow).Tabata")
        XCTAssertTrue(app.buttons["Start now"].firstMatch.waitForExistence(timeout: 5))
        finishAndTap("Egg", startedBefore: true)

        // Unsaved input stays, and the timer shows once the editor is closed.
        startByText("Rice 40 sec")
        driver.tap(AccessibilityID.addTimerButton)
        let name = driver.element(AccessibilityID.editorName)
        XCTAssertTrue(name.waitForExistence(timeout: 5), "Editor did not open")
        driver.replaceText(in: name, with: "Draft\n")
        leave(.background)
        tapBanner("Rice", "Time's up")
        expectInFront()
        XCTAssertEqual(name.value as? String, "Draft", "The unsaved timer is lost")
        driver.tap(AccessibilityID.editorSave)
        expectOpen("Rice")
    }

    // MARK: System alarms

    @MainActor
    func testAlarmStop() {
        launch(alarms: true)
        startByText("Tea 25 sec")
        leave(.background)
        tapAlarmButton(["Stop"])
        app.activate()
        expectInFront()
        XCTAssertTrue(driver.timerCell("Tea").waitForExistence(timeout: 5))
        XCTAssertFalse(driver.element(AccessibilityID.ringStop).exists, "Still ringing after Stop")
        screenshot("alarm-stopped")
    }

    @MainActor
    func testAlarmAddTimeCold() {
        launch(alarms: true)
        startByText("Tea 25 sec")
        leave(.terminated)
        tapAlarmButton(["+"])
        driver.pause(3)
        app.activate()
        expectInFront()
        driver.openDetail("Tea")
        XCTAssertTrue(driver.wait(driver.detailTime, until: "NOT (label BEGINSWITH %@)", ["Over by"], timeout: 5),
                      "No time added: \(driver.detailTime.label)")
        screenshot("alarm-added")
    }

    @MainActor
    func testScheduledAlarmStartCold() {
        launch(alarms: true)
        scheduleStretch()
        leave(.terminated)
        tapAlarmButton(["Start"], timeout: 180)
        driver.pause(3)
        app.activate()
        expectInFront()
        driver.openDetail("Stretch")
        XCTAssertTrue(app.buttons[AccessibilityID.detailStop].waitForExistence(timeout: 5), "Start did not start it")
        screenshot("scheduled-started")
    }

    @MainActor
    func testScheduledAlarmSkipWarm() {
        launch(alarms: true)
        scheduleStretch()
        leave(.background)
        tapAlarmButton(["Stop", "Skip", "Dismiss", "Close"], timeout: 180)
        driver.pause(3)
        app.activate()
        expectInFront()
        driver.openDetail("Stretch")
        XCTAssertFalse(app.buttons[AccessibilityID.detailStop].exists, "Skip started it")
        screenshot("scheduled-skipped")
    }

    // MARK: Live Activity

    @MainActor func testLiveActivityButtonsWarm() { tapLiveActivityButtons(.background) }
    @MainActor func testLiveActivityButtonsCold() { tapLiveActivityButtons(.terminated) }

    /// Pause and Resume in the expanded Dynamic Island act without opening the app. The island closes by itself some
    /// seconds after a tap, often before the simulator has run the intent, so it is opened again to see the result.
    @MainActor
    private func tapLiveActivityButtons(_ leaving: Leaving) {
        launch()
        leave(leaving)
        driver.pause(3)
        tapInIsland("Pause")
        driver.pause(12)
        XCTAssertNotEqual(app.state, .runningForeground, "Pause opened the app")
        tapInIsland("Resume")
        driver.pause(12)
        XCTAssertNotEqual(app.state, .runningForeground, "Resume opened the app")
        app.activate()
        expectInFront()
        driver.openDetail("Other")
        XCTAssertTrue(app.buttons[AccessibilityID.detailPause].waitForExistence(timeout: 5), "Resume changed nothing")
    }

    /// Opens the Dynamic Island with a long press and taps one of its buttons.
    @MainActor
    private func tapInIsland(_ label: String) {
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.032)).press(forDuration: 1.5)
        let button = springboard.buttons[label].firstMatch
        let found = button.waitForExistence(timeout: 10)
        screenshot("island-\(label)")
        guard found else {
            print(springboard.debugDescription)
            return XCTFail("The Live Activity has no \(label) button")
        }
        button.tap()
    }

    @MainActor func testLiveActivityWarm() { tapLiveActivity(.background) }
    @MainActor func testLiveActivityCold() { tapLiveActivity(.terminated) }

    @MainActor
    private func tapLiveActivity(_ leaving: Leaving) {
        launch()
        leave(leaving)
        driver.pause(3)
        screenshot("island")
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.032)).tap()
        expectOpen("Other")
    }

    // MARK: Steps

    /// Starts with "Other" running and the permission prompts answered.
    @MainActor
    private func launch(alarms: Bool = false) {
        continueAfterFailure = false
        app.launchArguments = ["-noAnimations"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), "App did not launch")
        startByText("Other 50 min")
        // System alarms first, then notifications.
        var askedForAlarms = false
        for _ in 0..<2 {
            let prompt = springboard.alerts.firstMatch
            guard prompt.waitForExistence(timeout: 10) else { break }
            let refuses = !alarms && prompt.label.localizedCaseInsensitiveContains("alarm")
            let label = prompt.label
            if label.localizedCaseInsensitiveContains("alarm") { askedForAlarms = true }
            print("Prompt: \(label), \(refuses ? "refused" : "allowed")")
            prompt.buttons.matching(NSPredicate(format: refuses ? "label BEGINSWITH 'Don'" : "label BEGINSWITH 'Allow'"))
                .firstMatch.tap()
            driver.wait(prompt, until: "exists == false OR label != %@", [label], timeout: 5)
        }
        if alarms && !askedForAlarms { allowAlarmsInSettings() }
    }

    /// The iOS 27 simulator refuses alarms without asking (iPhones ask). Turns them on as a person would then:
    /// the app's Alarm Permission page, "Open iPhone Settings", the switch for alarms.
    @MainActor
    private func allowAlarmsInSettings() {
        driver.openSettingsPage(AccessibilityID.settingsAlarms)
        let state = driver.element(AccessibilityID.settingsAccessState)
        XCTAssertTrue(state.waitForExistence(timeout: 10), "No alarm permission in Settings")
        screenshot("alarm-permission")
        if state.label.contains("System alarms") { return }
        let step = driver.element(AccessibilityID.settingsAccessStep)
        XCTAssertEqual(step.exists ? step.label : "none", "Open iPhone Settings",
                       "iOS did not ask for alarms, and the app shows “\(state.label)”")
        step.tap()

        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        let toggle = settings.switches.matching(NSPredicate(format: "label CONTAINS[c] 'alarm'")).firstMatch
        if !toggle.waitForExistence(timeout: 10) {
            // The link can end on the first page of iPhone Settings: go on to the app's page from there.
            for name in ["Apps", "Timers Max"] {
                let row = settings.descendants(matching: .any).matching(NSPredicate(format: "label == %@", name)).firstMatch
                // Settings' search field floats over the last rows, which still count as hittable there.
                let limit = settings.frame.height * 0.8
                for _ in 0..<12 where !(row.exists && row.isHittable && row.frame.maxY < limit) { settings.swipeUp() }
                guard row.exists && row.isHittable else { break }
                row.tap()
            }
        }
        guard toggle.waitForExistence(timeout: 10) else {
            screenshot("no-alarm-switch")
            print(settings.debugDescription)
            return XCTFail("iPhone Settings has no switch for alarms")
        }
        driver.setSwitch(toggle, on: true)
        screenshot("alarm-switch")
        // iOS may end an app whose permission changes; activating opens it again.
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20), "The app did not come back")
        if !state.waitForExistence(timeout: 5) { driver.openSettingsPage(AccessibilityID.settingsAlarms) }
        XCTAssertTrue(driver.wait(state, until: "label CONTAINS 'System alarms'", timeout: 10),
                      "Alarms are on in iPhone Settings, but the app shows “\(state.label)”")
    }

    /// Creates and starts a timer from text: quick, and without the keyboard work of the editor.
    @MainActor
    private func startByText(_ text: String) {
        driver.open(.timers)
        driver.closeDetail()
        driver.tap(AccessibilityID.textTimerButton)
        let field = driver.element(AccessibilityID.textTimerField)
        XCTAssertTrue(field.waitForExistence(timeout: 10), "The text sheet did not open")
        field.tap()
        field.typeText(text + "\n")
        XCTAssertTrue(driver.waitForDisappearance(field, timeout: 5), "“\(text)” was not started")
    }

    @MainActor
    private func leave(_ leaving: Leaving) {
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10)
                      || app.state == .runningBackgroundSuspended, "The app did not leave the screen")
        guard leaving == .terminated else { return }
        // Scheduling ends in a background task; a person takes longer than this to end the app.
        driver.pause(1)
        askHost("terminate", "")
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10), "The app still runs")
    }

    /// The runner script does what a sandboxed test can't: end the app, send it a notification.
    @MainActor
    private func askHost(_ request: String, _ content: String) {
        guard let directory = ProcessInfo.processInfo.environment["HOST_DIR"] else {
            if request == "terminate" { return app.terminate() }
            return XCTFail("Run this through scripts/uitest-each.sh")
        }
        let file = URL(fileURLWithPath: directory).appendingPathComponent(request)
        XCTAssertNoThrow(try Data(content.utf8).write(to: file, options: .atomic))
        for _ in 0..<30 where FileManager.default.fileExists(atPath: file.path) { driver.pause(0.5) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "The script did not answer \(request)")
    }

    @MainActor
    private func tapBanner(_ title: String, _ body: String, timeout: TimeInterval = 75) {
        let banner = springboard.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == 'NotificationShortLookView' AND label CONTAINS %@ AND label CONTAINS %@", title, body))
            .firstMatch
        guard banner.waitForExistence(timeout: timeout) else {
            screenshot("no-banner")
            return XCTFail("No banner “\(title): \(body)”")
        }
        print("Banner: \(banner.label)")
        banner.tap()
    }

    /// A button of the system alarm on screen, by the start of its label (one of `labels`).
    @MainActor
    private func tapAlarmButton(_ labels: [String], timeout: TimeInterval = 60) {
        let format = labels.map { _ in "label BEGINSWITH %@" }.joined(separator: " OR ")
        let button = springboard.buttons.matching(NSPredicate(format: format, argumentArray: labels)).firstMatch
        guard button.waitForExistence(timeout: timeout) else {
            screenshot("no-alarm")
            print(springboard.debugDescription)
            return XCTFail("No alarm button “\(labels[0])”")
        }
        screenshot("alarm")
        button.tap()
    }

    /// Lets `name` finish in the background from the page now open, and taps its notification.
    @MainActor
    private func finishAndTap(_ name: String, startedBefore: Bool) {
        if !startedBefore {
            // From another tab or page: started there by nothing but the board, so go back to it afterwards.
            let settings = app.navigationBars["Settings"].exists
            startByText("\(name) 30 sec")
            if settings { driver.open(.settings) } else { driver.openDetail("Other") }
        }
        leave(.background)
        tapBanner(name, "Time's up")
        expectOpen(name)
        driver.tap(AccessibilityID.detailStop)
        driver.closeDetail()
    }

    @MainActor
    private func expectInFront() {
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20), "The app did not come to the front")
        driver.pause(3)
        XCTAssertEqual(app.state, .runningForeground, "The app did not stay in front")
    }

    @MainActor
    private func expectOpen(_ name: String) {
        expectInFront()
        let shown = app.navigationBars[name].waitForExistence(timeout: 10)
        screenshot("open-\(name)")
        XCTAssertTrue(shown, "\(name) is not open")
        XCTAssertTrue(driver.detailTime.isHittable, "\(name) is covered")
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
