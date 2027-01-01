import AppIntents
import AppIntentsTesting
import XCTest

/// Runs the app's intents from outside its process, the way Siri and Shortcuts do, and looks at the result in the app.
///
/// Uses the store on disk (no `-uitest`), since the system starts the app for an intent without arguments.
/// Run one test at a time on a fresh install: `scripts/uitest-each.sh SiriIntentTests`.
///
/// What an intent says (its dialog) is not part of the result `AppIntentsTesting` gives, so sentences are only
/// checked where they are also the returned value or an error.
final class SiriIntentTests: XCTestCase {
    @MainActor private lazy var host = HostedApp()
    @MainActor private var driver: AppDriver { host.driver }
    @MainActor private var app: XCUIApplication { host.app }

    override func setUp() async throws {
        if #available(iOS 27.0, *) { try await TestedApp.waitUntilKnown() }
    }

    @MainActor func testStartPresetBeforeFirstOpen() async throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("AppIntentsTesting needs iOS 27") }
        continueAfterFailure = false
        let tea = TestedApp.entity("PresetEntity").makeReference(identifier: "Tea")
        try await TestedApp.intent("StartPresetIntent").makeIntent(preset: tea).run()
        // Only notifications: the iOS 27 simulator refuses alarms without asking.
        let asked = host.launch(promptTimeout: 10)
        XCTAssertTrue(asked.notifications, "Opening the app did not ask for notifications")
        expectRunning("Tea")
    }

    @MainActor func testNoTimerRunning() async throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("AppIntentsTesting needs iOS 27") }
        await expectFailure(TestedApp.intent("GetRemainingTimeIntent").makeIntent(), "No timer is running.")
        await expectFailure(TestedApp.intent("PauseTimerIntent").makeIntent(), "No timer is running.")
    }

    @MainActor func testTwoTimers() async throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("AppIntentsTesting needs iOS 27") }
        continueAfterFailure = false
        try await TestedApp.start("Rice 9 min")
        try await TestedApp.start("Tea 5 min")

        let both = try await timeLeft()
        let tea = try XCTUnwrap(both.range(of: "Tea"), both)
        let rice = try XCTUnwrap(both.range(of: "Rice"), both)
        XCTAssertLessThan(tea.lowerBound, rice.lowerBound, "Not soonest first: \(both)")

        let entity = try await TestedApp.first("TimerEntity", named: "Tea")
        try await TestedApp.intent("StopTimerIntent").makeIntent(timer: entity).run()
        let after = try await timeLeft()
        XCTAssertTrue(after.contains("Rice"), "Rice was stopped too: \(after)")
        XCTAssertFalse(after.contains("Tea"), "Tea still runs: \(after)")
    }

    @MainActor func testDeletedTimer() async throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("AppIntentsTesting needs iOS 27") }
        continueAfterFailure = false
        // An alarm is the one kind of timer an intent can delete.
        let alarm: AnyAppEntity = try await createAlarm("Ghost").value
        let entity = try await TestedApp.first("TimerEntity", named: "Ghost")
        try await TestedApp.intent("ClockDeleteAlarmIntent").makeIntent(entities: [alarm]).run()

        continueAfterFailure = true
        await expectFailure(TestedApp.intent("StartTimerIntent").makeIntent(timer: entity),
                            "That timer no longer exists.")
        await expectFailure(TestedApp.intent("PauseTimerIntent").makeIntent(timer: entity),
                            "That timer no longer exists.")
    }

    @MainActor func testStopwatch() async throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("AppIntentsTesting needs iOS 27") }
        continueAfterFailure = false
        try await TestedApp.intent("StartStopwatchIntent").makeIntent().run()
        driver.pause(1.5)
        try await TestedApp.intent("LapTimerIntent").makeIntent().run()
        try await TestedApp.intent("PauseTimerIntent").makeIntent().run()
        host.launch()
        expectPausedWithOneLap()
    }

    @MainActor func testAddTimeWithoutTimer() async throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("AppIntentsTesting needs iOS 27") }
        continueAfterFailure = false
        try await TestedApp.start("Tea 5 min")
        try await TestedApp.intent("AddTimeIntent").makeIntent().run()
        let timer = try await TestedApp.first("ClockTimerEntity", named: "Tea")
        let remaining: Duration = try timer.durationRemaining
        XCTAssertGreaterThan(remaining, .seconds(300), "No minute added")
        XCTAssertLessThanOrEqual(remaining, .seconds(360), "More than a minute added")
    }

    // MARK: Apple's Clock schemas

    @MainActor func testClockTimer() async throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("The Clock schemas need iOS 27") }
        continueAfterFailure = false
        let created: AnyAppEntity = try await TestedApp.intent("ClockCreateTimerIntent")
            .makeIntent(duration: Duration.seconds(300), label: "Rice", isSleepTimer: false).run().value
        let label: String = try created.label
        XCTAssertEqual(label, "Rice")
        try await expectTimer(created, is: "running", lasting: 300)

        try await TestedApp.intent("ClockPauseTimerIntent").makeIntent(timer: created).run()
        try await expectTimer(created, is: "paused", lasting: 300)
        try await TestedApp.intent("ClockResumeTimerIntent").makeIntent(timer: created).run()
        try await expectTimer(created, is: "running", lasting: 300)
        try await TestedApp.intent("ClockUpdateTimerIntent")
            .makeIntent(timer: created, duration: Duration.seconds(600)).run()
        try await expectTimer(created, is: "running", lasting: 600)

        try await TestedApp.intent("ClockCancelTimerIntent").makeIntent(entities: [created]).run()
        let listed = try await TestedApp.entity("ClockTimerEntity").suggestedEntities()
        XCTAssertTrue(listed.isEmpty, "The canceled timer is still listed")
    }

    @MainActor func testClockSleepTimerRefused() async throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("The Clock schemas need iOS 27") }
        await expectFailure(TestedApp.intent("ClockCreateTimerIntent")
            .makeIntent(duration: Duration.seconds(300), isSleepTimer: true), "Clock app for a sleep timer")
        let listed = try await TestedApp.entity("ClockTimerEntity").suggestedEntities()
        XCTAssertTrue(listed.isEmpty, "A refused sleep timer was started")
    }

    @MainActor func testClockStopwatch() async throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("The Clock schemas need iOS 27") }
        continueAfterFailure = false
        let stopwatch: AnyAppEntity = try await TestedApp.intent("ClockStartStopwatchIntent").makeIntent().run().value
        driver.pause(1.5)
        try await TestedApp.intent("ClockLapStopwatchIntent").makeIntent(stopwatch: stopwatch).run()
        let found = try await TestedApp.entity("ClockStopwatchEntity")
            .entities(identifiers: [stopwatch.identifier.instanceIdentifier])
        let lapped = try XCTUnwrap(found.first)
        let laps: [Duration] = try lapped.laps
        XCTAssertEqual(laps.count, 1)
        let state: AnyAppEnum = try lapped.state
        XCTAssertEqual(state.rawValue, "running")
    }

    /// Repeating alarms can't be tried here: `AppIntentsTesting` takes no `Calendar.RecurrenceRule`.
    @MainActor func testClockAlarm() async throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("The Clock schemas need iOS 27") }
        continueAfterFailure = false
        let alarm: AnyAppEntity = try await createAlarm("Wake").value
        let label: String = try alarm.label
        XCTAssertEqual(label, "Wake")
        let isOn: Bool = try alarm.isEnabled
        XCTAssertTrue(isOn, "The new alarm is off")

        let dismissed: AnyAppEntity = try await TestedApp.intent("ClockDismissAlarmIntent")
            .makeIntent(alarm: alarm).run().value
        let stillOn: Bool = try dismissed.isEnabled
        XCTAssertFalse(stillOn, "Dismiss left the alarm on")
    }

    // MARK: One alert

    @MainActor func testFinishAlertsOnce() async throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("AppIntentsTesting needs iOS 27") }
        continueAfterFailure = false
        allowNotifications()
        host.leave()
        try await TestedApp.start("Egg 15 sec")
        XCTAssertNotEqual(app.state, .runningForeground, "The intent opened the app")
        expectOneFinishBanner("Egg")
    }

    // MARK: Steps

    @available(iOS 27.0, *)
    @MainActor
    private func timeLeft() async throws -> String {
        try await TestedApp.intent("GetRemainingTimeIntent").makeIntent().run().value
    }

    /// An alarm two hours from now, so that it does not ring during the test.
    @available(iOS 27.0, *)
    @MainActor
    private func createAlarm(_ label: String) async throws -> ResolvedIntentResult {
        let time = Calendar.current.dateComponents([.hour, .minute], from: .now.addingTimeInterval(7200))
        return try await TestedApp.intent("ClockCreateAlarmIntent")
            .makeIntent(time: time, label: label, canSnooze: true).run()
    }

    @available(iOS 27.0, *)
    @MainActor
    private func expectTimer(_ timer: AnyAppEntity, is expected: String, lasting seconds: Int,
                             file: StaticString = #filePath, line: UInt = #line) async throws {
        let found = try await TestedApp.entity("ClockTimerEntity")
            .entities(identifiers: [timer.identifier.instanceIdentifier])
        let current = try XCTUnwrap(found.first, "The timer is gone", file: file, line: line)
        let state: AnyAppEnum = try current.state
        XCTAssertEqual(state.rawValue, expected, file: file, line: line)
        let duration: Duration = try current.duration
        XCTAssertEqual(duration, .seconds(seconds), file: file, line: line)
    }

    @available(iOS 27.0, *)
    @MainActor
    private func expectFailure(_ intent: AnyAppIntent, _ sentence: String,
                               file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await intent.run()
            XCTFail("Did not fail with “\(sentence)”", file: file, line: line)
        } catch {
            let text = "\(error.localizedDescription) | \(error)"
            XCTAssertTrue(text.contains(sentence), "Failed with: \(text)", file: file, line: line)
        }
    }

    @MainActor
    private func expectRunning(_ name: String) {
        driver.openDetail(name)
        XCTAssertTrue(app.buttons[AccessibilityID.detailStop].waitForExistence(timeout: 5), "\(name) does not run")
    }

    @MainActor
    private func expectPausedWithOneLap() {
        driver.openDetail("Stopwatch")
        XCTAssertTrue(app.buttons["detail.resume"].waitForExistence(timeout: 5), "The stopwatch is not paused")
        let lap = driver.element("\(AccessibilityID.lapRow).1")
        if !lap.waitForExistence(timeout: 3) { driver.reveal(lap) }
        XCTAssertTrue(lap.waitForExistence(timeout: 5), "No lap")
        XCTAssertFalse(driver.element("\(AccessibilityID.lapRow).2").exists, "More than one lap")
    }

    /// Starts a timer in the app, as a person does: that asks for the permissions. Notifications are
    /// allowed and alarms refused, so the finish can only be a notification.
    @MainActor
    private func allowNotifications() {
        host.launch()
        driver.tap(AccessibilityID.textTimerButton)
        let field = driver.element(AccessibilityID.textTimerField)
        XCTAssertTrue(field.waitForExistence(timeout: 10), "The text sheet did not open")
        field.tap()
        field.typeText("Other 50 min\n")
        XCTAssertTrue(driver.waitForDisappearance(field, timeout: 5), "“Other” was not started")
        XCTAssertTrue(host.answerPrompts(alarms: false, timeout: 10).notifications, "iOS did not ask for notifications")
    }

    @MainActor
    private func expectOneFinishBanner(_ name: String) {
        let banners = host.springboard.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == 'NotificationShortLookView' AND label CONTAINS %@ AND label CONTAINS %@",
            name, "Time's up"))
        let banner = banners.firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 40), "No finish banner for \(name)")
        XCTAssertEqual(banners.count, 1, "More than one finish banner")
        // Out of the way, so that another one would show as new.
        banner.swipeUp()
        XCTAssertTrue(driver.waitForDisappearance(banner, timeout: 10), "The banner stayed")
        XCTAssertFalse(banner.waitForExistence(timeout: 15), "\(name) alerted again")
    }
}

