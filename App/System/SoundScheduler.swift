import AVFoundation
import Foundation
import TimerKit
import UIKit

/// Plays count-in, countdown, cue, reminder and segment sounds (and their speech)
/// ahead of time: sounds are queued on the audio clock, so they are on time
/// whatever the UI loop does. The finish, and segment changes set to ring, are rung
/// by `RingCenter`.
@MainActor
final class SoundScheduler {
    /// How far ahead sounds are queued. Short on purpose: a queued player activates
    /// the session, so other audio is ducked from the moment a sound is queued.
    private static let horizon: TimeInterval = 4
    /// The UI loop re-plans at most this often; timer changes re-plan at once.
    private static let replanInterval: TimeInterval = 1
    /// A just-started run's alerts at offset 0 are this far in the past at most.
    private static let startGrace: TimeInterval = 0.25
    /// The same sound or phrase closer together than this is played once.
    private static let sameInstant: TimeInterval = 0.05

    private struct Key: Hashable {
        var timerID: UUID
        var alert: ScheduledAlert
    }

    private struct QueuedSound {
        var date: Date
        var end: Date
        var sound: PlannedSound.Sound
        var name: String
        var player: AVAudioPlayer
    }

    private struct QueuedSpeech {
        var date: Date
        var text: String
        var task: Task<Void, Never>
    }

    private let alarms: AlarmScheduler
    private let synthesizer: AVSpeechSynthesizer
    private let sounds = SoundPlayer.shared
    private var queuedSounds: [Key: QueuedSound] = [:]
    private var queuedSpeech: [Key: QueuedSpeech] = [:]
    /// Finished players per sound, ready for reuse: every queued sound has its own,
    /// so sounds never cut each other off.
    private var pool: [String: [AVAudioPlayer]] = [:]
    private var lastPlan = Date.distantPast

