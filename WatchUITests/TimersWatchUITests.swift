import XCTest

/// End-to-end tests of the watch app. Each launches with `-uitest`, which gives an empty
/// in-memory store and no iPhone; `-demoPeer` adds a simulated one with timers of its own.
final class TimersWatchUITests: XCTestCase {
    @MainActor
    private func launch(extraArguments: [String] = []) -> WatchDriver {
        continueAfterFailure = false
        let driver = WatchDriver()
        driver.launch(extraArguments: extraArguments)
        return driver
    }

    @MainActor
    func testPresetAlone() throws {
        let driver = launch()
        driver.startPreset("Tea")
        driver.waitForCountdown()
        let pause = driver.button("watch.run.pause")

        let started = try XCTUnwrap(driver.runSeconds, "No time on the run screen")
        XCTAssertTrue(driver.wait(5) { (driver.runSeconds ?? .max) < started }, "Time did not go down")

        driver.tap(pause)
        XCTAssertTrue(driver.wait(5) { pause.label == "Resume" }, "Not paused")
        let paused = try XCTUnwrap(driver.runSeconds)
        driver.pause(2)
        XCTAssertEqual(driver.runSeconds, paused, "Time moved while paused")

        driver.tap(pause)
        XCTAssertTrue(driver.wait(5) { (driver.runSeconds ?? .max) < paused }, "Time did not resume")

        let before = try XCTUnwrap(driver.runSeconds)
        driver.tap(driver.button("watch.run.add"))
        XCTAssertTrue(driver.wait(5) { (driver.runSeconds ?? 0) > before }, "+N did not raise the time left")

        driver.stop()
        XCTAssertTrue(driver.reveal(driver.element("watch.start.stopwatch")), "Not back at the list")
        XCTAssertFalse(driver.element("watch.run.Tea").exists, "Stopped run is still listed")
    }

    @MainActor
    func testStopwatchLaps() {
        let driver = launch()
        driver.startStopwatch()
        let lap = driver.button("watch.lap.button")
        let current = driver.element("watch.lap.current")
        let difference = driver.element("watch.lap.difference")

        XCTAssertTrue(difference.waitForExistence(timeout: 5))
        XCTAssertEqual(difference.label, "First lap")
        for gap in [1.2, 2.5, 1.7] {
            driver.pause(gap)
            lap.tap()
        }
        XCTAssertTrue(driver.wait(8) { driver.label(of: current).contains("Lap 4") },
                      "Current lap is \(driver.label(of: current))")
        XCTAssertTrue(driver.wait(5) {
            let label = driver.label(of: difference)
            return label.hasSuffix("slower") || label.hasSuffix("faster") || label == "Same time"
        }, "No difference to the best lap, shows \(driver.label(of: difference))")

        let newest = driver.element("watch.lap.row.3")
        XCTAssertTrue(driver.page(to: newest, up: true), "Lap list not reached")
        assertListed(newest, above: driver.element("watch.lap.row.2"), driver)
        assertListed(driver.element("watch.lap.row.2"), above: driver.element("watch.lap.row.1"), driver)
        driver.tap(driver.button("watch.lap.listButton"))
        XCTAssertTrue(driver.element("watch.lap.row.4").waitForExistence(timeout: 5), "No lap taken from the list")

        XCTAssertTrue(driver.page(to: lap, up: false), "Lap button not reached again")
        driver.tap(driver.button("watch.run.pause"))
        XCTAssertTrue(driver.wait(5) { driver.label(of: driver.button("watch.run.pause")) == "Resume" },
                      "No Resume while paused")
        let stop = driver.button("watch.run.stop")
        XCTAssertTrue(driver.wait(5) { driver.label(of: stop) == "Stop" && stop.isHittable }, "No Stop while paused")
        stop.tap()
        driver.dismiss()
        XCTAssertTrue(driver.reveal(driver.element("watch.start.stopwatch")), "Not back at the list")
        XCTAssertFalse(driver.element("watch.run.Stopwatch").exists, "Dismissed stopwatch is still listed")
    }

    /// Scrolls until both rows are loaded, then compares where they are.
    @MainActor
    private func assertListed(_ upper: XCUIElement, above lower: XCUIElement, _ driver: WatchDriver,
                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(driver.reveal(lower), "Lap row missing", file: file, line: line)
        XCTAssertTrue(upper.exists, "Lap row missing", file: file, line: line)
        XCTAssertLessThan(upper.frame.minY, lower.frame.minY, "Laps are not newest first", file: file, line: line)
    }

