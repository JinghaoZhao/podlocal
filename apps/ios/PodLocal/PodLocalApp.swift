import SwiftUI

@main
struct PodLocalApp: App {
    @State private var appState = AppState()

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
