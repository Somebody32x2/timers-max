import Foundation
import Testing
@testable import TimerKit

@Suite struct SoundCuePlanTests {
    private func run(_ definition: TimerDefinition, startedAt: Date = t0) -> TimerRun {
        TimerRun(definition: definition, defaultCountIn: .off, startedAt: startedAt)
    }

    private func countInPlan(_ voice: CountdownVoice, startedAt: Date = t0) -> [PlannedSound] {
        SoundCuePlan.plan(for: run(countdown(60, countIn: 3), startedAt: startedAt), from: at(-0.5), voice: voice)
    }

    @Test func countInTicksThenGo() {
        let plan = countInPlan(.beep)
        #expect(plan.map(\.sound) == [.tick, .tick, .lastTick, .go])
        #expect(plan.map(\.date) == [at(0), at(1), at(2), at(3)])
        #expect(plan.allSatisfy { $0.speech == nil && $0.playsSound })
    }

    @Test func voiceModes() {
        let voice = countInPlan(.voice)
        #expect(voice.map(\.speech) == ["3", "2", "1", "Go"])
        #expect(voice.map(\.playsSound) == [false, false, false, true])
        let both = countInPlan(.both)
        #expect(both.map(\.speech) == ["3", "2", "1", "Go"])
        #expect(both.allSatisfy { $0.playsSound })
    }

    @Test func voiceFallsBackToBeepsWhenTheCountInIsNotSpoken() {
        var definition = countdown(60)
        definition.countIn = CountIn(seconds: 3, spoken: false)
        let plan = SoundCuePlan.plan(for: run(definition), from: at(-0.5), voice: .voice)
        #expect(plan.count == 4)
        #expect(plan.allSatisfy { $0.speech == nil && $0.playsSound })
    }

    @Test func finalCountThenFinish() {
        let alerts = AlertConfig(cues: CueSettings(finalCountdown: true))
        let plan = SoundCuePlan.plan(for: run(countdown(60, alerts: alerts)), from: at(49.5), voice: .beep)
        #expect(plan.map(\.sound) == Array(repeating: PlannedSound.Sound.tick, count: 9) + [.lastTick, .finish])
        #expect(plan.map(\.date) == (50...60).map { at(Double($0)) })
    }

    @Test func windowExcludesNowAndIncludesTheHorizon() {
        let plan = SoundCuePlan.plan(for: run(countdown(60)), from: at(48), voice: .beep)
        #expect(plan.map(\.date) == [at(60)])
        #expect(SoundCuePlan.plan(for: run(countdown(60)), from: at(60), voice: .beep).isEmpty)
    }

    @Test func pausedRunIsSilent() {
        var paused = run(countdown(10))
        paused.pause(at: at(2))
        #expect(SoundCuePlan.plan(for: paused, from: at(3), voice: .both).isEmpty)
    }

    @Test func addedTimeMovesTheFinish() {
        var extended = run(countdown(10))
        extended.addTime(5, at: at(2))
        let plan = SoundCuePlan.plan(for: extended, from: at(8), voice: .beep)
        #expect(plan.map(\.sound) == [.finish])
        #expect(plan.map(\.date) == [at(15)])
    }

    @Test func remindersFollowTheRingSettings() {
        let plan = SoundCuePlan.plan(for: run(countdown(60)), from: at(61), horizon: 60, voice: .beep,
                                     ring: RingSettings(reminders: OvertimeReminders(interval: 30)))
        #expect(plan.map(\.sound) == [.reminder, .reminder])
        #expect(plan.map(\.date) == [at(90), at(120)])
    }

    @Test func simultaneousTimersSoundOnce() {
        let merged = SoundCuePlan.merge([countInPlan(.beep), countInPlan(.beep, startedAt: at(0.02))])
        #expect(merged.map(\.sound) == [.tick, .tick, .lastTick, .go])
    }

    @Test func separateTimersStaySortedByDate() {
        let merged = SoundCuePlan.merge([countInPlan(.beep, startedAt: at(0.5)), countInPlan(.beep)])
        #expect(merged.count == 8)
        #expect(merged.map(\.date) == merged.map(\.date).sorted())
    }
}