    @MainActor
    func testQuickTimerFinishes() {
        let driver = launch()
        driver.tap(driver.element("watch.start.quick"))
        driver.setQuickTimer(to: 5)
        driver.tap(driver.button("watch.quick.start"))

        let time = driver.element("watch.run.time")
        XCTAssertTrue(time.waitForExistence(timeout: 8), "Quick timer did not open its run")
        XCTAssertTrue(driver.wait(20) { driver.value(of: time).hasPrefix("Over by") },
                      "Did not reach overtime, shows \(driver.value(of: time))")
        driver.tap(driver.button("watch.run.add"))
        XCTAssertTrue(driver.wait(5) { driver.value(of: time).hasSuffix("left") },
                      "+N did not leave overtime, shows \(driver.value(of: time))")
        driver.stop()
    }

    /// A real notification on the watch face: a tap opens the timer it is about.
    @MainActor
    func testNotificationTap() {
        let driver = WatchDriver()
        guard let alert = finishOnTheFace(driver) else { return }
        alert.tap()
        XCTAssertTrue(driver.app.wait(for: .runningForeground, timeout: 20), "The tap did not open the app")
        driver.pause(3)
        XCTAssertEqual(driver.app.state, .runningForeground, "The app did not stay open")
        XCTAssertTrue(driver.value(of: driver.element("watch.run.time")).hasPrefix("Over by"), "Not on the timer's page")
        // An unanswered finish repeats 5 s after zero.
        let another = finishAlert.waitForExistence(timeout: 10)
        XCTAssertFalse(another, "The alert came again over the timer it had opened")
        driver.stop()
    }

    /// The notification's own buttons act on the timer without opening the app.
    @MainActor
    func testNotificationAddTime() {
        let driver = WatchDriver()
        guard finishOnTheFace(driver) != nil else { return }
        tapNotificationButton("+1m")
        driver.app.activate()
        let time = driver.element("watch.run.time")
        XCTAssertTrue(driver.wait(10) { driver.value(of: time).hasSuffix("left") },
                      "+1m added nothing, shows \(driver.value(of: time))")
        driver.stop()
    }

    @MainActor
    func testNotificationStop() {
        let driver = WatchDriver()
        guard finishOnTheFace(driver) != nil else { return }
        tapNotificationButton("Stop")
        driver.app.activate()
        XCTAssertTrue(driver.app.wait(for: .runningForeground, timeout: 10), "The app did not open")
        XCTAssertTrue(driver.element("watch.start.quick").waitForExistence(timeout: 10),
                      "Stop did not lead back to the list")
        XCTAssertFalse(driver.text(startingWith: "Over by").exists, "Stop did not end the timer")
    }

    @MainActor
    private func tapNotificationButton(_ title: String) {
        let carousel = XCUIApplication(bundleIdentifier: "com.apple.Carousel")
        let button = carousel.cells[title].firstMatch
        // The buttons are below the text of the notification.
        for _ in 0..<4 where !(button.exists && button.isHittable) {
            carousel.swipeUp()
        }
        guard button.waitForExistence(timeout: 5) else {
            print(carousel.debugDescription)
            return XCTFail("The notification has no \(title) button")
        }
        button.tap()
        XCTAssertTrue(button.waitForNonExistence(timeout: 10), "The notification stayed after \(title)")
        XCTAssertNotEqual(XCUIApplication().state, .runningForeground, "\(title) opened the app")
    }

    @MainActor
    private var finishAlert: XCUIElement {
        XCUIApplication(bundleIdentifier: "com.apple.Carousel").descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Time's up")).firstMatch
    }

    /// Starts a short timer, goes to the watch face and waits for the timer's notification.
    @MainActor
    private func finishOnTheFace(_ driver: WatchDriver) -> XCUIElement? {
        let carousel = XCUIApplication(bundleIdentifier: "com.apple.Carousel")
        // Without `-uitest`: that never asks for the notification permission.
        driver.app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        driver.app.launch()
        driver.tap(driver.element("watch.start.quick"))
        driver.setQuickTimer(to: 25)
        driver.tap(driver.button("watch.quick.start"))
        let allow = carousel.buttons["Allow"].firstMatch
        if allow.waitForExistence(timeout: 8) { allow.tap() }
        XCUIDevice.shared.press(.home)
        let alert = finishAlert
        guard alert.waitForExistence(timeout: 60) else {
            print(carousel.debugDescription)
            XCTFail("No notification on the watch")
            return nil
        }
        return alert
    }

    @MainActor
    func testProgram() {
        let driver = launch()
        driver.startPreset("Tabata")
        XCTAssertTrue(driver.text(startingWith: "Prepare").waitForExistence(timeout: 10), "No segment name")
        XCTAssertTrue(driver.text(startingWith: "Next: Work").waitForExistence(timeout: 5), "No next segment line")
        driver.stop()
    }

