import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct RootTabView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isKeyboardVisible = false
    @State private var showIntentVoiceAskSheet = false
    @State private var wasPlayingBeforeIntentVoiceAsk = false

    private var shouldShowMiniPlayer: Bool {
        appState.player.currentTrack != nil && !isKeyboardVisible
    }

    #if DEBUG
    private var isPreviewDuoUnfolded: Bool {
        ProcessInfo.processInfo.arguments.contains("--preview-duo-unfolded")
    }
    #endif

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
        #if DEBUG
        .sheet(isPresented: Binding(
            get: { appState.showNowPlayingSheet && !isPreviewDuoUnfolded },
            set: { appState.showNowPlayingSheet = $0 }
        )) {
            NowPlayingSheet()
                .environment(appState)
                .presentationDragIndicator(.visible)
                .presentationBackground(PodLocalTheme.canvasBackground)
        }
        .overlay {
            if isPreviewDuoUnfolded && appState.showNowPlayingSheet {
                ZStack {
                    Color.black.opacity(0.28)
                        .ignoresSafeArea()
                    NowPlayingSheet()
                        .environment(appState)
                        .frame(width: 560, height: 720)
                        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                        .shadow(color: .black.opacity(0.24), radius: 24, y: 10)
                }
            }
        }
        .task {
            if ProcessInfo.processInfo.arguments.contains("--preview-landscape") {
                #if canImport(UIKit)
                for delayMs in [150, 700, 1200] {
                    try? await Task.sleep(for: .milliseconds(delayMs))
                    if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
                        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeLeft))
                    }
                }
                #endif
            }
        }
        #else
        .sheet(isPresented: $bindableState.showNowPlayingSheet) {
            NowPlayingSheet()
                .environment(appState)
                .presentationDragIndicator(.visible)
                .presentationBackground(PodLocalTheme.canvasBackground)
        }
        #endif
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
            if !appState.showNowPlayingSheet {
                PodLocalToastOverlay()
                    .padding(.top, 8)
            }
        }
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
            PodLocalMotion.perform(PodLocalMotion.quick, reduceMotion: reduceMotion) {
                isKeyboardVisible = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            PodLocalMotion.perform(PodLocalMotion.quick, reduceMotion: reduceMotion) {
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
                appState.showBanner("Start playing an episode to clip a moment.")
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
                        .frame(maxWidth: 560)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                        .transition(PodLocalMotion.bottomDockTransition(reduceMotion: reduceMotion))
                }
            }
            .podLocalAnimation(PodLocalMotion.present, value: shouldShowMiniPlayer)
    }
}

// MARK: - Unified Non-Blocking Top Toast Overlay (Root + Modal Sheets)

struct PodLocalToastOverlay: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 8) {
            if let skipped = appState.lastSkippedSponsor {
                SponsorSkippedToast(
                    segment: skipped.segment,
                    onUndo: {
                        PodLocalHaptics.impact(.light)
                        appState.undoLastSponsorSkip()
                    }
                )
                .frame(maxWidth: 520)
                .padding(.horizontal, 16)
                .transition(PodLocalMotion.topToastTransition(reduceMotion: reduceMotion))
                .gesture(
                    DragGesture(minimumDistance: 12)
                        .onEnded { value in
                            if value.translation.height < -14 {
                                appState.lastSkippedSponsor = nil
                            }
                        }
                )
            } else if let message = appState.bannerMessage {
                HStack(spacing: 8) {
                    Image(systemName: "waveform.circle.fill")
                        .foregroundStyle(.white)
                    Text(message)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    Spacer(minLength: 4)

                    if let actionTitle = appState.bannerActionTitle,
                       appState.bannerAction != nil {
                        Button {
                            PodLocalHaptics.impact(.light)
                            appState.triggerBannerAction()
                        } label: {
                            Text(actionTitle)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(PodLocalTheme.primarySolid)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.white, in: Capsule())
                        }
                        .podLocalPressable(scale: 0.94)
                    }

                    Button {
                        appState.dismissBanner()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.bold())
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(width: 24, height: 24)
                    }
                    .podLocalPressable(scale: 0.92)
                    .accessibilityLabel("Dismiss notification")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(PodLocalTheme.brandGradient, in: RoundedRectangle(cornerRadius: PodLocalTheme.Radius.card, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                .frame(maxWidth: 520)
                .padding(.horizontal, 16)
                .transition(PodLocalMotion.topToastTransition(reduceMotion: reduceMotion))
                .gesture(
                    DragGesture(minimumDistance: 12)
                        .onEnded { value in
                            if value.translation.height < -14 {
                                appState.dismissBanner()
                            }
                        }
                )
            }
        }
        .podLocalAnimation(PodLocalMotion.toast, value: appState.bannerMessage)
        .podLocalAnimation(PodLocalMotion.toast, value: appState.lastSkippedSponsor?.segment.id)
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

            Text("Skipped \(segment.label) (\(segment.durationFormatted))")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)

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
            .podLocalPressable(scale: 0.94)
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
