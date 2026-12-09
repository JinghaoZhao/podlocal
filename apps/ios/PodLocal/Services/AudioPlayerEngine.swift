import AVFoundation
import Foundation
import MediaPlayer
import Observation

struct NowPlayingTrack: Equatable {
    let id: String
    let title: String
    let podcastTitle: String
    let artworkURL: String?
    let audioURL: URL
    let authHeaders: [String: String]
    let fallbackDuration: Double
}

@Observable
@MainActor
final class AudioPlayerEngine {
    static let speedOptions: [Float] = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5]

    var currentTrack: NowPlayingTrack?
    var isPlaying: Bool = false
    var isLoading: Bool = false
    var currentTime: Double = 0
    var duration: Double = 0
    var playbackRate: Float = 1.0
    var errorMessage: String?

    private var player: AVPlayer?
    private var timeObserverToken: Any?
    private var endObserver: NSObjectProtocol?
    private var lastSavedTick: Double = -10

    init() {
        configureRemoteCommands()
    }

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(max(currentTime / duration, 0), 1)
    }

    func play(track: NowPlayingTrack, seekTo: Double? = nil) {
        errorMessage = nil

        if currentTrack?.id == track.id, player != nil {
            if let seekTo {
                seek(to: seekTo)
            }
            resume()
            return
        }

        configureAudioSession()
        tearDownPlayer()

        currentTrack = track
        isLoading = true
        duration = track.fallbackDuration

        let asset: AVURLAsset
        if !track.authHeaders.isEmpty && !track.audioURL.isFileURL {
            asset = AVURLAsset(
                url: track.audioURL,
                options: ["AVURLAssetHTTPHeaderFieldsKey": track.authHeaders]
            )
        } else {
            asset = AVURLAsset(url: track.audioURL)
        }

        let item = AVPlayerItem(asset: asset)
        let newPlayer = AVPlayer(playerItem: item)
        newPlayer.automaticallyWaitsToMinimizeStalling = true
        player = newPlayer

        attachObservers(to: newPlayer, item: item)

        let savedPos = seekTo ?? SharedConfigStore.shared.savedPlaybackPosition(for: track.id)
        if savedPos > 1 {
            let cm = CMTime(seconds: savedPos, preferredTimescale: 600)
            newPlayer.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
            currentTime = savedPos
        } else {
            currentTime = 0
        }

        newPlayer.playImmediately(atRate: playbackRate)
        isPlaying = true
        isLoading = false
        updateNowPlayingInfo()
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            resume()
        }
    }

    func resume() {
        guard let player else { return }
        configureAudioSession()
        player.playImmediately(atRate: playbackRate)
        isPlaying = true
        updateNowPlayingInfo()
    }

    func pause() {
        player?.pause()
        isPlaying = false
        persistCurrentTime()
        updateNowPlayingInfo()
    }

    func seek(to seconds: Double) {
        guard let player else { return }
        let clamped: Double
        if duration > 0 {
            clamped = min(max(seconds, 0), duration)
        } else {
            clamped = max(seconds, 0)
        }
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = clamped
        persistCurrentTime()
        updateNowPlayingInfo()
    }

    func skip(by delta: Double) {
        seek(to: currentTime + delta)
    }

    func cyclePlaybackRate() {
        if let idx = Self.speedOptions.firstIndex(of: playbackRate) {
            let next = Self.speedOptions[(idx + 1) % Self.speedOptions.count]
            setPlaybackRate(next)
        } else {
            setPlaybackRate(1.0)
        }
    }

    func setPlaybackRate(_ rate: Float) {
        playbackRate = rate
        if isPlaying {
            player?.rate = rate
        }
        updateNowPlayingInfo()
    }

    func stop() {
        persistCurrentTime()
        tearDownPlayer()
        currentTrack = nil
        isPlaying = false
        currentTime = 0
        duration = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - Audio Session & Observers

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: [.allowAirPlay, .allowBluetoothA2DP])
            try session.setActive(true)
        } catch {
            errorMessage = "Audio session error: \(error.localizedDescription)"
        }
    }

    private func attachObservers(to player: AVPlayer, item: AVPlayerItem) {
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] cmTime in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let sec = cmTime.seconds
                if sec.isFinite && sec >= 0 {
                    self.currentTime = sec
                    if abs(sec - self.lastSavedTick) >= 5 {
                        self.lastSavedTick = sec
                        self.persistCurrentTime()
                    }
                }
                if let itemDur = self.player?.currentItem?.duration.seconds,
                   itemDur.isFinite && itemDur > 0 {
                    self.duration = itemDur
                }
                self.updateNowPlayingInfo()
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isPlaying = false
                self.updateNowPlayingInfo()
            }
        }
    }

    private func tearDownPlayer() {
        if let token = timeObserverToken, let player {
            player.removeTimeObserver(token)
        }
        timeObserverToken = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        player?.pause()
        player = nil
    }

    private func persistCurrentTime() {
        guard let trackID = currentTrack?.id else { return }
        SharedConfigStore.shared.savePlaybackPosition(currentTime, for: trackID)
    }

    // MARK: - Lock Screen & Control Center

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }

        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }

        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }

        center.skipBackwardCommand.isEnabled = true
        center.skipBackwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skip(by: -15) }
            return .success
        }

        center.skipForwardCommand.isEnabled = true
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skip(by: 15) }
            return .success
        }

        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            Task { @MainActor in self?.seek(to: posEvent.positionTime) }
            return .success
        }
    }

    private func updateNowPlayingInfo() {
        guard let track = currentTrack else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.podcastTitle,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(playbackRate) : 0.0
        ]
        if duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