    @MainActor
    func testIPhoneTimers() throws {
        let driver = launch(extraArguments: ["-demoPeer"])
        let pasta = driver.element("watch.run.Pasta")
        XCTAssertTrue(pasta.waitForExistence(timeout: 10), "The iPhone's running timer is not listed")
        XCTAssertTrue("\(pasta.label) \(driver.value(of: pasta))".contains("Alerts on iPhone"),
                      "Not marked as the iPhone's: \(driver.value(of: pasta))")

        driver.tap(driver.element("watch.library"))
        for name in ["Pasta", "Laundry", "Morning run", "Wake up", "Track"] {
            XCTAssertTrue(driver.reveal(driver.element("watch.timer.\(name)")), "\(name) is not in the Library")
        }
        driver.goBack()

        driver.tap(pasta)
        let pause = driver.button("watch.run.pause")
        driver.tap(pause)
        XCTAssertTrue(driver.wait(8) { driver.label(of: pause) == "Resume" }, "The iPhone's timer did not pause")
        driver.tap(pause)
        XCTAssertTrue(driver.wait(8) { driver.label(of: pause) == "Pause" }, "The iPhone's timer did not resume")

        let alertsOnPhone = driver.text(startingWith: "Alerts on iPhone")
        XCTAssertTrue(driver.reveal(alertsOnPhone), "Run is not marked as the iPhone's")
        let alertHere = driver.element("watch.run.alertHere")
        driver.tap(alertHere)
        XCTAssertTrue(driver.wait(8) { !alertHere.exists }, "Alert on Watch did not take the timer over")
        XCTAssertTrue(driver.reveal(driver.button("watch.run.stop")), "No Stop after the takeover")
        XCTAssertFalse(alertsOnPhone.exists, "Still marked as the iPhone's")
        let taken = try XCTUnwrap(driver.runSeconds, "No time on the run screen")
        XCTAssertTrue(driver.wait(5) { (driver.runSeconds ?? .max) < taken }, "Time is not running")
        driver.stop()
        XCTAssertTrue(driver.reveal(driver.element("watch.start.stopwatch")), "Not back at the list")
        XCTAssertFalse(driver.element("watch.run.Pasta").exists, "Stopped run is still listed")

        driver.tap(driver.element("watch.run.Track"))
        let lap = driver.button("watch.lap.button")
        let current = driver.element("watch.lap.current")
        XCTAssertTrue(driver.wait(8) { driver.label(of: current).contains("Lap 3") },
                      "Current lap is \(driver.label(of: current))")
        driver.tap(lap)
        XCTAssertTrue(driver.wait(10) { driver.label(of: current).contains("Lap 4") },
                      "Lap not taken on the iPhone, current lap is \(driver.label(of: current))")
        XCTAssertTrue(driver.page(to: driver.element("watch.lap.row.3"), up: true), "Lap 3 is not listed")
    }

    @MainActor
    func testScreenshotsWithIPhone() {
        let driver = launch(extraArguments: ["-demoPeer"])
        let pasta = driver.element("watch.run.Pasta")
        XCTAssertTrue(pasta.waitForExistence(timeout: 10), "The iPhone's running timer is not listed")
        snapshot(driver, "14-list-with-iphone")

        driver.tap(driver.element("watch.library"))
        XCTAssertTrue(driver.element("watch.timer.Laundry").waitForExistence(timeout: 8), "Timers not synced")
        snapshot(driver, "15-library-synced")
        driver.goBack()

        driver.tap(pasta)
        XCTAssertTrue(driver.element("watch.run.time").waitForExistence(timeout: 8), "Timer did not open")
        snapshot(driver, "16-iphone-timer")
        driver.goBack()

        driver.tap(driver.element("watch.run.Track"))
        XCTAssertTrue(driver.button("watch.lap.button").waitForExistence(timeout: 8), "Stopwatch did not open")
        snapshot(driver, "17-iphone-stopwatch")
    }

