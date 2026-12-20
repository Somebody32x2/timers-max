import AVFoundation
import Foundation
import TimerKit
import UIKit

/// Texts and sounds for scheduled alerts, shared by in-app playback and notifications.
enum AlertCue {
    /// Count-in ticks and "Go".
    static let tickSound = "beep"
    /// Halfway, every-N and time-left reminders.
    static let reminderSound = "pulse"

    /// Localized announcement / notification body for `alert`.
    static func text(for alert: ScheduledAlert) -> String {
        switch alert.kind {
        case .countIn(let n): n.formatted()
        case .start: String(localized: "Go")
        case .segment(let name, _): name
        case .halfway: String(localized: "Halfway")
        case .interval(let elapsed): String(localized: "\(spoken(elapsed)) elapsed")
        case .remaining(let remaining): String(localized: "\(spoken(remaining)) left")
        case .finish: String(localized: "Time's up")
        case .overtime(let over): String(localized: "\(spoken(over)) over")
        }
    }

    /// The bundled sound for `alert` in `run` ("none" = silent).
    static func sound(for alert: ScheduledAlert, run: TimerRun) -> String {
        switch alert.kind {
        case .countIn, .start:
            tickSound
        case .segment(_, let index):
            run.timeline.segments.first { $0.index == index }?.segment.sound ?? run.definition.sound
        case .halfway, .interval, .remaining:
            reminderSound
        case .finish, .overtime:
            run.definition.sound
        }
    }

    /// "1 minute 30 seconds", localized.
    static func spoken(_ seconds: TimeInterval) -> String {
        Duration.seconds(Int(max(0, seconds).rounded()))
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }
}

/// In-app (foreground) sounds, haptics and speech for crossed alerts: count-in
/// ticks, "Go", segment changes, reminders, finish and overtime.
@MainActor
final class AlertPlayer: TimerSideEffects {
    private enum Haptic: Int, Comparable {
        case light, medium, success, warning
        static func < (lhs: Haptic, rhs: Haptic) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// Ticks further apart than this are a resume from suspension: skip the backlog.
    private static let maxGap: TimeInterval = 5

    private let alarms: AlarmScheduler
    private let sounds = SoundPlayer.shared
    private let synthesizer = AVSpeechSynthesizer()
    /// Run id → date up to which alerts were played.
    private var handledThrough: [UUID: Date] = [:]
    /// Runs whose finish was already played.
    private var finishedRuns: Set<UUID> = []

    init(alarms: AlarmScheduler) {
        self.alarms = alarms
        sounds.isBusy = { [weak self] in self?.synthesizer.isSpeaking ?? false }
    }

    func timerDidChange(_ item: TimerItem, change: TimerChange, service: TimerService) {
        guard let run = item.run else { return }
        switch change {
        case .started:
            // Play the alerts at offset 0 (first count-in tick or start) right away.
            let now = Date.now
            play(AlertScheduler.crossed(for: run, from: nil, to: now), item: item, run: run, service: service)
            handledThrough[run.id] = now
        case .finished:
            // Late finishes (found when returning from the background) stay silent.
            if let endedAt = run.endedAt, Date.now.timeIntervalSince(endedAt) <= Self.maxGap {
                playFinish(item: item, run: run, service: service)
            }
            handledThrough[run.id] = nil
        case .stopped, .reset, .deleted:
            sounds.stop()
            synthesizer.stopSpeaking(at: .immediate)
            handledThrough[run.id] = nil
        case .paused, .resumed, .timeAdded, .lapped, .edited:
            break
        }
    }

    func tick(_ items: [TimerItem], from: Date?, to: Date, service: TimerService) {
        guard let from else { return }
        for item in items {
            guard let run = item.run, !run.isPaused else { continue }
            let lower = max(handledThrough[run.id] ?? from, from)
            handledThrough[run.id] = to
            guard to > lower, to.timeIntervalSince(lower) <= Self.maxGap else { continue }
            let since: Date? = lower < run.clock.startedAt ? nil : lower
            let alerts = AlertScheduler.crossed(for: run, from: since, to: to)
            if !alerts.isEmpty { play(alerts, item: item, run: run, service: service) }
        }
    }

    // MARK: Playback

    private func play(_ alerts: [ScheduledAlert], item: TimerItem, run: TimerRun, service: TimerService) {
        let settings = service.settings
        let definition = run.definition
        let countIn = run.countIn
        let speak = settings.speakAnnouncements && definition.alerts.speak
        let haptics = settings.hapticsEnabled && definition.alerts.haptics

        var sound: (name: String, rank: Int)?
        var haptic: Haptic?
        var phrases: [String] = []
        func cue(_ name: String, rank: Int) {
            if rank >= (sound?.rank ?? 0) { sound = (name, rank) }
        }
        func feel(_ kind: Haptic) {
            haptic = max(haptic ?? kind, kind)
        }

        for alert in alerts {
            switch alert.kind {
            case .countIn, .start:
                if countIn.sound { cue(AlertCue.sound(for: alert, run: run), rank: 1) }
                if countIn.haptic, settings.hapticsEnabled { feel(alert.kind == .start ? .medium : .light) }
                if countIn.spoken, settings.speakAnnouncements { phrases.append(AlertCue.text(for: alert)) }
            case .segment:
                cue(AlertCue.sound(for: alert, run: run), rank: 2)
                if haptics { feel(.medium) }
                if speak { phrases.append(AlertCue.text(for: alert)) }
            case .halfway, .interval, .remaining:
                cue(AlertCue.sound(for: alert, run: run), rank: 2)
                if haptics { feel(.light) }
                if speak { phrases.append(AlertCue.text(for: alert)) }
            case .finish:
                guard finishedRuns.insert(run.id).inserted else { continue }
                // A scheduled AlarmKit alarm rings by itself; don't double it.
                if !alarms.hasSystemAlarm(for: item.id) {
                    cue(AlertCue.sound(for: alert, run: run), rank: 3)
                    if speak { phrases.append(String(localized: "\(definition.name): time's up")) }
                }
                if haptics { feel(.success) }
            case .overtime:
                cue(AlertCue.sound(for: alert, run: run), rank: 3)
                if haptics { feel(.warning) }
                if speak { phrases.append("\(definition.name): \(AlertCue.text(for: alert))") }
            }
        }

        if let sound { sounds.play(sound.name) }
        if let haptic { perform(haptic) }
        say(phrases, afterSound: sound != nil)
    }

    private func playFinish(item: TimerItem, run: TimerRun, service: TimerService) {
        guard let finish = run.timeline.finishOffset else { return }
        play([ScheduledAlert(offset: finish, kind: .finish)], item: item, run: run, service: service)
    }

    private func perform(_ haptic: Haptic) {
        switch haptic {
        case .light: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .medium: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .warning: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }

    private func say(_ phrases: [String], afterSound: Bool) {
        guard !phrases.isEmpty else { return }
        sounds.activateSession()
        for (index, phrase) in phrases.enumerated() {
            let utterance = AVSpeechUtterance(string: phrase)
            if index == 0, afterSound { utterance.preUtteranceDelay = 0.15 }
            synthesizer.speak(utterance)
        }
    }
}
