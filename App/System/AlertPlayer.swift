import AVFoundation
import Foundation
import TimerKit
import UIKit

/// In-app (foreground) alerts: haptics, the finish and ringing segment changes as timers
/// cross them. Every other sound and its speech is queued ahead of time by `SoundScheduler`.
@MainActor
final class AlertPlayer: TimerSideEffects {
    private enum Haptic: Int, Comparable {
        case light, tick, medium, point, success, warning
        static func < (lhs: Haptic, rhs: Haptic) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// Ticks further apart than this are a resume from suspension: skip the backlog.
    private static let maxGap: TimeInterval = 5

    private let alarms: AlarmScheduler
    private let sounds = SoundPlayer.shared
    private let synthesizer = AVSpeechSynthesizer()
    private let scheduler: SoundScheduler
    /// Run id → date up to which alerts were played.
    private var handledThrough: [UUID: Date] = [:]
    /// Runs whose finish was already played.
    private var finishedRuns: Set<UUID> = []

    init(alarms: AlarmScheduler) {
        self.alarms = alarms
        scheduler = SoundScheduler(alarms: alarms, synthesizer: synthesizer)
        sounds.isBusy = { [weak self] in self?.synthesizer.isSpeaking ?? false }
    }

    func timerDidChange(_ item: TimerItem, change: TimerChange, service: TimerService) {
        switch change {
        case .started, .paused, .stopped, .reset, .deleted, .timeAdded, .edited:
            scheduler.cancel(timerID: item.id)
        case .resumed, .lapped, .finished:
            break
        }
        // Before the run check: a reset timer has no run.
        switch change {
        case .started, .paused, .stopped, .reset, .deleted, .timeAdded:
            RingCenter.shared.stop(timerID: item.id)
        case .resumed, .lapped, .finished, .edited:
            break
        }
        switch change {
        case .stopped, .reset, .deleted:
            sounds.stop()
            synthesizer.stopSpeaking(at: .immediate)
        default:
            break
        }
        scheduler.plan(service.activeItems(), settings: service.settings, started: change == .started ? item.id : nil)

        guard let run = item.run else { return }
        switch change {
        case .started:
            // Feel the alerts at offset 0 (first count-in tick or start) right away.
            let now = Date.now
            play(AlertScheduler.crossed(for: run, from: nil, to: now), item: item, run: run, service: service)
            handledThrough[run.id] = now
        case .finished:
            RingCenter.shared.stopSegmentRing(timerID: item.id)
            // Late finishes (found when returning from the background) stay silent.
            if let endedAt = run.endedAt, Date.now.timeIntervalSince(endedAt) <= Self.maxGap {
                playFinish(item: item, run: run, service: service)
            }
            handledThrough[run.id] = nil
        case .stopped, .reset, .deleted:
            handledThrough[run.id] = nil
        case .timeAdded:
            // Same run, new zero: its finish has to sound again.
            finishedRuns.remove(run.id)
        case .paused, .resumed, .lapped, .edited:
            break
        }
    }

    func tick(_ items: [TimerItem], from: Date?, to: Date, service: TimerService) {
        scheduler.tick(items, settings: service.settings)
        guard let from else { return }
        for item in items {
            guard let run = item.run, !run.isPaused else { continue }
            let lower = max(handledThrough[run.id] ?? from, from)
            handledThrough[run.id] = to
            guard to > lower, to.timeIntervalSince(lower) <= Self.maxGap else { continue }
            let since: Date? = lower < run.clock.startedAt ? nil : lower
            let alerts = AlertScheduler.crossed(for: run, from: since, to: to,
                                                ring: service.settings.ring(for: run.definition))
            if !alerts.isEmpty { play(alerts, item: item, run: run, service: service) }
        }
    }

    // MARK: Playback

