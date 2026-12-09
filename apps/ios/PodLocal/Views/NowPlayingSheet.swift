import AVKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct NowPlayingSheet: View {
    enum PlayerMode: String, CaseIterable, Identifiable {
        case player = "Player"
        case transcript = "Transcript"
        case chapters = "Chapters"

        var id: String { rawValue }
    }

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @Namespace private var modePillNamespace

    @State private var mode: PlayerMode = .player
    @State private var languageMode: LanguageDisplayMode = .bilingual
    @State private var autoFollow: Bool = true
    @State private var showSpeedSheet = false
    @State private var showAskSheet = false
    @State private var clipSavedConfirmation = false
    @State private var clipConfirmationTask: Task<Void, Never>?
    @State private var scrubbingTime: Double?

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

    var body: some View {
        let _ = appState.settingsVersion

        ZStack {
            ambientBackdrop

            if let track = currentTrack {
                VStack(spacing: 0) {
                    topHeaderBar(track: track)
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .padding(.bottom, 8)

                    switch mode {
                    case .player:
                        playerModeContent(track: track)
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
        .sheet(isPresented: $showSpeedSheet) {
            PlaybackSpeedSheet(
                playbackRate: appState.player.playbackRate,
                onSelectRate: { newRate in
                    appState.player.setPlaybackRate(newRate, persistAsDefault: true)
                    appState.notifySettingsChanged()
                }
            )
            .presentationDetents([.height(330)])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showAskSheet) {
            AskAIView(fixedEpisode: activeDetail)
                .environment(appState)
                .presentationDragIndicator(.visible)
        }
        #if DEBUG
        .onAppear {
            if let preview = appState.previewPlayerMode?.lowercased() {
                switch preview {
                case "transcript":
                    mode = .transcript
                case "chapters":
                    mode = .chapters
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

    // MARK: - Top Header Bar & 3-Mode Switcher

    private func topHeaderBar(track: NowPlayingTrack) -> some View {
        HStack(spacing: 10) {
            Button {
                PodLocalHaptics.impact(.light)
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(PodLocalTheme.subtleBorder, lineWidth: 0.75))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss Now Playing")

            Spacer(minLength: 4)

            // 3-Mode Pill Switcher: Player | Transcript | Chapters
            HStack(spacing: 2) {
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
                            .font(.caption.weight(isSelected ? .bold : .semibold))
                            .foregroundStyle(isSelected ? .white : .secondary)
                            .padding(.horizontal, 12)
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
            .padding(3)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(PodLocalTheme.subtleBorder, lineWidth: 0.75))

            Spacer(minLength: 4)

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

                Button(role: .destructive) {
                    PodLocalHaptics.warning()
                    appState.player.stop()
                    dismiss()
                } label: {
                    Label("Stop Playback", systemImage: "stop.circle")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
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

                    // 1-Tap Clip Highlight Pill
                    clipHighlightButton

                    Spacer(minLength: 0)

                    // Precision Interactive Scrubber with live drag timestamp preview
                    VStack(spacing: 4) {
                        PrecisionScrubberView(
                            currentTime: player.currentTime,
                            duration: player.duration,
                            chapterMarkers: chapterProgressMarkers,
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

            // 4. Notes
            Button {
                PodLocalHaptics.impact(.light)
                openNotesForCurrentTrack()
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(canOpenInReader ? .primary : .tertiary)
                        .frame(height: 24)
                    Text("Notes")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(canOpenInReader ? .secondary : .tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open Episode Notes")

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

    // MARK: - Mode 2: Synchronized Transcript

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
                // Transcript Control Strip: Auto-Follow + Original / Bilingual / Target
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
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .foregroundStyle(autoFollow ? .white : .primary)
                        .background(
                            autoFollow ? PodLocalTheme.primarySolid : Color(.secondarySystemGroupedBackground),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 4)

                    if hasTranslation {
                        Picker("Language", selection: $languageMode) {
                            Text("Original").tag(LanguageDisplayMode.original)
                            Text("Bilingual").tag(LanguageDisplayMode.bilingual)
                            Text(targetLanguageLabel).tag(LanguageDisplayMode.translated)
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 230)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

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

    private func transcriptTurnRow(turn: TranscriptTurn, episodeID: String, isActive: Bool) -> some View {
        let isBookmarked = appState.isTurnHighlighted(turn, in: episodeID)
        let showOriginal = languageMode == .bilingual || languageMode == .original || (turn.translation ?? "").isEmpty
        let showTranslation = (languageMode == .bilingual || languageMode == .translated) && !(turn.translation ?? "").isEmpty

        return HStack(alignment: .top, spacing: 10) {
            // Left active purple indicator bar
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(isActive ? PodLocalTheme.primary : Color.clear)
                .frame(width: 3)

            // Main Turn Content (Tap to Seek)
            Button {
                PodLocalHaptics.impact(.light)
                appState.player.seek(to: turn.start)
                if !appState.player.isPlaying {
                    appState.player.resume()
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
                    }

                    if showOriginal {
                        Text(turn.text)
                            .font(.subheadline)
                            .fontWeight(isActive ? .medium : .regular)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if showTranslation, let translation = turn.translation {
                        Text(translation)
                            .font(languageMode == .translated ? .subheadline : .footnote)
                            .foregroundStyle(languageMode == .translated ? .primary : .secondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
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

            // 1-Tap Bookmark Highlight Toggle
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

    // MARK: - Compact Transport Dock (for Transcript & Chapters Modes)

    private var compactTransportDock: some View {
        let player = appState.player
        let skipBack = SharedConfigStore.shared.skipBackwardSeconds
        let skipForward = SharedConfigStore.shared.skipForwardSeconds

        return VStack(spacing: 0) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.primary.opacity(0.08))
                    Rectangle()
                        .fill(PodLocalTheme.brandGradient)
                        .frame(width: max(0, geo.size.width * player.progress))
                }
            }
            .frame(height: 2.5)

            HStack(spacing: 14) {
                Text(TimeFormatting.formatSeconds(player.currentTime))
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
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
            .padding(.vertical, 10)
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
}

// MARK: - Precision Interactive Scrubber (≥44pt HIG Hit Target)

private struct PrecisionScrubberView: View {
    let currentTime: Double
    let duration: Double
    let chapterMarkers: [Double]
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

// MARK: - Playback Speed Sheet (0.75×–3.0× Fine Slider + Quick Chips)

private struct PlaybackSpeedSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var sliderRate: Double
    let onSelectRate: (Float) -> Void

    private let quickRates: [Float] = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5]

    init(playbackRate: Float, onSelectRate: @escaping (Float) -> Void) {
        self._sliderRate = State(initialValue: Double(min(max(playbackRate, 0.75), 3.0)))
        self.onSelectRate = onSelectRate
    }

    var body: some View {
        NavigationStack {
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

                Spacer(minLength: 4)
            }
            .padding(.top, 12)
            .navigationTitle("Playback Speed")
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
