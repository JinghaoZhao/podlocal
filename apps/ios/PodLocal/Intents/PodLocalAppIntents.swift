import AppIntents
import Foundation

// MARK: - App Intent → Main App Notification Bridge

enum PodLocalIntentAction: String, Sendable {
    case clipHighlight = "clip_highlight"
    case openVoiceAsk = "open_voice_ask"
    case openMorningBriefing = "open_morning_briefing"
}

extension Notification.Name {
    static let podLocalIntentAction = Notification.Name("madvincent.ai.podlocal.intentAction")
}

// MARK: - Hands-Free Siri / AirPods / Action Button App Intents (iOS 17+)

struct ClipPodcastHighlightIntent: AppIntent {
    static let title: LocalizedStringResource = "Clip Podcast Highlight"
    static let description = IntentDescription("Saves the current podcast moment and transcript turn to My Clips in PodLocal.")
    static let openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        NotificationCenter.default.post(
            name: .podLocalIntentAction,
            object: PodLocalIntentAction.clipHighlight.rawValue
        )
        return .result(dialog: "Saved your podcast highlight in PodLocal.")
    }
}

struct OpenVoiceAskIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask PodLocal"
    static let description = IntentDescription("Opens hands-free Voice Ask in PodLocal to ask questions about the active podcast episode.")
    static let openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        NotificationCenter.default.post(
            name: .podLocalIntentAction,
            object: PodLocalIntentAction.openVoiceAsk.rawValue
        )
        return .result(dialog: "Opening Voice Ask in PodLocal.")
    }
}

struct OpenMorningBriefingIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Morning Briefing"
    static let description = IntentDescription("Opens your cross-subscription Morning Briefing digest in PodLocal.")
    static let openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        NotificationCenter.default.post(
            name: .podLocalIntentAction,
            object: PodLocalIntentAction.openMorningBriefing.rawValue
        )
        return .result(dialog: "Opening your PodLocal Morning Briefing.")
    }
}

// MARK: - Siri & Action Button Shortcuts Provider

struct PodLocalAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ClipPodcastHighlightIntent(),
            phrases: [
                "Clip highlight in \(.applicationName)",
                "Save podcast clip in \(.applicationName)",
                "Bookmark moment in \(.applicationName)"
            ],
            shortTitle: "Clip Highlight",
            systemImageName: "sparkles"
        )

        AppShortcut(
            intent: OpenVoiceAskIntent(),
            phrases: [
                "Ask \(.applicationName) about this podcast",
                "Voice ask in \(.applicationName)"
            ],
            shortTitle: "Voice Ask",
            systemImageName: "mic.fill"
        )

        AppShortcut(
            intent: OpenMorningBriefingIntent(),
            phrases: [
                "Read my \(.applicationName) morning briefing",
                "Open morning briefing in \(.applicationName)"
            ],
            shortTitle: "Morning Briefing",
            systemImageName: "sun.max.fill"
        )
    }
}