    init(alarms: AlarmScheduler, synthesizer: AVSpeechSynthesizer) {
        self.alarms = alarms
        self.synthesizer = synthesizer
        let center = NotificationCenter.default
        // In the background the system alarm and notifications take over.
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancelAll() }
        }
        // A call or Siri stops queued players: forget them, the next plan queues them again.
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                SoundPlayer.shared.sessionWasInterrupted()
                self?.cancelAll()
            }
        }
    }

    /// Queues what is due soon from the UI loop.
    func tick(_ items: [TimerItem], settings: AppSettings) {
        guard Date.now.timeIntervalSince(lastPlan) >= Self.replanInterval else { return }
        plan(items, settings: settings)
    }

    /// Queues every sound and phrase of `items` due soon that is not queued yet.
    /// `started` is a run that began just now: its first alerts are still wanted.
    func plan(_ items: [TimerItem], settings: AppSettings, started: UUID? = nil) {
        guard UIApplication.shared.applicationState != .background else { return }
        let now = Date.now
        lastPlan = now
        prune(before: now.addingTimeInterval(-Self.startGrace))

        var runs: [UUID: (run: TimerRun, ring: RingSettings)] = [:]
        var plans: [[PlannedSound]] = []
        // With speech off, spoken numbers would leave the countdown silent: beep.
        let voice: CountdownVoice = settings.speakAnnouncements ? settings.countdownVoice : .beep
        for item in items {
            guard let run = item.run else { continue }
            let ring = settings.ring(for: run.definition)
            let from = item.id == started ? now.addingTimeInterval(-Self.startGrace) : now
            let planned = SoundCuePlan.plan(for: run, from: from, horizon: Self.horizon, voice: voice, ring: ring)
            guard !planned.isEmpty else { continue }
            runs[run.definition.id] = (run, ring)
            plans.append(Self.onePerInstant(planned))
        }

        // Speech from the unmerged plans, so each phrase keeps its own timer's name.
        if settings.speakAnnouncements {
            for entry in plans.joined() where entry.sound != .finish && entry.speech != nil {
                guard let info = runs[entry.timerID] else { continue }
                queueSpeech(entry, run: info.run)
            }
        }
        // A ringing segment change takes the place of its cue (dropped before merging,
        // so another timer's cue at that instant survives).
        let cues = plans.map { plan in
            plan.filter { entry in
                guard let info = runs[entry.timerID], info.ring.segmentRing != nil else { return true }
                return !entry.alert.isSegmentChange(in: info.run)
            }
        }
        for entry in SoundCuePlan.merge(cues) where entry.playsSound {
            guard let info = runs[entry.timerID] else { continue }
            queueSound(entry, run: info.run, ring: info.ring)
        }
    }

    /// Stops and forgets everything queued for one timer.
    func cancel(timerID: UUID) {
        for key in queuedSounds.keys.filter({ $0.timerID == timerID }) { removeSound(key) }
        for key in queuedSpeech.keys.filter({ $0.timerID == timerID }) {
            queuedSpeech.removeValue(forKey: key)?.task.cancel()
        }
        updateHold()
    }

    func cancelAll() {
        for key in Array(queuedSounds.keys) { removeSound(key) }
        for speech in queuedSpeech.values { speech.task.cancel() }
        queuedSpeech = [:]
        synthesizer.stopSpeaking(at: .immediate)
        lastPlan = .distantPast
        updateHold()
    }

    // MARK: Queueing

    /// A timer makes one sound at a time ("Go" over the first segment's sound, a cue
    /// over a countdown tick). Speech is left alone.
    private static func onePerInstant(_ plan: [PlannedSound]) -> [PlannedSound] {
        func rank(_ sound: PlannedSound.Sound) -> Int {
            switch sound {
            case .finish: 0 // Not played here, so it silences nothing.
            case .reminder: 1
            case .tick: 2
            case .lastTick: 3
            case .cue: 4
            case .segment: 5
            case .go: 6
            }
        }
        return plan.map { entry in
            var entry = entry
            if plan.contains(where: {
                $0.playsSound && rank($0.sound) > rank(entry.sound)
                    && abs($0.date.timeIntervalSince(entry.date)) <= sameInstant
            }) {
                entry.playsSound = false
            }
            return entry
        }
    }

    private func queueSound(_ entry: PlannedSound, run: TimerRun, ring: RingSettings) {
        let name: String
        var volume: Float = 1
        switch entry.sound {
        case .tick: name = AlertCue.tickSound
        case .lastTick: name = "beep_last"
        case .go: name = "go"
        case .cue: name = AlertCue.reminderSound
        case .reminder:
            // The haptic is the whole reminder then.
            guard !ring.vibrationOnly else { return }
            name = AlertCue.reminderSound
            if ring.reminders.quietSound { volume = 0.5 }
        case .segment: name = AlertCue.sound(for: entry.alert, run: run)
        case .finish: return
        }
        guard name != "none" else { return }

        let key = Key(timerID: entry.timerID, alert: entry.alert)
        if let queued = queuedSounds[key] {
            guard abs(queued.date.timeIntervalSince(entry.date)) > Self.sameInstant else { return }
            removeSound(key)
        } else if queuedSounds.values.contains(where: {
            $0.sound == entry.sound && abs($0.date.timeIntervalSince(entry.date)) <= Self.sameInstant
        }) {
            return
        }

        guard let player = pool[name]?.popLast() ?? sounds.makePlayer(for: name) else { return }
        player.volume = volume
        let end = entry.date.addingTimeInterval(player.duration + 0.2)
        // Activates the session before the player is queued on it.
        sounds.hold(until: end)
        player.play(atTime: player.deviceCurrentTime + max(0, entry.date.timeIntervalSinceNow))
        queuedSounds[key] = QueuedSound(date: entry.date, end: end, sound: entry.sound, name: name, player: player)
    }

    private func queueSpeech(_ entry: PlannedSound, run: TimerRun) {
        var text = AlertCue.text(for: entry.alert)
        if case .overtime = entry.alert.kind { text = "\(run.definition.name): \(text)" }

        let key = Key(timerID: entry.timerID, alert: entry.alert)
        if let queued = queuedSpeech[key] {
            guard abs(queued.date.timeIntervalSince(entry.date)) > Self.sameInstant else { return }
            queued.task.cancel()
        } else if queuedSpeech.values.contains(where: {
            $0.text == text && abs($0.date.timeIntervalSince(entry.date)) <= Self.sameInstant
        }) {
            return
        }

        let isCount = if case .finalCount = entry.alert.kind { true } else { false }
        // Let the sound of the same instant be heard first.
        let delay = entry.playsSound ? 0.15 : 0
        sounds.hold(until: entry.date.addingTimeInterval(delay + 0.3))
        let task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, entry.date.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            self?.speak(text, delay: delay, interrupting: isCount)
        }
        queuedSpeech[key] = QueuedSpeech(date: entry.date, text: text, task: task)
    }

    private func speak(_ text: String, delay: TimeInterval, interrupting: Bool) {
        // Never talk over a system alarm.
        guard !alarms.isAlarmRinging else { return }
        // Only the newest countdown number, with nothing left queued before it.
        if interrupting { synthesizer.stopSpeaking(at: .immediate) }
        sounds.activateSession()
        let utterance = AVSpeechUtterance(string: text)
        utterance.preUtteranceDelay = delay
        synthesizer.speak(utterance)
    }

    // MARK: Bookkeeping

    private func removeSound(_ key: Key) {
        guard let queued = queuedSounds.removeValue(forKey: key) else { return }
        queued.player.stop()
        queued.player.currentTime = 0
        pool[queued.name, default: []].append(queued.player)
    }

    private func prune(before date: Date) {
        for key in queuedSounds.filter({ $0.value.end < date }).map(\.key) { removeSound(key) }
        queuedSpeech = queuedSpeech.filter { $0.value.date >= date }
    }

    /// After a cancel: hold the session only for what is still queued.
    private func updateHold() {
        sounds.releaseHold()
        let ends = queuedSounds.values.map(\.end) + queuedSpeech.values.map(\.date)
        if let last = ends.max(), last > .now { sounds.hold(until: last) }
    }
}
