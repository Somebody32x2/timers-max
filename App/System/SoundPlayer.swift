import AVFoundation
import Foundation

/// Plays the bundled alert sounds (`App/Sounds/<name>.wav`) in the foreground.
/// Owns the audio session: `.playback` mixed with (and ducking) other audio,
/// active only while something plays, speaks, rings or is queued (`hold`).
@MainActor
final class SoundPlayer {
    static let shared = SoundPlayer()

    /// Extra activity that keeps the audio session alive (e.g. speech in progress).
    var isBusy: (@MainActor () -> Bool)?
    /// Set by `RingCenter`: a finished timer is ringing.
    var isRinging: (@MainActor () -> Bool)?

    private var players: [String: AVAudioPlayer] = [:]
    private var idleWatch: Task<Void, Never>?
    private var isSessionActive = false
    private var heldUntil = Date.distantPast

    private init() {}

    /// Sets the session category; call once at launch.
    func configureSession() {
        // `.playback` on purpose: timers are heard with the silent switch on.
        // Other audio keeps playing, ducked only while the session is active.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers, .duckOthers])
    }

    /// Plays `sound` from the start (restarting it if it is already playing). "none" is silent.
    func play(_ sound: String) {
        guard sound != "none", let player = player(for: sound) else { return }
        activateSession()
        player.currentTime = 0
        player.play()
    }

    /// Length of `sound` in seconds (0 when silent).
    func duration(of sound: String) -> TimeInterval {
        sound == "none" ? 0 : player(for: sound)?.duration ?? 0
    }

    /// Stops every sound immediately.
    func stop() {
        for player in players.values where player.isPlaying { player.stop() }
        deactivateIfIdle()
    }

    /// Keeps the session active at least until `date`, so sounds queued on the audio
    /// clock play without the session going down and up between them.
    func hold(until date: Date) {
        heldUntil = max(heldUntil, date)
        activateSession()
    }

    /// Drops the hold, after queued sounds were cancelled.
    func releaseHold() {
        heldUntil = .distantPast
    }

    /// The system deactivated the session: activate it again on the next sound.
    func sessionWasInterrupted() {
        isSessionActive = false
    }

    /// Activates the session (ducking other audio) until sounds and speech finish.
    func activateSession() {
        if !isSessionActive {
            isSessionActive = (try? AVAudioSession.sharedInstance().setActive(true)) != nil
        }
        watchForIdle()
    }

    private func player(for sound: String) -> AVAudioPlayer? {
        if let player = players[sound] { return player }
        let player = makePlayer(for: sound)
        players[sound] = player
        return player
    }

    /// A new, prepared player of its own for `sound`.
    func makePlayer(for sound: String) -> AVAudioPlayer? {
        guard let url = Bundle.main.url(forResource: sound, withExtension: "wav"),
              let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
        player.prepareToPlay()
        return player
    }

    private var isIdle: Bool {
        heldUntil <= .now && !players.values.contains { $0.isPlaying }
            && !(isBusy?() ?? false) && !(isRinging?() ?? false)
    }

    /// Releases the session (un-ducking other audio) once nothing plays, speaks or is held.
    private func watchForIdle() {
        guard idleWatch == nil else { return }
        idleWatch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self else { return }
                if self.isIdle {
                    self.idleWatch = nil
                    self.deactivateIfIdle()
                    return
                }
            }
        }
    }

    private func deactivateIfIdle() {
        guard isSessionActive, isIdle else { return }
        idleWatch?.cancel()
        idleWatch = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        isSessionActive = false
    }
}
