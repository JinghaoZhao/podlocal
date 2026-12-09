import SwiftUI

struct MiniPlayerBar: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if let track = appState.player.currentTrack {
            HStack(spacing: 10) {
                PodcastArtworkView(urlString: track.artworkURL, title: track.podcastTitle, size: 42, cornerRadius: 9)

                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(track.podcastTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Text("·")
                            .foregroundStyle(.secondary)
                        Text(TimeFormatting.formatSeconds(appState.player.currentTime))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(PodLocalTheme.primary)
                    }
                }

                Spacer(minLength: 4)

                Button {
                    appState.player.skip(by: -15)
                } label: {
                    Image(systemName: "gobackward.15")
                        .font(.body.weight(.semibold))
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)

                Button {
                    appState.player.togglePlayPause()
                } label: {
                    Image(systemName: appState.player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(PodLocalTheme.primary, in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(PodLocalTheme.primary.opacity(0.22), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
            .onTapGesture {
                appState.showNowPlayingSheet = true
            }
        }
    }
}

struct NowPlayingSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var isDraggingSlider = false
    @State private var sliderTime: Double = 0

    var body: some View {
        NavigationStack {
            if let track = appState.player.currentTrack {
                VStack(spacing: 24) {
                    Spacer(minLength: 8)

                    PodcastArtworkView(urlString: track.artworkURL, title: track.podcastTitle, size: 220, cornerRadius: 24)
                        .shadow(color: PodLocalTheme.primary.opacity(0.25), radius: 24, y: 12)

                    VStack(spacing: 6) {
                        Text(track.title)
                            .font(.title3.weight(.bold))
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                        Text(track.podcastTitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 20)

                    // Scrubber
                    VStack(spacing: 6) {
                        Slider(
                            value: Binding(
                                get: { isDraggingSlider ? sliderTime : appState.player.currentTime },
                                set: { sliderTime = $0 }
                            ),
                            in: 0...max(appState.player.duration, 1),
                            onEditingChanged: { editing in
                                isDraggingSlider = editing
                                if !editing {
                                    appState.player.seek(to: sliderTime)
                                }
                            }
                        )
                        .tint(PodLocalTheme.primary)

                        HStack {
                            Text(TimeFormatting.formatSeconds(isDraggingSlider ? sliderTime : appState.player.currentTime))
                            Spacer()
                            Text(TimeFormatting.formatSeconds(appState.player.duration))
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 24)

                    // Primary Controls
                    HStack(spacing: 36) {
                        Button {
                            appState.player.skip(by: -15)
                        } label: {
                            Image(systemName: "gobackward.15")
                                .font(.system(size: 28, weight: .medium))
                        }

                        Button {
                            appState.player.togglePlayPause()
                        } label: {
                            Image(systemName: appState.player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                .font(.system(size: 68))
                                .foregroundStyle(PodLocalTheme.primary)
                        }

                        Button {
                            appState.player.skip(by: 15)
                        } label: {
                            Image(systemName: "goforward.15")
                                .font(.system(size: 28, weight: .medium))
                        }
                    }
                    .buttonStyle(.plain)

                    // Speed & Close Controls
                    HStack(spacing: 16) {
                        Button {
                            appState.player.cyclePlaybackRate()
                        } label: {
                            Text(String(format: "%.2g× Speed", appState.player.playbackRate))
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(PodLocalTheme.bilingualBackground, in: Capsule())
                        }

                        Button(role: .destructive) {
                            appState.player.stop()
                            dismiss()
                        } label: {
                            Label("Stop", systemImage: "stop.circle")
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Color.secondary.opacity(0.12), in: Capsule())
                        }
                    }

                    Spacer()
                }
                .navigationTitle("Now Playing")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { dismiss() }
                    }
                }
            }
        }
    }
}
