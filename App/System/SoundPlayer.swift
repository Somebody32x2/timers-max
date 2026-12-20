import AVFoundation
import Foundation

/// Plays the bundled alert sounds (`App/Sounds/<name>.wav`) in the foreground.
/// Owns the audio session: `.playback` mixed with (and ducking) other audio,
/// active only while something plays or speaks.
@MainActor
final class SoundPlayer {
    static let shared = SoundPlayer()

    /// Extra activity that keeps the audio session alive (e.g. speech in progress).
    var isBusy: (@MainActor () -> Bool)?

    private var players: [String: AVAudioPlayer] = [:]
    private var idleWatch: Task<Void, Never>?
    private var isSessionActive = false

    private init() {}

    /// Sets the session category; call once at launch.
    func configureSession() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers, .duckOthers])
    }

    /// Plays `sound` from the start (restarting it if it is already playing). "none" is silent.
    func play(_ sound: String) {
        guard sound != "none", let player = player(for: sound) else { return }
        activateSession()
        player.currentTime = 0
        player.play()
    }

    /// Stops every sound immediately.
    func stop() {
        for player in players.values where player.isPlaying { player.stop() }
        deactivateIfIdle()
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
        guard let url = Bundle.main.url(forResource: sound, withExtension: "wav"),
              let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
        player.prepareToPlay()
        players[sound] = player
        return player
    }

    private var isIdle: Bool {
        !players.values.contains { $0.isPlaying } && !(isBusy?() ?? false)
    }

    /// Releases the session (un-ducking other audio) once nothing plays or speaks.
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
