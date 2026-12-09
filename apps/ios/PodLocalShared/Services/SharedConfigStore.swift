import Foundation

/// App Group shared preferences between `PodLocal` and `PodLocalShareExtension`.
public final class SharedConfigStore: @unchecked Sendable {
    public static let appGroupID = "group.madvincent.ai.podlocal.shared"
    public static let shared = SharedConfigStore()

    private let defaults: UserDefaults

    private enum Keys {
        static let serverURL = "podlocal.serverURL"
        static let aiProviderID = "podlocal.aiProviderID"
        static let aiModel = "podlocal.aiModel"
        static let aiBaseURL = "podlocal.aiBaseURL"
        static let targetLanguage = "podlocal.targetLanguage"
        static let pendingSharedItems = "podlocal.pendingSharedItems"
        static let playbackPositions = "podlocal.playbackPositions"
    }

    private enum SecretAccounts {
        static let serverToken = "server_bearer_token"
        static func aiKey(providerID: String) -> String { "ai_api_key_\(providerID)" }
    }

    public init() {
        self.defaults = UserDefaults(suiteName: Self.appGroupID) ?? .standard
    }

    // MARK: - Self-Hosted Server Connection

    public var serverURL: String {
        get { defaults.string(forKey: Keys.serverURL) ?? "" }
        set {
            let cleaned = Self.normalizeServerURL(newValue)
            defaults.set(cleaned, forKey: Keys.serverURL)
        }
    }

    public var hasServerConfigured: Bool {
        !serverURL.isEmpty
    }

    public var serverToken: String {
        get { KeychainStore.read(account: SecretAccounts.serverToken) ?? "" }
        set { KeychainStore.save(newValue, account: SecretAccounts.serverToken) }
    }

    public static func normalizeServerURL(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if !trimmed.contains("://") {
            trimmed = "http://\(trimmed)"
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    // MARK: - BYO AI Settings (Standalone Ask AI)

    public var aiProviderID: String {
        get { defaults.string(forKey: Keys.aiProviderID) ?? "gemini" }
        set { defaults.set(newValue, forKey: Keys.aiProviderID) }
    }

    public var aiModel: String {
        get {
            let stored = defaults.string(forKey: Keys.aiModel) ?? ""
            return stored.isEmpty ? AIProviderPreset.preset(for: aiProviderID).defaultModel : stored
        }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.aiModel) }
    }

    public var aiBaseURL: String {
        get {
            let stored = defaults.string(forKey: Keys.aiBaseURL) ?? ""
            return stored.isEmpty ? AIProviderPreset.preset(for: aiProviderID).defaultBaseURL : stored
        }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.aiBaseURL) }
    }

    public func aiAPIKey(for providerID: String? = nil) -> String {
        let id = providerID ?? aiProviderID
        return KeychainStore.read(account: SecretAccounts.aiKey(providerID: id)) ?? ""
    }

    public func setAIAPIKey(_ value: String, for providerID: String? = nil) {
        let id = providerID ?? aiProviderID
        KeychainStore.save(value, account: SecretAccounts.aiKey(providerID: id))
    }

    public var targetLanguage: String {
        get { defaults.string(forKey: Keys.targetLanguage) ?? "zh" }
        set { defaults.set(newValue, forKey: Keys.targetLanguage) }
    }

    // MARK: - Share Extension Queue

    public func loadPendingSharedItems() -> [PendingSharedItem] {
        guard let data = defaults.data(forKey: Keys.pendingSharedItems),
              let items = try? JSONDecoder().decode([PendingSharedItem].self, from: data) else {
            return []
        }
        return items
    }

    public func enqueueSharedItem(_ item: PendingSharedItem) {
        var existing = loadPendingSharedItems()
        existing.removeAll { $0.url == item.url }
        existing.insert(item, at: 0)
        if existing.count > 25 {
            existing = Array(existing.prefix(25))
        }
        if let encoded = try? JSONEncoder().encode(existing) {
            defaults.set(encoded, forKey: Keys.pendingSharedItems)
        }
    }

    public func removeSharedItem(id: UUID) {
        var existing = loadPendingSharedItems()
        existing.removeAll { $0.id == id }
        if let encoded = try? JSONEncoder().encode(existing) {
            defaults.set(encoded, forKey: Keys.pendingSharedItems)
        }
    }

    // MARK: - Playback Position Memory

    public func savedPlaybackPosition(for episodeID: String) -> Double {
        let dict = defaults.dictionary(forKey: Keys.playbackPositions) as? [String: Double] ?? [:]
        return dict[episodeID] ?? 0
    }

    public func savePlaybackPosition(_ seconds: Double, for episodeID: String) {
        var dict = defaults.dictionary(forKey: Keys.playbackPositions) as? [String: Double] ?? [:]
        dict[episodeID] = seconds
        defaults.set(dict, forKey: Keys.playbackPositions)
    }
}