    @MainActor
    func testScreenshotsTimers() {
        let driver = launch()
        XCTAssertTrue(driver.element("watch.start.stopwatch").waitForExistence(timeout: 8))
        snapshot(driver, "01-list-empty")

        driver.tap(driver.element("watch.library"))
        XCTAssertTrue(driver.element("watch.preset.Pomodoro").waitForExistence(timeout: 8), "Library did not open")
        snapshot(driver, "02-library")
        driver.goBack()

        driver.tap(driver.element("watch.start.quick"))
        XCTAssertTrue(driver.button("watch.quick.start").waitForExistence(timeout: 8))
        snapshot(driver, "03-quick-timer")

        driver.setQuickTimer(to: 5)
        driver.tap(driver.button("watch.quick.start"))
        let time = driver.element("watch.run.time")
        XCTAssertTrue(driver.wait(20) { driver.value(of: time).hasPrefix("Over by") }, "Did not reach overtime")
        snapshot(driver, "11-overtime")
        driver.stop()

        driver.startPreset("Tea")
        driver.waitForCountdown()
        snapshot(driver, "04-running")
        driver.tap(driver.button("watch.run.pause"))
        XCTAssertTrue(driver.wait(5) { driver.button("watch.run.pause").label == "Resume" }, "Not paused")
        snapshot(driver, "05-paused")
        driver.stop()

        driver.startPreset("Tabata")
        driver.waitForCountdown()
        snapshot(driver, "06-program")
        driver.stop()
    }

    @MainActor
    func testScreenshotsStopwatch() {
        let driver = launch()
        driver.startStopwatch()
        let lap = driver.button("watch.lap.button")
        driver.pause(1.2)
        lap.tap()
        // The first lap's result shows for 2 s.
        snapshot(driver, "07-stopwatch-first-lap", settle: 0)
        driver.pause(2.5)
        lap.tap()
        driver.pause(1.7)
        lap.tap()
        let current = driver.element("watch.lap.current")
        XCTAssertTrue(driver.wait(8) { driver.label(of: current).contains("Lap 4") }, "Laps not taken")
        snapshot(driver, "08-stopwatch-laps-live")
        XCTAssertTrue(driver.page(to: driver.element("watch.lap.row.3"), up: true), "Lap list not reached")
        snapshot(driver, "09-lap-list")
        XCTAssertTrue(driver.page(to: lap, up: false), "Lap button not reached again")
        driver.tap(driver.button("watch.run.pause"))
        XCTAssertTrue(driver.wait(5) { driver.label(of: driver.button("watch.run.pause")) == "Resume" },
                      "Stopwatch not paused")
        snapshot(driver, "10-stopwatch-paused")

        driver.button("watch.run.stop").tap()
        XCTAssertTrue(driver.app.buttons["Dismiss"].firstMatch.waitForExistence(timeout: 8))
        snapshot(driver, "12-stopwatch-stopped")
        driver.dismiss()
    }

    @MainActor
    func testScreenshotsRunningList() {
        let driver = launch()
        driver.startStopwatch()
        driver.goBack()
        driver.startPreset("Tea")
        driver.goBack()
        driver.startPreset("Tabata")
        driver.goBack()
        driver.tap(driver.element("watch.start.quick"))
        driver.tap(driver.button("watch.quick.start"))
        XCTAssertTrue(driver.element("watch.run.time").waitForExistence(timeout: 8))
        driver.goBack()
        XCTAssertTrue(driver.reveal(driver.element("watch.start.stopwatch")))
        // Back to the very top, where the running timers are.
        for _ in 0..<3 { driver.app.swipeDown() }
        XCTAssertTrue(driver.element("watch.run.Tea").waitForExistence(timeout: 5), "Running timers not listed")
        snapshot(driver, "13-list-running")
    }

    /// Captures the gallery's vertical pages until swiping up no longer changes the page.
    @MainActor
    func testScreenshotsComplications() {
        let driver = launch(extraArguments: ["-complicationGallery"])
        let captions = driver.app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "watch.gallery."))
        func visiblePage() -> String? {
            captions.allElementsBoundByIndex.first { $0.isHittable }?.identifier
        }

        XCTAssertTrue(captions.firstMatch.waitForExistence(timeout: 8), "Complication gallery did not open")
        var page = visiblePage()
        var count = 0
        while page != nil, count < 8 {
            count += 1
            snapshot(driver, "20-complications-\(count)")
            driver.app.swipeUp()
            let previous = page
            guard driver.wait(3, until: {
                page = visiblePage()
                return page != nil && page != previous
            }) else { break }
        }
        XCTAssertGreaterThanOrEqual(count, 6, "Not every complication page was reached")
    }

    /// Attaches the whole screen under `name` once transitions have settled.
    @MainActor
    private func snapshot(_ driver: WatchDriver, _ name: String, settle: TimeInterval = 0.7) {
        driver.pause(settle)
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        // Also as a file: scripts/watch-uitests.sh stops xcodebuild before it finishes the result bundle.
        if let folder = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], !folder.isEmpty {
            do {
                try screenshot.pngRepresentation.write(to: URL(filePath: folder).appending(path: "\(name).png"))
            } catch {
                XCTFail("Screenshot \(name) not written: \(error)")
            }
        }
    }
}
