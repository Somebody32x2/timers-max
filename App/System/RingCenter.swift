import AVFoundation
import Foundation
import Observation
import TimerKit
import UIKit

/// Rings finished timers while the app is open: the finish sound (or vibration)
/// for the chosen time. The UI shows `ringing` and stops it here.
/// Also rings a program's segment changes, which have no banner.
@MainActor
@Observable
final class RingCenter {
    static let shared = RingCenter()

    struct Ringing: Identifiable, Hashable {
        /// Timer id.
        let id: UUID
        var name: String
        var colorHex: String
        var symbol: String
        var startedAt: Date
        var isOvertime: Bool
    }

    private(set) var ringing: [Ringing] = []

    private static let risingStart: Float = 0.2
    private static let risingTime: TimeInterval = 10
    private static let vibrationPeriod: TimeInterval = 1.5
    private static let longestSegmentRing: TimeInterval = 30

    @ObservationIgnored private let sounds = SoundPlayer.shared
    @ObservationIgnored private var players: [UUID: AVAudioPlayer] = [:]
    /// Ends a ring after its time, or repeats the vibration.
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]

    private init() {
        sounds.isRinging = { [weak self] in self?.players.values.contains { $0.isPlaying } ?? false }
    }

    /// Rings a finish: `sound` ("none" = silent) for `duration`, replacing any ring of the same timer.
    func start(_ ringing: Ringing, sound: String, duration: RingDuration, settings: RingSettings) {
        stop(timerID: ringing.id)
        self.ringing.append(ringing)
        play(ringing.id, sound: sound, duration: duration, settings: settings)
    }

    /// Rings a segment change of a running program, replacing the previous segment's ring.
    /// It stays out of `ringing`: there is nothing for the user to dismiss.
    func ringSegment(timerID id: UUID, sound: String, duration: RingDuration, settings: RingSettings) {
        stop(timerID: id)
        // The program keeps running and has no stop button for a segment, so "until
        // stopped" is capped (the next segment change or the finish ends it sooner).
        let duration = duration == .untilStopped ? .seconds(Self.longestSegmentRing) : duration
        play(id, sound: sound, duration: duration, settings: settings)
    }

    private func play(_ id: UUID, sound: String, duration: RingDuration, settings: RingSettings) {
        if settings.vibrationOnly {
            vibrate(id, duration: duration)
            return
        }
        var length = duration.length
        if sound != "none", let player = sounds.makePlayer(for: sound) {
            if duration == .once {
                length = player.duration
            } else {
                player.numberOfLoops = -1
            }
            if settings.risingVolume { player.volume = Self.risingStart }
            players[id] = player
            sounds.activateSession()
            player.play()
            if settings.risingVolume { player.setVolume(1, fadeDuration: Self.risingTime) }
        } else if duration == .once {
            length = 0
        }
        guard let length else { return }
        tasks[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(length))
            guard !Task.isCancelled else { return }
            self?.stop(timerID: id)
        }
    }

    func stop(timerID: UUID) {
        tasks.removeValue(forKey: timerID)?.cancel()
        players.removeValue(forKey: timerID)?.stop()
        ringing.removeAll { $0.id == timerID }
    }

    /// Ends a segment ring of the timer; a ringing finish is left alone.
    func stopSegmentRing(timerID: UUID) {
        guard !ringing.contains(where: { $0.id == timerID }) else { return }
        stop(timerID: timerID)
    }

    /// Finishes and segment rings.
    func stopAll() {
        for id in Set(ringing.map(\.id)).union(players.keys).union(tasks.keys) { stop(timerID: id) }
    }

    private func vibrate(_ id: UUID, duration: RingDuration) {
        let end: Date? = switch duration {
        case .once: .now
        case .seconds(let s): .now.addingTimeInterval(s)
        case .untilStopped: nil
        }
        tasks[id] = Task { [weak self] in
            let generator = UINotificationFeedbackGenerator()
            repeat {
                generator.notificationOccurred(.warning)
                try? await Task.sleep(for: .seconds(Self.vibrationPeriod))
                guard !Task.isCancelled else { return }
            } while end.map { Date.now < $0 } ?? true
            self?.stop(timerID: id)
        }
    }
}
