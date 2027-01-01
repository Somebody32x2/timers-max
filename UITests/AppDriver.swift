import XCTest

/// Mirror of `App/AccessibilityID.swift` (the UI-test target does not compile app sources).
enum AccessibilityID {
    static let tabTimers = "tab.timers"
    static let tabPresets = "tab.presets"
    static let tabHistory = "tab.history"
    static let tabSettings = "tab.settings"

    static let addTimerButton = "board.add"
    static let timerCell = "board.timer"
    static let timerCellTime = "board.timer.time"
    static let timerCellStart = "board.timer.start"
    static let layoutToggle = "board.layout"
    static let boardPicker = "board.picker"
    static let textTimerButton = "board.textTimer"
    static let textTimerField = "textTimer.field"
    static let watchRun = "board.watchRun"
    static let cardStartTime = "board.timer.startTime"

    static let editorName = "editor.name"
    static let editorKind = "editor.kind"
    static let editorMinutes = "editor.minutes"
    static let editorSeconds = "editor.seconds"
    static let editorCountIn = "editor.countIn"
    static let editorOvercount = "editor.overcount"
    static let editorSave = "editor.save"
    static let editorCancel = "editor.cancel"
    static let editorKeyboardDone = "editor.keyboardDone"
    static let editorStartQuickAddDefault = "editor.startQuickAdd.useDefault"

    static let quickAddChoice = "quickAdd.choice"
    static let startQuickAddChoice = "startQuickAdd.choice"

    static let detailTime = "detail.time"
    static let detailPhase = "detail.phase"
    static let detailStart = "detail.start"
    static let detailPause = "detail.pause"
    static let detailAddTime = "detail.addTime"
    static let detailStartTime = "detail.startTime"
    static let detailStartTimeMinus = "detail.startTimeMinus"
    static let detailStop = "detail.stop"
    static let detailLap = "detail.lap"
    static let detailStats = "detail.stats"

    static let ringStop = "ring.stop"
    static let lapCurrent = "lap.current"
    static let lapRow = "lap.row"
    static let lapUndo = "lap.undo"

    static let presetRow = "presets.row"

    static let historyList = "history.list"
    static let historyExportCSV = "history.export.csv"
    static let historyEventRow = "history.event"

    static let settingsQuickAdd = "settings.quickAdd"
    static let settingsStartQuickAdd = "settings.startQuickAdd"
    static let settingsStartQuickAddFollows = "settings.startQuickAdd.follows"
    static let settingsTimerFont = "settings.timerFont"

    // Rows of the first Settings page.
    static let settingsCountIn = "settings.countIn"
    static let settingsSounds = "settings.sounds"
    static let settingsRinging = "settings.ringing"
    static let settingsAlarms = "settings.alarms"
    static let settingsDisplay = "settings.display"
    static let settingsData = "settings.data"
    static let settingsAbout = "settings.about"
    static let settingsRows = [
        settingsCountIn, settingsSounds, settingsRinging, settingsAlarms, settingsDisplay,
        settingsQuickAdd, settingsStartQuickAdd, settingsData, settingsAbout,
    ]

    // Inside the Settings pages.
    static let settingsCountInSeconds = "settings.countIn.seconds"
    static let settingsCountInTick = "settings.countIn.tick"
    static let settingsCountInHaptic = "settings.countIn.haptic"
    static let settingsCountInSpoken = "settings.countIn.spoken"
    static let settingsDefaultSound = "settings.defaultSound"
    static let settingsSpeak = "settings.speak"
    static let settingsSpeakTurnOn = "settings.speak.turnOn"
    static let settingsCountdownVoice = "settings.countdownVoice"
    static let settingsHaptics = "settings.haptics"
    static let settingsHapticsTurnOn = "settings.haptics.turnOn"
    static let settingsRingAtZero = "settings.ring.atZero"
    static let settingsRingOvertime = "settings.ring.overtime"
    static let settingsRingSummary = "settings.ring.summary"
    static let settingsUseAlarmKit = "settings.useAlarmKit"
    static let settingsAccessState = "settings.access.state"
    static let settingsAccessStep = "settings.access.step"
    static let settingsBoardLayout = "settings.boardLayout"
    static let settingsKeepScreenOn = "settings.keepScreenOn"
}

