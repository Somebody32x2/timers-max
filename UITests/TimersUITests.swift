import XCTest

/// End-to-end tests. Each launches with `-uitest`, which gives an empty in-memory store.
final class TimersUITests: XCTestCase {
    @MainActor
    private func launch(arguments: [String] = []) -> AppDriver {
        continueAfterFailure = false
        let driver = AppDriver()
        driver.launch(extraArguments: arguments)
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

        XCTAssertTrue(driver.wait(driver.detailTime, until: "label BEGINSWITH %@", ["Over by"], timeout: 20),
                      "Time did not switch to overtime, label is \(driver.detailTime.label)")
        XCTAssertTrue(driver.wait(driver.detailPhase, until: "label == %@", ["Overtime"], timeout: 5),
                      "Phase is \(driver.detailPhase.label)")
        // Quick-add "+5m" (default amounts +10s/+1m/+5m) brings the timer back before zero.
        driver.tap("\(AccessibilityID.detailAddTime).300")
        XCTAssertTrue(driver.wait(driver.detailTime, until: "NOT (label BEGINSWITH %@)", ["Over by"], timeout: 5),
                      "Quick add did not leave overtime, label is \(driver.detailTime.label)")
        driver.tap(AccessibilityID.detailStop)
    }

    @MainActor
    func testStopwatchLaps() {
        let driver = launch()
        driver.startPreset("Stopwatch")
        driver.openDetail("Stopwatch")
        for _ in 0..<3 {
            driver.pause(1.2)
            driver.tap(AccessibilityID.detailLap)
        }
        // Undo first: the button only stays for a few seconds after a lap.
        driver.tap(AccessibilityID.lapUndo)
        let current = driver.element(AccessibilityID.lapCurrent)
        XCTAssertTrue(driver.wait(current, until: "label BEGINSWITH %@", ["Lap 3"], timeout: 10),
                      "Undo did not remove a lap, current is \(current.label)")

        driver.pause(1.2)
        driver.tap(AccessibilityID.detailLap)
        XCTAssertTrue(driver.wait(current, until: "label BEGINSWITH %@", ["Lap 4"], timeout: 10),
                      "Current lap is \(current.label)")
        // The lap rows (not the "Best" summary row) carry the badge in their label.
        let best = driver.app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "\(AccessibilityID.lapRow).", "Best")
        ).firstMatch
        if !best.waitForExistence(timeout: 3) { driver.reveal(best) }
        XCTAssertTrue(best.waitForExistence(timeout: 10), "No lap marked Best")
    }

    /// History > a stopwatch run with laps > Timer statistics > Laps, with two runs to compare.
    @MainActor
    func testLapTimesInHistory() {
        let driver = launch()
        let app = driver.app
        driver.startPreset("Stopwatch")
        for run in 0..<2 {
            if run > 0 { driver.start("Stopwatch") }
            driver.openDetail("Stopwatch")
            for _ in 0..<3 {
                driver.pause(1.2)
                driver.tap(AccessibilityID.detailLap)
            }
            driver.pause(1)
            driver.tap(AccessibilityID.detailStop)
            driver.closeDetail()
        }

        driver.open(.history)
        let row = driver.element(AccessibilityID.historyList).descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Stopwatch")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "No history row for the stopwatch")
        row.tap()
        let statistics = app.buttons["Timer statistics"].firstMatch
        XCTAssertTrue(statistics.waitForExistence(timeout: 10), "The run did not open")
        for _ in 0..<6 { app.swipeUp() }
        XCTAssertEqual(app.state, .runningForeground, "Crashed in the run's lap analysis")
        for _ in 0..<8 where !statistics.isHittable { app.swipeDown() }
        statistics.tap()

        let laps = app.buttons["Laps"].firstMatch
        XCTAssertTrue(laps.waitForExistence(timeout: 10), "No Laps button in the statistics")
        driver.reveal(laps)
        laps.tap()
        XCTAssertTrue(app.navigationBars["Laps"].waitForExistence(timeout: 10), "The lap times did not open")
        openBestLapAndLeave(driver)
    }

    /// Timers > the stopwatch > Statistics > Laps, then on to the run of the best lap and back out.
    @MainActor
    func testLapTimesFromTheStopwatch() {
        let driver = launch()
        let app = driver.app
        driver.startPreset("Stopwatch")
        driver.openDetail("Stopwatch")
        for _ in 0..<3 {
            driver.pause(1.2)
            driver.tap(AccessibilityID.detailLap)
        }
        driver.pause(1)
        driver.tap(AccessibilityID.detailStop)
        driver.openDetail("Stopwatch")
        driver.tap(AccessibilityID.detailStats)

        let laps = app.buttons["Laps"].firstMatch
        XCTAssertTrue(laps.waitForExistence(timeout: 10), "No Laps button in the statistics")
        driver.reveal(laps)
        laps.tap()
        XCTAssertTrue(app.navigationBars["Laps"].waitForExistence(timeout: 10), "The lap times did not open")
        openBestLapAndLeave(driver)
    }

    /// From the lap times to the run of the best lap (which once froze the app), round to the lap times again,
    /// and back to the first of the six screens then open.
    @MainActor
    private func openBestLapAndLeave(_ driver: AppDriver) {
        let app = driver.app
        let best = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Best lap ever")).firstMatch
        XCTAssertTrue(best.waitForExistence(timeout: 10), "No best lap")
        best.tap()
        let statistics = app.buttons["Timer statistics"].firstMatch
        XCTAssertTrue(statistics.waitForExistence(timeout: 10), "The run did not open")
        statistics.tap()
        let laps = app.buttons["Laps"].firstMatch
        XCTAssertTrue(laps.waitForExistence(timeout: 10), "The statistics did not open again")
        driver.reveal(laps)
        laps.tap()
        XCTAssertTrue(app.navigationBars["Laps"].waitForExistence(timeout: 10), "The lap times did not open again")
        for _ in 0..<5 {
            app.navigationBars.buttons.element(boundBy: 0).tap()
            driver.pause(1)
        }
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    func testForegroundRing() {
        let driver = launch()
        // Without overtime the default ringing lasts until stopped.
        driver.createCountdown(name: "Ring", minutes: 0, seconds: 3, countIn: 0, overcount: false)
        driver.start("Ring")

        let stop = driver.element(AccessibilityID.ringStop)
        XCTAssertTrue(stop.waitForExistence(timeout: 30), "Ringing banner did not appear")
        stop.tap()
        XCTAssertTrue(driver.waitForDisappearance(stop, timeout: 10), "Ringing banner stayed after Stop")
    }

    @MainActor
    func testRingSettings() {
        let driver = launch()
        driver.openSettingsPage(AccessibilityID.settingsRinging)
        driver.choose("30 seconds", in: AccessibilityID.settingsRingAtZero)

        // The section footer says what the setting amounts to.
        let summary = driver.app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@", AccessibilityID.settingsRingSummary, "30 seconds"
        )).firstMatch
        if !summary.waitForExistence(timeout: 5) { driver.reveal(summary) }
        XCTAssertTrue(summary.waitForExistence(timeout: 10), "Summary did not change to 30 seconds")
    }

    /// Every page has its controls, and a changed value is still there after leaving the page.
    @MainActor
    func testSettingsPages() {
        let driver = launch()
        let app = driver.app

        driver.openSettingsPage(AccessibilityID.settingsCountIn)
        expectControls(driver, [
            AccessibilityID.settingsCountInSeconds, AccessibilityID.settingsCountInTick,
            AccessibilityID.settingsCountInHaptic, AccessibilityID.settingsCountInSpoken,
        ])
        var stepper = app.steppers[AccessibilityID.settingsCountInSeconds].firstMatch
        if !stepper.exists { stepper = driver.element(AccessibilityID.settingsCountInSeconds) }
        driver.reveal(stepper, scrollingUp: false)
        stepper.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'increment' OR identifier CONTAINS[c] 'increment'")
        ).firstMatch.tap()
        // The default count-in is 3 s.
        let fourSeconds = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "4 s", "4 s")).firstMatch
        XCTAssertTrue(fourSeconds.waitForExistence(timeout: 5), "Count-in did not change")
        driver.showSettingsFirstPage()
        let countInRow = driver.element(AccessibilityID.settingsCountIn)
        XCTAssertTrue(driver.wait(countInRow, until: "label CONTAINS %@", ["4 s"], timeout: 5),
                      "Count-in row shows \(countInRow.label)")
        driver.openSettingsPage(AccessibilityID.settingsCountIn)
        XCTAssertTrue(fourSeconds.waitForExistence(timeout: 5), "Count-in was not kept")

        driver.openSettingsPage(AccessibilityID.settingsSounds)
        expectControls(driver, [
            AccessibilityID.settingsDefaultSound, AccessibilityID.settingsSpeak,
            AccessibilityID.settingsCountdownVoice, AccessibilityID.settingsHaptics,
        ])
        driver.setSwitch(driver.toggle(AccessibilityID.settingsSpeak), on: false)
        driver.choose("Both", in: AccessibilityID.settingsCountdownVoice)
        let turnOn = driver.element(AccessibilityID.settingsSpeakTurnOn)
        expectControls(driver, [AccessibilityID.settingsSpeakTurnOn])
        driver.tap(AccessibilityID.settingsSpeakTurnOn)
        XCTAssertTrue(driver.waitForDisappearance(turnOn, timeout: 5), "Turn-on button stayed")
        let speak = driver.toggle(AccessibilityID.settingsSpeak)
        XCTAssertTrue(driver.wait(speak, until: "value == %@", ["1"], timeout: 5), "Announcements still off")
        driver.showSettingsFirstPage()
        driver.openSettingsPage(AccessibilityID.settingsSounds)
        expectValue(driver, AccessibilityID.settingsCountdownVoice, "Both")

        // With Vibration off, the count-in page offers to turn it on for its own "Vibrate".
        driver.setSwitch(driver.toggle(AccessibilityID.settingsHaptics), on: false)
        driver.openSettingsPage(AccessibilityID.settingsCountIn)
        expectControls(driver, [AccessibilityID.settingsHapticsTurnOn])
        driver.tap(AccessibilityID.settingsHapticsTurnOn)
        XCTAssertTrue(driver.waitForDisappearance(driver.element(AccessibilityID.settingsHapticsTurnOn), timeout: 5),
                      "Vibration turn-on button stayed")
        driver.openSettingsPage(AccessibilityID.settingsSounds)
        let haptics = driver.toggle(AccessibilityID.settingsHaptics)
        XCTAssertTrue(driver.wait(haptics, until: "value == %@", ["1"], timeout: 5), "Vibration still off")

        driver.openSettingsPage(AccessibilityID.settingsRinging)
        expectControls(driver, [
            AccessibilityID.settingsRingAtZero, AccessibilityID.settingsRingOvertime,
            AccessibilityID.settingsRingSummary,
        ])

        driver.openSettingsPage(AccessibilityID.settingsAlarms)
        expectControls(driver, [AccessibilityID.settingsUseAlarmKit, AccessibilityID.settingsAccessState])

        driver.openSettingsPage(AccessibilityID.settingsDisplay)
        expectControls(driver, [
            AccessibilityID.settingsTimerFont, AccessibilityID.settingsBoardLayout,
            AccessibilityID.settingsKeepScreenOn,
        ])
        let keepOn = driver.toggle(AccessibilityID.settingsKeepScreenOn)
        let wasOn = keepOn.value as? String == "1"
        driver.setSwitch(keepOn, on: !wasOn)
        driver.choose("List", in: AccessibilityID.settingsBoardLayout)
        driver.showSettingsFirstPage()
        driver.openSettingsPage(AccessibilityID.settingsDisplay)
        expectValue(driver, AccessibilityID.settingsBoardLayout, "List")
        let kept = driver.toggle(AccessibilityID.settingsKeepScreenOn)
        XCTAssertTrue(driver.wait(kept, until: "value == %@", [wasOn ? "0" : "1"], timeout: 5),
                      "Keep Screen On was not kept")

        driver.openSettingsPage(AccessibilityID.settingsQuickAdd)
        expectControls(driver, ["\(AccessibilityID.quickAddChoice).10"])

        driver.openSettingsPage(AccessibilityID.settingsStartQuickAdd)
        expectControls(driver, [AccessibilityID.settingsStartQuickAddFollows])

        driver.openSettingsPage(AccessibilityID.settingsData)
        XCTAssertTrue(app.buttons["Export Backup"].waitForExistence(timeout: 10), "No Export Backup")
        XCTAssertTrue(app.buttons["Import Backup"].exists, "No Import Backup")

        driver.openSettingsPage(AccessibilityID.settingsAbout)
        let version = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Version")).firstMatch
        XCTAssertTrue(version.waitForExistence(timeout: 10), "No version")
    }

    @MainActor
    func testAccessDenied() {
        let driver = launch(arguments: ["-access", "denied,denied"])
        driver.showSettingsFirstPage()
        let warning = driver.app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "Timers cannot alert you with the app closed")
        ).firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 10), "No warning on the first page")
        expectAccessStep(driver, "Open iPhone Settings")
    }

    @MainActor
    func testAccessNotAsked() {
        let driver = launch(arguments: ["-access", "notDetermined,notDetermined"])
        expectAccessStep(driver, "Allow Alerts")
    }

    @MainActor
    func testAccessNotificationsOnly() {
        let driver = launch(arguments: ["-access", "turnedOff,authorized"])
        expectAccessStep(driver, "Turn On System Alarms")
    }

    /// The Settings pages and the other list tabs; runs only with `TIMERS_SCREENSHOTS=1`.
    @MainActor
    func testSettingsScreenshots() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TIMERS_SCREENSHOTS"] == "1",
                          "Set TIMERS_SCREENSHOTS=1 to capture screenshots")
        let driver = launch()
        driver.showSettingsFirstPage()
        driver.pause(1)
        snapshot(driver, "s1-settings")
        let pages = [
            (AccessibilityID.settingsCountIn, "s2-count-in"),
            (AccessibilityID.settingsSounds, "s3-sounds"),
            (AccessibilityID.settingsRinging, "s4-ringing"),
            (AccessibilityID.settingsAlarms, "s5-alarms"),
            (AccessibilityID.settingsDisplay, "s6-display"),
            (AccessibilityID.settingsQuickAdd, "s7-quick-add"),
            (AccessibilityID.settingsStartQuickAdd, "s7-start-time"),
            (AccessibilityID.settingsData, "s8-data"),
            (AccessibilityID.settingsAbout, "s9-about"),
        ]
        for (row, name) in pages {
            driver.openSettingsPage(row)
            driver.pause(1)
            snapshot(driver, name)
        }
        driver.open(.presets)
        driver.pause(1)
        snapshot(driver, "s10-presets")
        driver.open(.history)
        driver.pause(1)
        snapshot(driver, "s11-history")
    }

    /// Settings in dark mode at the largest text size; runs only with `TIMERS_SCREENSHOTS=1`.
    @MainActor
    func testSettingsScreenshotsLarge() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TIMERS_SCREENSHOTS"] == "1",
                          "Set TIMERS_SCREENSHOTS=1 to capture screenshots")
        XCUIDevice.shared.appearance = .dark
        defer { XCUIDevice.shared.appearance = .light }
        let driver = launch(arguments: [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        driver.showSettingsFirstPage()
        driver.pause(1)
        snapshot(driver, "l1-settings")
        driver.openSettingsPage(AccessibilityID.settingsRinging)
        driver.pause(1)
        snapshot(driver, "l1-ringing")
        driver.openSettingsPage(AccessibilityID.settingsAlarms)
        driver.pause(1)
        snapshot(driver, "l1-alarms")
        driver.openSettingsPage(AccessibilityID.settingsDisplay)
        driver.pause(1)
        snapshot(driver, "l1-display")
    }

    /// Every page of the debug widget gallery; runs only with `TIMERS_SCREENSHOTS=1`.
    @MainActor
    func testWidgetGallery() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TIMERS_SCREENSHOTS"] == "1",
                          "Set TIMERS_SCREENSHOTS=1 to capture screenshots")
        let driver = launch(arguments: ["-widgetGallery", "-galleryPage", "1"])
        let next = driver.element("widgetGallery.next")
        for page in 1...7 {
            XCTAssertTrue(driver.wait(next, until: "label == %@", ["Page \(page) of 7"], timeout: 10),
                          "Gallery page \(page) not shown")
            driver.pause(1)
            snapshot(driver, "widgets-\(page)")
            next.tap()
        }
    }

    /// Asserts that the open page has each control, scrolling down to those below the fold.
    @MainActor
    private func expectControls(_ driver: AppDriver, _ identifiers: [String],
                                file: StaticString = #filePath, line: UInt = #line) {
        for identifier in identifiers {
            let control = driver.element(identifier)
            if !control.waitForExistence(timeout: 3) { driver.reveal(control) }
            XCTAssertTrue(control.waitForExistence(timeout: 3), "\(identifier) missing", file: file, line: line)
        }
    }

    /// Asserts that the menu picker shows `option`.
    @MainActor
    private func expectValue(_ driver: AppDriver, _ identifier: String, _ option: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        let picker = driver.element(identifier)
        XCTAssertTrue(driver.wait(picker, until: "label CONTAINS %@ OR value CONTAINS %@", [option, option], timeout: 5),
                      "\(identifier) shows \(picker.label), \(String(describing: picker.value)), not \(option)", file: file, line: line)
    }

    /// Asserts which step the alarms page offers.
    @MainActor
    private func expectAccessStep(_ driver: AppDriver, _ title: String,
                                  file: StaticString = #filePath, line: UInt = #line) {
        driver.openSettingsPage(AccessibilityID.settingsAlarms, file: file, line: line)
        let step = driver.element(AccessibilityID.settingsAccessStep)
        if !step.waitForExistence(timeout: 5) { driver.reveal(step) }
        XCTAssertTrue(driver.wait(step, until: "label CONTAINS %@", [title], timeout: 5),
                      "Step \(title) not offered", file: file, line: line)
    }

    @MainActor
    func testStartTimeQuickButtons() {
        let driver = launch()
        let app = driver.app
        driver.createCountdown(name: "Pasta", minutes: 1, seconds: 0, countIn: 0)
        driver.openDetail("Pasta")
        let time = driver.detailTime
        XCTAssertTrue(driver.wait(time, until: "label == %@", ["1 minute"], timeout: 5),
                      "Start time is \(time.label)")

        // Start-time buttons follow the quick-add amounts (+10s/+1m/+5m) by default.
        driver.tap("\(AccessibilityID.detailStartTime).60")
        XCTAssertTrue(driver.wait(time, until: "label == %@", ["2 minutes"], timeout: 5),
                      "+1m did not lengthen the start time, label is \(time.label)")

        // "−10s": a visible button, or revealed by long-pressing "+10s".
        let minus = driver.element("\(AccessibilityID.detailStartTimeMinus).10")
        if !minus.waitForExistence(timeout: 5) {
            let plus = driver.element("\(AccessibilityID.detailStartTime).10")
            driver.reveal(plus)
            plus.press(forDuration: 1.2)
        }
        driver.tap("\(AccessibilityID.detailStartTimeMinus).10")
        XCTAssertTrue(driver.wait(time, until: "label == %@", ["1 minute, 50 seconds"], timeout: 5),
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
        driver.openSettingsPage(AccessibilityID.settingsStartQuickAdd)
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
        // Track the "Step n / 17" line, not the phase name: a slow simulator samples the UI
        // only every few seconds and can see "Work" before and after a 10 s "Rest".
        let step = driver.app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Step ")).firstMatch
        XCTAssertTrue(step.waitForExistence(timeout: 15), "No step line")
        let initial = step.label
        XCTAssertTrue(driver.wait(step, until: "label != %@", [initial], timeout: 35),
                      "Step stayed \(initial), phase \(phase.label)")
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

    @MainActor
    func testWatchTimersOnBoard() {
        continueAfterFailure = false
        let driver = AppDriver()
        driver.launch(extraArguments: ["-demoPeer"])
        let app = driver.app
        // An own timer, so that the board has its grid and list layouts.
        driver.createCountdown(name: "Tea", minutes: 3, seconds: 0)

        let plank = driver.element("\(AccessibilityID.watchRun).Plank")
        XCTAssertTrue(app.staticTexts["On Apple Watch"].waitForExistence(timeout: 10), "No watch section")
        XCTAssertTrue(plank.waitForExistence(timeout: 10), "Plank is not listed")
        XCTAssertTrue(driver.element("\(AccessibilityID.watchRun).Track").exists, "Track is not listed")
        attach(app.screenshot(), "30-iphone-board")

        driver.tap(AccessibilityID.layoutToggle)
        XCTAssertTrue(plank.waitForExistence(timeout: 10), "Plank is not in the list layout")
        attach(app.screenshot(), "31-iphone-board-list")
        driver.tap(AccessibilityID.layoutToggle)

        let pause = app.buttons["Pause Plank"]
        XCTAssertTrue(pause.waitForExistence(timeout: 10), "No Pause for the watch's timer")
        pause.tap()
        XCTAssertTrue(app.buttons["Resume Plank"].waitForExistence(timeout: 10), "Plank did not pause")

        let lap = app.buttons["Lap Track"]
        XCTAssertTrue(driver.reveal(lap), "No Lap for the watch's stopwatch")
        lap.tap()
        XCTAssertTrue(driver.wait(lap, until: "enabled == true", timeout: 10), "Lap was not answered")
        XCTAssertFalse(app.staticTexts["Apple Watch not reachable"].exists, "Lap did not reach the watch")

        let stop = app.buttons["Stop Plank"]
        XCTAssertTrue(driver.reveal(stop, scrollingUp: false), "No Stop for the watch's timer")
        stop.tap()
        let confirm = app.buttons["Stop Timer"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "Stop did not ask first")
        confirm.tap()
        XCTAssertTrue(driver.waitForDisappearance(plank, timeout: 10), "Stopped timer is still listed")
    }

    /// The stopwatch screen with laps, for before/after comparisons of its controls;
    /// runs only with `TIMERS_SCREENSHOTS=1`.
    @MainActor
    func testLapScreenshots() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TIMERS_SCREENSHOTS"] == "1",
                          "Set TIMERS_SCREENSHOTS=1 to capture screenshots")
        let driver = launch()
        driver.startPreset("Stopwatch")
        driver.openDetail("Stopwatch")
        for _ in 0..<3 {
            driver.pause(1.2)
            driver.tap(AccessibilityID.detailLap)
        }
        driver.pause(0.6)
        snapshot(driver, "12-laps-undo")
        // The Undo button goes after 5 s.
        driver.pause(6)
        snapshot(driver, "11-laps")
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
                    until: "label BEGINSWITH %@", ["Over by"], timeout: 15)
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
        driver.wait(driver.detailTime, until: "label BEGINSWITH %@", ["Over by"], timeout: 15)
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
        // Also as a file: scripts/uitest-each.sh stops xcodebuild before it finishes the result bundle.
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], !dir.isEmpty {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }
}
