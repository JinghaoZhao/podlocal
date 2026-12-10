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

        func label(compact: Bool) -> String {
            if self == .shownotes && compact {
                return "Notes"
            }
            return rawValue
        }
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Namespace private var modePillNamespace

    @State private var mode: PlayerMode = .player
    @State private var languageMode: LanguageDisplayMode = .bilingual
    @State private var autoFollow: Bool = true
    @State private var shadowingEnabled: Bool = false // Strictly opt-in; OFF by default!
    @State private var shadowingBlurMode: ShadowingBlurMode = .off
    @State private var revealedTurnIDs: Set<String> = []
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

        GeometryReader { rootGeo in
            let containerWidth = max(rootGeo.size.width, 1)
            let containerHeight = max(rootGeo.size.height, 1)

            Group {
                if let track = currentTrack {
                    VStack(spacing: 0) {
                        topHeaderBar(track: track, containerWidth: containerWidth)
                            .padding(.horizontal, containerWidth < 365 ? 10 : 16)
                            .padding(.top, 12)
                            .padding(.bottom, 8)
                            .frame(width: containerWidth)

                        Group {
                            switch mode {
                            case .player:
                                playerModeContent(
                                    track: track,
                                    containerWidth: containerWidth,
                                    availableHeight: max(containerHeight - 62, 320)
                                )
                                .transition(.opacity)
                            case .shownotes:
                                shownotesModeContent(track: track, containerWidth: containerWidth)
                                    .transition(.opacity)
                            case .transcript:
                                transcriptModeContent(track: track, containerWidth: containerWidth)
                                    .transition(.opacity)
                            case .chapters:
                                chaptersModeContent(track: track, containerWidth: containerWidth)
                                    .transition(.opacity)
                            }
                        }
                        .frame(width: containerWidth)
                        .frame(maxHeight: .infinity)
                        .podLocalAnimation(PodLocalMotion.contentSwap, value: mode)
                    }
                } else {
                    ContentUnavailableView(
                        "Nothing Playing",
                        systemImage: "waveform",
                        description: Text("Pick any episode from Library or Discover to start listening.")
                    )
                    .frame(width: containerWidth, height: containerHeight)
                }
            }
            .frame(width: containerWidth, height: containerHeight)
            .mask {
                Rectangle()
                    .ignoresSafeArea()
            }
        }
        .background {
            ambientBackdrop
        }
        .presentationBackground(PodLocalTheme.canvasBackground)
        .overlay(alignment: .top) {
            PodLocalToastOverlay()
                .padding(.top, 56)
        }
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

    // MARK: - Zero-Overflow Edge-to-Edge Cached Ambient Backdrop

    private var ambientBackdrop: some View {
        GeometryReader { bgGeo in
            let w = max(bgGeo.size.width, 1)
            let h = max(bgGeo.size.height, 1)

            ZStack {
                PodLocalTheme.canvasBackground

                if let track = currentTrack {
                    PodcastArtworkView(
                        urlString: track.artworkURL,
                        title: track.podcastTitle,
                        size: max(w, h),
                        cornerRadius: 0
                    )
                    .frame(width: w, height: h)
                    .clipped()
                    .blur(radius: 56, opaque: true)
                    .opacity(colorScheme == .dark ? 0.26 : 0.12)
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .white, location: 0.0),
                                .init(color: .white.opacity(0.48), location: 0.45),
                                .init(color: .clear, location: 0.86)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // MARK: - Compact-Adaptive Top Header Bar & 4-Mode Switcher

    private func topHeaderBar(track: NowPlayingTrack, containerWidth: CGFloat) -> some View {
        let isUltraCompact = containerWidth < 360
        let buttonSize: CGFloat = isUltraCompact ? 32 : 34

        return HStack(spacing: isUltraCompact ? 4 : 6) {
            Button {
                PodLocalHaptics.impact(.light)
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.primary)
                    .frame(width: buttonSize, height: buttonSize)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(PodLocalTheme.subtleBorder, lineWidth: 0.75))
            }
            .podLocalPressable(scale: 0.92)
            .fixedSize()
            .layoutPriority(2)
            .accessibilityLabel("Dismiss Now Playing")

            Spacer(minLength: 2)

            // 4-Mode Pill Switcher: ViewThatFits guarantees ZERO "..." truncation across all widths & Bold/Dynamic Type!
            ViewThatFits(in: .horizontal) {
                modePillBar(compactLabel: false, fontSize: 12.0, hPad: 10.0)
                modePillBar(compactLabel: true, fontSize: 11.5, hPad: 8.0)
                modePillBar(compactLabel: true, fontSize: 10.5, hPad: 5.5)
            }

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
                    .frame(width: buttonSize, height: buttonSize)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(PodLocalTheme.subtleBorder, lineWidth: 0.75))
            }
            .fixedSize()
            .layoutPriority(2)
            .accessibilityLabel("More playback options")
        }
    }

    private func modePillBar(compactLabel: Bool, fontSize: CGFloat, hPad: CGFloat) -> some View {
        HStack(spacing: 1) {
            ForEach(PlayerMode.allCases) { item in
                let isSelected = mode == item
                Button {
                    guard mode != item else { return }
                    PodLocalHaptics.selection()
                    PodLocalMotion.perform(PodLocalMotion.pillSlide, reduceMotion: reduceMotion) {
                        mode = item
                    }
                } label: {
                    Text(item.label(compact: compactLabel))
                        .font(.system(size: fontSize, weight: isSelected ? .bold : .semibold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(isSelected ? .white : .secondary)
                        .padding(.horizontal, hPad)
                        .padding(.vertical, 7)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(PodLocalTheme.brandGradient)
                                    .matchedGeometryEffect(id: "modePill", in: modePillNamespace)
                            }
                        }
                }
                .podLocalPressable(scale: 0.96)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2.5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(PodLocalTheme.subtleBorder, lineWidth: 0.75))
        .fixedSize(horizontal: true, vertical: false)
    }

    // MARK: - Mode 1: Player (Portrait + Landscape Two-Column)

    @ViewBuilder
    private func playerModeContent(
        track: NowPlayingTrack,
        containerWidth: CGFloat,
        availableHeight: CGFloat
    ) -> some View {
        if containerWidth > (availableHeight + 60) && containerWidth >= 520 {
            landscapePlayerModeContent(
                track: track,
                containerWidth: containerWidth,
                availableHeight: availableHeight
            )
        } else {
            portraitPlayerModeContent(
                track: track,
                containerWidth: containerWidth,
                availableHeight: availableHeight
            )
        }
    }

    private func landscapePlayerModeContent(
        track: NowPlayingTrack,
        containerWidth: CGFloat,
        availableHeight: CGFloat
    ) -> some View {
        let player = appState.player
        let skipBack = SharedConfigStore.shared.skipBackwardSeconds
        let skipForward = SharedConfigStore.shared.skipForwardSeconds
        let hasLiveSubtitles = !allTurns.isEmpty
        let totalWidth = min(containerWidth - 24, 820)
        let leftWidth = max(160, min(totalWidth * 0.40, 290))
        let rightWidth = max(240, totalWidth - leftWidth - 20)
        let artworkSize = min(max(availableHeight * 0.46, 92), min(leftWidth - 24, 200))
        let isShortLandscape = availableHeight < 340
        let displayedTime = scrubbingTime ?? player.currentTime
        let displayedRemaining = player.duration > 0 ? max(player.duration - displayedTime, 0) : 0

        return HStack(alignment: .center, spacing: 20) {
            // Left Column: Artwork + Title + Show + Chapter Pill
            VStack(spacing: isShortLandscape ? 5 : 8) {
                PodcastArtworkView(
                    urlString: track.artworkURL,
                    title: track.podcastTitle,
                    size: artworkSize,
                    cornerRadius: 16
                )
                .scaleEffect((player.isPlaying || reduceMotion) ? 1.0 : 0.93)
                .shadow(
                    color: PodLocalTheme.primarySolid.opacity(player.isPlaying ? 0.24 : 0.12),
                    radius: player.isPlaying ? 14 : 8,
                    y: player.isPlaying ? 6 : 4
                )
                .podLocalAnimation(PodLocalMotion.artworkBreath, value: player.isPlaying)

                Text(track.title)
                    .font((isShortLandscape ? Font.subheadline : Font.headline).weight(.bold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)

                Text(track.podcastTitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if let chapter = activeChapter {
                    Button {
                        PodLocalHaptics.selection()
                        PodLocalMotion.perform(PodLocalMotion.pillSlide, reduceMotion: reduceMotion) {
                            mode = .chapters
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "list.bullet.indent")
                                .font(.caption2.weight(.bold))
                            Text(chapter.title)
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8.5, weight: .bold))
                                .opacity(0.75)
                        }
                        .foregroundStyle(PodLocalTheme.primary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(PodLocalTheme.bilingualBackground, in: Capsule())
                        .overlay(Capsule().strokeBorder(PodLocalTheme.bilingualBorder, lineWidth: 0.75))
                    }
                    .podLocalPressable(scale: 0.96)
                }
            }
            .frame(width: leftWidth)

            // Right Column: Compact Subtitle + Actions + Scrubber + Transport + Utility Dock
            VStack(spacing: isShortLandscape ? 4 : 8) {
                if hasLiveSubtitles && !isShortLandscape {
                    liveSubtitleCard(compact: true)
                }

                HStack(spacing: 8) {
                    clipHighlightButton(compact: true)
                    voiceAskButton(compact: true)
                }

                VStack(spacing: 1) {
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
                            .fixedSize(horizontal: true, vertical: false)

                        Spacer(minLength: 4)

                        if let sleepText = player.formattedSleepTimerRemaining {
                            PodLocalPillBadge(text: sleepText, systemImage: "moon.zzz.fill", tint: PodLocalTheme.primary)
                        } else if abs(player.playbackRate - 1.0) > 0.01 {
                            PodLocalPillBadge(text: PodLocalTheme.formatSpeed(player.playbackRate), tint: PodLocalTheme.primary)
                        } else if appState.isActiveTrackDemoPreview() {
                            PodLocalPillBadge(
                                text: "Demo (\(Int(player.duration.rounded()))s)",
                                systemImage: "waveform",
                                tint: PodLocalTheme.clipTint
                            )
                        }

                        Spacer(minLength: 4)

                        Text(player.duration > 0 ? "-\(TimeFormatting.formatSeconds(displayedRemaining))" : "--:--")
                            .font(.caption.monospacedDigit().weight(scrubbingTime != nil ? .bold : .medium))
                            .foregroundStyle(scrubbingTime != nil ? PodLocalTheme.primary : .secondary)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }

                HStack(spacing: 32) {
                    Button {
                        PodLocalHaptics.impact(.light)
                        player.skipBackward()
                    } label: {
                        Image(systemName: PodLocalTheme.skipIconName(backward: true, seconds: skipBack))
                            .font(.system(size: isShortLandscape ? 22 : 26, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .podLocalPressable(scale: 0.90)
                    .accessibilityLabel("Skip back \(Int(skipBack)) seconds")

                    Button {
                        PodLocalHaptics.impact(.medium)
                        player.togglePlayPause()
                    } label: {
                        ZStack {
                            Circle()
                                .fill(PodLocalTheme.brandGradient)
                                .frame(width: isShortLandscape ? 50 : 60, height: isShortLandscape ? 50 : 60)
                                .shadow(color: PodLocalTheme.primarySolid.opacity(0.32), radius: 10, y: 4)

                            if player.isLoading || player.isBuffering {
                                ProgressView()
                                    .tint(.white)
                                    .scaleEffect(0.95)
                            } else {
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: isShortLandscape ? 20 : 24, weight: .bold))
                                    .foregroundStyle(.white)
                                    .offset(x: player.isPlaying ? 0 : 2)
                                    .contentTransition(.symbolEffect(.replace))
                            }
                        }
                    }
                    .podLocalPressable(scale: 0.92)
                    .podLocalAnimation(PodLocalMotion.quick, value: player.isPlaying)
                    .accessibilityLabel(player.isPlaying ? "Pause" : "Play")

                    Button {
                        PodLocalHaptics.impact(.light)
                        player.skipForward()
                    } label: {
                        Image(systemName: PodLocalTheme.skipIconName(backward: false, seconds: skipForward))
                            .font(.system(size: isShortLandscape ? 22 : 26, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .podLocalPressable(scale: 0.90)
                    .accessibilityLabel("Skip forward \(Int(skipForward)) seconds")
                }

                utilityDock
            }
            .frame(width: rightWidth)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .frame(width: containerWidth, height: availableHeight)
    }

    private func portraitPlayerModeContent(
        track: NowPlayingTrack,
        containerWidth: CGFloat,
        availableHeight: CGFloat
    ) -> some View {
        let player = appState.player
        let skipBack = SharedConfigStore.shared.skipBackwardSeconds
        let skipForward = SharedConfigStore.shared.skipForwardSeconds
        let hasLiveSubtitles = !allTurns.isEmpty
        let isCompactHeight = availableHeight < 680
        let contentWidth = min(containerWidth, 480)
        let horizontalInset: CGFloat = containerWidth < 365 ? 16 : 22
        let dockInset: CGFloat = containerWidth < 365 ? 12 : 16

        let artworkSize: CGFloat = {
            let maxByWidth = max(96, contentWidth - horizontalInset * 2 - 48)
            if isCompactHeight {
                let raw = hasLiveSubtitles
                    ? min(max(availableHeight * 0.14, 72), 96)
                    : min(max(availableHeight * 0.22, 108), 148)
                return min(raw, maxByWidth)
            }
            let ratio: CGFloat = hasLiveSubtitles ? 0.21 : 0.29
            return min(max(availableHeight * ratio, 128), min(224, maxByWidth))
        }()
        let playCircleSize: CGFloat = isCompactHeight ? 58 : 72
        let skipIconSize: CGFloat = isCompactHeight ? 24 : 30
        let displayedTime = scrubbingTime ?? player.currentTime
        let displayedRemaining = player.duration > 0 ? max(player.duration - displayedTime, 0) : 0

        return ScrollView(showsIndicators: false) {
            VStack(spacing: isCompactHeight ? 6 : 10) {
                Spacer(minLength: 0)

                // Spring-animated Artwork (Reduce-Motion safe)
                PodcastArtworkView(
                    urlString: track.artworkURL,
                    title: track.podcastTitle,
                    size: artworkSize,
                    cornerRadius: isCompactHeight ? 16 : PodLocalTheme.Radius.heroArtwork
                )
                .scaleEffect((player.isPlaying || reduceMotion) ? 1.0 : 0.93)
                .shadow(
                    color: PodLocalTheme.primarySolid.opacity(player.isPlaying ? 0.26 : 0.12),
                    radius: player.isPlaying ? (isCompactHeight ? 14 : 24) : 10,
                    y: player.isPlaying ? (isCompactHeight ? 6 : 12) : 5
                )
                .podLocalAnimation(PodLocalMotion.artworkBreath, value: player.isPlaying)

                // Title, Show & Active Chapter Pill
                VStack(spacing: isCompactHeight ? 3 : 6) {
                    Text(track.title)
                        .font(isCompactHeight ? .headline.weight(.bold) : .title3.weight(.bold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)

                    Text(track.podcastTitle)
                        .font(isCompactHeight ? .footnote.weight(.medium) : .subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if let chapter = activeChapter {
                        Button {
                            PodLocalHaptics.selection()
                            PodLocalMotion.perform(PodLocalMotion.pillSlide, reduceMotion: reduceMotion) {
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
                            .padding(.horizontal, 10)
                            .padding(.vertical, isCompactHeight ? 4 : 5)
                            .background(PodLocalTheme.bilingualBackground, in: Capsule())
                            .overlay(
                                Capsule().strokeBorder(PodLocalTheme.bilingualBorder, lineWidth: 0.75)
                            )
                        }
                        .podLocalPressable(scale: 0.96)
                        .padding(.top, isCompactHeight ? 1 : 2)
                        .accessibilityLabel("Active chapter: \(chapter.title). Tap to view all chapters.")
                    }
                }
                .padding(.horizontal, horizontalInset)

                // Live Synced Subtitle Card
                if hasLiveSubtitles {
                    liveSubtitleCard(compact: isCompactHeight)
                        .padding(.horizontal, horizontalInset)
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
                    .padding(.vertical, 7)
                    .background(PodLocalTheme.warningTint.opacity(0.14), in: RoundedRectangle(cornerRadius: PodLocalTheme.Radius.nested, style: .continuous))
                    .padding(.horizontal, horizontalInset)
                }

                // 1-Tap Clip Moment (Warm Brass) + Hands-Free Voice Ask Row
                HStack(spacing: 10) {
                    clipHighlightButton(compact: isCompactHeight)
                    voiceAskButton(compact: isCompactHeight)
                }
                .padding(.horizontal, horizontalInset)

                Spacer(minLength: 0)

                // Precision Interactive Scrubber with live drag timestamp preview & sponsor ticks
                VStack(spacing: isCompactHeight ? 2 : 4) {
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
                            .fixedSize(horizontal: true, vertical: false)

                        Spacer(minLength: 4)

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
                                systemImage: "waveform",
                                tint: PodLocalTheme.clipTint
                            )
                        }

                        Spacer(minLength: 4)

                        Text(player.duration > 0 ? "-\(TimeFormatting.formatSeconds(displayedRemaining))" : "--:--")
                            .font(.caption.monospacedDigit().weight(scrubbingTime != nil ? .bold : .medium))
                            .foregroundStyle(scrubbingTime != nil ? PodLocalTheme.primary : .secondary)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .padding(.horizontal, horizontalInset)

                // Primary Transport Controls
                HStack(spacing: containerWidth < 365 ? 28 : 38) {
                    Button {
                        PodLocalHaptics.impact(.light)
                        player.skipBackward()
                    } label: {
                        Image(systemName: PodLocalTheme.skipIconName(backward: true, seconds: skipBack))
                            .font(.system(size: skipIconSize, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: isCompactHeight ? 44 : 52, height: isCompactHeight ? 44 : 52)
                            .contentShape(Rectangle())
                    }
                    .podLocalPressable(scale: 0.90)
                    .accessibilityLabel("Skip back \(Int(skipBack)) seconds")

                    Button {
                        PodLocalHaptics.impact(.medium)
                        player.togglePlayPause()
                    } label: {
                        ZStack {
                            Circle()
                                .fill(PodLocalTheme.brandGradient)
                                .frame(width: playCircleSize, height: playCircleSize)
                                .shadow(color: PodLocalTheme.primarySolid.opacity(0.35), radius: isCompactHeight ? 10 : 16, y: isCompactHeight ? 4 : 6)

                            if player.isLoading || player.isBuffering {
                                ProgressView()
                                    .tint(.white)
                                    .scaleEffect(isCompactHeight ? 0.95 : 1.15)
                            } else {
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: isCompactHeight ? 23 : 28, weight: .bold))
                                    .foregroundStyle(.white)
                                    .offset(x: player.isPlaying ? 0 : 2)
                                    .contentTransition(.symbolEffect(.replace))
                            }
                        }
                    }
                    .podLocalPressable(scale: 0.92)
                    .podLocalAnimation(PodLocalMotion.quick, value: player.isPlaying)
                    .accessibilityLabel(player.isPlaying ? "Pause" : "Play")

                    Button {
                        PodLocalHaptics.impact(.light)
                        player.skipForward()
                    } label: {
                        Image(systemName: PodLocalTheme.skipIconName(backward: false, seconds: skipForward))
                            .font(.system(size: skipIconSize, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: isCompactHeight ? 44 : 52, height: isCompactHeight ? 44 : 52)
                            .contentShape(Rectangle())
                    }
                    .podLocalPressable(scale: 0.90)
                    .accessibilityLabel("Skip forward \(Int(skipForward)) seconds")
                }

                // 5-Button Utility Dock
                utilityDock
                    .padding(.horizontal, dockInset)
                    .padding(.bottom, isCompactHeight ? 10 : 16)
            }
            .frame(width: contentWidth)
            .frame(width: containerWidth)
            .frame(minHeight: availableHeight)
        }
        .scrollBounceBehavior(.basedOnSize)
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

    private func voiceAskButton(compact: Bool) -> some View {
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
                    .font((compact ? Font.footnote : Font.subheadline).weight(.semibold))
                Text("Voice Ask")
                    .font((compact ? Font.footnote : Font.subheadline).weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, compact ? 12 : 14)
            .padding(.vertical, compact ? 7 : 9)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(PodLocalTheme.subtleBorder, lineWidth: 1))
        }
        .podLocalPressable(scale: 0.96)
        .accessibilityLabel("Voice Ask about this episode")
    }

    private func liveSubtitleCard(compact: Bool) -> some View {
        let turn = activeTurn ?? allTurns.first

        return Button {
            PodLocalHaptics.selection()
            autoFollow = true
            PodLocalMotion.perform(PodLocalMotion.pillSlide, reduceMotion: reduceMotion) {
                mode = .transcript
            }
        } label: {
            VStack(alignment: .leading, spacing: compact ? 4 : 6) {
                HStack(spacing: 6) {
                    if let turn {
                        Text(turn.speaker)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(PodLocalTheme.primary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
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
                        .font((compact ? Font.footnote : Font.subheadline).weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(compact ? 1 : 2)
                        .multilineTextAlignment(.leading)

                    if let translation = turn.translation, !translation.isEmpty {
                        Text(translation)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(compact ? 1 : 2)
                            .multilineTextAlignment(.leading)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, compact ? 12 : 14)
            .padding(.vertical, compact ? 7 : 11)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: PodLocalTheme.Radius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PodLocalTheme.Radius.card, style: .continuous)
                    .strokeBorder(PodLocalTheme.bilingualBorder, lineWidth: 0.9)
            )
        }
        .podLocalPressable(scale: 0.985)
        .accessibilityLabel("Live transcript subtitle. Tap to open full synced transcript.")
    }

    private func clipHighlightButton(compact: Bool) -> some View {
        Button {
            triggerClipHighlight()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: clipSavedConfirmation ? "checkmark.circle.fill" : "bookmark.fill")
                    .font((compact ? Font.footnote : Font.subheadline).weight(.semibold))
                    .contentTransition(.symbolEffect(.replace))
                Text(clipSavedConfirmation ? "Saved to Clips" : "Clip Moment")
                    .font((compact ? Font.footnote : Font.subheadline).weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(clipSavedConfirmation ? .white : PodLocalTheme.clipTint)
            .padding(.horizontal, compact ? 13 : 15)
            .padding(.vertical, compact ? 7 : 9)
            .background {
                if clipSavedConfirmation {
                    Capsule().fill(PodLocalTheme.successTint)
                } else {
                    Capsule().fill(PodLocalTheme.clipTint.opacity(0.13))
                }
            }
            .overlay(
                Capsule()
                    .strokeBorder(
                        clipSavedConfirmation ? Color.clear : PodLocalTheme.clipTint.opacity(0.32),
                        lineWidth: 1
                    )
            )
            .podLocalAnimation(PodLocalMotion.completion, value: clipSavedConfirmation)
        }
        .podLocalPressable(scale: 0.95)
        .accessibilityLabel("Clip moment at current timestamp")
    }

    // MARK: - 5-Button Utility Dock

    private var utilityDock: some View {
        let player = appState.player

        return HStack(spacing: 2) {
            // 1. Speed
            Button {
                PodLocalHaptics.impact(.light)
                showSpeedSheet = true
            } label: {
                VStack(spacing: 4) {
                    Text(PodLocalTheme.formatSpeed(player.playbackRate))
                        .font(.system(size: 15, weight: .bold).monospacedDigit())
                        .contentTransition(.numericText())
                        .foregroundStyle(abs(player.playbackRate - 1.0) > 0.01 ? PodLocalTheme.primary : .primary)
                        .frame(height: 24)
                        .podLocalAnimation(PodLocalMotion.quick, value: player.playbackRate)
                    Text("Speed")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .podLocalPressable(scale: 0.94)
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
                        .contentTransition(.symbolEffect(.replace))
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
                    .lineLimit(1)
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
                                .contentTransition(.numericText())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1)
                                .background(PodLocalTheme.primarySolid, in: Capsule())
                                .offset(x: 8, y: -4)
                                .podLocalAnimation(PodLocalMotion.quick, value: queueCount)
                        }
                    }
                    Text("Queue")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(queueCount > 0 ? PodLocalTheme.primary : .secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .podLocalPressable(scale: 0.94)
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
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .podLocalPressable(scale: 0.94)
            .accessibilityLabel("Ask AI about this episode")
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: PodLocalTheme.Radius.sheetCard, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: PodLocalTheme.Radius.sheetCard, style: .continuous)
                .strokeBorder(PodLocalTheme.subtleBorder, lineWidth: 0.75)
        )
    }

    // MARK: - Mode 2: Shownotes

    private func shownotesModeContent(track: NowPlayingTrack, containerWidth: CGFloat) -> some View {
        let maxColWidth = min(containerWidth, 620)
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
                    .background(PodLocalTheme.cardSurface.opacity(0.92), in: RoundedRectangle(cornerRadius: PodLocalTheme.Radius.card, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: PodLocalTheme.Radius.card, style: .continuous)
                            .strokeBorder(PodLocalTheme.subtleBorder, lineWidth: 0.75)
                    )

                    // 2. Auto-Detected Clickable Timestamp Chips Bar (Unified TimestampBadge!)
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
                                        let pillText = item.label.map { "\(item.rawTime) · \($0)" } ?? item.rawTime
                                        TimestampBadge(label: pillText, isActive: isCurrent) {
                                            appState.player.seek(to: item.seconds)
                                            if !appState.player.isPlaying {
                                                appState.player.resume()
                                            }
                                        }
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
                                            .contentTransition(.symbolEffect(.replace))
                                        Text(copiedShownotes ? "Copied" : "Copy")
                                            .font(.caption2.weight(.semibold))
                                    }
                                    .foregroundStyle(copiedShownotes ? PodLocalTheme.adaptiveSuccess : PodLocalTheme.primary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(
                                        (copiedShownotes ? PodLocalTheme.adaptiveSuccess : PodLocalTheme.primary).opacity(0.12),
                                        in: Capsule()
                                    )
                                }
                                .podLocalPressable(scale: 0.94)
                                .podLocalAnimation(PodLocalMotion.completion, value: copiedShownotes)
                            }
                        }

                        if paragraphs.isEmpty {
                            Text("No shownotes were included in this episode's feed. Generate AI Notes below for structured takeaways, Q&A, glossary, and mindmap.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineSpacing(4.5)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                                    Text(ShownotesParser.attributedParagraph(paragraph))
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                        .lineSpacing(4.5)
                                        .tint(PodLocalTheme.primary)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PodLocalTheme.cardSurface.opacity(0.92), in: RoundedRectangle(cornerRadius: PodLocalTheme.Radius.card, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: PodLocalTheme.Radius.card, style: .continuous)
                            .strokeBorder(PodLocalTheme.subtleBorder, lineWidth: 0.75)
                    )

                    // 4. Key Takeaways Preview (if available) + AI CTA
                    if let takeaways = activeDetail?.notes.takeaways, !takeaways.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                HStack(spacing: 6) {
                                    Image(systemName: "sparkles")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(PodLocalTheme.primary)
                                    Text("Key Takeaways")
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
                                .podLocalPressable(scale: 0.95)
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
                                            .lineSpacing(3.5)
                                            .fixedSize(horizontal: false, vertical: true)
                                        if let tr = item.translation, !tr.isEmpty {
                                            Text(tr)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineSpacing(3.5)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PodLocalTheme.bilingualBackground, in: RoundedRectangle(cornerRadius: PodLocalTheme.Radius.card, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: PodLocalTheme.Radius.card, style: .continuous)
                                .strokeBorder(PodLocalTheme.bilingualBorder, lineWidth: 0.75)
                        )
                    } else if needsAIGeneration {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Image(systemName: "sparkles")
                                    .font(.headline)
                                    .foregroundStyle(PodLocalTheme.primary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Generate Structured AI Notes")
                                        .font(.subheadline.weight(.bold))
                                    Text("Extract Summary, Takeaways, Q&A, Glossary & Mindmap right on your iPhone.")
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
                                    Text(isGenerating ? (statusText ?? "Generating AI notes…") : "Generate AI Notes")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(PodLocalTheme.brandGradient, in: Capsule())
                                .shadow(color: PodLocalTheme.primarySolid.opacity(0.25), radius: 8, y: 3)
                            }
                            .podLocalPressable(scale: 0.97)
                            .podLocalPulse(isActive: isGenerating)
                            .disabled(isGenerating)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PodLocalTheme.bilingualBackground, in: RoundedRectangle(cornerRadius: PodLocalTheme.Radius.card, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: PodLocalTheme.Radius.card, style: .continuous)
                                .strokeBorder(PodLocalTheme.bilingualBorder, lineWidth: 0.9)
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 24)
                .frame(maxWidth: maxColWidth)
                .frame(width: containerWidth)
            }

            compactTransportDock(containerWidth: containerWidth)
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
    private func transcriptModeContent(track: NowPlayingTrack, containerWidth: CGFloat) -> some View {
        let maxColWidth = min(containerWidth, 620)

        if allTurns.isEmpty {
            emptyNotesFallbackView(
                track: track,
                containerWidth: containerWidth,
                icon: "text.alignleft",
                title: "No Synced Transcript Yet",
                message: "Transcribe directly on your iPhone (free on iOS 26+ or via official RSS transcript), or generate full AI Notes.",
                allowDirectTranscribe: true
            )
        } else {
            VStack(spacing: 0) {
                // Transcript Control Strip: ViewThatFits prevents "Auto-Foll..." / "Shadowi..." truncation on all widths!
                ViewThatFits(in: .horizontal) {
                    transcriptControlRow(followTitle: "Auto-Follow", shadowTitle: "Shadowing", showLangLabel: true)
                    transcriptControlRow(followTitle: "Auto-Follow", shadowTitle: "Shadowing", showLangLabel: false)
                    transcriptControlRow(followTitle: "Follow", shadowTitle: "Shadow", showLangLabel: false)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(maxWidth: maxColWidth)

                // Opt-in Shadowing Immersion Controls (ONLY visible when user explicitly enables Shadowing!)
                if shadowingEnabled {
                    shadowingControlStrip
                        .frame(maxWidth: maxColWidth)
                        .transition(PodLocalMotion.inlineRevealTransition(reduceMotion: reduceMotion))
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
                            .frame(maxWidth: maxColWidth)
                            .frame(width: containerWidth)
                        }
                        // User-intent-aware: dragging pauses auto-follow cleanly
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
                                    scrollTranscript(proxy: proxy, to: currentID)
                                }
                            }
                        }
                        .onChange(of: activeTurn?.id) { _, newID in
                            guard autoFollow, let newID else { return }
                            scrollTranscript(proxy: proxy, to: newID)
                        }

                        // Floating "Jump to Live" pill scoped to its own animation (never wraps LazyVStack!)
                        Group {
                            if !autoFollow, let currentID = activeTurn?.id {
                                Button {
                                    PodLocalHaptics.selection()
                                    autoFollow = true
                                    scrollTranscript(proxy: proxy, to: currentID)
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
                                    .shadow(color: PodLocalTheme.primarySolid.opacity(0.35), radius: 10, y: 4)
                                }
                                .podLocalPressable(scale: 0.95)
                                .padding(.trailing, 16)
                                .padding(.bottom, 14)
                                .transition(PodLocalMotion.floatingPillTransition(reduceMotion: reduceMotion))
                            }
                        }
                        .podLocalAnimation(PodLocalMotion.present, value: autoFollow)
                    }
                }

                compactTransportDock(containerWidth: containerWidth)
            }
        }
    }

    private func transcriptControlRow(followTitle: String, shadowTitle: String, showLangLabel: Bool) -> some View {
        HStack(spacing: 8) {
            Button {
                PodLocalHaptics.selection()
                autoFollow.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: autoFollow ? "location.fill" : "location")
                        .font(.caption.weight(.semibold))
                        .contentTransition(.symbolEffect(.replace))
                    Text(followTitle)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .foregroundStyle(autoFollow ? .white : .primary)
                .background(
                    autoFollow ? PodLocalTheme.primarySolid : PodLocalTheme.elevatedSurface,
                    in: Capsule()
                )
            }
            .podLocalPressable(scale: 0.95)
            .podLocalAnimation(PodLocalMotion.quick, value: autoFollow)
            .fixedSize()
            .accessibilityLabel("Auto-Follow transcript")

            if !allTurns.isEmpty {
                Button {
                    PodLocalHaptics.selection()
                    PodLocalMotion.perform(PodLocalMotion.expand, reduceMotion: reduceMotion) {
                        shadowingEnabled.toggle()
                        if !shadowingEnabled {
                            appState.player.clearLoopRange()
                            shadowingBlurMode = .off
                            revealedTurnIDs.removeAll()
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: shadowingEnabled ? "graduationcap.fill" : "graduationcap")
                            .font(.caption.weight(.semibold))
                            .contentTransition(.symbolEffect(.replace))
                        Text(shadowTitle)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .foregroundStyle(shadowingEnabled ? .white : .secondary)
                    .background(
                        shadowingEnabled ? PodLocalTheme.primarySolid : PodLocalTheme.elevatedSurface,
                        in: Capsule()
                    )
                }
                .podLocalPressable(scale: 0.95)
                .fixedSize()
                .accessibilityLabel(shadowingEnabled ? "Turn off Shadowing Mode" : "Turn on Shadowing Mode")
            }

            Spacer(minLength: 4)

            if hasTranslation {
                let currentLangLabel = languageMode == .translated ? targetLanguageLabel : languageMode.rawValue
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
                        if showLangLabel {
                            Text(currentLangLabel)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                    }
                    .foregroundStyle(PodLocalTheme.primary)
                    .padding(.horizontal, showLangLabel ? 10 : 9)
                    .padding(.vertical, 6)
                    .background(PodLocalTheme.bilingualBackground, in: Capsule())
                    .overlay(Capsule().strokeBorder(PodLocalTheme.bilingualBorder, lineWidth: 0.75))
                }
                .fixedSize()
                .accessibilityLabel("Transcript language: \(currentLangLabel)")
            }
        }
    }

    private func scrollTranscript(proxy: ScrollViewProxy, to id: String) {
        if reduceMotion {
            proxy.scrollTo(id, anchor: .center)
        } else {
            withAnimation(PodLocalMotion.scrollFollow) {
                proxy.scrollTo(id, anchor: .center)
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
                    .background(PodLocalTheme.elevatedSurface, in: Capsule())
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
                                isSelected ? PodLocalTheme.primarySolid : PodLocalTheme.elevatedSurface,
                                in: Capsule()
                            )
                    }
                    .podLocalPressable(scale: 0.94)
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
                    .podLocalPressable(scale: 0.94)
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
        let isSavedAsCard = shadowingEnabled && appState.isTurnInStudyDeck(turn, episodeID: episodeID)

        return HStack(alignment: .top, spacing: 10) {
            // Left active Iris indicator bar
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(isActive ? PodLocalTheme.primary : Color.clear)
                .frame(width: 3)

            // Main Turn Content (Tap to Seek, or tap blurred text to reveal when Shadowing)
            Button {
                if blurOriginal || blurTarget {
                    PodLocalHaptics.selection()
                    _ = revealedTurnIDs.insert(turn.id)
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
                            .lineSpacing(4.0)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .blur(radius: blurOriginal ? 5.5 : 0)
                    }

                    if showTranslation, let translation = turn.translation {
                        Text(translation)
                            .font(languageMode == .translated ? .subheadline : .footnote)
                            .foregroundStyle(languageMode == .translated ? .primary : .secondary)
                            .lineSpacing(4.0)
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

            // Action Column: Warm Brass Bookmark (always) + Opt-In Loop & Reversible Study Card ONLY when Shadowing is ON!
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
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(isBookmarked ? PodLocalTheme.clipTint : .secondary)
                        .frame(width: 34, height: 34)
                        .background(
                            isBookmarked ? PodLocalTheme.clipTint.opacity(0.14) : Color.clear,
                            in: Circle()
                        )
                        .contentShape(Rectangle())
                }
                .podLocalPressable(scale: 0.90)
                .accessibilityLabel(isBookmarked ? "Remove clip bookmark" : "Bookmark turn to My Clips")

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
                    .podLocalPressable(scale: 0.90)
                    .accessibilityLabel(isLoopingThisTurn ? "Stop looping sentence" : "Loop sentence")

                    Button {
                        let added = appState.toggleStudyCard(from: turn, episodeID: episodeID)
                        if added {
                            PodLocalHaptics.success()
                        } else {
                            PodLocalHaptics.impact(.light)
                        }
                    } label: {
                        Image(systemName: isSavedAsCard ? "checkmark.circle.fill" : "rectangle.on.rectangle.angled")
                            .font(.system(size: 14, weight: .semibold))
                            .contentTransition(.symbolEffect(.replace))
                            .foregroundStyle(isSavedAsCard ? PodLocalTheme.adaptiveSuccess : PodLocalTheme.primary)
                            .frame(width: 32, height: 32)
                            .background(
                                (isSavedAsCard ? PodLocalTheme.adaptiveSuccess : PodLocalTheme.primary).opacity(0.12),
                                in: Circle()
                            )
                            .contentShape(Rectangle())
                    }
                    .podLocalPressable(scale: 0.90)
                    .accessibilityLabel(isSavedAsCard ? "Remove from Study Deck" : "Save to Study Deck")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background {
            RoundedRectangle(cornerRadius: PodLocalTheme.Radius.card, style: .continuous)
                .fill(
                    isActive
                        ? PodLocalTheme.primary.opacity(colorScheme == .dark ? 0.16 : 0.08)
                        : PodLocalTheme.cardSurface.opacity(0.84)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: PodLocalTheme.Radius.card, style: .continuous)
                        .strokeBorder(
                            isActive ? PodLocalTheme.primary.opacity(0.45) : PodLocalTheme.subtleBorder,
                            lineWidth: isActive ? 1.2 : 0.75
                        )
                )
                .podLocalAnimation(PodLocalMotion.quick, value: isActive)
        }
    }

    // MARK: - Mode 4: Chapters

    @ViewBuilder
    private func chaptersModeContent(track: NowPlayingTrack, containerWidth: CGFloat) -> some View {
        let maxColWidth = min(containerWidth, 620)

        if chapters.isEmpty {
            emptyNotesFallbackView(
                track: track,
                containerWidth: containerWidth,
                icon: "list.bullet.rectangle.portrait",
                title: "No Chapters Yet",
                message: "Chapters appear automatically for AI-analyzed episodes. Generate AI Notes to browse structured chapters."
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
                .frame(maxWidth: maxColWidth)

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
                        .frame(maxWidth: maxColWidth)
                        .frame(width: containerWidth)
                    }
                    .onAppear {
                        if let activeID = activeChapter?.id {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                                scrollTranscript(proxy: proxy, to: activeID)
                            }
                        }
                    }
                }

                compactTransportDock(containerWidth: containerWidth)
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
                    RoundedRectangle(cornerRadius: PodLocalTheme.Radius.nested, style: .continuous)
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
                            .fixedSize(horizontal: true, vertical: false)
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
                    ? PodLocalTheme.primary.opacity(colorScheme == .dark ? 0.16 : 0.08)
                    : PodLocalTheme.cardSurface.opacity(0.86),
                in: RoundedRectangle(cornerRadius: PodLocalTheme.Radius.card, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: PodLocalTheme.Radius.card, style: .continuous)
                    .strokeBorder(
                        isActive ? PodLocalTheme.primary.opacity(0.48) : PodLocalTheme.subtleBorder,
                        lineWidth: isActive ? 1.25 : 0.75
                    )
            )
        }
        .podLocalPressable(scale: 0.985)
    }

    // MARK: - Empty State Fallback (Raw RSS Streams)

    private func emptyNotesFallbackView(
        track: NowPlayingTrack,
        containerWidth: CGFloat,
        icon: String,
        title: String,
        message: String,
        allowDirectTranscribe: Bool = false
    ) -> some View {
        let isGenerating = appState.generatingEpisodeIDs.contains(track.id)
        let statusText = appState.generationStatusByEpisode[track.id]
        let aiReady = SharedConfigStore.shared.isActiveAIReady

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

                if allowDirectTranscribe && !aiReady {
                    Button {
                        PodLocalHaptics.impact(.medium)
                        Task {
                            let persisted = appState.persistActiveStreamingEpisodeIfNeeded()
                            await appState.transcribeOnlyOnDevice(for: persisted?.episodeID ?? track.id)
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if isGenerating {
                                ProgressView()
                                    .tint(.white)
                                    .scaleEffect(0.85)
                            } else {
                                Image(systemName: "waveform")
                            }
                            Text(isGenerating ? (statusText ?? "Transcribing audio…") : "Transcribe Audio (Free)")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .background(PodLocalTheme.brandGradient, in: Capsule())
                        .shadow(color: PodLocalTheme.primarySolid.opacity(0.28), radius: 10, y: 4)
                    }
                    .podLocalPressable(scale: 0.96)
                    .podLocalPulse(isActive: isGenerating)
                    .disabled(isGenerating)
                    .padding(.top, 4)
                } else {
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
                            Text(isGenerating ? (statusText ?? "Generating AI notes…") : "Generate AI Notes")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .background(PodLocalTheme.brandGradient, in: Capsule())
                        .shadow(color: PodLocalTheme.primarySolid.opacity(0.28), radius: 10, y: 4)
                    }
                    .podLocalPressable(scale: 0.96)
                    .podLocalPulse(isActive: isGenerating)
                    .disabled(isGenerating)
                    .padding(.top, 4)

                    if allowDirectTranscribe && !isGenerating {
                        Button {
                            PodLocalHaptics.impact(.light)
                            Task {
                                let persisted = appState.persistActiveStreamingEpisodeIfNeeded()
                                await appState.transcribeOnlyOnDevice(for: persisted?.episodeID ?? track.id)
                            }
                        } label: {
                            Label("Transcribe Only (No LLM Call)", systemImage: "waveform")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(PodLocalTheme.primary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(PodLocalTheme.bilingualBackground, in: Capsule())
                        }
                        .podLocalPressable(scale: 0.96)
                    }
                }

                Button {
                    PodLocalHaptics.selection()
                    PodLocalMotion.perform(PodLocalMotion.pillSlide, reduceMotion: reduceMotion) {
                        mode = .player
                    }
                } label: {
                    Text("Back to Player")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PodLocalTheme.primary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }
                .podLocalPressable(scale: 0.96)
            }
            .padding(24)
            .frame(maxWidth: min(containerWidth, 480))

            Spacer()

            compactTransportDock(containerWidth: containerWidth)
        }
    }

    // MARK: - Compact Transport Dock (Shownotes, Transcript & Chapters Modes)

    private func compactTransportDock(containerWidth: CGFloat) -> some View {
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
            // Interactive compact scrubber strip (≥28pt hit target, full-bleed 3pt/5pt visual bar)
            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.10))
                        .background(Color.primary.opacity(0.10), ignoresSafeAreaEdges: .horizontal)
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
            .frame(height: 28)

            HStack(spacing: 14) {
                Text(TimeFormatting.formatSeconds(displayedTime))
                    .font(.caption.monospacedDigit().weight(scrubbingTime != nil ? .bold : .medium))
                    .foregroundStyle(scrubbingTime != nil ? PodLocalTheme.primary : .secondary)
                    .fixedSize(horizontal: true, vertical: false)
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
                .podLocalPressable(scale: 0.90)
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
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }
                }
                .podLocalPressable(scale: 0.92)
                .podLocalAnimation(PodLocalMotion.quick, value: player.isPlaying)
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")

                Button {
                    PodLocalHaptics.impact(.light)
                    player.skipForward()
                } label: {
                    Image(systemName: PodLocalTheme.skipIconName(backward: false, seconds: skipForward))
                        .font(.system(size: 20, weight: .semibold))
                        .frame(width: 36, height: 36)
                }
                .podLocalPressable(scale: 0.90)
                .accessibilityLabel("Skip forward \(Int(skipForward)) seconds")

                Spacer()

                Button {
                    triggerClipHighlight()
                } label: {
                    Image(systemName: clipSavedConfirmation ? "checkmark.circle.fill" : "bookmark.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(clipSavedConfirmation ? PodLocalTheme.adaptiveSuccess : PodLocalTheme.clipTint)
                        .frame(width: 36, height: 36)
                        .background(
                            (clipSavedConfirmation ? PodLocalTheme.adaptiveSuccess : PodLocalTheme.clipTint).opacity(0.13),
                            in: Circle()
                        )
                }
                .podLocalPressable(scale: 0.90)
                .podLocalAnimation(PodLocalMotion.completion, value: clipSavedConfirmation)
                .accessibilityLabel("Clip moment at current timestamp")
            }
            .padding(.horizontal, 16)
            .padding(.top, -12)
            .padding(.bottom, 10)
            .frame(maxWidth: min(containerWidth, 620))
        }
        .frame(width: containerWidth)
        .background(.ultraThinMaterial, ignoresSafeAreaEdges: [.bottom, .horizontal])
    }

    // MARK: - Actions

    private func triggerClipHighlight() {
        PodLocalHaptics.success()
        _ = appState.captureCurrentMomentHighlight()

        clipConfirmationTask?.cancel()
        PodLocalMotion.perform(PodLocalMotion.completion, reduceMotion: reduceMotion) {
            clipSavedConfirmation = true
        }
        clipConfirmationTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            PodLocalMotion.perform(PodLocalMotion.quick, reduceMotion: reduceMotion) {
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
        PodLocalMotion.perform(PodLocalMotion.completion, reduceMotion: reduceMotion) {
            copiedShownotes = true
        }
        copyShownotesTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            PodLocalMotion.perform(PodLocalMotion.quick, reduceMotion: reduceMotion) {
                copiedShownotes = false
            }
        }
        #endif
    }
}

