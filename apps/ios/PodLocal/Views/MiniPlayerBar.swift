import SwiftUI

struct MiniPlayerBar: View {
    @Environment(AppState.self) private var appState
    @State private var showQueueSheet = false

    private var activeDetail: EpisodeDetail? {
        guard let trackID = appState.player.currentTrack?.id else { return nil }
        if appState.activeEpisodeDetail?.episodeID == trackID {
            return appState.activeEpisodeDetail
        }
        return appState.episodeDetails[trackID]
    }

    private var activeChapterTitle: String? {
        guard let chapters = activeDetail?.notes.chapters, !chapters.isEmpty else { return nil }
        return appState.player.activeChapter(in: chapters)?.title
    }

    private var timeReadout: String {
        let player = appState.player
        if player.duration > 0 {
            return "-\(TimeFormatting.formatSeconds(player.remainingTime))"
        }
        return TimeFormatting.formatSeconds(player.currentTime)
    }

    var body: some View {
        let _ = appState.settingsVersion
        let player = appState.player
        let skipBack = SharedConfigStore.shared.skipBackwardSeconds
        let skipForward = SharedConfigStore.shared.skipForwardSeconds

        if let track = player.currentTrack {
            let dlState = appState.downloadState(for: track.id)
            let isDownloaded: Bool = {
                if case .downloaded = dlState { return true }
                return false
            }()

            VStack(spacing: 0) {
                // Hairline live progress bar along the top edge
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(Color.primary.opacity(0.08))
                        Rectangle()
                            .fill(PodLocalTheme.brandGradient)
                            .frame(width: max(0, geo.size.width * player.progress))
                    }
                }
                .frame(height: 2.5)

                HStack(spacing: 10) {
                    // Artwork + Title/Chapter/Time tap target to open NowPlayingSheet
                    Button {
                        PodLocalHaptics.impact(.light)
                        appState.showNowPlayingSheet = true
                    } label: {
                        HStack(spacing: 10) {
                            PodcastArtworkView(
                                urlString: track.artworkURL,
                                title: track.podcastTitle,
                                size: 42,
                                cornerRadius: PodLocalTheme.Radius.nested
                            )
                            .shadow(color: .black.opacity(0.14), radius: 4, y: 2)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)

                                HStack(spacing: 5) {
                                    if player.isPlaying && !player.isBuffering {
                                        LiveWaveformIndicator(
                                            isAnimating: true,
                                            color: PodLocalTheme.primary,
                                            barWidth: 2,
                                            maxHeight: 9
                                        )
                                    }

                                    Text(activeChapterTitle ?? track.podcastTitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .layoutPriority(-1)

                                    Text("·")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)

                                    Text(timeReadout)
                                        .font(.caption.monospacedDigit().weight(.medium))
                                        .foregroundStyle(PodLocalTheme.primary)
                                        .fixedSize(horizontal: true, vertical: false)
                                        .layoutPriority(2)

                                    if isDownloaded {
                                        Image(systemName: "arrow.down.circle.fill")
                                            .font(.system(size: 10))
                                            .foregroundStyle(PodLocalTheme.adaptiveSuccess)
                                    }

                                    if player.isSleepTimerActive {
                                        Image(systemName: "moon.zzz.fill")
                                            .font(.system(size: 10))
                                            .foregroundStyle(PodLocalTheme.primary)
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .podLocalPressable(scale: 0.985)
                    .accessibilityLabel("Now Playing: \(track.title). Double tap to open player.")

                    // Compact Transport Controls: Skip Back, Play/Pause (or Buffering), Skip Forward
                    HStack(spacing: 4) {
                        Button {
                            PodLocalHaptics.impact(.light)
                            player.skipBackward()
                        } label: {
                            Image(systemName: PodLocalTheme.skipIconName(backward: true, seconds: skipBack))
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 32, height: 36)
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
                                    .frame(width: 36, height: 36)
                                    .shadow(color: PodLocalTheme.primarySolid.opacity(0.28), radius: 6, y: 2)

                                if player.isLoading || player.isBuffering {
                                    ProgressView()
                                        .tint(.white)
                                        .scaleEffect(0.75)
                                } else {
                                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(.white)
                                        .offset(x: player.isPlaying ? 0 : 1)
                                        .contentTransition(.symbolEffect(.replace))
                                }
                            }
                            .frame(width: 38, height: 38)
                            .contentShape(Circle())
                        }
                        .podLocalPressable(scale: 0.92)
                        .podLocalAnimation(PodLocalMotion.quick, value: player.isPlaying)
                        .accessibilityLabel(player.isPlaying ? "Pause" : "Play")

                        Button {
                            PodLocalHaptics.impact(.light)
                            player.skipForward()
                        } label: {
                            Image(systemName: PodLocalTheme.skipIconName(backward: false, seconds: skipForward))
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 32, height: 36)
                                .contentShape(Rectangle())
                        }
                        .podLocalPressable(scale: 0.90)
                        .accessibilityLabel("Skip forward \(Int(skipForward)) seconds")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
            }
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: PodLocalTheme.Radius.sheetCard, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PodLocalTheme.Radius.sheetCard, style: .continuous)
                    .strokeBorder(PodLocalTheme.bilingualBorder, lineWidth: 0.9)
            )
            .shadow(color: .black.opacity(0.14), radius: 14, y: 5)
            .contextMenu {
                Button {
                    appState.showNowPlayingSheet = true
                } label: {
                    Label("Open Full Player", systemImage: "waveform")
                }

                Button {
                    let persisted = appState.persistActiveStreamingEpisodeIfNeeded()
                    appState.selectedTab = 0
                    appState.navigateToEpisodeID = persisted?.episodeID ?? track.id
                } label: {
                    Label("Open Episode Notes", systemImage: "doc.text.magnifyingglass")
                }

                Button {
                    showQueueSheet = true
                } label: {
                    let count = appState.upNextQueue.count
                    Label(count > 0 ? "Up Next Queue (\(count))" : "Up Next Queue", systemImage: "text.line.first.and.arrowtriangle.forward")
                }

                downloadMenuAction(for: track.id, state: dlState)

                Divider()

                Button(role: .destructive) {
                    PodLocalHaptics.warning()
                    appState.player.stop()
                } label: {
                    Label("Stop Playback", systemImage: "stop.circle")
                }
            }
            .sheet(isPresented: $showQueueSheet) {
                UpNextQueueSheet()
                    .environment(appState)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
    }

    @ViewBuilder
    private func downloadMenuAction(for episodeID: String, state: DownloadState) -> some View {
        switch state {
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
                appState.cancelDownload(for: episodeID)
            } label: {
                Label("Cancel Download (\(Int(progress * 100))%)", systemImage: "xmark.circle")
            }
        case .downloaded:
            Button(role: .destructive) {
                appState.removeDownload(for: episodeID)
            } label: {
                Label("Remove Offline Download", systemImage: "trash")
            }
        }
    }
}