    private func play(_ alerts: [ScheduledAlert], item: TimerItem, run: TimerRun, service: TimerService) {
        let settings = service.settings
        let definition = run.definition
        let countIn = run.countIn
        let haptics = settings.hapticsEnabled && definition.alerts.haptics

        var haptic: Haptic?
        func feel(_ kind: Haptic) {
            haptic = max(haptic ?? kind, kind)
        }

        for alert in alerts {
            switch alert.kind {
            case .countIn, .start:
                if countIn.haptic, settings.hapticsEnabled { feel(alert.kind == .start ? .medium : .light) }
            case .segment:
                ringSegment(alert, item: item, run: run, settings: settings)
                if haptics { feel(.medium) }
            case .halfway, .interval, .remaining:
                if haptics { feel(.light) }
            case .finalCount:
                if haptics { feel(.tick) }
            case .cuePoint:
                if haptics { feel(.point) }
            case .finish:
                // Cut off earlier announcements so they don't run into the alarm.
                synthesizer.stopSpeaking(at: .immediate)
                guard finishedRuns.insert(run.id).inserted else { continue }
                RingCenter.shared.stopSegmentRing(timerID: item.id)
                ring(item: item, run: run, settings: settings)
                if haptics { feel(.success) }
            case .overtime:
                if haptics { feel(.warning) }
            }
        }

        if let haptic { perform(haptic) }
    }

    /// A program's segment change, when its ring settings ring those.
    private func ringSegment(_ alert: ScheduledAlert, item: TimerItem, run: TimerRun, settings: AppSettings) {
        let ring = settings.ring(for: run.definition)
        // Not after the finish: a change found in the same tick must not cut off its ring.
        guard let duration = ring.segmentRing, alert.isSegmentChange(in: run),
              !run.isEnded, !finishedRuns.contains(run.id),
              UIApplication.shared.applicationState != .background else { return }
        RingCenter.shared.ringSegment(timerID: item.id, sound: AlertCue.sound(for: alert, run: run),
                                      duration: duration, settings: ring)
    }

    /// The finish: rung by the app when it can take over from the system alarm.
    private func ring(item: TimerItem, run: TimerRun, settings: AppSettings) {
        let definition = run.definition
        let ring = settings.ring(for: definition)
        var soundTime = sounds.duration(of: definition.sound)
        if UIApplication.shared.applicationState == .active, alarms.takeOverRing(for: item.id) {
            let overcount = run.timeline.overcount
            RingCenter.shared.start(
                RingCenter.Ringing(id: item.id, name: definition.name, colorHex: definition.colorHex,
                                   symbol: definition.symbol, startedAt: .now, isOvertime: overcount),
                sound: definition.sound, duration: overcount ? ring.overtimeRing : ring.ring, settings: ring)
            if ring.vibrationOnly { soundTime = 0 }
        } else {
            // A scheduled AlarmKit alarm rings by itself; don't double it.
            // Also not over a ring the app already took over (from the alarm or on activation).
            guard !alarms.hasSystemAlarm(for: item.id), !RingCenter.shared.ringing.contains(where: { $0.id == item.id }) else { return }
            sounds.play(definition.sound)
            // Never talk over an alarm.
            guard !alarms.isAlarmRinging else { return }
        }
        guard settings.speakAnnouncements, definition.alerts.speak else { return }
        // Start speaking only after the alarm sound has played once.
        say(String(localized: "\(definition.name): time's up"), delay: soundTime + 0.15)
    }

    private func playFinish(item: TimerItem, run: TimerRun, service: TimerService) {
        guard let finish = run.timeline.finishOffset else { return }
        play([ScheduledAlert(offset: finish, kind: .finish)], item: item, run: run, service: service)
    }

    private func perform(_ haptic: Haptic) {
        switch haptic {
        case .light: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .medium: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .tick: UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        case .point:
            // A double tap, unlike any other cue.
            let generator = UIImpactFeedbackGenerator(style: .heavy)
            generator.impactOccurred()
            Task {
                try? await Task.sleep(for: .milliseconds(150))
                generator.impactOccurred()
            }
        case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .warning: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }

    private func say(_ phrase: String, delay: TimeInterval) {
        sounds.activateSession()
        let utterance = AVSpeechUtterance(string: phrase)
        utterance.preUtteranceDelay = delay
        synthesizer.speak(utterance)
    }
}