// MARK: - Precision Interactive Scrubber (≥44pt HIG Hit Target + Marker Haptics)

private struct PrecisionScrubberView: View {
    let currentTime: Double
    let duration: Double
    let chapterMarkers: [Double]
    var sponsorRanges: [(start: Double, end: Double)] = []
    @Binding var scrubbingTime: Double?
    let onSeek: (Double) -> Void

    @State private var isDragging = false
    @State private var dragFraction: Double = 0
    @State private var lastCrossedMarkerIndex: Int?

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

                // Subtle Warm Brass AI sponsor segment markers along the track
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
                        .fill(PodLocalTheme.canvasBackground.opacity(0.8))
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
                            lastCrossedMarkerIndex = nil
                            PodLocalHaptics.impact(.light)
                        }
                        let fraction = min(max(value.location.x / width, 0), 1)
                        dragFraction = fraction
                        scrubbingTime = fraction * safeDuration

                        // Subtle debounced selection haptic when crossing a chapter marker
                        if let markerIdx = chapterMarkers.firstIndex(where: { abs($0 - fraction) < 0.014 }) {
                            if lastCrossedMarkerIndex != markerIdx {
                                lastCrossedMarkerIndex = markerIdx
                                PodLocalHaptics.selection()
                            }
                        } else {
                            lastCrossedMarkerIndex = nil
                        }
                    }
                    .onEnded { value in
                        guard safeDuration > 0 else {
                            isDragging = false
                            scrubbingTime = nil
                            lastCrossedMarkerIndex = nil
                            return
                        }
                        let fraction = min(max(value.location.x / width, 0), 1)
                        let targetTime = fraction * safeDuration
                        dragFraction = fraction
                        isDragging = false
                        scrubbingTime = nil
                        lastCrossedMarkerIndex = nil
                        PodLocalHaptics.impact(.light)
                        onSeek(targetTime)
                    }
            )
            .podLocalAnimation(PodLocalMotion.interactive, value: isDragging)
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
                            .contentTransition(.numericText())
                            .foregroundStyle(PodLocalTheme.primary)
                            .podLocalAnimation(PodLocalMotion.quick, value: sliderRate)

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
                                            isSelected ? PodLocalTheme.primarySolid : PodLocalTheme.elevatedSurface,
                                            in: Capsule()
                                        )
                                }
                                .podLocalPressable(scale: 0.94)
                            }
                        }
                        .padding(.horizontal, 20)
                    }

                    // Audio Enhancements (Voice Boost + Smart Silence Trim + Honest Time Saved)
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
                            if player.totalTimeSavedByTrimSeconds >= 5 {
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
                    .background(PodLocalTheme.cardSurface, in: RoundedRectangle(cornerRadius: PodLocalTheme.Radius.card, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: PodLocalTheme.Radius.card, style: .continuous)
                            .strokeBorder(PodLocalTheme.subtleBorder, lineWidth: 0.75)
                    )
                    .padding(.horizontal, 20)
                }
                .padding(.top, 10)
                .padding(.bottom, 20)
            }
            .background(PodLocalTheme.canvasBackground)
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

