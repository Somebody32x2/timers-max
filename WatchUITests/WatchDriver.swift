import XCTest

/// Drives the watch app through its accessibility identifiers and visible strings.
@MainActor
final class WatchDriver {
    let app = XCUIApplication()

    /// Launches with `-uitest` (empty in-memory store, default settings, no iPhone unless
    /// `extraArguments` asks for the demo one) in English.
    func launch(extraArguments: [String] = [], file: StaticString = #filePath, line: UInt = #line) {
        app.launchArguments = ["-uitest", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extraArguments
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20), "App did not launch", file: file, line: line)
    }

    // MARK: Queries

    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func button(_ identifier: String) -> XCUIElement {
        app.buttons.matching(identifier: identifier).firstMatch
    }

    /// The first element whose label starts with `prefix`.
    func text(startingWith prefix: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    func value(of element: XCUIElement) -> String {
        element.exists ? element.value as? String ?? "" : ""
    }

    func label(of element: XCUIElement) -> String {
        element.exists ? element.label : ""
    }

    /// Seconds in a spoken duration such as "2 minutes, 5 seconds left"; nil without one.
    func seconds(in spoken: String) -> Int? {
        let parts = spoken.matches(of: /(\d+)\s*(hour|minute|second)/)
        guard !parts.isEmpty else { return nil }
        return parts.reduce(0) { total, part in
            let unit = switch part.2 {
            case "hour": 3600
            case "minute": 60
            default: 1
            }
            return total + (Int(part.1) ?? 0) * unit
        }
    }

    /// Seconds the run screen's time currently says.
    var runSeconds: Int? { seconds(in: value(of: element("watch.run.time"))) }

    // MARK: Waiting

    /// Polls until `condition` holds; false after `timeout`.
    @discardableResult
    func wait(_ timeout: TimeInterval, until condition: () -> Bool) -> Bool {
        let deadline = Date.now.addingTimeInterval(timeout)
        while !condition() {
            if Date.now >= deadline { return false }
            pause(0.2)
        }
        return true
    }

    func pause(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }

    // MARK: Gestures

    /// Scrolls the frontmost list by a bit more than a third of the screen, without momentum.
    private func scroll(up: Bool) {
        let low = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        let high = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        (up ? low : high).press(forDuration: 0.05, thenDragTo: up ? high : low,
                                withVelocity: .slow, thenHoldForDuration: 0.1)
    }

    /// Scrolls down the list, then back up, until `element` can be tapped.
    @discardableResult
    func reveal(_ element: XCUIElement) -> Bool {
        if element.waitForExistence(timeout: 2), element.isHittable { return true }
        for attempt in 0..<24 {
            scroll(up: attempt < 8)
            if element.exists && element.isHittable { return true }
        }
        return false
    }

    func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        guard reveal(element) else {
            return XCTFail("\(element) cannot be tapped", file: file, line: line)
        }
        element.tap()
    }

    /// Moves between the vertical pages until `element` is on screen: by swiping, by a long
    /// drag, then by the Digital Crown. Prints what worked.
    @discardableResult
    func page(to element: XCUIElement, up: Bool) -> Bool {
        if element.exists && element.isHittable { return true }
        for attempt in 0..<9 {
            let gesture: String
            switch attempt % 3 {
            case 0:
                gesture = "swipe"
                if up { app.swipeUp() } else { app.swipeDown() }
            case 1:
                gesture = "drag"
                let low = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95))
                let high = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
                (up ? low : high).press(forDuration: 0.05, thenDragTo: up ? high : low)
            default:
                gesture = "crown"
                // Which way scrolls down depends on the crown's side, so both are tried.
                XCUIDevice.shared.rotateDigitalCrown(delta: attempt == 5 ? 1.5 : -1.5)
            }
            if element.waitForExistence(timeout: 1), element.isHittable {
                print("PAGED \(up ? "forward" : "back") by \(gesture), attempt \(attempt + 1)")
                return true
            }
        }
        return element.exists && element.isHittable
    }

    // MARK: Navigation

    /// Leaves a pushed screen: the back button, or a swipe from the leading edge while
    /// that is not on screen.
    func goBack(file: StaticString = #filePath, line: UInt = #line) {
        let back = app.buttons["BackButton"].firstMatch
        if back.exists && back.isHittable {
            back.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
                .press(forDuration: 0.05,
                       thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)))
        }
        // The list's title: anything scrolled for before it shows would move the old screen.
        XCTAssertTrue(app.navigationBars["Timers"].waitForExistence(timeout: 5)
                      || app.staticTexts["Timers"].waitForExistence(timeout: 2),
                      "Did not get back to the list", file: file, line: line)
    }

    // MARK: Timers

    /// Waits out a count-in until the run screen counts the time left.
    func waitForCountdown(file: StaticString = #filePath, line: UInt = #line) {
        let time = element("watch.run.time")
        XCTAssertTrue(wait(12) { value(of: time).hasSuffix("left") },
                      "Not counting down, shows \(value(of: time))", file: file, line: line)
    }

    /// Starts a built-in preset from the Library, on the list screen.
    func startPreset(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        tap(element("watch.library"), file: file, line: line)
        tap(element("watch.preset.\(name)"), file: file, line: line)
        XCTAssertTrue(element("watch.run.time").waitForExistence(timeout: 8),
                      "\(name) did not open its run", file: file, line: line)
    }

    func startStopwatch(file: StaticString = #filePath, line: UInt = #line) {
        tap(element("watch.start.stopwatch"), file: file, line: line)
        XCTAssertTrue(button("watch.lap.button").waitForExistence(timeout: 8),
                      "Stopwatch did not open", file: file, line: line)
    }

    /// Turns the Digital Crown on the Quick Timer screen until it shows `target` seconds.
    func setQuickTimer(to target: Int, file: StaticString = #filePath, line: UInt = #line) {
        let length = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Length")).firstMatch
        XCTAssertTrue(length.waitForExistence(timeout: 8), "Quick Timer did not open", file: file, line: line)
        // Closer to a short target than the 5 minutes the screen opens with.
        if target < 60 { app.buttons["1 minute"].firstMatch.tap() }
        // Which sign shortens depends on the crown's side, so it is found by trying.
        var shortens: CGFloat = -1
        var turn: CGFloat = 0.5
        for _ in 0..<20 {
            guard let before = seconds(in: value(of: length)), before != target else { break }
            XCUIDevice.shared.rotateDigitalCrown(delta: before > target ? shortens * turn : -shortens * turn)
            pause(0.3)
            guard let after = seconds(in: value(of: length)) else { break }
            if after == before {
                turn *= 1.5
            } else if (after < before) != (before > target) {
                shortens = -shortens
            } else if after != target, (after < target) != (before < target) {
                turn /= 2   // Past it.
            }
        }
        XCTAssertEqual(seconds(in: value(of: length)), target,
                       "The crown did not set the length, shows \(value(of: length))", file: file, line: line)
    }

    /// Stops the countdown or program on screen, which leads straight back to the list.
    /// Asked for confirmation, as past the first seconds and before zero, it confirms.
    func stop(file: StaticString = #filePath, line: UInt = #line) {
        let stop = button("watch.run.stop")
        tap(stop, file: file, line: line)
        let confirm = app.buttons["Stop Timer"].firstMatch
        if confirm.waitForExistence(timeout: 3) { tap(confirm, file: file, line: line) }
        XCTAssertTrue(wait(5) { !stop.exists }, "Stopped run stayed on screen", file: file, line: line)
    }

    /// Clears a stopped stopwatch or a finished timer.
    func dismiss(file: StaticString = #filePath, line: UInt = #line) {
        let dismiss = app.buttons["Dismiss"].firstMatch
        XCTAssertTrue(dismiss.waitForExistence(timeout: 8), "No Dismiss after stopping", file: file, line: line)
        dismiss.tap()
        XCTAssertTrue(wait(5) { !dismiss.exists }, "Finished run stayed on screen", file: file, line: line)
    }
}
