import AVFAudio
import Foundation
import MediaPlayer
import Observation
import os

/// Plays a recorded overview. Playback goes on with the screen locked and can
/// be controlled from Control Center and headphones.
@MainActor
@Observable
final class AudioOverviewPlayer {
    static let rates: [Float] = [1, 1.25, 1.5, 2]
    static let skipInterval: Double = 15

    private(set) var isPlaying = false
    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    var rate: Float = 1 {
        didSet {
            player?.rate = rate
            publishNowPlaying()
        }
    }

    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var title = ""
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var commandTargets: [(MPRemoteCommand, Any)] = []

    func open(_ url: URL, title: String) throws {
        close()
        let player = try AVAudioPlayer(contentsOf: url)
        player.enableRate = true
        player.rate = rate
        player.prepareToPlay()
        self.player = player
        self.title = title
        duration = player.duration
    }

    func close() {
        guard player != nil else { return }
        pause()
        player = nil
        position = 0
        duration = 0
        for (command, target) in commandTargets { command.removeTarget(target) }
        commandTargets = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func toggle() {
        if isPlaying { pause() } else { play() }
    }

    func play() {
        guard let player, !isPlaying else { return }
        #if os(iOS)
            do {
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
                try AVAudioSession.sharedInstance().setActive(true)
            } catch {
                AppLog.voice.error("Audio session: \(error, privacy: .public)")
            }
        #endif
        if position >= duration - 0.05 { player.currentTime = 0 }
        player.rate = rate
        guard player.play() else { return }
        isPlaying = true
        listenToRemote()
        publishNowPlaying()
        clock?.cancel()
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let self else { return }
                self.tick()
            }
        }
    }

    func pause() {
        guard isPlaying else { return }
        player?.pause()
        stopped(at: player?.currentTime ?? position)
    }

    func seek(to time: Double) {
        guard let player else { return }
        player.currentTime = min(max(0, time), max(0, duration - 0.01))
        position = player.currentTime
        publishNowPlaying()
    }

    func skip(_ seconds: Double) { seek(to: position + seconds) }

    private func tick() {
        guard let player, isPlaying else { return }
        if player.isPlaying {
            position = player.currentTime
        } else {
            // The end, or the system took the sound away (a phone call).
            let ended = player.currentTime == 0
            stopped(at: ended ? duration : player.currentTime)
        }
    }

    private func stopped(at time: Double) {
        clock?.cancel()
        clock = nil
        isPlaying = false
        position = time
        publishNowPlaying()
        #if os(iOS)
            try? AVAudioSession.sharedInstance().setActive(
                false, options: .notifyOthersOnDeactivation)
        #endif
    }

    // MARK: - Control Center

    private func publishNowPlaying() {
        guard player != nil else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: String(localized: "Аудиообзор"),
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0,
        ]
        #if os(macOS)
            MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        #endif
    }

    private func listenToRemote() {
        guard commandTargets.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: Self.skipInterval)]
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: Self.skipInterval)]
        let actions: [(MPRemoteCommand, @MainActor @Sendable (AudioOverviewPlayer) -> Void)] = [
            (center.playCommand, { $0.play() }),
            (center.pauseCommand, { $0.pause() }),
            (center.togglePlayPauseCommand, { $0.toggle() }),
            (center.skipForwardCommand, { $0.skip(Self.skipInterval) }),
            (center.skipBackwardCommand, { $0.skip(-Self.skipInterval) }),
        ]
        commandTargets = actions.map { command, action in
            (command, Self.addTarget(to: command, player: self, action: action))
        }
    }

    /// The system does not promise the main thread for these callbacks.
    nonisolated private static func addTarget(
        to command: MPRemoteCommand, player: AudioOverviewPlayer,
        action: @escaping @MainActor @Sendable (AudioOverviewPlayer) -> Void
    ) -> Any {
        command.addTarget { [weak player] _ in
            Task { @MainActor in
                if let player { action(player) }
            }
            return .success
        }
    }
}
