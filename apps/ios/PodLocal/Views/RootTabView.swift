import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct RootTabView: View {
    @Environment(AppState.self) private var appState
    @State private var isKeyboardVisible = false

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
        .overlay(alignment: .top) {
            if let message = appState.bannerMessage {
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
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: appState.bannerMessage)
        .onChange(of: appState.settingsVersion) { _, _ in
            appState.player.refreshSkipIntervals()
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
