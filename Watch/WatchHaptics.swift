import Foundation
import TimerKit
import WatchKit

/// Wrist taps for the watch's own runs while the app is active; otherwise the
/// notifications of `WatchAlerts` alert, so exactly one of the two is felt:
/// alerts due since the app became active are tapped here, earlier ones were
/// notified, and a finish that still rings then goes on ringing here.
/// Mirrored iPhone runs never reach it: it only sees the service's own items.
@MainActor
final class WatchHaptics: TimerSideEffects {
    /// Feedback for the user's own button presses.
    enum Tap {
        case start, pause, stop, addTime
        case lap(newBest: Bool)
    }

    /// The loop may sleep for 30 s, so ticks can be far apart: what counts is the
    /// age of an alert, and older ones are dropped.
    private static let maxAge: TimeInterval = 5
    private static let ringInterval: TimeInterval = 2

    private let service: TimerService
    /// When the app became active; nil while it is not.
    private var activeSince: Date?
    /// Run id → date up to which alerts were played.
    private var handledThrough: [UUID: Date] = [:]
    /// Timer id → the repeating finish haptic, for as long as the finish rings.
    private var rings: [UUID: Task<Void, Never>] = [:]

    init(service: TimerService) {
        self.service = service
    }

    /// The date from which alerts are tapped here; nil = the notifications alert.
    private var tapsSince: Date? {
        WKApplication.shared().applicationState == .active ? activeSince : nil
    }

    func tap(_ kind: Tap) {
        guard service.settings.hapticsEnabled else { return }
        let type: WKHapticType = switch kind {
        case .start: .start
        case .pause, .stop: .stop
        case .addTime: .click
        case .lap(let newBest): newBest ? .success : .start
        }
        WKInterfaceDevice.current().play(type)
    }

    /// Call before the runs are brought up to date, which finds the alerts notified meanwhile.
    func appBecameActive() {
        activeSince = .now
    }

    /// Call once the runs are up to date: goes on with the finishes nobody has reacted to.
    func resumeRinging() {
        for item in (try? service.startedItems()) ?? [] where rings[item.id] == nil {
            if let run = item.run { ring(timerID: item.id, run: run) }
        }
    }

    /// The app left the screen: the pending notifications ring from here on.
    func appResignedActive() {
        activeSince = nil
        for ring in rings.values { ring.cancel() }
        rings = [:]
    }

    /// Whether this alert is, or is about to be, tapped here, so its notification is not
    /// needed. Expects the runs to be up to date.
    func covers(_ alert: WatchAlerts.Delivered) -> Bool {
        guard let tapsSince, service.settings.hapticsEnabled,
              let run = service.item(id: alert.timerID)?.run, run.id == alert.runID,
              run.definition.alerts.haptics else { return false }
        if alert.repeatIndex > 0 { return rings[alert.timerID] != nil }
        return alert.date >= tapsSince && Date.now.timeIntervalSince(alert.date) <= Self.maxAge
    }

    // MARK: TimerSideEffects

    func timerDidChange(_ item: TimerItem, change: TimerChange, service: TimerService) {
        switch change {
        case .started, .paused, .stopped, .reset, .deleted, .timeAdded:
            rings.removeValue(forKey: item.id)?.cancel()
        case .resumed, .lapped, .finished, .edited:
            break
        }

        guard let run = item.run else { return }
        let now = Date.now
        switch change {
        case .started:
            handledThrough[run.id] = now
            // Started by a chain: in the future (after a delay; `tick` finds the start), or
            // while the app was away.
            guard let tapsSince, (tapsSince...max(tapsSince, now)).contains(run.clock.startedAt) else { return }
            // Feel the alert at offset 0 right away; without one, confirm the start.
            if let cue = strongestCue(of: AlertScheduler.crossed(for: run, from: nil, to: now), run: run) {
                play(cue)
            } else {
                tap(.start)
            }
        case .timeAdded, .resumed:
            handledThrough[run.id] = now
        case .edited:
            // Taken over from the iPhone, which alerted until now; or the device clock was
            // set, and dates noted before may lie in the future.
            handledThrough[run.id] = now
            activeSince = activeSince.map { min($0, now) }
        case .finished:
            handledThrough[run.id] = nil
            // A finish from before the app became active was alerted by its notification.
            guard let tapsSince, let endedAt = run.endedAt, endedAt >= tapsSince,
                  now.timeIntervalSince(endedAt) <= Self.maxAge,
                  let finish = run.timeline.finishOffset else { return }
            alert([ScheduledAlert(offset: finish, kind: .finish)], timerID: item.id, run: run)
        case .stopped, .reset, .deleted:
            handledThrough[run.id] = nil
        case .paused, .lapped:
            break
        }
    }