// MARK: - Up Next Queue Sheet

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
                                            .fixedSize(horizontal: true, vertical: false)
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
                                        cornerRadius: PodLocalTheme.Radius.nested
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
                                                    .fixedSize(horizontal: true, vertical: false)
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

// MARK: - Hands-Free Voice Ask Sheet (Reduce-Motion Safe Speech + Grounded AI + TTS)

struct VoiceAskSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let episode: EpisodeDetail?

    @State private var voiceService = VoiceAskService()
    @State private var typedQuestion = ""
    @State private var errorShakeCount = 0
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

                    // Big Animated Mic Button (Reduce-Motion Safe Pulse Halo!)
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
                                    .fill(PodLocalTheme.primary.opacity(0.20))
                                    .frame(width: 112, height: 112)
                                    .podLocalPulse(isActive: voiceService.isListening)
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
                                    .contentTransition(.symbolEffect(.replace))
                            }
                        }
                    }
                    .podLocalPressable(scale: 0.93)
                    .podLocalAnimation(PodLocalMotion.quick, value: voiceService.isListening)
                    .disabled(voiceService.isThinking)
                    .accessibilityLabel(voiceService.isListening ? "Stop listening and ask" : "Start voice question")

                    Text(statusPrompt)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(voiceService.isListening ? .red : PodLocalTheme.primary)

                    // Live Speech Transcript Box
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
                        .background(PodLocalTheme.cardSurface, in: RoundedRectangle(cornerRadius: PodLocalTheme.Radius.card, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: PodLocalTheme.Radius.card, style: .continuous)
                                .strokeBorder(PodLocalTheme.subtleBorder, lineWidth: 0.75)
                        )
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
                        .background(PodLocalTheme.warningTint.opacity(0.14), in: RoundedRectangle(cornerRadius: PodLocalTheme.Radius.nested, style: .continuous))
                        .padding(.horizontal, 18)
                        .podLocalErrorShake(trigger: errorShakeCount)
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
                                            .contentTransition(.symbolEffect(.replace))
                                        Text(voiceService.isSpeaking ? "Stop" : "Read Aloud")
                                            .font(.caption2.weight(.semibold))
                                    }
                                    .foregroundStyle(PodLocalTheme.primary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(PodLocalTheme.bilingualBackground, in: Capsule())
                                }
                                .podLocalPressable(scale: 0.94)
                            }

                            Text(voiceService.lastAnswer)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .lineSpacing(4.0)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)

                            if !voiceService.lastCitations.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(voiceService.lastCitations.prefix(4)) { citation in
                                            TimestampBadge(label: "\(citation.time) · \(citation.speaker)") {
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
                        .background(PodLocalTheme.bilingualBackground, in: RoundedRectangle(cornerRadius: PodLocalTheme.Radius.card, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: PodLocalTheme.Radius.card, style: .continuous)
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
                        .background(PodLocalTheme.cardSurface, in: RoundedRectangle(cornerRadius: PodLocalTheme.Radius.nested, style: .continuous))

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
                            .podLocalPressable(scale: 0.90)
                            .disabled(typedQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || voiceService.isThinking)
                            .accessibilityLabel("Send typed question")
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(PodLocalTheme.cardSurface, in: RoundedRectangle(cornerRadius: PodLocalTheme.Radius.nested, style: .continuous))
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 16)
                }
            }
            .background(PodLocalTheme.canvasBackground)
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
            .onChange(of: voiceService.errorMessage) { _, newErr in
                if newErr != nil {
                    PodLocalHaptics.warning()
                    errorShakeCount += 1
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
