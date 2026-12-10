import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct RootTabView: View {
    @Environment(AppState.self) private var appState
    @State private var isKeyboardVisible = false
    @State private var showIntentVoiceAskSheet = false
    @State private var wasPlayingBeforeIntentVoiceAsk = false

    private var shouldShowMiniPlayer: Bool {
        appState.player.currentTrack != nil && !isKeyboardVisible
    }

    var body: some View {
        @Bindable var bindableState = appState

        TabView(selection: $bindableState.selectedTab) {
            tabWithMiniPlayer {
                LibraryView()
            }
            .tabItem {
                Label("Library", systemImage: "books.vertical.fill")
            }
            .tag(0)

            tabWithMiniPlayer {
                DiscoverView()
            }
            .tabItem {
                Label("Discover", systemImage: "magnifyingglass")
            }
            .tag(1)

            tabWithMiniPlayer {
                AskAIView(fixedEpisode: nil)
            }
            .tabItem {
                Label("Ask AI", systemImage: "sparkles")
            }
            .tag(2)

            tabWithMiniPlayer {
                SettingsView()
            }
            .tabItem {
                Label("Settings", systemImage: "gearshape.fill")
            }
            .tag(3)
        }
        .sheet(isPresented: $bindableState.showNowPlayingSheet) {
            NowPlayingSheet()
                .environment(appState)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showIntentVoiceAskSheet, onDismiss: {
            if wasPlayingBeforeIntentVoiceAsk {
                wasPlayingBeforeIntentVoiceAsk = false
                appState.player.resume()
            }
        }) {
            VoiceAskSheet(episode: appState.activeEpisodeDetail)
                .environment(appState)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .overlay(alignment: .top) {
            VStack(spacing: 8) {
                if let skipped = appState.lastSkippedSponsor {
                    SponsorSkippedToast(
                        segment: skipped.segment,
                        onUndo: {
                            PodLocalHaptics.impact(.light)
                            appState.undoLastSponsorSkip()
                        }
                    )
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
                } else if let message = appState.bannerMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "waveform.circle.fill")
                            .foregroundStyle(.white)
                        Text(message)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        Button {
                            appState.bannerMessage = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.bold())
                                .foregroundStyle(.white.opacity(0.85))
                                .frame(width: 24, height: 24)
                        }
                        .accessibilityLabel("Dismiss notification")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(PodLocalTheme.brandGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .padding(.top, 8)
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: appState.bannerMessage)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: appState.lastSkippedSponsor?.segment.id)
        .onChange(of: appState.settingsVersion) { _, _ in
            appState.player.refreshSkipIntervals()
            if let podcastTitle = appState.player.currentTrack?.podcastTitle {
                appState.player.refreshSponsorSkipSetting(forPodcast: podcastTitle)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .podLocalIntentAction)) { notification in
            guard let raw = notification.object as? String,
                  let action = PodLocalIntentAction(rawValue: raw) else { return }
            handleIntentAction(action)
        }
        #if canImport(UIKit)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            withAnimation(.easeOut(duration: 0.2)) {
                isKeyboardVisible = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(.easeOut(duration: 0.2)) {
                isKeyboardVisible = false
            }
        }
        #endif
    }

    private func handleIntentAction(_ action: PodLocalIntentAction) {
        switch action {
        case .clipHighlight:
            if appState.player.currentTrack != nil {
                PodLocalHaptics.success()
                _ = appState.captureCurrentMomentHighlight()
            } else {
                appState.selectedTab = 0
                appState.showBanner("Start playing an episode to clip a highlight.")
            }
        case .openVoiceAsk:
            wasPlayingBeforeIntentVoiceAsk = appState.player.isPlaying
            if appState.player.isPlaying {
                appState.player.pause()
            }
            showIntentVoiceAskSheet = true
        case .openMorningBriefing:
            appState.selectedTab = 0
            appState.playMorningBriefingOrFirstEpisode()
        }
    }

    @ViewBuilder
    private func tabWithMiniPlayer<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .overlay(alignment: .bottom) {
                if shouldShowMiniPlayer {
                    MiniPlayerBar()
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.34, dampingFraction: 0.86), value: shouldShowMiniPlayer)
    }
}

struct SponsorSkippedToast: View {
    let segment: SponsorSegment
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "forward.end.fill")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(PodLocalTheme.clipTint)

            VStack(alignment: .leading, spacing: 1) {
                Text("Skipped \(segment.label) (\(segment.durationFormatted))")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                onUndo()
            } label: {
                Text("Undo")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(PodLocalTheme.primarySolid, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Undo skip sponsor")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(PodLocalTheme.clipTint.opacity(0.45), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
    }
}
