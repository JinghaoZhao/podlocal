import SwiftUI

@main
struct PodLocalApp: App {
    @State private var appState = AppState()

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
                .task {
                    await appState.syncWithServer()
                }
        }
    }
}