/// The app's intents and entities, looked up by their type names.
@available(iOS 27.0, *)
enum TestedApp {
    private static var definitions: IntentDefinitions {
        IntentDefinitions(bundleIdentifier: "com.samuelshuster.timersmax")
    }

    static func intent(_ name: String) -> AppIntentDefinition { definitions.intents[name] }

    static func entity(_ name: String) -> AppEntityDefinition { definitions.entities[name] }

    /// iOS reads an app's intents a while after installing it. Until then every call fails with
    /// "… is not present", as it does when the app is not installed at all: xcodebuild installs it only when a
    /// test launches it, so `scripts/uitest-each.sh` does it first. Any other error is thrown at once.
    static func waitUntilKnown() async throws {
        let deadline = Date.now.addingTimeInterval(60)
        while true {
            do {
                _ = try await entity("PresetEntity").suggestedEntities()
                return
            } catch let error as NSError where error.domain == "AppIntentsServicesMetadataErrorDomain"
                        && Date.now < deadline {
                try await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    /// Creates and starts a timer from text.
    static func start(_ text: String) async throws {
        try await intent("CreateTimerFromTextIntent").makeIntent(text: text).run()
    }

    static func first(_ type: String, named name: String) async throws -> AnyAppEntity {
        let found = try await entity(type).entities(matching: name)
        return try XCTUnwrap(found.first, "No \(type) named \(name)")
    }
}

/// The app on the store on disk, started and ended as the system would.
@MainActor
struct HostedApp {
    let driver = AppDriver()
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    var app: XCUIApplication { driver.app }

    /// A new app process in front. An intent may have started one already, which is ended first.
    /// Says which permissions it asked for.
    @discardableResult
    func launch(promptTimeout: TimeInterval = 3) -> (alarms: Bool, notifications: Bool) {
        terminate()
        app.launchArguments = ["-noAnimations"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), "App did not launch")
        return answerPrompts(alarms: true, timeout: promptTimeout)
    }

    /// Through `scripts/uitest-each.sh`, since a sandboxed test can't end the app itself.
    func terminate() {
        guard let directory = ProcessInfo.processInfo.environment["HOST_DIR"] else { return app.terminate() }
        let file = URL(fileURLWithPath: directory).appendingPathComponent("terminate")
        XCTAssertNoThrow(try Data().write(to: file, options: .atomic))
        for _ in 0..<30 where FileManager.default.fileExists(atPath: file.path) { driver.pause(0.5) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "The script did not end the app")
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10), "The app still runs")
    }

    func leave() {
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10)
                      || app.state == .runningBackgroundSuspended, "The app did not leave the screen")
    }

    /// Answers the permission prompts that are up; says which were asked.
    @discardableResult
    func answerPrompts(alarms: Bool, timeout: TimeInterval) -> (alarms: Bool, notifications: Bool) {
        var asked = (alarms: false, notifications: false)
        for _ in 0..<2 {
            let prompt = springboard.alerts.firstMatch
            guard prompt.waitForExistence(timeout: timeout) else { break }
            let label = prompt.label
            let isAlarm = label.localizedCaseInsensitiveContains("alarm")
            if isAlarm { asked.alarms = true } else { asked.notifications = true }
            let button = isAlarm && !alarms ? "label BEGINSWITH 'Don'" : "label BEGINSWITH 'Allow'"
            prompt.buttons.matching(NSPredicate(format: button)).firstMatch.tap()
            driver.wait(prompt, until: "exists == false OR label != %@", [label], timeout: 5)
        }
        return asked
    }
}
