import Foundation
import Testing
@testable import TimerKit

@Suite struct FinishTogetherTests {
    private func start() -> [TimerRun] {
        FinishTogether.start([countdown(600), countdown(120)], defaultCountIn: .off, at: t0)
    }

    @Test func shorterTimerWaits() {
        let runs = start()
        #expect(runs[0].finishDate == at(600))
        #expect(runs[1].finishDate == at(600))
        #expect(runs[1].snapshot(at: at(100)).isCountingIn)
    }

    @Test func stopwatchesCannotJoin() {
        #expect(!FinishTogether.canJoin(TimerDefinition(name: "S", kind: .stopwatch)))
    }

    @Test func pausingTheLongHoldsTheWaitingOne() {
        var runs = start()
        runs[0].pause(at: at(100))
        FinishTogether.align(&runs, at: at(100))
        #expect(runs[1].isPaused)
        runs[0].resume(at: at(400))
        FinishTogether.align(&runs, at: at(400))
        #expect(runs[0].finishDate == at(900))
        #expect(runs[1].finishDate == at(900))
    }

    @Test func addedTimeDelaysTheWaitingOne() {
        var runs = start()
        runs[0].addTime(60, at: at(100))
        FinishTogether.align(&runs, at: at(100))
        #expect(runs[1].finishDate == at(660))
    }

    @Test func startedMemberIsNotMoved() {
        var runs = start()
        runs[0].addTime(60, at: at(500))
        FinishTogether.align(&runs, at: at(500))
        #expect(runs[1].finishDate == at(600))
    }

    @Test func stoppingTheLongLetsTheOtherStartNow() {
        var runs = start()
        runs[0].stop(at: at(100))
        FinishTogether.align(&runs, at: at(100))
        #expect(runs[1].finishDate == at(220))
    }
}