/// Drives the Timers app through its accessibility identifiers and visible strings.
@MainActor
final class AppDriver {
    enum AppTab {
        case timers, presets, history, settings

        var id: String {
            switch self {
            case .timers: AccessibilityID.tabTimers
            case .presets: AccessibilityID.tabPresets
            case .history: AccessibilityID.tabHistory
            case .settings: AccessibilityID.tabSettings
            }
        }

        var label: String {
            switch self {
            case .timers: "Timers"
            case .presets: "Presets"
            case .history: "History"
            case .settings: "Settings"
            }
        }
    }

    let app = XCUIApplication()

    /// Launches with `-uitest` (empty in-memory store, no permission prompts).
    func launch(extraArguments: [String] = []) {
        app.launchArguments = ["-uitest"] + extraArguments
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), "App did not launch")
    }

    // MARK: Queries

    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func timerCell(_ name: String) -> XCUIElement { element("\(AccessibilityID.timerCell).\(name)") }

    var detailTime: XCUIElement { element(AccessibilityID.detailTime) }
    var detailPhase: XCUIElement { element(AccessibilityID.detailPhase) }

    // MARK: Waiting

    /// Waits until `format` (evaluated against `element`, e.g. `label BEGINSWITH %@`) holds.
    @discardableResult
    func wait(_ element: XCUIElement, until format: String, _ arguments: [Any] = [], timeout: TimeInterval) -> Bool {
        guard element.waitForExistence(timeout: timeout) else { return false }
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: format, argumentArray: arguments),
            object: element
        )
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    @discardableResult
    func waitForDisappearance(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    /// The first candidate that appears within `timeout`.
    func firstAppearing(_ candidates: [XCUIElement], timeout: TimeInterval) -> XCUIElement? {
        let deadline = Date.now.addingTimeInterval(timeout)
        repeat {
            for candidate in candidates where candidate.exists { return candidate }
            _ = candidates.first?.waitForExistence(timeout: 0.5)
        } while Date.now < deadline
        return candidates.first { $0.exists }
    }

    func firstHittable(_ candidates: [XCUIElement]) -> XCUIElement? {
        candidates.first { $0.exists && $0.isHittable }
    }

    func pause(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }

    // MARK: Navigation

    func open(_ tab: AppTab, file: StaticString = #filePath, line: UInt = #line) {
        let candidates = [
            app.tabBars.buttons[tab.label],
            app.tabBars.buttons[tab.id],
            app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", tab.id, tab.label)).firstMatch,
        ]
        guard let button = firstAppearing(candidates, timeout: 10) else {
            return XCTFail("Tab \(tab.label) not found", file: file, line: line)
        }
        button.tap()
    }

    /// Scrolls the frontmost scroll view until `element` is hittable.
    @discardableResult
    func reveal(_ element: XCUIElement, scrollingUp: Bool = true, attempts: Int = 6) -> Bool {
        for _ in 0..<attempts {
            if element.exists && element.isHittable { return true }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: scrollingUp ? 0.55 : 0.3))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: scrollingUp ? 0.25 : 0.6))
            from.press(forDuration: 0.05, thenDragTo: to)
        }
        return element.exists && element.isHittable
    }

    func tap(_ identifier: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        let target = element(identifier)
        // Rows of lazy lists only exist once scrolled into view.
        if !target.waitForExistence(timeout: timeout / 2) { reveal(target) }
        guard target.waitForExistence(timeout: timeout / 2) else {
            return XCTFail("\(identifier) not found", file: file, line: line)
        }
        reveal(target)
        target.tap()
    }

    // MARK: Settings

    /// Opens the Settings tab and leaves any page open in it.
    func showSettingsFirstPage(file: StaticString = #filePath, line: UInt = #line) {
        open(.settings, file: file, line: line)
        let rows = AccessibilityID.settingsRows.map { element($0) }
        var attempts = 0
        while firstAppearing(rows, timeout: 2) == nil && attempts < 3 {
            attempts += 1
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
    }

    /// Opens the page behind the first-page row `id`.
    func openSettingsPage(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        showSettingsFirstPage(file: file, line: line)
        let row = element(id)
        guard reveal(row, attempts: 12) || reveal(row, scrollingUp: false, attempts: 12) else {
            return XCTFail("Settings row \(id) not found", file: file, line: line)
        }
        row.tap()
    }

    /// The switch with `identifier`, scrolled into view.
    func toggle(_ identifier: String) -> XCUIElement {
        let toggle = app.switches[identifier].firstMatch
        let target = toggle.waitForExistence(timeout: 3) ? toggle : element(identifier)
        reveal(target)
        return target
    }

    /// Picks `option` from the menu picker with `identifier`.
    func choose(_ option: String, in identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        tap(identifier, file: file, line: line)
        let item = app.buttons[option].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "\(option) not offered", file: file, line: line)
        item.tap()
    }

    // MARK: Editing

    /// Clears a text field and types `text`.
    func replaceText(in field: XCUIElement, with text: String) {
        field.tap()
        let current = (field.value as? String) ?? ""
        if !current.isEmpty {
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2))
        }
        field.typeText(text)
    }

    /// Hides the number pad via the editor's keyboard "Done" button, else by scrolling the form.
    func dismissKeyboard() {
        let keyboard = app.keyboards.firstMatch
        guard keyboard.exists else { return }
        if let done = firstHittable([
            element(AccessibilityID.editorKeyboardDone),
            app.toolbars.buttons["Done"],
        ]) {
            done.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)))
        }
        waitForDisappearance(keyboard, timeout: 3)
    }

    private func isOn(_ toggle: XCUIElement) -> Bool {
        (toggle.value as? String) == "1"
    }

    /// Sets a switch, tapping the control itself if a tap on the row does not toggle it.
    func setSwitch(_ toggle: XCUIElement, on: Bool) {
        guard isOn(toggle) != on else { return }
        toggle.tap()
        if isOn(toggle) != on {
            let control = toggle.switches.firstMatch
            if control.exists {
                control.tap()
            } else {
                toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            }
        }
    }

    /// Sets the editor's count-in stepper to `seconds` (assumes 1 s steps, floor 0).
    /// Turns off a "use default count-in" switch first when the editor has one.
    func setCountIn(_ seconds: Int) {
        func countInStepper() -> XCUIElement {
            let stepper = app.steppers[AccessibilityID.editorCountIn].firstMatch
            return stepper.exists ? stepper : element(AccessibilityID.editorCountIn)
        }
        var stepper = countInStepper()
        if !reveal(stepper, attempts: 4) {
            let useDefault = app.switches.matching(NSPredicate(format: "label CONTAINS[c] 'default'")).firstMatch
            if reveal(useDefault, attempts: 2) { setSwitch(useDefault, on: false) }
            stepper = countInStepper()
            guard reveal(stepper, attempts: 3) else { return }
        }
        let decrement = stepper.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'decrement' OR identifier CONTAINS[c] 'decrement'")
        ).firstMatch
        let increment = stepper.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'increment' OR identifier CONTAINS[c] 'increment'")
        ).firstMatch
        guard decrement.exists, increment.exists else { return }
        var taps = 0
        while decrement.isEnabled && taps < 40 {
            decrement.tap()
            taps += 1
        }
        for _ in 0..<seconds { increment.tap() }
    }

    /// Creates a countdown through the editor. `countIn == nil` keeps the default,
    /// `overcount == nil` keeps the editor's default.
    func createCountdown(name: String, minutes: Int, seconds: Int, countIn: Int? = nil, overcount: Bool? = nil,
                         file: StaticString = #filePath, line: UInt = #line) {
        open(.timers, file: file, line: line)
        tap(AccessibilityID.addTimerButton, file: file, line: line)

        let nameField = element(AccessibilityID.editorName)
        XCTAssertTrue(nameField.waitForExistence(timeout: 10), "Editor did not open", file: file, line: line)
        replaceText(in: nameField, with: name + "\n")

        let countdown = firstAppearing([
            app.segmentedControls[AccessibilityID.editorKind].buttons["Countdown"],
            element(AccessibilityID.editorKind).buttons["Countdown"],
            app.buttons["Countdown"],
        ], timeout: 5)
        if let countdown, countdown.isHittable { countdown.tap() }

        // Duration first: the Form loads rows lazily, so fields scrolled away leave the hierarchy.
        let minutesField = element(AccessibilityID.editorMinutes)
        XCTAssertTrue(minutesField.waitForExistence(timeout: 10), "Minutes field not found", file: file, line: line)
        reveal(minutesField)
        replaceText(in: minutesField, with: String(minutes))
        let secondsField = element(AccessibilityID.editorSeconds)
        reveal(secondsField)
        replaceText(in: secondsField, with: String(seconds))
        dismissKeyboard()

        // Then the lower rows, revealed by scrolling down.
        if let countIn { setCountIn(countIn) }
        if let overcount {
            var toggle = app.switches[AccessibilityID.editorOvercount].firstMatch
            if !toggle.exists { toggle = element(AccessibilityID.editorOvercount) }
            if reveal(toggle) {
                setSwitch(toggle, on: overcount)
            } else {
                XCTFail("Overcount switch not found", file: file, line: line)
            }
        }

        tap(AccessibilityID.editorSave, file: file, line: line)
        XCTAssertTrue(timerCell(name).waitForExistence(timeout: 10), "Timer \(name) not on the board", file: file, line: line)
    }

    // MARK: Timers

    func start(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        open(.timers, file: file, line: line)
        tap("\(AccessibilityID.timerCellStart).\(name)", file: file, line: line)
    }

    /// Opens the running detail of `name` by tapping its board cell away from the start button.
    func openDetail(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        if detailTime.exists { return }
        open(.timers, file: file, line: line)
        let cell = timerCell(name)
        if !cell.waitForExistence(timeout: 5) { reveal(cell) }
        guard cell.waitForExistence(timeout: 5) else {
            return XCTFail("Timer \(name) not found", file: file, line: line)
        }
        reveal(cell)
        cell.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.25)).tap()
        if detailTime.waitForExistence(timeout: 4) { return }
        let title = cell.staticTexts[name].firstMatch
        if title.exists && title.isHittable { title.tap() } else { cell.tap() }
        XCTAssertTrue(detailTime.waitForExistence(timeout: 8), "Detail of \(name) did not open", file: file, line: line)
    }

    /// Leaves the running detail (sheet or pushed view).
    func closeDetail() {
        var attempts = 0
        while detailTime.exists && attempts < 3 {
            attempts += 1
            if let button = firstHittable([
                app.buttons["Done"],
                app.buttons["Close"],
                app.navigationBars.buttons.element(boundBy: 0),
            ]) {
                button.tap()
            } else {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
            }
            waitForDisappearance(detailTime, timeout: 2)
        }
    }

    /// Opens a preset's sheet in the Presets tab and taps "Start now".
    func startPreset(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        open(.presets, file: file, line: line)
        tap("\(AccessibilityID.presetRow).\(name)", file: file, line: line)
        let startNow = app.buttons["Start now"].firstMatch
        XCTAssertTrue(startNow.waitForExistence(timeout: 10), "Preset sheet did not open", file: file, line: line)
        startNow.tap()
        waitForDisappearance(startNow, timeout: 5)
    }
}
