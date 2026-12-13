import SwiftUI

@main
struct PodLocalApp: App {
    @State private var appState = AppState()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        URLCache.shared = URLCache(
            memoryCapacity: 50 * 1024 * 1024,
            diskCapacity: 150 * 1024 * 1024
        )
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(appState)
                .tint(PodLocalTheme.primary)
                .onOpenURL { url in
                    appState.handleIncomingURL(url)
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        appState.reloadPendingSharedItems()
                    }
                }
                .task {
                    await appState.syncWithServer()
                }
                #if targetEnvironment(macCatalyst)
                .frame(minWidth: 920, minHeight: 640)
                #endif
        }
        #if targetEnvironment(macCatalyst)
        .defaultSize(width: 1180, height: 780)
        .commands {
            CommandMenu("Playback") {
                Button("Play / Pause") {
                    appState.player.togglePlayPause()
                }
                .keyboardShortcut("p", modifiers: .command)

                Button("Skip Back 15s") {
                    appState.player.skipBackward()
                }
                .keyboardShortcut("[", modifiers: .command)

                Button("Skip Forward 30s") {
                    appState.player.skipForward()
                }
                .keyboardShortcut("]", modifiers: .command)

                Divider()

                Button("Sync Library") {
                    Task { await appState.syncWithServer() }
                }
                .keyboardShortcut("r", modifiers: .command)
            }
        }
        #endif
    }
}
