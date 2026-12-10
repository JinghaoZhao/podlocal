import AVFoundation
import Foundation
import MediaPlayer
import Observation
#if canImport(UIKit)
import UIKit
#endif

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
    enum SilenceTrimLevel: String, CaseIterable, Identifiable {
        case off = "off"
        case mild = "mild"
        case strong = "strong"

        var id: String { rawValue }

        var displayLabel: String {
            switch self {
            case .off: return "Off"
            case .mild: return "Mild"
            case .strong: return "Strong"
            }
        }

        var rateMultiplier: Float {
            switch self {
            case .off: return 1.0
            case .mild: return 1.06
            case .strong: return 1.13
            }
        }
    }

    static let speedOptions: [Float] = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5]

    var currentTrack: NowPlayingTrack?
    var isPlaying: Bool = false
    var isLoading: Bool = false
    var isBuffering: Bool = false
    var currentTime: Double = 0
    var duration: Double = 0
    var playbackRate: Float
    var skipBackwardSeconds: Double
    var skipForwardSeconds: Double
    var errorMessage: String?

    // Sleep Timer state
    var sleepTimerRemaining: TimeInterval?
    var sleepAtEndOfEpisode: Bool = false

    // v1.3 Sponsor Auto-Skip, Shadowing A-B Loop, Voice Boost & Smart Silence Trim
    var activeSponsorSegments: [SponsorSegment] = []
    var autoSkipSponsorsEnabled: Bool
    var loopRange: (start: Double, end: Double)? = nil
    var voiceBoostEnabled: Bool
    var silenceTrimLevel: SilenceTrimLevel
    var totalTimeSavedByTrimSeconds: Double

    // Queue, Progress, Sponsor & Lock Screen Callbacks (wired by AppState)
    @ObservationIgnored var onPlaybackDidFinish: ((_ episodeID: String, _ stoppedBySleepTimer: Bool) -> Void)?
    @ObservationIgnored var onProgressUpdate: ((_ episodeID: String, _ currentTime: Double, _ duration: Double) -> Void)?
    @ObservationIgnored var onNextTrackCommand: (() -> Void)?
    @ObservationIgnored var onSponsorSkipped: ((_ segment: SponsorSegment, _ previousTime: Double) -> Void)?

    @ObservationIgnored private var skippedSponsorIDs: Set<String> = []
    @ObservationIgnored private var lastObservedTime: Double = 0
    @ObservationIgnored private var lastSavedTrimTotal: Double = 0

    @ObservationIgnored nonisolated(unsafe) private var player: AVPlayer?
    @ObservationIgnored nonisolated(unsafe) private var timeObserverToken: Any?
    @ObservationIgnored nonisolated(unsafe) private var endObserver: NSObjectProtocol?
    @ObservationIgnored nonisolated(unsafe) private var interruptionObserver: NSObjectProtocol?
    @ObservationIgnored nonisolated(unsafe) private var routeChangeObserver: NSObjectProtocol?
    @ObservationIgnored nonisolated(unsafe) private var itemStatusObservation: NSKeyValueObservation?
    @ObservationIgnored nonisolated(unsafe) private var timeControlObservation: NSKeyValueObservation?
    @ObservationIgnored nonisolated(unsafe) private var bufferingDebounceTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var sleepTimerTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var artworkLoadTask: Task<Void, Never>?
    private var lastSavedTick: Double = -10
    private var wasPlayingBeforeInterruption = false

    #if canImport(UIKit)
    private var artworkCache: [String: UIImage] = [:]
    private var currentNowPlayingArtwork: MPMediaItemArtwork?
    private var currentArtworkURLString: String?
    #endif

    init() {
        let config = SharedConfigStore.shared
        self.playbackRate = config.defaultPlaybackRate
        self.skipBackwardSeconds = config.skipBackwardSeconds
        self.skipForwardSeconds = config.skipForwardSeconds
        self.autoSkipSponsorsEnabled = config.autoSkipSponsors
        self.voiceBoostEnabled = config.voiceBoostEnabled
        self.silenceTrimLevel = SilenceTrimLevel(rawValue: config.silenceTrimLevel) ?? .off
        self.totalTimeSavedByTrimSeconds = config.totalTimeSavedByTrimSeconds
        self.lastSavedTrimTotal = config.totalTimeSavedByTrimSeconds
        configureRemoteCommands()
        configureAudioSessionNotifications()
    }

    deinit {
        sleepTimerTask?.cancel()
        bufferingDebounceTask?.cancel()
        artworkLoadTask?.cancel()
        itemStatusObservation?.invalidate()
        timeControlObservation?.invalidate()
        if let token = timeObserverToken, let player {
            player.removeTimeObserver(token)
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
        }
        if let routeChangeObserver {
            NotificationCenter.default.removeObserver(routeChangeObserver)
        }
    }

    // MARK: - Computed Properties

    var progress: Double {
        guard duration.isFinite, duration > 0, currentTime.isFinite else { return 0 }
        return min(max(currentTime / duration, 0), 1)
    }

    var remainingTime: Double {
        guard duration.isFinite, duration > 0, currentTime.isFinite else { return 0 }
        return max(duration - currentTime, 0)
    }

    var isSleepTimerActive: Bool {
        sleepTimerRemaining != nil || sleepAtEndOfEpisode
    }

    var formattedSleepTimerRemaining: String? {
        if sleepAtEndOfEpisode {
            return "End"
        }
        guard let remaining = sleepTimerRemaining, remaining > 0 else { return nil }
        return TimeFormatting.formatSeconds(remaining)
    }

    var isLoopingTurn: Bool {
        loopRange != nil
    }

    /// Effective rate applying Smart Silence Trim compression on top of base speed.
    var effectivePlaybackRate: Float {
        min(max(playbackRate * silenceTrimLevel.rateMultiplier, 0.5), 3.0)
    }

    var formattedTimeSavedByTrim: String {
        let total = Int(max(0, totalTimeSavedByTrimSeconds).rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return "\(h)h \(m)m"
        }
        return String(format: "%dm %02ds", m, s)
    }

    // MARK: - Playback Control

    func play(track: NowPlayingTrack, seekTo: Double? = nil) {
        errorMessage = nil
        refreshSkipIntervals()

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
        isBuffering = !track.audioURL.isFileURL
        duration = (track.fallbackDuration.isFinite && track.fallbackDuration > 0) ? track.fallbackDuration : 0
        lastSavedTick = -10
        lastObservedTime = 0
        skippedSponsorIDs.removeAll()
        loopRange = nil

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
        applyVoiceBoostToItem(item)
        let newPlayer = AVPlayer(playerItem: item)
        newPlayer.automaticallyWaitsToMinimizeStalling = true
        newPlayer.defaultRate = effectivePlaybackRate
        player = newPlayer

        attachObservers(to: newPlayer, item: item)

        let rawSavedPos = seekTo ?? SharedConfigStore.shared.savedPlaybackPosition(for: track.id)
        let isNearEnd = duration > 5 && rawSavedPos >= duration - 2.0
        let initialPos = (rawSavedPos.isFinite && rawSavedPos > 1 && !isNearEnd) ? rawSavedPos : 0

        if initialPos > 0 {
            let cm = CMTime(seconds: initialPos, preferredTimescale: 600)
            newPlayer.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
            currentTime = initialPos
        } else {
            currentTime = 0
        }

        newPlayer.play()
        isPlaying = true
        loadLockScreenArtwork(for: track.artworkURL)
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
        errorMessage = nil
        configureAudioSession()

        // If episode reached the end, cleanly restart from 00:00
        if duration.isFinite, duration > 1, currentTime >= duration - 0.75 {
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            currentTime = 0
        }

        player.defaultRate = effectivePlaybackRate
        player.play()
        isPlaying = true
        updateNowPlayingInfo()
    }

    func pause() {
        player?.pause()
        isPlaying = false
        isLoading = false
        bufferingDebounceTask?.cancel()
        isBuffering = false
        persistCurrentTime()
        updateNowPlayingInfo()
    }

    func seek(to seconds: Double) {
        guard let player, seconds.isFinite else { return }
        let clamped: Double
        if duration.isFinite && duration > 0 {
            if seconds >= duration - 0.15 && duration > 1 {
                clamped = max(0, duration - 0.5)
            } else {
                clamped = min(max(seconds, 0), duration)
            }
        } else {
            clamped = max(seconds, 0)
        }
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = clamped
        if currentTrack?.audioURL.isFileURL == true {
            bufferingDebounceTask?.cancel()
            isBuffering = false
            isLoading = false
        }
        persistCurrentTime()
        updateNowPlayingInfo()
    }

    func skip(by delta: Double) {
        seek(to: currentTime + delta)
    }

    func skipBackward() {
        let interval = SharedConfigStore.shared.skipBackwardSeconds
        if skipBackwardSeconds != interval {
            skipBackwardSeconds = interval
            updateRemoteSkipIntervals()
        }
        skip(by: -interval)
    }

    func skipForward() {
        let interval = SharedConfigStore.shared.skipForwardSeconds
        if skipForwardSeconds != interval {
            skipForwardSeconds = interval
            updateRemoteSkipIntervals()
        }
        skip(by: interval)
    }

    func refreshSkipIntervals() {
        skipBackwardSeconds = SharedConfigStore.shared.skipBackwardSeconds
        skipForwardSeconds = SharedConfigStore.shared.skipForwardSeconds
        updateRemoteSkipIntervals()
    }

    func setSkipBackwardSeconds(_ seconds: Double) {
        let clamped = max(5, min(90, seconds))
        SharedConfigStore.shared.skipBackwardSeconds = clamped
        skipBackwardSeconds = clamped
        updateRemoteSkipIntervals()
    }

    func setSkipForwardSeconds(_ seconds: Double) {
        let clamped = max(5, min(90, seconds))
        SharedConfigStore.shared.skipForwardSeconds = clamped
        skipForwardSeconds = clamped
        updateRemoteSkipIntervals()
    }

    func cyclePlaybackRate() {
        if let idx = Self.speedOptions.firstIndex(where: { abs($0 - playbackRate) < 0.01 }) {
            let next = Self.speedOptions[(idx + 1) % Self.speedOptions.count]
            setPlaybackRate(next, persistAsDefault: true)
        } else {
            setPlaybackRate(1.0, persistAsDefault: true)
        }
    }

    func setPlaybackRate(_ rate: Float, persistAsDefault: Bool = false) {
        let clamped = min(max(rate, 0.5), 3.0)
        let rounded = (clamped * 20).rounded() / 20
        playbackRate = rounded
        if persistAsDefault {
            SharedConfigStore.shared.defaultPlaybackRate = rounded
        }
        player?.defaultRate = effectivePlaybackRate
        if isPlaying && player?.timeControlStatus == .playing {
            player?.rate = effectivePlaybackRate
        }
        updateNowPlayingInfo()
    }

    // MARK: - v1.3 Audio Enhancements, Sponsor Auto-Skip & A-B Loop

    func setVoiceBoostEnabled(_ enabled: Bool) {
        voiceBoostEnabled = enabled
        SharedConfigStore.shared.voiceBoostEnabled = enabled
        if let item = player?.currentItem {
            applyVoiceBoostToItem(item)
        }
        configureAudioSession()
    }

    func setSilenceTrimLevel(_ level: SilenceTrimLevel) {
        silenceTrimLevel = level
        SharedConfigStore.shared.silenceTrimLevel = level.rawValue
        let targetRate = effectivePlaybackRate
        player?.defaultRate = targetRate
        if isPlaying && player?.timeControlStatus == .playing {
            player?.rate = targetRate
        }
        updateNowPlayingInfo()
    }

    func configureSponsors(_ segments: [SponsorSegment], podcastTitle: String) {
        activeSponsorSegments = segments
        let cfg = SharedConfigStore.shared
        autoSkipSponsorsEnabled = cfg.autoSkipSponsors && !cfg.isSponsorSkipDisabled(forPodcast: podcastTitle)
    }

    func refreshSponsorSkipSetting(forPodcast podcastTitle: String) {
        let cfg = SharedConfigStore.shared
        autoSkipSponsorsEnabled = cfg.autoSkipSponsors && !cfg.isSponsorSkipDisabled(forPodcast: podcastTitle)
    }

    func undoSponsorSkip(to previousTime: Double, keepSkippedID: String? = nil) {
        if let keepSkippedID {
            skippedSponsorIDs.insert(keepSkippedID)
        }
        seek(to: previousTime)
    }

    func clearLoopRange() {
        loopRange = nil
    }

    private func applyVoiceBoostToItem(_ item: AVPlayerItem) {
        // Spectral preserves vocal formants crisply across speed changes; timeDomain keeps default natural warmth.
        item.audioTimePitchAlgorithm = voiceBoostEnabled ? .spectral : .timeDomain
    }

    func stop() {
        persistCurrentTime()
        setSleepTimer(minutes: nil)
        artworkLoadTask?.cancel()
        artworkLoadTask = nil
        tearDownPlayer()
        currentTrack = nil
        isPlaying = false
        isLoading = false
        isBuffering = false
        currentTime = 0
        duration = 0
        errorMessage = nil
        activeSponsorSegments = []
        skippedSponsorIDs.removeAll()
        loopRange = nil
        #if canImport(UIKit)
        currentNowPlayingArtwork = nil
        currentArtworkURLString = nil
        #endif
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - Sleep Timer

    func setSleepTimer(minutes: Int?) {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil

        guard let minutes, minutes > 0 else {
            sleepTimerRemaining = nil
            sleepAtEndOfEpisode = false
            return
        }

        sleepAtEndOfEpisode = false
        sleepTimerRemaining = TimeInterval(minutes * 60)

        sleepTimerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, let self else { return }
                guard let remaining = self.sleepTimerRemaining else { return }
                let next = remaining - 1
                if next <= 0 {
                    self.sleepTimerRemaining = nil
                    self.pause()
                    return
                } else {
                    self.sleepTimerRemaining = next
                }
            }
        }
    }

    func setSleepAtEndOfEpisode(_ enabled: Bool) {
        if enabled {
            sleepTimerTask?.cancel()
            sleepTimerTask = nil
            sleepTimerRemaining = nil
        }
        sleepAtEndOfEpisode = enabled
    }

    // MARK: - Live Transcript & Chapter Sync Helpers

    func activeTurn(in turns: [TranscriptTurn]) -> TranscriptTurn? {
        guard !turns.isEmpty else { return nil }
        let t = currentTime

        var candidateIndex: Int?
        for idx in turns.indices {
            if turns[idx].start <= t + 0.12 {
                candidateIndex = idx
            } else {
                break
            }
        }

        guard let idx = candidateIndex else { return nil }
        let turn = turns[idx]

        let nextStart: Double? = (idx + 1 < turns.count) ? turns[idx + 1].start : nil
        let effectiveEnd = max(turn.end, turn.start + 1.0)
        if t <= effectiveEnd + 1.5 {
            return turn
        }
        if let nextStart, t < nextStart && (nextStart - effectiveEnd) <= 8.0 {
            return turn
        }
        return nil
    }

    func activeChapter(in chapters: [EpisodeChapter]) -> EpisodeChapter? {
        guard !chapters.isEmpty else { return nil }
        let t = currentTime
        var active: EpisodeChapter?

        for chapter in chapters {
            let startSec = Self.resolvedStart(for: chapter)
            if startSec <= t + 0.5 {
                active = chapter
            } else if active != nil {
                break
            }
        }

        return active ?? chapters.first
    }

    static func resolvedStart(for chapter: EpisodeChapter) -> Double {
        if let start = chapter.start, start.isFinite, start >= 0 {
            return start
        }
        if let time = chapter.time, !time.isEmpty {
            return TimeFormatting.parseTimestamp(time)
        }
        if let firstTurn = chapter.turns.first {
            return firstTurn.start
        }
        return 0
    }

    // MARK: - Audio Session & Observers

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            let mode: AVAudioSession.Mode = voiceBoostEnabled ? .voicePrompt : .spokenAudio
            try session.setCategory(.playback, mode: mode, options: [.allowAirPlay, .allowBluetoothA2DP])
            try session.setActive(true)
        } catch {
            errorMessage = "Audio session error: \(error.localizedDescription)"
        }
    }

    private func configureAudioSessionNotifications() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let userInfo = notification.userInfo
            let rawType = userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let rawOptions = userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            Task { @MainActor [weak self] in
                guard let self, let rawType, let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
                switch type {
                case .began:
                    self.wasPlayingBeforeInterruption = self.isPlaying
                    if self.isPlaying {
                        self.pause()
                    }
                case .ended:
                    if let rawOptions {
                        let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
                        if options.contains(.shouldResume) && self.wasPlayingBeforeInterruption {
                            self.resume()
                        }
                    }
                    self.wasPlayingBeforeInterruption = false
                @unknown default:
                    break
                }
            }
        }

        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let rawReason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor [weak self] in
                guard let self, let rawReason,
                      let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else { return }
                if reason == .oldDeviceUnavailable && self.isPlaying {
                    self.pause()
                }
            }
        }
    }

    private func attachObservers(to player: AVPlayer, item: AVPlayerItem) {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] cmTime in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let sec = cmTime.seconds
                if sec.isFinite && sec >= 0 {
                    let delta = sec - self.lastObservedTime
                    self.lastObservedTime = sec
                    self.currentTime = sec

                    // Track Smart Silence Trim time saved cleanly
                    if self.isPlaying && self.silenceTrimLevel != .off && delta > 0 && delta < 2.0 {
                        let eff = Double(self.effectivePlaybackRate)
                        let base = Double(self.playbackRate)
                        if eff > base && base > 0 {
                            let saved = delta * ((eff - base) / eff)
                            self.totalTimeSavedByTrimSeconds += saved
                        }
                    }

                    // Opt-in Shadowing Sentence A-B Loop
                    if let loop = self.loopRange, self.isPlaying, sec >= loop.end {
                        self.seek(to: loop.start)
                        return
                    }

                    // Non-Destructive AI Sponsor Auto-Skip
                    if self.autoSkipSponsorsEnabled,
                       self.isPlaying,
                       self.loopRange == nil,
                       !self.activeSponsorSegments.isEmpty,
                       let sponsor = self.activeSponsorSegments.first(where: { seg in
                           sec >= seg.start && sec < seg.end - 1.5 && !self.skippedSponsorIDs.contains(seg.id)
                       }) {
                        self.skippedSponsorIDs.insert(sponsor.id)
                        let previousTime = sec
                        self.seek(to: sponsor.end)
                        self.onSponsorSkipped?(sponsor, previousTime)
                        return
                    }

                    if abs(sec - self.lastSavedTick) >= 5 {
                        self.lastSavedTick = sec
                        self.persistCurrentTime()
                    }
                }
                if let itemDur = self.player?.currentItem?.duration.seconds,
                   itemDur.isFinite && itemDur > 0 && abs(itemDur - self.duration) > 0.5 {
                    self.duration = itemDur
                    self.updateNowPlayingInfo()
                }
            }
        }

        itemStatusObservation = item.observe(\.status, options: [.new, .initial]) { [weak self] observedItem, _ in
            let status = observedItem.status
            let errDesc = observedItem.error?.localizedDescription
            let itemDuration = observedItem.duration.seconds
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch status {
                case .readyToPlay:
                    self.isLoading = false
                    self.errorMessage = nil
                    if itemDuration.isFinite && itemDuration > 0 {
                        self.duration = itemDuration
                    }
                    self.updateNowPlayingInfo()
                case .failed:
                    self.isLoading = false
                    self.isBuffering = false
                    self.isPlaying = false
                    self.errorMessage = errDesc ?? "Unable to load audio stream."
                    self.updateNowPlayingInfo()
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
        }

        timeControlObservation = player.observe(\.timeControlStatus, options: [.new, .initial]) { [weak self] observedPlayer, _ in
            let controlStatus = observedPlayer.timeControlStatus
            let waitingReason = observedPlayer.reasonForWaitingToPlay
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch controlStatus {
                case .playing:
                    self.bufferingDebounceTask?.cancel()
                    self.isBuffering = false
                    self.isLoading = false
                    if !self.isPlaying {
                        self.isPlaying = true
                    }
                    self.updateNowPlayingInfo()
                case .waitingToPlayAtSpecifiedRate:
                    guard self.isPlaying && waitingReason != .noItemToPlay else {
                        self.isBuffering = false
                        return
                    }
                    // Brief debounce avoids flickering on instant local seeks
                    self.bufferingDebounceTask?.cancel()
                    self.bufferingDebounceTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: 220_000_000)
                        guard !Task.isCancelled, let self else { return }
                        if self.player?.timeControlStatus == .waitingToPlayAtSpecifiedRate && self.isPlaying {
                            self.isBuffering = true
                        }
                    }
                case .paused:
                    self.bufferingDebounceTask?.cancel()
                    self.isBuffering = false
                @unknown default:
                    break
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let finishedID = self.currentTrack?.id
                let stoppedBySleep = self.sleepAtEndOfEpisode
                self.isPlaying = false
                self.isLoading = false
                self.isBuffering = false
                if self.duration > 0 {
                    self.currentTime = self.duration
                }
                if self.sleepAtEndOfEpisode {
                    self.sleepAtEndOfEpisode = false
                }
                self.persistCurrentTime()
                self.updateNowPlayingInfo()
                if let finishedID {
                    self.onPlaybackDidFinish?(finishedID, stoppedBySleep)
                }
            }
        }
    }

    private func tearDownPlayer() {
        bufferingDebounceTask?.cancel()
        bufferingDebounceTask = nil
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        timeControlObservation?.invalidate()
        timeControlObservation = nil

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
        if abs(totalTimeSavedByTrimSeconds - lastSavedTrimTotal) >= 1.0 {
            lastSavedTrimTotal = totalTimeSavedByTrimSeconds
            SharedConfigStore.shared.totalTimeSavedByTrimSeconds = totalTimeSavedByTrimSeconds
        }
        onProgressUpdate?(trackID, currentTime, duration)
    }

    func setHasNextTrack(_ hasNext: Bool) {
        MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled = hasNext
    }

    // MARK: - Lock Screen Artwork & Control Center

    private func loadLockScreenArtwork(for urlString: String?) {
        #if canImport(UIKit)
        artworkLoadTask?.cancel()
        artworkLoadTask = nil

        guard let urlString, !urlString.isEmpty else {
            currentArtworkURLString = nil
            currentNowPlayingArtwork = nil
            return
        }

        if currentArtworkURLString == urlString, currentNowPlayingArtwork != nil {
            return
        }

        currentArtworkURLString = urlString

        if let cached = artworkCache[urlString] {
            currentNowPlayingArtwork = MPMediaItemArtwork(boundsSize: cached.size) { _ in cached }
            updateNowPlayingInfo()
            return
        }

        currentNowPlayingArtwork = nil

        guard let url = URL(string: urlString),
              url.scheme == "http" || url.scheme == "https" else {
            return
        }

        artworkLoadTask = Task { @MainActor [weak self] in
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                guard !Task.isCancelled, let self else { return }
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    return
                }
                guard let image = UIImage(data: data) else { return }
                if self.artworkCache.count >= 24, let firstKey = self.artworkCache.keys.first {
                    self.artworkCache.removeValue(forKey: firstKey)
                }
                self.artworkCache[urlString] = image
                guard self.currentArtworkURLString == urlString else { return }
                self.currentNowPlayingArtwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                self.updateNowPlayingInfo()
            } catch {
                // Non-fatal: Lock Screen simply omits artwork if download fails
            }
        }
        #endif
    }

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
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: skipBackwardSeconds)]
        center.skipBackwardCommand.addTarget { [weak self] event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval
            Task { @MainActor in
                guard let self else { return }
                if let interval, interval > 0 {
                    self.skip(by: -interval)
                } else {
                    self.skipBackward()
                }
            }
            return .success
        }

        center.skipForwardCommand.isEnabled = true
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: skipForwardSeconds)]
        center.skipForwardCommand.addTarget { [weak self] event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval
            Task { @MainActor in
                guard let self else { return }
                if let interval, interval > 0 {
                    self.skip(by: interval)
                } else {
                    self.skipForward()
                }
            }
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

        center.nextTrackCommand.isEnabled = false
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onNextTrackCommand?() }
            return .success
        }
    }

    private func updateRemoteSkipIntervals() {
        let center = MPRemoteCommandCenter.shared()
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: skipBackwardSeconds)]
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: skipForwardSeconds)]
    }

    private func updateNowPlayingInfo() {
        guard let track = currentTrack else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.podcastTitle,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(effectivePlaybackRate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(effectivePlaybackRate)
        ]
        if duration.isFinite && duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        #if canImport(UIKit)
        if let artwork = currentNowPlayingArtwork {
            info[MPMediaItemPropertyArtwork] = artwork
        }
        #endif
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
