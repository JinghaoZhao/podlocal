import AVKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct NowPlayingSheet: View {
    enum PlayerMode: String, CaseIterable, Identifiable {
        case player = "Player"
        case shownotes = "Shownotes"
        case transcript = "Transcript"
        case chapters = "Chapters"

        var id: String { rawValue }
    }

    enum ShadowingBlurMode: String, CaseIterable, Identifiable {
        case off = "No Blur"
        case original = "Blur Original"
        case target = "Blur Target"

        var id: String { rawValue }
    }

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @Namespace private var modePillNamespace

    @State private var mode: PlayerMode = .player
    @State private var languageMode: LanguageDisplayMode = .bilingual
    @State private var autoFollow: Bool = true
    @State private var shadowingEnabled: Bool = false // Strictly opt-in; OFF by default!
    @State private var shadowingBlurMode: ShadowingBlurMode = .off
    @State private var revealedTurnIDs: Set<String> = []
    @State private var savedStudyCardTurnIDs: Set<String> = []
    @State private var showSpeedSheet = false
    @State private var showAskSheet = false
    @State private var showQueueSheet = false
    @State private var showVoiceAskSheet = false
    @State private var wasPlayingBeforeVoiceAsk = false
    @State private var clipSavedConfirmation = false
    @State private var clipConfirmationTask: Task<Void, Never>?
    @State private var scrubbingTime: Double?
    @State private var copiedShownotes = false
    @State private var copyShownotesTask: Task<Void, Never>?

    private var currentTrack: NowPlayingTrack? {
        appState.player.currentTrack
    }

    private var activeDetail: EpisodeDetail? {
        guard let trackID = currentTrack?.id else { return nil }
        if appState.activeEpisodeDetail?.episodeID == trackID {
            return appState.activeEpisodeDetail
        }
        return appState.episodeDetails[trackID]
    }

    private var allTurns: [TranscriptTurn] {
        activeDetail?.allTurns ?? []
    }

    private var chapters: [EpisodeChapter] {
        activeDetail?.notes.chapters ?? []
    }

    private var activeTurn: TranscriptTurn? {
        appState.player.activeTurn(in: allTurns)
    }

    private var activeChapter: EpisodeChapter? {
        appState.player.activeChapter(in: chapters)
    }

    private var hasTranslation: Bool {
        activeDetail?.notes.hasAnyTranslation ?? false
    }

    private var targetLanguageLabel: String {
        TargetLanguageOption.label(for: activeDetail?.notes.targetLanguage ?? SharedConfigStore.shared.targetLanguage)
    }

    private var canOpenInReader: Bool {
        currentTrack != nil
    }

    private var needsAIGeneration: Bool {
        guard let detail = activeDetail else { return true }
        return detail.notes.takeaways.isEmpty
            && detail.notes.qas.isEmpty
            && detail.notes.keywords.isEmpty
            && detail.notes.mindmap.isEmpty
    }

    var body: some View {
        let _ = appState.settingsVersion

        ZStack {
            ambientBackdrop

            if let track = currentTrack {
                VStack(spacing: 0) {
                    topHeaderBar(track: track)
                        .padding(.horizontal, 12)
                        .padding(.top, 12)
                        .padding(.bottom, 8)

                    switch mode {
                    case .player:
                        playerModeContent(track: track)
                    case .shownotes:
                        shownotesModeContent(track: track)
                    case .transcript:
                        transcriptModeContent(track: track)
                    case .chapters:
                        chaptersModeContent(track: track)
                    }
                }
            } else {
                ContentUnavailableView(
                    "Nothing Playing",
                    systemImage: "waveform",
                    description: Text("Pick any episode from your Library or Discover to start listening.")
                )
            }
        }
        .overlay(alignment: .top) {
            if let skipped = appState.lastSkippedSponsor {
                SponsorSkippedToast(
                    segment: skipped.segment,
                    onUndo: {
                        PodLocalHaptics.impact(.light)
                        appState.undoLastSponsorSkip()
                    }
                )
                .padding(.horizontal, 16)
                .padding(.top, 56)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: appState.lastSkippedSponsor?.segment.id)
        .sheet(isPresented: $showSpeedSheet) {
            PlaybackSpeedSheet(
                player: appState.player,
                onSelectRate: { newRate in
                    appState.player.setPlaybackRate(newRate, persistAsDefault: true)
                    appState.notifySettingsChanged()
                },
                onSettingsChanged: {
                    appState.notifySettingsChanged()
                }
            )
            .presentationDetents([.height(500), .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showAskSheet) {
            AskAIView(fixedEpisode: activeDetail)
                .environment(appState)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showQueueSheet) {
            UpNextQueueSheet()
                .environment(appState)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showVoiceAskSheet, onDismiss: {
            if wasPlayingBeforeVoiceAsk {
                wasPlayingBeforeVoiceAsk = false
                appState.player.resume()
            }
        }) {
            VoiceAskSheet(episode: activeDetail)
                .environment(appState)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        #if DEBUG
        .onAppear {
            if let preview = appState.previewPlayerMode?.lowercased() {
                switch preview {
                case "shownotes", "notes":
                    mode = .shownotes
                case "transcript":
                    mode = .transcript
                case "chapters":
                    mode = .chapters
                case "queue":
                    mode = .player
                    showQueueSheet = true
                case "speed":
                    mode = .player
                    showSpeedSheet = true
                case "voice-ask":
                    mode = .player
                    showVoiceAskSheet = true
                case "player":
                    mode = .player
                default:
                    break
                }
                appState.previewPlayerMode = nil
            }
        }
        #endif
        .task(id: currentTrack?.id) {
            guard let trackID = currentTrack?.id else { return }
            if activeDetail == nil {
                _ = await appState.loadDetail(for: trackID)
            }
            if let detail = activeDetail, !detail.notes.hasAnyTranslation {
                languageMode = .original
            } else {
                languageMode = .bilingual
            }
        }
        .onDisappear {
            clipConfirmationTask?.cancel()
            copyShownotesTask?.cancel()
        }
    }

    // MARK: - Ambient Blurred Artwork Backdrop

    @ViewBuilder
    private var ambientBackdrop: some View {
        ZStack {
            Color(.systemBackground)
                .ignoresSafeArea()

            if let track = currentTrack {
                Group {
                    if let urlString = track.artworkURL,
                       let url = URL(string: urlString),
                       urlString.hasPrefix("http://") || urlString.hasPrefix("https://") {
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .scaledToFill()
                            default:
                                PodLocalTheme.gradientForSeed(track.podcastTitle)
                            }
                        }
                    } else {
                        PodLocalTheme.gradientForSeed(track.podcastTitle)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .scaleEffect(1.35)
                .blur(radius: 75, opaque: false)
                .opacity(colorScheme == .dark ? 0.30 : 0.14)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .white, location: 0.0),
                            .init(color: .white.opacity(0.55), location: 0.42),
                            .init(color: .clear, location: 0.85)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .ignoresSafeArea()
            }
        }
    }

    // MARK: - Top Header Bar & 4-Mode Switcher

    private func topHeaderBar(track: NowPlayingTrack) -> some View {
        HStack(spacing: 6) {
            Button {
                PodLocalHaptics.impact(.light)
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.primary)
                    .frame(width: 34, height: 34)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(PodLocalTheme.subtleBorder, lineWidth: 0.75))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss Now Playing")

            Spacer(minLength: 2)

            // 4-Mode Pill Switcher: Player | Shownotes | Transcript | Chapters
            HStack(spacing: 1) {
                ForEach(PlayerMode.allCases) { item in
                    let isSelected = mode == item
                    Button {
                        guard mode != item else { return }
                        PodLocalHaptics.selection()
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.84)) {
                            mode = item
                        }
                    } label: {
                        Text(item.rawValue)
                            .font(.system(size: 11.5, weight: isSelected ? .bold : .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                            .foregroundStyle(isSelected ? .white : .secondary)
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 7)
                            .background {
                                if isSelected {
                                    Capsule()
                                        .fill(PodLocalTheme.brandGradient)
                                        .matchedGeometryEffect(id: "modePill", in: modePillNamespace)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(2.5)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(PodLocalTheme.subtleBorder, lineWidth: 0.75))

            Spacer(minLength: 2)

            Menu {
                if canOpenInReader {
                    Button {
                        openNotesForCurrentTrack()
                    } label: {
                        Label("Open Episode Notes", systemImage: "doc.text.magnifyingglass")
                    }
                }

                Button {
                    showAskSheet = true
                } label: {
                    Label("Ask AI About Episode", systemImage: "sparkles")
                }

                Button {
                    copyCurrentTimestamp(track: track)
                } label: {
                    Label("Copy Current Timestamp", systemImage: "doc.on.doc")
                }

                Divider()

                // Offline Download action
                switch appState.downloadState(for: track.id) {
                case .notDownloaded, .failed:
                    if let detail = activeDetail, !detail.isDemo {
                        Button {
                            PodLocalHaptics.impact(.light)
                            appState.startDownload(for: detail)
                        } label: {
                            Label("Download for Offline", systemImage: "arrow.down.circle")
                        }
                    }
                case .downloading(let progress):
                    Button {
                        appState.cancelDownload(for: track.id)
                    } label: {
                        Label("Cancel Download (\(Int(progress * 100))%)", systemImage: "xmark.circle")
                    }
                case .downloaded(let bytes):
                    Button(role: .destructive) {
                        PodLocalHaptics.warning()
                        appState.removeDownload(for: track.id)
                    } label: {
                        Label("Remove Download (\(PodLocalTheme.formatFileSize(bytes)))", systemImage: "trash")
                    }
                }

                // Per-show Sponsor Auto-Skip toggle
                let sponsorDisabledForShow = SharedConfigStore.shared.isSponsorSkipDisabled(forPodcast: track.podcastTitle)
                Button {
                    PodLocalHaptics.selection()
                    SharedConfigStore.shared.setSponsorSkipDisabled(!sponsorDisabledForShow, forPodcast: track.podcastTitle)
                    appState.player.refreshSponsorSkipSetting(forPodcast: track.podcastTitle)
                    appState.notifySettingsChanged()
                } label: {
                    Label(
                        sponsorDisabledForShow ? "Enable Sponsor Skip for Show" : "Auto-Skip Sponsors for Show",
                        systemImage: sponsorDisabledForShow ? "forward.end" : "checkmark.circle.fill"
                    )
                }

                // Mark Played / Unplayed
                let isPlayed = appState.progress(for: track.id)?.isPlayed ?? false
                Button {
                    PodLocalHaptics.selection()
                    appState.markPlayed(track.id, isPlayed: !isPlayed)
                } label: {
                    Label(
                        isPlayed ? "Mark as Unplayed" : "Mark as Played",
                        systemImage: isPlayed ? "circle" : "checkmark.circle"
                    )
                }

                Divider()

                Button(role: .destructive) {
                    PodLocalHaptics.warning()
                    appState.player.stop()
                    dismiss()
                } label: {
                    Label("Stop Playback", systemImage: "stop.circle")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.primary)
                    .frame(width: 34, height: 34)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(PodLocalTheme.subtleBorder, lineWidth: 0.75))
            }
            .accessibilityLabel("More playback options")
        }
    }

    // MARK: - Mode 1: Player

    private func playerModeContent(track: NowPlayingTrack) -> some View {
        let player = appState.player
        let skipBack = SharedConfigStore.shared.skipBackwardSeconds
        let skipForward = SharedConfigStore.shared.skipForwardSeconds
        let hasLiveSubtitles = !allTurns.isEmpty

        return GeometryReader { geo in
            let artworkSize: CGFloat = {
                let ratio: CGFloat = hasLiveSubtitles ? 0.21 : 0.29
                return min(max(geo.size.height * ratio, 132), 224)
            }()
            let displayedTime = scrubbingTime ?? player.currentTime
            let displayedRemaining = player.duration > 0 ? max(player.duration - displayedTime, 0) : 0

            ScrollView(showsIndicators: false) {
                VStack(spacing: 10) {
                    Spacer(minLength: 0)

                    // Spring-animated Artwork
                    PodcastArtworkView(
                        urlString: track.artworkURL,
                        title: track.podcastTitle,
                        size: artworkSize,
                        cornerRadius: 22
                    )
                    .scaleEffect(player.isPlaying ? 1.0 : 0.92)
                    .shadow(
                        color: PodLocalTheme.primarySolid.opacity(player.isPlaying ? 0.28 : 0.12),
                        radius: player.isPlaying ? 26 : 12,
                        y: player.isPlaying ? 14 : 6
                    )
                    .animation(.spring(response: 0.42, dampingFraction: 0.76), value: player.isPlaying)

                    // Title, Show & Active Chapter Pill
                    VStack(spacing: 6) {
                        Text(track.title)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)

                        Text(track.podcastTitle)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        if let chapter = activeChapter {
                            Button {
                                PodLocalHaptics.selection()
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                    mode = .chapters
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "list.bullet.indent")
                                        .font(.caption2.weight(.bold))
                                    Text(chapter.title)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 9, weight: .bold))
                                        .opacity(0.75)
                                }
                                .foregroundStyle(PodLocalTheme.primary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5)
                                .background(PodLocalTheme.bilingualBackground, in: Capsule())
                                .overlay(
                                    Capsule().strokeBorder(PodLocalTheme.bilingualBorder, lineWidth: 0.75)
                                )
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 2)
                            .accessibilityLabel("Active chapter: \(chapter.title). Tap to view all chapters.")
                        }
                    }
                    .padding(.horizontal, 22)

                    // Live Synced Subtitle Card (Podwise / Snipd signature!)
                    if hasLiveSubtitles {
                        liveSubtitleCard
                            .padding(.horizontal, 20)
                    }

                    // Playback error banner if any
                    if let errorMessage = player.errorMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(PodLocalTheme.warningTint)
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(PodLocalTheme.warningTint.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .padding(.horizontal, 20)
                    }

                    // 1-Tap Clip Highlight + Hands-Free Voice Ask Row
                    HStack(spacing: 10) {
                        clipHighlightButton
                        voiceAskButton
                    }

                    Spacer(minLength: 0)

                    // Precision Interactive Scrubber with live drag timestamp preview & sponsor ticks
                    VStack(spacing: 4) {
                        PrecisionScrubberView(
                            currentTime: player.currentTime,
                            duration: player.duration,
                            chapterMarkers: chapterProgressMarkers,
                            sponsorRanges: sponsorProgressRanges,
                            scrubbingTime: $scrubbingTime,
                            onSeek: { newSeconds in
                                player.seek(to: newSeconds)
                            }
                        )

                        HStack {
                            Text(TimeFormatting.formatSeconds(displayedTime))
                                .font(.caption.monospacedDigit().weight(scrubbingTime != nil ? .bold : .medium))
                                .foregroundStyle(scrubbingTime != nil ? PodLocalTheme.primary : .secondary)

                            Spacer()

                            if let sleepText = player.formattedSleepTimerRemaining {
                                PodLocalPillBadge(
                                    text: sleepText,
                                    systemImage: "moon.zzz.fill",
                                    tint: PodLocalTheme.primary
                                )
                            } else if abs(player.playbackRate - 1.0) > 0.01 {
                                PodLocalPillBadge(
                                    text: PodLocalTheme.formatSpeed(player.playbackRate),
                                    tint: PodLocalTheme.primary
                                )
                            } else if appState.isActiveTrackDemoPreview() {
                                PodLocalPillBadge(
                                    text: "Demo Preview (\(Int(player.duration.rounded()))s)",
                                    systemImage: "waveform.badge.magnifyingglass",
                                    tint: PodLocalTheme.clipTint
                                )
                            }

                            Spacer()

                            Text(player.duration > 0 ? "-\(TimeFormatting.formatSeconds(displayedRemaining))" : "--:--")
                                .font(.caption.monospacedDigit().weight(scrubbingTime != nil ? .bold : .medium))
                                .foregroundStyle(scrubbingTime != nil ? PodLocalTheme.primary : .secondary)
                        }
                    }
                    .padding(.horizontal, 22)

                    // Primary Transport Controls
                    HStack(spacing: 38) {
                        Button {
                            PodLocalHaptics.impact(.light)
                            player.skipBackward()
                        } label: {
                            Image(systemName: PodLocalTheme.skipIconName(backward: true, seconds: skipBack))
                                .font(.system(size: 30, weight: .medium))
                                .foregroundStyle(.primary)
                                .frame(width: 52, height: 52)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Skip back \(Int(skipBack)) seconds")

                        Button {
                            PodLocalHaptics.impact(.medium)
                            player.togglePlayPause()
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(PodLocalTheme.brandGradient)
                                    .frame(width: 72, height: 72)
                                    .shadow(color: PodLocalTheme.primarySolid.opacity(0.35), radius: 16, y: 6)

                                if player.isLoading || player.isBuffering {
                                    ProgressView()
                                        .tint(.white)
                                        .scaleEffect(1.15)
                                } else {
                                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                        .font(.system(size: 28, weight: .bold))
                                        .foregroundStyle(.white)
                                        .offset(x: player.isPlaying ? 0 : 2)
                                        .contentTransition(.symbolEffect(.replace))
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(player.isPlaying ? "Pause" : "Play")

                        Button {
                            PodLocalHaptics.impact(.light)
                            player.skipForward()
                        } label: {
                            Image(systemName: PodLocalTheme.skipIconName(backward: false, seconds: skipForward))
                                .font(.system(size: 30, weight: .medium))
                                .foregroundStyle(.primary)
                                .frame(width: 52, height: 52)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Skip forward \(Int(skipForward)) seconds")
                    }
                    // 5-Button Utility Dock
                    utilityDock
                        .padding(.horizontal, 14)
                        .padding(.bottom, 16)
                }
                .frame(width: geo.size.width)
                .frame(minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var chapterProgressMarkers: [Double] {
        let dur = appState.player.duration
        guard dur.isFinite && dur > 0 else { return [] }
        return chapters.compactMap { chapter in
            let start = AudioPlayerEngine.resolvedStart(for: chapter)
            guard start > 1 && start < dur - 1 else { return nil }
            return min(max(start / dur, 0), 1)
        }
    }

    private var sponsorProgressRanges: [(start: Double, end: Double)] {
        let dur = appState.player.duration
        guard dur.isFinite && dur > 0 else { return [] }
        let segments = appState.player.activeSponsorSegments.isEmpty
            ? (activeDetail?.notes.sponsorSegments ?? [])
            : appState.player.activeSponsorSegments
        return segments.compactMap { seg in
            guard seg.end > seg.start, seg.start < dur else { return nil }
            let s = min(max(seg.start / dur, 0), 1)
            let e = min(max(seg.end / dur, s + 0.01), 1)
            return (s, e)
        }
    }

    private var voiceAskButton: some View {
        Button {
            PodLocalHaptics.impact(.light)
            wasPlayingBeforeVoiceAsk = appState.player.isPlaying
            if appState.player.isPlaying {
                appState.player.pause()
            }
            showVoiceAskSheet = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "mic.fill")
                    .font(.subheadline.weight(.semibold))
                Text("Voice Ask")
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(PodLocalTheme.subtleBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Voice Ask about this episode")
    }

    private var liveSubtitleCard: some View {
        let turn = activeTurn ?? allTurns.first

        return Button {
            PodLocalHaptics.selection()
            autoFollow = true
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                mode = .transcript
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if let turn {
                        Text(turn.speaker)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(PodLocalTheme.primary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(PodLocalTheme.primary.opacity(0.14), in: Capsule())

                        Text(turn.time)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Live Transcript")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(PodLocalTheme.primary)
                    }

                    if appState.player.isPlaying && activeTurn != nil {
                        LiveWaveformIndicator(
                            isAnimating: true,
                            color: PodLocalTheme.primary,
                            barWidth: 2,
                            maxHeight: 10
                        )
                    }

                    Spacer()

                    HStack(spacing: 3) {
                        Text("Transcript")
                            .font(.caption2.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(.secondary)
                }

                if let turn {
                    Text(turn.text)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    if let translation = turn.translation, !translation.isEmpty {
                        Text(translation)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(PodLocalTheme.bilingualBorder, lineWidth: 0.9)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Live transcript subtitle. Tap to open full synced transcript.")
    }

    private var clipHighlightButton: some View {
        Button {
            triggerClipHighlight()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: clipSavedConfirmation ? "checkmark.circle.fill" : "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .contentTransition(.symbolEffect(.replace))
                Text(clipSavedConfirmation ? "Saved to My Clips" : "Clip Highlight")
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(clipSavedConfirmation ? .white : PodLocalTheme.primary)
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .background {
                if clipSavedConfirmation {
                    Capsule().fill(PodLocalTheme.successTint)
                } else {
                    Capsule().fill(PodLocalTheme.bilingualBackground)
                }
            }
            .overlay(
                Capsule()
                    .strokeBorder(
                        clipSavedConfirmation ? Color.clear : PodLocalTheme.bilingualBorder,
                        lineWidth: 1
                    )
            )
            .animation(.spring(response: 0.3, dampingFraction: 0.78), value: clipSavedConfirmation)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Clip highlight at current moment")
    }

    // MARK: - 5-Button Utility Dock

    private var utilityDock: some View {
        let player = appState.player

        return HStack(spacing: 4) {
            // 1. Speed
            Button {
                PodLocalHaptics.impact(.light)
                showSpeedSheet = true
            } label: {
                VStack(spacing: 4) {
                    Text(PodLocalTheme.formatSpeed(player.playbackRate))
                        .font(.system(size: 15, weight: .bold).monospacedDigit())
                        .foregroundStyle(abs(player.playbackRate - 1.0) > 0.01 ? PodLocalTheme.primary : .primary)
                        .frame(height: 24)
                    Text("Speed")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Playback speed \(PodLocalTheme.formatSpeed(player.playbackRate))")

            // 2. Sleep Timer
            Menu {
                Button {
                    PodLocalHaptics.selection()
                    player.setSleepTimer(minutes: nil)
                } label: {
                    Label("Off", systemImage: !player.isSleepTimerActive ? "checkmark" : "moon")
                }

                Divider()

                ForEach([15, 30, 45, 60], id: \.self) { mins in
                    Button {
                        PodLocalHaptics.selection()
                        player.setSleepTimer(minutes: mins)
                    } label: {
                        Text("\(mins) Minutes")
                    }
                }

                Divider()

                Button {
                    PodLocalHaptics.selection()
                    player.setSleepAtEndOfEpisode(true)
                } label: {
                    Label("End of Episode", systemImage: player.sleepAtEndOfEpisode ? "checkmark" : "hourglass.bottomhalf.filled")
                }
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: player.isSleepTimerActive ? "moon.zzz.fill" : "moon")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(player.isSleepTimerActive ? PodLocalTheme.primary : .primary)
                        .frame(height: 24)
                    Text(player.formattedSleepTimerRemaining ?? "Sleep")
                        .font(.caption2.monospacedDigit().weight(player.isSleepTimerActive ? .bold : .medium))
                        .foregroundStyle(player.isSleepTimerActive ? PodLocalTheme.primary : .secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(
                player.isSleepTimerActive
                    ? "Sleep timer active: \(player.formattedSleepTimerRemaining ?? "")"
                    : "Sleep timer"
            )

            // 3. AirPlay
            VStack(spacing: 4) {
                AirPlayRoutePickerView()
                    .frame(width: 28, height: 24)
                Text("AirPlay")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("AirPlay and audio output")

            // 4. Up Next Queue (with live count badge)
            let queueCount = appState.upNextQueue.count
            Button {
                PodLocalHaptics.impact(.light)
                showQueueSheet = true
            } label: {
                VStack(spacing: 4) {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "text.line.first.and.arrowtriangle.forward")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(queueCount > 0 ? PodLocalTheme.primary : .primary)
                            .frame(width: 28, height: 24)

                        if queueCount > 0 {
                            Text("\(min(queueCount, 99))")
                                .font(.system(size: 9, weight: .bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1)
                                .background(PodLocalTheme.primarySolid, in: Capsule())
                                .offset(x: 8, y: -4)
                        }
                    }
                    Text("Queue")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(queueCount > 0 ? PodLocalTheme.primary : .secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(queueCount > 0 ? "Up Next Queue, \(queueCount) episodes" : "Up Next Queue")

            // 5. Ask AI
            Button {
                PodLocalHaptics.impact(.light)
                showAskSheet = true
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(PodLocalTheme.primary)
                        .frame(height: 24)
                    Text("Ask AI")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Ask AI about this episode")
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(PodLocalTheme.subtleBorder, lineWidth: 0.75)
        )
    }

    // MARK: - Mode 2: Shownotes

    private func shownotesModeContent(track: NowPlayingTrack) -> some View {
        let rawShownotes = appState.activeEpisodeShownotes()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let detectedTimestamps = ShownotesParser.extractTimestamps(from: rawShownotes)
        let paragraphs = rawShownotes
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let externalURL: URL? = {
            guard let raw = activeDetail?.metadata.canonicalURL?.trimmingCharacters(in: .whitespacesAndNewlines),
                  raw.hasPrefix("http://") || raw.hasPrefix("https://") else {
                return nil
            }
            return URL(string: raw)
        }()
        let speakers = activeDetail?.notes.speakers ?? []
        let pubDate = activeDetail?.metadata.episode?.pubDateUTC
        let displayDuration: String? = {
            if appState.player.duration > 0 {
                return TimeFormatting.formatSeconds(appState.player.duration)
            }
            if let formatted = activeDetail?.metadata.episode?.durationFormatted, !formatted.isEmpty {
                return formatted
            }
            return nil
        }()
        let isGenerating = appState.generatingEpisodeIDs.contains(track.id)
        let statusText = appState.generationStatusByEpisode[track.id]

        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 1. Episode Info Header Card
                    VStack(alignment: .leading, spacing: 11) {
                        HStack(alignment: .top, spacing: 12) {
                            PodcastArtworkView(
                                urlString: track.artworkURL,
                                title: track.podcastTitle,
                                size: 62,
                                cornerRadius: 14
                            )
                            .shadow(color: .black.opacity(0.14), radius: 6, y: 3)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(track.title)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.primary)
                                    .fixedSize(horizontal: false, vertical: true)

                                Text(track.podcastTitle)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(PodLocalTheme.primary)
                                    .lineLimit(1)

                                HStack(spacing: 10) {
                                    if let displayDuration {
                                        HStack(spacing: 3) {
                                            Image(systemName: "clock")
                                                .font(.caption2)
                                            Text(displayDuration)
                                                .font(.caption2.monospacedDigit())
                                        }
                                        .foregroundStyle(.secondary)
                                    }

                                    if let pubDate, !pubDate.isEmpty {
                                        HStack(spacing: 3) {
                                            Image(systemName: "calendar")
                                                .font(.caption2)
                                            Text(String(pubDate.prefix(10)))
                                                .font(.caption2.monospacedDigit())
                                        }
                                        .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.top, 1)
                            }
                        }

                        let isDemoPreview = appState.isActiveTrackDemoPreview()
                        if !speakers.isEmpty || externalURL != nil || isDemoPreview {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    if isDemoPreview {
                                        PodLocalPillBadge(
                                            text: "Demo Audio Preview (\(Int(appState.player.duration.rounded()))s)",
                                            systemImage: "waveform",
                                            tint: PodLocalTheme.clipTint
                                        )
                                    }

                                    ForEach(speakers, id: \.self) { speaker in
                                        PodLocalPillBadge(
                                            text: speaker,
                                            systemImage: "person.fill",
                                            tint: PodLocalTheme.primary
                                        )
                                    }

                                    if let externalURL {
                                        Link(destination: externalURL) {
                                            HStack(spacing: 4) {
                                                Image(systemName: "safari")
                                                    .font(.system(size: 10, weight: .semibold))
                                                Text("Episode Link")
                                                    .font(.caption2.weight(.semibold))
                                                Image(systemName: "arrow.up.right")
                                                    .font(.system(size: 8.5, weight: .bold))
                                            }
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 4.5)
                                            .foregroundStyle(PodLocalTheme.secondary)
                                            .background(PodLocalTheme.secondary.opacity(0.12), in: Capsule())
                                            .overlay(
                                                Capsule().strokeBorder(PodLocalTheme.secondary.opacity(0.25), lineWidth: 0.75)
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground).opacity(0.84), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(PodLocalTheme.subtleBorder, lineWidth: 0.75)
                    )

                    // 2. Auto-Detected Clickable Timestamp Chips Bar
                    if !detectedTimestamps.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 5) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(PodLocalTheme.primary)
                                Text("Jump to Timestamp")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(detectedTimestamps.count)")
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 2)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(Array(detectedTimestamps.enumerated()), id: \.element.id) { idx, item in
                                        let nextSec: Double? = (idx + 1 < detectedTimestamps.count)
                                            ? detectedTimestamps[idx + 1].seconds
                                            : nil
                                        let isCurrent = isTimestampActive(
                                            start: item.seconds,
                                            nextStart: nextSec,
                                            currentTime: appState.player.currentTime
                                        )
                                        Button {
                                            PodLocalHaptics.impact(.light)
                                            appState.player.seek(to: item.seconds)
                                            if !appState.player.isPlaying {
                                                appState.player.resume()
                                            }
                                        } label: {
                                            HStack(spacing: 5) {
                                                Image(systemName: "play.fill")
                                                    .font(.system(size: 8, weight: .bold))
                                                Text(item.rawTime)
                                                    .font(.caption.monospacedDigit().weight(.bold))
                                                if let label = item.label, !label.isEmpty {
                                                    Text(label)
                                                        .font(.caption.weight(.medium))
                                                        .lineLimit(1)
                                                }
                                            }
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 7)
                                            .foregroundStyle(isCurrent ? .white : PodLocalTheme.primary)
                                            .background(
                                                isCurrent ? PodLocalTheme.primarySolid : PodLocalTheme.bilingualBackground,
                                                in: Capsule()
                                            )
                                            .overlay(
                                                Capsule().strokeBorder(
                                                    isCurrent ? Color.clear : PodLocalTheme.bilingualBorder,
                                                    lineWidth: 0.75
                                                )
                                            )
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("Jump to \(item.rawTime)\(item.label.map { ", \($0)" } ?? "")")
                                    }
                                }
                            }
                        }
                    }

                    // 3. Formatted Shownotes Body Card
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            HStack(spacing: 6) {
                                Image(systemName: "doc.plaintext")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(PodLocalTheme.primary)
                                Text("Episode Shownotes")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            if !rawShownotes.isEmpty {
                                Button {
                                    copyShownotes(rawShownotes)
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: copiedShownotes ? "checkmark" : "doc.on.doc")
                                            .font(.caption2.weight(.semibold))
                                        Text(copiedShownotes ? "Copied" : "Copy")
                                            .font(.caption2.weight(.semibold))
                                    }
                                    .foregroundStyle(copiedShownotes ? PodLocalTheme.successTint : PodLocalTheme.primary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(
                                        (copiedShownotes ? PodLocalTheme.successTint : PodLocalTheme.primary).opacity(0.12),
                                        in: Capsule()
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if paragraphs.isEmpty {
                            Text("No shownotes were provided in this episode's feed. Use AI Notes below to generate structured Podwise takeaways, Q&A, glossary, and mindmap.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                                    Text(ShownotesParser.attributedParagraph(paragraph))
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                        .lineSpacing(4)
                                        .tint(PodLocalTheme.primary)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground).opacity(0.84), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(PodLocalTheme.subtleBorder, lineWidth: 0.75)
                    )

                    // 4. Key Takeaways Preview (if available) + AI CTA / Full Reader Card
                    if let takeaways = activeDetail?.notes.takeaways, !takeaways.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                HStack(spacing: 6) {
                                    Image(systemName: "sparkles")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(PodLocalTheme.primary)
                                    Text("Podwise Key Takeaways")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    PodLocalHaptics.impact(.light)
                                    openNotesForCurrentTrack()
                                } label: {
                                    HStack(spacing: 3) {
                                        Text("Full Reader")
                                            .font(.caption.weight(.semibold))
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 9, weight: .bold))
                                    }
                                    .foregroundStyle(PodLocalTheme.primary)
                                }
                                .buttonStyle(.plain)
                            }

                            ForEach(Array(takeaways.prefix(3).enumerated()), id: \.offset) { idx, item in
                                HStack(alignment: .top, spacing: 8) {
                                    Text("\(idx + 1)")
                                        .font(.caption2.monospacedDigit().weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 20, height: 20)
                                        .background(PodLocalTheme.primarySolid, in: Circle())
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.text)
                                            .font(.footnote.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .fixedSize(horizontal: false, vertical: true)
                                        if let tr = item.translation, !tr.isEmpty {
                                            Text(tr)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PodLocalTheme.bilingualBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(PodLocalTheme.bilingualBorder, lineWidth: 0.75)
                        )
                    } else if needsAIGeneration {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Image(systemName: "sparkles")
                                    .font(.headline)
                                    .foregroundStyle(PodLocalTheme.primary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Unlock Full Podwise Study Notes")
                                        .font(.subheadline.weight(.bold))
                                    Text("Generate structured Summary, Takeaways, Q&A, Glossary & Mindmap right on your iPhone.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }

                            Button {
                                PodLocalHaptics.impact(.medium)
                                Task {
                                    let persisted = appState.persistActiveStreamingEpisodeIfNeeded()
                                    await appState.generateAINotesOnDevice(for: persisted?.episodeID ?? track.id)
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    if isGenerating {
                                        ProgressView()
                                            .tint(.white)
                                            .scaleEffect(0.85)
                                    } else {
                                        Image(systemName: "sparkles")
                                    }
                                    Text(isGenerating ? (statusText ?? "Synthesizing AI Notes…") : "Generate Podwise Notes (AI)")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(PodLocalTheme.brandGradient, in: Capsule())
                                .shadow(color: PodLocalTheme.primarySolid.opacity(0.25), radius: 8, y: 3)
                            }
                            .buttonStyle(.plain)
                            .disabled(isGenerating)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PodLocalTheme.bilingualBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(PodLocalTheme.bilingualBorder, lineWidth: 0.9)
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 24)
            }

            compactTransportDock
        }
    }

    private func isTimestampActive(start: Double, nextStart: Double?, currentTime: Double) -> Bool {
        guard currentTime >= start - 0.5 else { return false }
        if let nextStart, nextStart > start {
            return currentTime < nextStart - 0.5
        }
        return currentTime <= start + 180
    }

    // MARK: - Mode 3: Synchronized Transcript

    @ViewBuilder
    private func transcriptModeContent(track: NowPlayingTrack) -> some View {
        if allTurns.isEmpty {
            emptyNotesFallbackView(
                track: track,
                icon: "text.alignleft",
                title: "No Synced Transcript Yet",
                message: "This live stream doesn't have an AI transcript yet. Save it in Library or generate Podwise AI notes to unlock word-by-word sync and 1-tap bookmarking."
            )
        } else {
            VStack(spacing: 0) {
                // Transcript Control Strip: Auto-Follow + Quiet Opt-In Shadowing + Dynamic Language Switcher
                HStack(spacing: 8) {
                    Button {
                        PodLocalHaptics.selection()
                        autoFollow.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: autoFollow ? "location.fill" : "location")
                                .font(.caption.weight(.semibold))
                            Text("Auto-Follow")
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .foregroundStyle(autoFollow ? .white : .primary)
                        .background(
                            autoFollow ? PodLocalTheme.primarySolid : Color(.secondarySystemGroupedBackground),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)

                    // Quiet strictly opt-in Bilingual Shadowing toggle (OFF by default!)
                    if hasTranslation || !allTurns.isEmpty {
                        Button {
                            PodLocalHaptics.selection()
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                shadowingEnabled.toggle()
                                if !shadowingEnabled {
                                    appState.player.clearLoopRange()
                                    shadowingBlurMode = .off
                                    revealedTurnIDs.removeAll()
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "waveform.badge.magnifyingglass")
                                    .font(.caption.weight(.semibold))
                                Text("Shadowing")
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .foregroundStyle(shadowingEnabled ? .white : .secondary)
                            .background(
                                shadowingEnabled ? PodLocalTheme.primarySolid : Color(.secondarySystemGroupedBackground),
                                in: Capsule()
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(shadowingEnabled ? "Turn off Shadowing Mode" : "Turn on Shadowing Mode")
                    }

                    Spacer(minLength: 4)

                    if hasTranslation {
                        Menu {
                            Button {
                                PodLocalHaptics.selection()
                                languageMode = .original
                            } label: {
                                Label("Original", systemImage: languageMode == .original ? "checkmark" : "")
                            }
                            Button {
                                PodLocalHaptics.selection()
                                languageMode = .bilingual
                            } label: {
                                Label("Bilingual", systemImage: languageMode == .bilingual ? "checkmark" : "")
                            }
                            Button {
                                PodLocalHaptics.selection()
                                languageMode = .translated
                            } label: {
                                Label(targetLanguageLabel, systemImage: languageMode == .translated ? "checkmark" : "")
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "globe")
                                    .font(.caption2.weight(.semibold))
                                Text(languageMode == .translated ? targetLanguageLabel : languageMode.rawValue)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8.5, weight: .bold))
                            }
                            .foregroundStyle(PodLocalTheme.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(PodLocalTheme.bilingualBackground, in: Capsule())
                            .overlay(Capsule().strokeBorder(PodLocalTheme.bilingualBorder, lineWidth: 0.75))
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                // Opt-in Shadowing Immersion Controls (ONLY visible when user explicitly enables Shadowing!)
                if shadowingEnabled {
                    shadowingControlStrip
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                ScrollViewReader { proxy in
                    ZStack(alignment: .bottomTrailing) {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 10) {
                                ForEach(chapters) { chapter in
                                    if !chapter.turns.isEmpty {
                                        chapterDividerHeader(chapter: chapter)

                                        ForEach(chapter.turns) { turn in
                                            transcriptTurnRow(
                                                turn: turn,
                                                episodeID: track.id,
                                                isActive: activeTurn?.id == turn.id
                                            )
                                            .id(turn.id)
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 6)
                            .padding(.bottom, 28)
                        }
                        // User-intent-aware: dragging upward pauses auto-follow cleanly
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 12)
                                .onChanged { _ in
                                    if autoFollow {
                                        autoFollow = false
                                    }
                                }
                        )
                        .onAppear {
                            if let currentID = activeTurn?.id {
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                                    withAnimation(.easeInOut(duration: 0.25)) {
                                        proxy.scrollTo(currentID, anchor: .center)
                                    }
                                }
                            }
                        }
                        .onChange(of: activeTurn?.id) { _, newID in
                            guard autoFollow, let newID else { return }
                            withAnimation(.easeInOut(duration: 0.3)) {
                                proxy.scrollTo(newID, anchor: .center)
                            }
                        }

                        // Floating "Jump to Live" pill when user scrolled away
                        if !autoFollow, let currentID = activeTurn?.id {
                            Button {
                                PodLocalHaptics.selection()
                                autoFollow = true
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                    proxy.scrollTo(currentID, anchor: .center)
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    LiveWaveformIndicator(
                                        isAnimating: appState.player.isPlaying,
                                        color: .white,
                                        barWidth: 2,
                                        maxHeight: 10
                                    )
                                    Text("Jump to Live")
                                        .font(.caption.weight(.bold))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(PodLocalTheme.brandGradient, in: Capsule())
                                .shadow(color: PodLocalTheme.primary.opacity(0.35), radius: 10, y: 4)
                            }
                            .buttonStyle(.plain)
                            .padding(.trailing, 16)
                            .padding(.bottom, 14)
                            .transition(.scale.combined(with: .opacity))
                        }
                    }
                }

                compactTransportDock
            }
        }
    }

    private func chapterDividerHeader(chapter: EpisodeChapter) -> some View {
        HStack(spacing: 8) {
            Text(chapter.time ?? TimeFormatting.formatSeconds(AudioPlayerEngine.resolvedStart(for: chapter)))
                .font(.caption2.monospacedDigit().weight(.bold))
                .foregroundStyle(PodLocalTheme.primary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(PodLocalTheme.bilingualBackground, in: Capsule())

            Text(chapter.title)
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()
        }
        .padding(.top, 8)
        .padding(.bottom, 2)
    }

    private var shadowingControlStrip: some View {
        let player = appState.player
        let shadowingSpeeds: [Float] = [0.75, 0.85, 1.0]

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(ShadowingBlurMode.allCases) { blurOption in
                        Button {
                            PodLocalHaptics.selection()
                            shadowingBlurMode = blurOption
                            revealedTurnIDs.removeAll()
                        } label: {
                            Label(blurOption.rawValue, systemImage: shadowingBlurMode == blurOption ? "checkmark" : "")
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: shadowingBlurMode == .off ? "eye" : "eye.slash")
                            .font(.caption2.weight(.semibold))
                        Text(shadowingBlurMode.rawValue)
                            .font(.caption2.weight(.semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .foregroundStyle(shadowingBlurMode == .off ? .primary : PodLocalTheme.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                }

                ForEach(shadowingSpeeds, id: \.self) { rate in
                    let isSelected = abs(player.playbackRate - rate) < 0.03
                    Button {
                        PodLocalHaptics.selection()
                        player.setPlaybackRate(rate, persistAsDefault: false)
                    } label: {
                        Text(PodLocalTheme.formatSpeed(rate))
                            .font(.caption2.monospacedDigit().weight(.bold))
                            .foregroundStyle(isSelected ? .white : .primary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(
                                isSelected ? PodLocalTheme.primarySolid : Color(.secondarySystemGroupedBackground),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }

                if player.isLoopingTurn {
                    Button {
                        PodLocalHaptics.impact(.light)
                        player.clearLoopRange()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "repeat.1")
                                .font(.caption2.weight(.bold))
                            Text("Stop Loop")
                                .font(.caption2.weight(.bold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(PodLocalTheme.brandGradient, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
        }
    }

    private func transcriptTurnRow(turn: TranscriptTurn, episodeID: String, isActive: Bool) -> some View {
        let isBookmarked = appState.isTurnHighlighted(turn, in: episodeID)
        let showOriginal = languageMode == .bilingual || languageMode == .original || (turn.translation ?? "").isEmpty
        let showTranslation = (languageMode == .bilingual || languageMode == .translated) && !(turn.translation ?? "").isEmpty
        let isTurnRevealed = revealedTurnIDs.contains(turn.id)
        let blurOriginal = shadowingEnabled && shadowingBlurMode == .original && !isTurnRevealed
        let blurTarget = shadowingEnabled && shadowingBlurMode == .target && !isTurnRevealed
        let isLoopingThisTurn: Bool = {
            guard let loop = appState.player.loopRange else { return false }
            return abs(loop.start - turn.start) < 0.25
        }()
        let isSavedAsCard = savedStudyCardTurnIDs.contains(turn.id)

        return HStack(alignment: .top, spacing: 10) {
            // Left active purple indicator bar
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(isActive ? PodLocalTheme.primary : Color.clear)
                .frame(width: 3)

            // Main Turn Content (Tap to Seek, or tap blurred text to reveal when Shadowing)
            Button {
                if blurOriginal || blurTarget {
                    PodLocalHaptics.selection()
                    withAnimation(.easeOut(duration: 0.2)) {
                        _ = revealedTurnIDs.insert(turn.id)
                    }
                } else {
                    PodLocalHaptics.impact(.light)
                    appState.player.seek(to: turn.start)
                    if !appState.player.isPlaying {
                        appState.player.resume()
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(turn.speaker)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(isActive ? PodLocalTheme.primary : .secondary)

                        Text(turn.time)
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .foregroundStyle(isActive ? PodLocalTheme.primary : .secondary)

                        if isActive {
                            LiveWaveformIndicator(
                                isAnimating: appState.player.isPlaying,
                                color: PodLocalTheme.primary,
                                barWidth: 2,
                                maxHeight: 10
                            )
                        }

                        if blurOriginal || blurTarget {
                            Text("Tap to reveal")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(PodLocalTheme.primary)
                        }
                    }

                    if showOriginal {
                        Text(turn.text)
                            .font(.subheadline)
                            .fontWeight(isActive ? .medium : .regular)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .blur(radius: blurOriginal ? 5.5 : 0)
                    }

                    if showTranslation, let translation = turn.translation {
                        Text(translation)
                            .font(languageMode == .translated ? .subheadline : .footnote)
                            .foregroundStyle(languageMode == .translated ? .primary : .secondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .blur(radius: blurTarget ? 5.5 : 0)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(PodLocalTheme.bilingualBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Action Column: Bookmark (always) + Opt-In Loop & +Anki ONLY when Shadowing is ON!
            VStack(spacing: 4) {
                Button {
                    let added = appState.toggleTurnHighlight(turn, in: episodeID)
                    if added {
                        PodLocalHaptics.success()
                    } else {
                        PodLocalHaptics.impact(.light)
                    }
                } label: {
                    Image(systemName: isBookmarked ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(isBookmarked ? PodLocalTheme.primary : .secondary)
                        .frame(width: 34, height: 34)
                        .background(
                            isBookmarked ? PodLocalTheme.primary.opacity(0.14) : Color.clear,
                            in: Circle()
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isBookmarked ? "Remove highlight bookmark" : "Bookmark turn as highlight")

                if shadowingEnabled {
                    Button {
                        PodLocalHaptics.selection()
                        if isLoopingThisTurn {
                            appState.player.clearLoopRange()
                        } else {
                            let end = max(turn.end, turn.start + 3.0)
                            appState.player.loopRange = (turn.start, end)
                            appState.player.seek(to: turn.start)
                            if !appState.player.isPlaying {
                                appState.player.resume()
                            }
                        }
                    } label: {
                        Image(systemName: "repeat.1")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(isLoopingThisTurn ? .white : .secondary)
                            .frame(width: 32, height: 32)
                            .background(
                                isLoopingThisTurn ? PodLocalTheme.primarySolid : Color.primary.opacity(0.06),
                                in: Circle()
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isLoopingThisTurn ? "Stop looping sentence" : "Loop sentence")

                    Button {
                        PodLocalHaptics.success()
                        appState.saveStudyCard(from: turn, episodeID: episodeID)
                        savedStudyCardTurnIDs.insert(turn.id)
                    } label: {
                        Image(systemName: isSavedAsCard ? "checkmark.circle.fill" : "rectangle.stack.badge.plus")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(isSavedAsCard ? PodLocalTheme.adaptiveSuccess : PodLocalTheme.primary)
                            .frame(width: 32, height: 32)
                            .background(
                                (isSavedAsCard ? PodLocalTheme.adaptiveSuccess : PodLocalTheme.primary).opacity(0.12),
                                in: Circle()
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add turn to Anki study deck")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(
            isActive
                ? PodLocalTheme.primary.opacity(colorScheme == .dark ? 0.18 : 0.09)
                : Color(.secondarySystemGroupedBackground).opacity(0.72),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isActive ? PodLocalTheme.primary.opacity(0.45) : PodLocalTheme.subtleBorder,
                    lineWidth: isActive ? 1.2 : 0.75
                )
        )
    }

    // MARK: - Mode 3: Chapters

    @ViewBuilder
    private func chaptersModeContent(track: NowPlayingTrack) -> some View {
        if chapters.isEmpty {
            emptyNotesFallbackView(
                track: track,
                icon: "list.bullet.rectangle.portrait",
                title: "No Chapters Yet",
                message: "Chapters appear automatically for Podwise-analyzed episodes. Save this episode or generate AI notes to browse structured chapters."
            )
        } else {
            VStack(spacing: 0) {
                HStack {
                    Text("\(chapters.count) Chapter\(chapters.count == 1 ? "" : "s")")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if appState.player.duration > 0 {
                        Text(TimeFormatting.formatSeconds(appState.player.duration))
                            .font(.caption.monospacedDigit().weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 8)

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(Array(chapters.enumerated()), id: \.element.id) { index, chapter in
                                let isActive = activeChapter?.id == chapter.id
                                let startSec = AudioPlayerEngine.resolvedStart(for: chapter)
                                let nextStart: Double? = (index + 1 < chapters.count)
                                    ? AudioPlayerEngine.resolvedStart(for: chapters[index + 1])
                                    : (appState.player.duration > startSec ? appState.player.duration : nil)
                                let chapterDur = nextStart.map { max(0, $0 - startSec) }

                                chapterCard(
                                    index: index,
                                    chapter: chapter,
                                    startSeconds: startSec,
                                    durationSeconds: chapterDur,
                                    isActive: isActive
                                )
                                .id(chapter.id)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, 24)
                    }
                    .onAppear {
                        if let activeID = activeChapter?.id {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                                withAnimation(.easeInOut(duration: 0.25)) {
                                    proxy.scrollTo(activeID, anchor: .center)
                                }
                            }
                        }
                    }
                }

                compactTransportDock
            }
        }
    }

    private func chapterCard(
        index: Int,
        chapter: EpisodeChapter,
        startSeconds: Double,
        durationSeconds: Double?,
        isActive: Bool
    ) -> some View {
        Button {
            PodLocalHaptics.impact(.medium)
            appState.player.seek(to: startSeconds)
            if !appState.player.isPlaying {
                appState.player.resume()
            }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(isActive ? PodLocalTheme.primarySolid : PodLocalTheme.bilingualBackground)
                        .frame(width: 36, height: 36)

                    if isActive {
                        LiveWaveformIndicator(
                            isAnimating: appState.player.isPlaying,
                            color: .white,
                            barWidth: 2.5,
                            maxHeight: 14
                        )
                    } else {
                        Text(String(format: "%02d", index + 1))
                            .font(.caption.monospacedDigit().weight(.bold))
                            .foregroundStyle(PodLocalTheme.primary)
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(chapter.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 4)

                        Text(chapter.time ?? TimeFormatting.formatSeconds(startSeconds))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(isActive ? PodLocalTheme.primary : .secondary)
                    }

                    if let titleZh = chapter.titleZh, !titleZh.isEmpty {
                        Text(titleZh)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(PodLocalTheme.primary.opacity(0.9))
                            .multilineTextAlignment(.leading)
                    }

                    if let summary = chapter.summary, !summary.isEmpty {
                        Text(summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                    }

                    if let summaryZh = chapter.summaryZh, !summaryZh.isEmpty {
                        Text(summaryZh)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }

                    HStack(spacing: 8) {
                        if let durationSeconds, durationSeconds >= 10 {
                            Text(TimeFormatting.formatSeconds(durationSeconds))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                        if isActive {
                            Text("Now Playing")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(PodLocalTheme.primary)
                        }
                    }
                    .padding(.top, 1)
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isActive
                    ? PodLocalTheme.primary.opacity(colorScheme == .dark ? 0.18 : 0.09)
                    : Color(.secondarySystemGroupedBackground).opacity(0.78),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        isActive ? PodLocalTheme.primary.opacity(0.48) : PodLocalTheme.subtleBorder,
                        lineWidth: isActive ? 1.25 : 0.75
                    )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Empty State Fallback (Raw RSS Streams)

    private func emptyNotesFallbackView(track: NowPlayingTrack, icon: String, title: String, message: String) -> some View {
        let isGenerating = appState.generatingEpisodeIDs.contains(track.id)
        let statusText = appState.generationStatusByEpisode[track.id]

        return VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 36, weight: .medium))
                    .foregroundStyle(PodLocalTheme.primary)
                    .frame(width: 68, height: 68)
                    .background(PodLocalTheme.bilingualBackground, in: Circle())

                Text(title)
                    .font(.headline)

                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                Button {
                    PodLocalHaptics.impact(.medium)
                    Task {
                        let persisted = appState.persistActiveStreamingEpisodeIfNeeded()
                        await appState.generateAINotesOnDevice(for: persisted?.episodeID ?? track.id)
                    }
                } label: {
                    HStack(spacing: 8) {
                        if isGenerating {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(0.85)
                        } else {
                            Image(systemName: "sparkles")
                        }
                        Text(isGenerating ? (statusText ?? "Synthesizing AI Notes…") : "Generate Podwise Notes (AI)")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(PodLocalTheme.brandGradient, in: Capsule())
                    .shadow(color: PodLocalTheme.primarySolid.opacity(0.28), radius: 10, y: 4)
                }
                .disabled(isGenerating)
                .padding(.top, 4)

                Button {
                    PodLocalHaptics.selection()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        mode = .player
                    }
                } label: {
                    Text("Back to Player")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PodLocalTheme.primary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }
            }
            .padding(24)

            Spacer()

            compactTransportDock
        }
    }

    // MARK: - Compact Transport Dock (for Shownotes, Transcript & Chapters Modes)

    private var compactTransportDock: some View {
        let player = appState.player
        let skipBack = SharedConfigStore.shared.skipBackwardSeconds
        let skipForward = SharedConfigStore.shared.skipForwardSeconds
        let safeDuration = (player.duration.isFinite && player.duration > 0) ? player.duration : 0
        let displayedTime = scrubbingTime ?? player.currentTime
        let progressRatio: Double = {
            guard safeDuration > 0, displayedTime.isFinite else { return player.progress }
            return min(max(displayedTime / safeDuration, 0), 1)
        }()

        return VStack(spacing: 0) {
            // Interactive compact scrubber strip
            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.primary.opacity(0.10))
                    Rectangle()
                        .fill(PodLocalTheme.brandGradient)
                        .frame(width: max(0, width * progressRatio))
                }
                .frame(height: scrubbingTime != nil ? 5 : 3)
                .frame(maxHeight: .infinity, alignment: .top)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard safeDuration > 0 else { return }
                            let fraction = min(max(value.location.x / width, 0), 1)
                            scrubbingTime = fraction * safeDuration
                        }
                        .onEnded { value in
                            guard safeDuration > 0 else {
                                scrubbingTime = nil
                                return
                            }
                            let fraction = min(max(value.location.x / width, 0), 1)
                            let target = fraction * safeDuration
                            scrubbingTime = nil
                            PodLocalHaptics.impact(.light)
                            player.seek(to: target)
                        }
                )
            }
            .frame(height: 12)

            HStack(spacing: 14) {
                Text(TimeFormatting.formatSeconds(displayedTime))
                    .font(.caption.monospacedDigit().weight(scrubbingTime != nil ? .bold : .medium))
                    .foregroundStyle(scrubbingTime != nil ? PodLocalTheme.primary : .secondary)
                    .frame(minWidth: 46, alignment: .leading)

                Spacer()

                Button {
                    PodLocalHaptics.impact(.light)
                    player.skipBackward()
                } label: {
                    Image(systemName: PodLocalTheme.skipIconName(backward: true, seconds: skipBack))
                        .font(.system(size: 20, weight: .semibold))
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Skip back \(Int(skipBack)) seconds")

                Button {
                    PodLocalHaptics.impact(.medium)
                    player.togglePlayPause()
                } label: {
                    ZStack {
                        Circle()
                            .fill(PodLocalTheme.brandGradient)
                            .frame(width: 44, height: 44)
                        if player.isLoading || player.isBuffering {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(0.8)
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.white)
                                .offset(x: player.isPlaying ? 0 : 1.5)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")

                Button {
                    PodLocalHaptics.impact(.light)
                    player.skipForward()
                } label: {
                    Image(systemName: PodLocalTheme.skipIconName(backward: false, seconds: skipForward))
                        .font(.system(size: 20, weight: .semibold))
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Skip forward \(Int(skipForward)) seconds")

                Spacer()

                Button {
                    triggerClipHighlight()
                } label: {
                    Image(systemName: clipSavedConfirmation ? "checkmark.circle.fill" : "sparkles")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(clipSavedConfirmation ? PodLocalTheme.successTint : PodLocalTheme.primary)
                        .frame(width: 36, height: 36)
                        .background(
                            (clipSavedConfirmation ? PodLocalTheme.successTint : PodLocalTheme.primary).opacity(0.12),
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clip highlight at current moment")
            }
            .padding(.horizontal, 16)
            .padding(.top, 2)
            .padding(.bottom, 10)
        }
        .background(.ultraThinMaterial)
    }

    // MARK: - Actions

    private func triggerClipHighlight() {
        PodLocalHaptics.success()
        _ = appState.captureCurrentMomentHighlight()

        clipConfirmationTask?.cancel()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            clipSavedConfirmation = true
        }
        clipConfirmationTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                clipSavedConfirmation = false
            }
        }
    }

    private func openNotesForCurrentTrack() {
        guard let track = currentTrack else { return }
        let persisted = appState.persistActiveStreamingEpisodeIfNeeded()
        appState.selectedTab = 0
        appState.navigateToEpisodeID = persisted?.episodeID ?? track.id
        dismiss()
    }

    private func copyCurrentTimestamp(track: NowPlayingTrack) {
        #if canImport(UIKit)
        let ts = TimeFormatting.formatSeconds(appState.player.currentTime)
        let snippet = activeTurn.map { " — \($0.speaker): \($0.text)" } ?? ""
        UIPasteboard.general.string = "[\(ts)] \(track.title)\(snippet)"
        PodLocalHaptics.success()
        appState.showBanner("Copied timestamp [\(ts)]")
        #endif
    }

    private func copyShownotes(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        PodLocalHaptics.success()
        copyShownotesTask?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) {
            copiedShownotes = true
        }
        copyShownotesTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                copiedShownotes = false
            }
        }
        #endif
    }
}

// MARK: - Precision Interactive Scrubber (≥44pt HIG Hit Target)

private struct PrecisionScrubberView: View {
    let currentTime: Double
    let duration: Double
    let chapterMarkers: [Double]
    var sponsorRanges: [(start: Double, end: Double)] = []
    @Binding var scrubbingTime: Double?
    let onSeek: (Double) -> Void

    @State private var isDragging = false
    @State private var dragFraction: Double = 0

    private var safeDuration: Double {
        (duration.isFinite && duration > 0) ? duration : 0
    }

    private var activeFraction: Double {
        if isDragging {
            return min(max(dragFraction, 0), 1)
        }
        guard safeDuration > 0, currentTime.isFinite else { return 0 }
        return min(max(currentTime / safeDuration, 0), 1)
    }

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let trackHeight: CGFloat = isDragging ? 9 : 6
            let thumbDiameter: CGFloat = isDragging ? 18 : 13

            ZStack(alignment: .leading) {
                // Background track
                Capsule()
                    .fill(Color.primary.opacity(0.14))
                    .frame(height: trackHeight)

                // Subtle amber AI sponsor segment markers along the track
                ForEach(Array(sponsorRanges.enumerated()), id: \.offset) { _, range in
                    let segWidth = max(4, width * max(0, range.end - range.start))
                    Capsule()
                        .fill(PodLocalTheme.clipTint.opacity(0.68))
                        .frame(width: segWidth, height: trackHeight)
                        .offset(x: width * range.start)
                }

                // Chapter tick markers along the scrubber
                ForEach(Array(chapterMarkers.enumerated()), id: \.offset) { _, ratio in
                    Rectangle()
                        .fill(Color(.systemBackground).opacity(0.75))
                        .frame(width: 2, height: trackHeight)
                        .offset(x: width * ratio)
                }

                // Active elapsed fill
                Capsule()
                    .fill(PodLocalTheme.brandGradient)
                    .frame(width: max(trackHeight, width * activeFraction), height: trackHeight)

                // Interactive thumb
                Circle()
                    .fill(.white)
                    .frame(width: thumbDiameter, height: thumbDiameter)
                    .shadow(color: PodLocalTheme.primarySolid.opacity(0.35), radius: 5, y: 2)
                    .overlay(
                        Circle()
                            .strokeBorder(PodLocalTheme.primarySolid, lineWidth: isDragging ? 2.5 : 2)
                    )
                    .offset(x: min(max(0, width * activeFraction - thumbDiameter / 2), width - thumbDiameter))
            }
            .frame(height: 44) // Guaranteed >= 44pt HIG hit area
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard safeDuration > 0 else { return }
                        if !isDragging {
                            isDragging = true
                            PodLocalHaptics.impact(.light)
                        }
                        let fraction = min(max(value.location.x / width, 0), 1)
                        dragFraction = fraction
                        scrubbingTime = fraction * safeDuration
                    }
                    .onEnded { value in
                        guard safeDuration > 0 else {
                            isDragging = false
                            scrubbingTime = nil
                            return
                        }
                        let fraction = min(max(value.location.x / width, 0), 1)
                        let targetTime = fraction * safeDuration
                        dragFraction = fraction
                        isDragging = false
                        scrubbingTime = nil
                        PodLocalHaptics.impact(.light)
                        onSeek(targetTime)
                    }
            )
            .animation(.spring(response: 0.22, dampingFraction: 0.8), value: isDragging)
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(TimeFormatting.formatSeconds(activeFraction * safeDuration)) of \(TimeFormatting.formatSeconds(safeDuration))")
        .accessibilityAdjustableAction { direction in
            guard safeDuration > 0 else { return }
            switch direction {
            case .increment:
                onSeek(min(safeDuration, currentTime + 15))
            case .decrement:
                onSeek(max(0, currentTime - 15))
            @unknown default:
                break
            }
        }
    }
}

// MARK: - Playback Speed & Audio Enhancements Sheet (0.75×–3.0× + Voice Boost + Smart Silence Trim)

private struct PlaybackSpeedSheet: View {
    @Environment(\.dismiss) private var dismiss

    let player: AudioPlayerEngine
    @State private var sliderRate: Double
    let onSelectRate: (Float) -> Void
    let onSettingsChanged: () -> Void

    private let quickRates: [Float] = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5]

    init(
        player: AudioPlayerEngine,
        onSelectRate: @escaping (Float) -> Void,
        onSettingsChanged: @escaping () -> Void
    ) {
        self.player = player
        self._sliderRate = State(initialValue: Double(min(max(player.playbackRate, 0.75), 3.0)))
        self.onSelectRate = onSelectRate
        self.onSettingsChanged = onSettingsChanged
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    VStack(spacing: 4) {
                        Text(PodLocalTheme.formatSpeed(Float(sliderRate)))
                            .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(PodLocalTheme.primary)

                        Text("Saved automatically as your default speed")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    // Fine 0.75x - 3.0x slider
                    VStack(spacing: 6) {
                        Slider(value: $sliderRate, in: 0.75...3.0, step: 0.05) { editing in
                            if !editing {
                                PodLocalHaptics.selection()
                                onSelectRate(Float(sliderRate))
                            }
                        }
                        .tint(PodLocalTheme.primary)
                        .onChange(of: sliderRate) { _, newVal in
                            onSelectRate(Float(newVal))
                        }

                        HStack {
                            Text("0.75×")
                            Spacer()
                            Text("1.0×")
                            Spacer()
                            Text("2.0×")
                            Spacer()
                            Text("3.0×")
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 20)

                    // Quick-Pick Chips
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(quickRates, id: \.self) { rate in
                                let isSelected = abs(Float(sliderRate) - rate) < 0.03
                                Button {
                                    PodLocalHaptics.selection()
                                    sliderRate = Double(rate)
                                    onSelectRate(rate)
                                } label: {
                                    Text(PodLocalTheme.formatSpeed(rate))
                                        .font(.subheadline.monospacedDigit().weight(.semibold))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 9)
                                        .foregroundStyle(isSelected ? .white : .primary)
                                        .background(
                                            isSelected ? PodLocalTheme.primarySolid : Color(.secondarySystemGroupedBackground),
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 20)
                    }

                    // Audio Enhancements (Voice Boost + Smart Silence Trim + Time Saved)
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            HStack(spacing: 6) {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(PodLocalTheme.primary)
                                Text("Audio Enhancements")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if player.totalTimeSavedByTrimSeconds >= 1 || player.silenceTrimLevel != .off {
                                PodLocalPillBadge(
                                    text: "Time saved: \(player.formattedTimeSavedByTrim)",
                                    systemImage: "clock.badge.checkmark",
                                    tint: PodLocalTheme.primary
                                )
                            }
                        }

                        Toggle(isOn: Binding(
                            get: { player.voiceBoostEnabled },
                            set: { enabled in
                                PodLocalHaptics.selection()
                                player.setVoiceBoostEnabled(enabled)
                                onSettingsChanged()
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Image(systemName: "waveform.badge.plus")
                                        .foregroundStyle(PodLocalTheme.primary)
                                    Text("Voice Boost")
                                        .font(.subheadline.weight(.semibold))
                                }
                                Text("Enhances spoken vocal clarity across speeds")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tint(PodLocalTheme.primarySolid)

                        Divider()

                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                Image(systemName: "scissors")
                                    .foregroundStyle(PodLocalTheme.primary)
                                Text("Smart Silence Trim")
                                    .font(.subheadline.weight(.semibold))
                            }

                            Picker("Smart Trim", selection: Binding(
                                get: { player.silenceTrimLevel },
                                set: { level in
                                    PodLocalHaptics.selection()
                                    player.setSilenceTrimLevel(level)
                                    onSettingsChanged()
                                }
                            )) {
                                ForEach(AudioPlayerEngine.SilenceTrimLevel.allCases) { level in
                                    Text(level.displayLabel).tag(level)
                                }
                            }
                            .pickerStyle(.segmented)
                        }
                    }
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(PodLocalTheme.subtleBorder, lineWidth: 0.75)
                    )
                    .padding(.horizontal, 20)
                }
                .padding(.top, 10)
                .padding(.bottom, 20)
            }
            .navigationTitle("Speed & Audio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }
}

// MARK: - AirPlay Route Picker Wrapper

private struct AirPlayRoutePickerView: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.activeTintColor = UIColor(PodLocalTheme.primary)
        picker.tintColor = UIColor.label
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.activeTintColor = UIColor(PodLocalTheme.primary)
        uiView.tintColor = UIColor.label
    }
}

// MARK: - Shownotes Timestamp & Link Parser

private struct ShownotesTimestamp: Identifiable, Hashable {
    let id: String
    let rawTime: String
    let seconds: Double
    let label: String?
}

private enum ShownotesParser {
    private static let timestampRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?:\[|\()?\b(\d{1,2}:\d{2}(?::\d{2})?)\b(?:\]|\))?"#,
        options: []
    )

    static func extractTimestamps(from text: String) -> [ShownotesTimestamp] {
        guard !text.isEmpty, let regex = timestampRegex else { return [] }

        var results: [ShownotesTimestamp] = []
        var seenSeconds = Set<Int>()

        let lines = text.components(separatedBy: .newlines)
        for line in lines {
            let trimmedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedLine.isEmpty else { continue }
            let nsLine = trimmedLine as NSString
            let range = NSRange(location: 0, length: nsLine.length)
            let matches = regex.matches(in: trimmedLine, options: [], range: range)

            for match in matches {
                guard match.numberOfRanges >= 2 else { continue }
                let timeRange = match.range(at: 1)
                let rawTime = nsLine.substring(with: timeRange)
                guard let seconds = validatedSeconds(for: rawTime) else { continue }
                let rounded = Int(seconds.rounded())
                guard seenSeconds.insert(rounded).inserted else { continue }

                let afterEnd = match.range.location + match.range.length
                var trailingText = ""
                if afterEnd < nsLine.length {
                    trailingText = nsLine.substring(from: afterEnd)
                }
                let lowerTrimmed = trailingText.trimmingCharacters(in: .whitespaces).lowercased()
                if lowerTrimmed.hasPrefix("am") || lowerTrimmed.hasPrefix("pm") {
                    continue
                }
                let cleanedLabel = cleanLabel(from: trailingText)
                results.append(
                    ShownotesTimestamp(
                        id: "\(rounded)-\(rawTime)",
                        rawTime: rawTime,
                        seconds: seconds,
                        label: cleanedLabel
                    )
                )
                if results.count >= 30 {
                    return results
                }
            }
        }
        return results
    }

    static func attributedParagraph(_ text: String) -> AttributedString {
        var attributed = AttributedString(text)
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return attributed
        }
        let nsText = text as NSString
        let matches = detector.matches(in: text, options: [], range: NSRange(location: 0, length: nsText.length))
        for match in matches {
            guard let url = match.url,
                  let swiftRange = Range(match.range, in: text),
                  let lower = AttributedString.Index(swiftRange.lowerBound, within: attributed),
                  let upper = AttributedString.Index(swiftRange.upperBound, within: attributed) else {
                continue
            }
            attributed[lower..<upper].link = url
            attributed[lower..<upper].underlineStyle = .single
        }
        return attributed
    }

    private static func validatedSeconds(for raw: String) -> Double? {
        let parts = raw.split(separator: ":").compactMap { Int($0) }
        switch parts.count {
        case 2:
            let m = parts[0]
            let s = parts[1]
            guard m >= 0, m < 180, s >= 0, s < 60 else { return nil }
            return Double(m * 60 + s)
        case 3:
            let h = parts[0]
            let m = parts[1]
            let s = parts[2]
            guard h >= 0, h < 24, m >= 0, m < 60, s >= 0, s < 60 else { return nil }
            return Double(h * 3600 + m * 60 + s)
        default:
            return nil
        }
    }

    private static func cleanLabel(from trailing: String) -> String? {
        let separators = CharacterSet(charactersIn: " \t-:–—·•|)]")
        var cleaned = trailing.trimmingCharacters(in: separators)
        // Stop before another timestamp or URL on the same line
        if let urlRange = cleaned.range(of: "http", options: .caseInsensitive) {
            cleaned = String(cleaned[..<urlRange.lowerBound]).trimmingCharacters(in: separators)
        }
        guard !cleaned.isEmpty else { return nil }
        let limit = 30
        if cleaned.count <= limit {
            return cleaned
        }
        let prefix = String(cleaned.prefix(limit))
        if let lastSpace = prefix.lastIndex(of: " "), lastSpace > prefix.startIndex {
            return String(prefix[..<lastSpace]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
        }
        return prefix + "…"
    }
}

// MARK: - Up Next Queue Sheet (Pocket Casts / Overcast Grade)

struct UpNextQueueSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClearQueue = false

    private var totalQueueSeconds: Double {
        appState.upNextQueue.reduce(0) { acc, item in
            acc + (item.durationSeconds.isFinite && item.durationSeconds > 0 ? item.durationSeconds : 0)
        }
    }

    private func formatQueueTotal(_ seconds: Double) -> String {
        guard seconds >= 60 else { return "" }
        let totalMinutes = Int((seconds / 60).rounded())
        let h = totalMinutes / 60
        let m = totalMinutes % 60
        if h > 0 {
            return m > 0 ? "\(h)h \(m)m" : "\(h)h"
        }
        return "\(m)m"
    }

    var body: some View {
        NavigationStack {
            List {
                // Now Playing Mini Card
                if let track = appState.player.currentTrack {
                    Section("Now Playing") {
                        HStack(spacing: 12) {
                            PodcastArtworkView(
                                urlString: track.artworkURL,
                                title: track.podcastTitle,
                                size: 48,
                                cornerRadius: 11
                            )

                            VStack(alignment: .leading, spacing: 3) {
                                Text(track.title)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(2)

                                HStack(spacing: 6) {
                                    LiveWaveformIndicator(
                                        isAnimating: appState.player.isPlaying,
                                        color: PodLocalTheme.primary,
                                        barWidth: 2,
                                        maxHeight: 10
                                    )
                                    Text(track.podcastTitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)

                                    if appState.player.duration > 0 {
                                        Text("·")
                                            .font(.caption)
                                            .foregroundStyle(.tertiary)
                                        Text("-\(TimeFormatting.formatSeconds(appState.player.remainingTime))")
                                            .font(.caption.monospacedDigit().weight(.medium))
                                            .foregroundStyle(PodLocalTheme.primary)
                                            .layoutPriority(1)
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                // Up Next Queue Section
                Section {
                    if appState.upNextQueue.isEmpty {
                        ContentUnavailableView(
                            "Up Next is Empty",
                            systemImage: "text.line.first.and.arrowtriangle.forward",
                            description: Text("Swipe right on any episode in Library or Discover to Play Next, or add episodes to build your listening queue.")
                        )
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(appState.upNextQueue) { item in
                            let isDownloaded: Bool = {
                                if case .downloaded = appState.downloadState(for: item.episodeID) {
                                    return true
                                }
                                return false
                            }()

                            Button {
                                PodLocalHaptics.impact(.medium)
                                appState.playQueuedItem(item)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    PodcastArtworkView(
                                        urlString: item.artworkURL,
                                        title: item.podcastTitle,
                                        size: 44,
                                        cornerRadius: 10
                                    )

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)

                                        HStack(spacing: 6) {
                                            Text(item.podcastTitle)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)

                                            if item.durationSeconds > 0 {
                                                Text("·")
                                                    .font(.caption)
                                                    .foregroundStyle(.tertiary)
                                                Text(TimeFormatting.formatSeconds(item.durationSeconds))
                                                    .font(.caption.monospacedDigit())
                                                    .foregroundStyle(.secondary)
                                                    .layoutPriority(1)
                                            }

                                            if isDownloaded {
                                                Image(systemName: "arrow.down.circle.fill")
                                                    .font(.caption2)
                                                    .foregroundStyle(PodLocalTheme.adaptiveSuccess)
                                            }
                                        }
                                    }

                                    Spacer(minLength: 4)

                                    Image(systemName: "play.circle.fill")
                                        .font(.title3)
                                        .foregroundStyle(PodLocalTheme.primary.opacity(0.85))
                                }
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        .onMove { source, destination in
                            PodLocalHaptics.selection()
                            appState.moveQueueItems(from: source, to: destination)
                        }
                        .onDelete { offsets in
                            PodLocalHaptics.impact(.light)
                            let items = offsets.map { appState.upNextQueue[$0] }
                            for item in items {
                                appState.removeFromQueue(episodeID: item.episodeID)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text(appState.upNextQueue.isEmpty ? "Up Next" : "Up Next (\(appState.upNextQueue.count))")
                        Spacer()
                        let formattedTotal = formatQueueTotal(totalQueueSeconds)
                        if !formattedTotal.isEmpty {
                            Text("\(formattedTotal) total")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(PodLocalTheme.primary)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Up Next Queue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !appState.upNextQueue.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Clear", role: .destructive) {
                            confirmClearQueue = true
                        }
                        .foregroundStyle(.red)
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if appState.upNextQueue.count > 1 {
                        EditButton()
                    }
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .confirmationDialog(
                "Clear Up Next Queue?",
                isPresented: $confirmClearQueue,
                titleVisibility: .visible
            ) {
                Button("Clear All (\(appState.upNextQueue.count))", role: .destructive) {
                    PodLocalHaptics.warning()
                    appState.clearQueue()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes all queued episodes. Your currently playing episode will keep playing.")
            }
        }
    }
}

// MARK: - Hands-Free Voice Ask Sheet (Speech Recognition + Grounded AI + Spoken TTS)

struct VoiceAskSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let episode: EpisodeDetail?

    @State private var voiceService = VoiceAskService()
    @State private var typedQuestion = ""
    @FocusState private var isInputFocused: Bool

    private var askScope: AskAIService.Scope {
        if let episode {
            return .episode(episode)
        }
        return .library(appState.allLoadedEpisodeDetails)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    // Scope Header
                    VStack(spacing: 4) {
                        Text(episode?.displayTitle ?? "Ask Your Podcast Library")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)

                        Text("Playback pauses automatically while you ask and resumes when you close.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 4)

                    // Big Animated Mic Button
                    Button {
                        PodLocalHaptics.impact(.medium)
                        Task {
                            if voiceService.isListening {
                                await voiceService.stopListeningAndSubmit(scope: askScope)
                            } else {
                                await voiceService.startListening()
                            }
                        }
                    } label: {
                        ZStack {
                            if voiceService.isListening {
                                Circle()
                                    .fill(PodLocalTheme.primary.opacity(0.18))
                                    .frame(width: 112, height: 112)
                                    .scaleEffect(voiceService.isListening ? 1.08 : 0.92)
                                    .animation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true), value: voiceService.isListening)
                            }

                            Circle()
                                .fill(voiceService.isListening ? AnyShapeStyle(Color.red) : AnyShapeStyle(PodLocalTheme.brandGradient))
                                .frame(width: 82, height: 82)
                                .shadow(
                                    color: (voiceService.isListening ? Color.red : PodLocalTheme.primarySolid).opacity(0.35),
                                    radius: 14,
                                    y: 5
                                )

                            if voiceService.isThinking {
                                ProgressView()
                                    .tint(.white)
                                    .scaleEffect(1.2)
                            } else {
                                Image(systemName: voiceService.isListening ? "stop.fill" : "mic.fill")
                                    .font(.system(size: 30, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(voiceService.isThinking)
                    .accessibilityLabel(voiceService.isListening ? "Stop listening and ask" : "Start voice question")

                    Text(statusPrompt)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(voiceService.isListening ? .red : PodLocalTheme.primary)

                    // Live Speech Transcript / Error Box
                    if !voiceService.liveTranscript.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Your Question")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                            Text(voiceService.liveTranscript)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .padding(.horizontal, 18)
                    }

                    if let err = voiceService.errorMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(PodLocalTheme.warningTint)
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(PodLocalTheme.warningTint.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .padding(.horizontal, 18)
                    }

                    // Grounded AI Answer + Spoken Reply Control + Citations
                    if !voiceService.lastAnswer.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                HStack(spacing: 5) {
                                    Image(systemName: "sparkles")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(PodLocalTheme.primary)
                                    Text("Answer")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                Button {
                                    PodLocalHaptics.impact(.light)
                                    if voiceService.isSpeaking {
                                        voiceService.stopSpeaking()
                                    } else {
                                        voiceService.speak(voiceService.lastAnswer)
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: voiceService.isSpeaking ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                            .font(.caption2.weight(.semibold))
                                        Text(voiceService.isSpeaking ? "Stop" : "Read Aloud")
                                            .font(.caption2.weight(.semibold))
                                    }
                                    .foregroundStyle(PodLocalTheme.primary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(PodLocalTheme.bilingualBackground, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }

                            Text(voiceService.lastAnswer)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)

                            if !voiceService.lastCitations.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(voiceService.lastCitations.prefix(4)) { citation in
                                            TimestampBadge(label: "\(citation.time) · \(citation.speaker)") {
                                                PodLocalHaptics.impact(.light)
                                                voiceService.stopSpeaking()
                                                Task {
                                                    await appState.jumpToCitation(citation)
                                                }
                                                dismiss()
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PodLocalTheme.bilingualBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(PodLocalTheme.bilingualBorder, lineWidth: 0.75)
                        )
                        .padding(.horizontal, 18)
                    }

                    // Speak Answers Aloud Toggle + Quiet Text Fallback
                    VStack(spacing: 10) {
                        Toggle(isOn: Binding(
                            get: { voiceService.speakAnswersAloud },
                            set: { enabled in
                                voiceService.speakAnswersAloud = enabled
                                if !enabled { voiceService.stopSpeaking() }
                            }
                        )) {
                            HStack(spacing: 6) {
                                Image(systemName: "speaker.wave.2.fill")
                                    .foregroundStyle(PodLocalTheme.primary)
                                Text("Speak Answers Aloud")
                                    .font(.footnote.weight(.semibold))
                            }
                        }
                        .tint(PodLocalTheme.primarySolid)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                        HStack(spacing: 8) {
                            TextField("Or type a question…", text: $typedQuestion)
                                .textFieldStyle(.plain)
                                .font(.subheadline)
                                .focused($isInputFocused)
                                .submitLabel(.send)
                                .onSubmit {
                                    submitTypedQuestion()
                                }

                            Button {
                                submitTypedQuestion()
                            } label: {
                                Image(systemName: "arrow.up.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(
                                        typedQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                            ? Color.secondary.opacity(0.4)
                                            : PodLocalTheme.primarySolid
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(typedQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || voiceService.isThinking)
                            .accessibilityLabel("Send typed question")
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 16)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Voice Ask")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        voiceService.reset()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onDisappear {
                voiceService.reset()
            }
        }
    }

    private var statusPrompt: String {
        if voiceService.isThinking {
            return "Searching episode & grounding answer…"
        }
        if voiceService.isListening {
            return "Listening… Tap to ask"
        }
        if voiceService.isSpeaking {
            return "Speaking answer…"
        }
        return "Tap mic to ask hands-free"
    }

    private func submitTypedQuestion() {
        let q = typedQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isInputFocused = false
        typedQuestion = ""
        Task {
            await voiceService.submitQuestion(q, scope: askScope)
        }
    }
}
