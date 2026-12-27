import Testing
@testable import TimerKit

@Suite struct RingHandoffTests {
    private let takeOver: [RingHandoff.Action] = [.cancelSystemAlarm, .ringInApp, .clearDelivered]

    private func ringingInApp() -> RingHandoff {
        var handoff = RingHandoff(appActive: true)
        _ = handoff.handle(.reachedZero)
        return handoff
    }

    private func ringingInSystem() -> RingHandoff {
        var handoff = RingHandoff(appActive: false)
        _ = handoff.handle(.reachedZero)
        return handoff
    }

    private func expect(_ handoff: inout RingHandoff, _ event: RingHandoff.Event, _ actions: [RingHandoff.Action],
                        sourceLocation: SourceLocation = #_sourceLocation) {
        let got = handoff.handle(event)
        #expect(got == actions, sourceLocation: sourceLocation)
    }

    @Test func activeThroughZeroRingsInApp() {
        var handoff = RingHandoff(appActive: true)
        expect(&handoff, .reachedZero, takeOver)
        #expect(handoff.ringing == .app)
    }

    @Test func backgroundedBeforeZeroLeavesTheSystemToRing() {
        var handoff = RingHandoff(appActive: true)
        expect(&handoff, .appInactive, [])
        expect(&handoff, .reachedZero, [])
        #expect(handoff.ringing == .system)
    }

    @Test func killedBeforeZeroKeepsTheAlarmScheduled() {
        var handoff = RingHandoff(appActive: true)
        expect(&handoff, .appInactive, [])
        #expect(handoff.ringing == nil)
    }

    @Test func backgroundedWhileRingingHandsBack() {
        var handoff = ringingInApp()
        expect(&handoff, .appInactive, [.stopRingInApp, .ringSystemNow])
        #expect(handoff.ringing == .system)
        expect(&handoff, .appActive, takeOver)
        #expect(handoff.ringing == .app)
    }

    @Test func foregroundedWhileSystemRingsTakesOver() {
        var handoff = ringingInSystem()
        expect(&handoff, .appActive, takeOver)
        #expect(handoff.ringing == .app)
    }

    @Test func foregroundedBeforeZeroOnlyClears() {
        var handoff = RingHandoff(appActive: false)
        expect(&handoff, .appActive, [.clearDelivered])
        expect(&handoff, .appActive, [.clearDelivered])
        #expect(handoff.ringing == nil)
    }

    @Test func systemRingingFirstIsTakenOverOnce() {
        var handoff = RingHandoff(appActive: true)
        expect(&handoff, .systemRang, takeOver)
        #expect(handoff.ringing == .app)
        expect(&handoff, .reachedZero, [])
    }

    @Test func lateSystemRingDoesNotRestartTheApp() {
        var handoff = ringingInApp()
        expect(&handoff, .systemRang, [.cancelSystemAlarm, .clearDelivered])
        #expect(handoff.ringing == .app)
    }

    @Test func systemRingingWhileInactiveStaysWithTheSystem() {
        var handoff = RingHandoff(appActive: false)
        expect(&handoff, .systemRang, [])
        #expect(handoff.ringing == .system)
    }

    @Test func stopInEitherOwner() {
        var app = ringingInApp()
        expect(&app, .stopped, [.stopRingInApp, .cancelSystemAlarm, .clearDelivered])
        #expect(app.ringing == nil)
        var system = ringingInSystem()
        expect(&system, .stopped, [.cancelSystemAlarm, .clearDelivered])
        #expect(system.ringing == nil)
    }

    @Test(arguments: [RingHandoff.Event.snoozed, .timeAdded])
    func snoozeAndAddedTimeReschedule(event: RingHandoff.Event) {
        var app = ringingInApp()
        expect(&app, event, [.stopRingInApp, .scheduleSystemAlarm])
        #expect(app.ringing == nil)
        expect(&app, .reachedZero, takeOver)
        var system = ringingInSystem()
        expect(&system, event, [.cancelSystemAlarm, .scheduleSystemAlarm])
        #expect(system.ringing == nil)
        var idle = RingHandoff(appActive: true)
        expect(&idle, event, [.scheduleSystemAlarm])
    }
}