    func tick(_ items: [TimerItem], from: Date?, to: Date, service: TimerService) {
        for item in items {
            // Ended runs are `.finished`'s business.
            guard let run = item.run, !run.isEnded, !run.isPaused else { continue }
            let handled = handledThrough[run.id] ?? from
            handledThrough[run.id] = to
            guard let handled, let tapsSince else { continue }
            let lower = max(handled, tapsSince, to.addingTimeInterval(-Self.maxAge))
            // Before a delayed start every date counts as offset 0, whose alerts are not due yet.
            guard to > lower, to >= run.clock.startedAt else { continue }
            let starts = lower < run.clock.startedAt
            let alerts = AlertScheduler.crossed(for: run, from: starts ? nil : lower, to: to,
                                                ring: service.settings.ring(for: run.definition))
            // Like `.started`: a start without an alert of its own is confirmed.
            if !alert(alerts, timerID: item.id, run: run), starts { tap(.start) }
        }
    }

    // MARK: Playback

    private func strongestCue(of alerts: [ScheduledAlert], run: TimerRun) -> HapticCue? {
        HapticCue.strongest(of: alerts, run: run, enabled: service.settings.hapticsEnabled)
    }

    /// False if there was nothing to feel.
    @discardableResult
    private func alert(_ alerts: [ScheduledAlert], timerID: UUID, run: TimerRun) -> Bool {
        guard let cue = strongestCue(of: alerts, run: run) else { return false }
        play(cue)
        if cue == .finish { ring(timerID: timerID, run: run) }
        return true
    }

    /// Repeats the finish haptic for as long as `run`'s finish still rings, first after
    /// `ringInterval`. With no time left for a tap there is no ring, so that a last
    /// notification still shows.
    private func ring(timerID: UUID, run: TimerRun) {
        rings.removeValue(forKey: timerID)?.cancel()
        guard service.settings.hapticsEnabled, run.definition.alerts.haptics,
              let end = FinishRing.end(for: run, ring: service.settings.ring(for: run.definition), now: .now),
              end.timeIntervalSinceNow > Self.ringInterval else { return }
        rings[timerID] = Task { [weak self] in
            while end.timeIntervalSinceNow > Self.ringInterval {
                try? await Task.sleep(for: .seconds(Self.ringInterval))
                // Cancelled: the entry is gone, or another ring's.
                guard !Task.isCancelled, let self else { return }
                guard self.tapsSince != nil, self.service.settings.hapticsEnabled else {
                    self.rings[timerID] = nil
                    return
                }
                self.play(.finish)
            }
            // A last notification is due right at the end and may arrive a little later.
            try? await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow) + 1))
            guard !Task.isCancelled else { return }
            self?.rings[timerID] = nil
        }
    }

    private func play(_ cue: HapticCue) {
        let type: WKHapticType = switch cue {
        case .tick: .click
        case .go: .start
        case .work: .directionUp
        case .rest: .directionDown
        case .reminder: .retry
        case .finish: .notification
        case .overtime: .failure
        }
        WKInterfaceDevice.current().play(type)
    }
}
