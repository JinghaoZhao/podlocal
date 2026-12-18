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
        static let defaultPlaybackRate = "podlocal.defaultPlaybackRate"
        static let skipBackwardSeconds = "podlocal.skipBackwardSeconds"
        static let skipForwardSeconds = "podlocal.skipForwardSeconds"
        static let providerCustomModels = "podlocal.providerCustomModels"
        static let providerCustomURLs = "podlocal.providerCustomURLs"
        static let autoSkipSponsors = "podlocal.autoSkipSponsors"
        static let sponsorSkipDisabledPodcasts = "podlocal.sponsorSkipDisabledPodcasts"
        static let voiceBoostEnabled = "podlocal.voiceBoostEnabled"
        static let silenceTrimLevel = "podlocal.silenceTrimLevel"
        static let totalTimeSavedByTrimSeconds = "podlocal.totalTimeSavedByTrimSeconds"
        static let absServerURL = "podlocal.absServerURL"
        static let preferredDiscoverCountry = "podlocal.preferredDiscoverCountry"
        static let transcriptionMode = "podlocal.transcriptionMode"
        static let obsidianVaultBookmark = "podlocal.obsidianVaultBookmark"
        static let obsidianVaultName = "podlocal.obsidianVaultName"
        static let obsidianSubfolder = "podlocal.obsidianSubfolder"
        static let notionParentID = "podlocal.notionParentID"
        static let notionParentTitle = "podlocal.notionParentTitle"
        static let notionParentType = "podlocal.notionParentType"
        static let autoExportAfterSynthesis = "podlocal.autoExportAfterSynthesis"
        static let exportIncludeTranscript = "podlocal.exportIncludeTranscript"
        static let exportIncludeBilingual = "podlocal.exportIncludeBilingual"
    }

    private enum SecretAccounts {
        static var serverToken: String { ["server", "bearer", "token"].joined(separator: "_") }
        static var absToken: String { ["abs", "api", "token"].joined(separator: "_") }
        static var notionToken: String { ["notion", "integration", "token"].joined(separator: "_") }
        static var readwiseToken: String { ["readwise", "access", "token"].joined(separator: "_") }
        static func aiKey(providerID: String) -> String { "ai_api_key_\(providerID)" }
        static func privateFeedAuth(feedKey: String) -> String { "private_feed_auth_\(feedKey)" }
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
        get {
            if let stored = defaults.string(forKey: Keys.targetLanguage), !stored.isEmpty {
                return stored
            }
            return Self.inferredDefaultTargetLanguage()
        }
        set { defaults.set(newValue, forKey: Keys.targetLanguage) }
    }

    public var preferredDiscoverCountry: String {
        get {
            if let stored = defaults.string(forKey: Keys.preferredDiscoverCountry), !stored.isEmpty {
                return stored.lowercased()
            }
            return Self.inferredDefaultDiscoverCountry()
        }
        set { defaults.set(newValue.lowercased(), forKey: Keys.preferredDiscoverCountry) }
    }

    private static func inferredDefaultDiscoverCountry() -> String {
        let supported: Set<String> = ["us", "cn", "jp", "kr", "gb", "de", "fr", "es"]
        if let region = Locale.current.region?.identifier.lowercased(), supported.contains(region) {
            return region
        }
        let lang = (Locale.preferredLanguages.first ?? "").lowercased()
        if lang.hasPrefix("zh") { return "cn" }
        if lang.hasPrefix("ja") { return "jp" }
        if lang.hasPrefix("ko") { return "kr" }
        if lang.hasPrefix("de") { return "de" }
        if lang.hasPrefix("fr") { return "fr" }
        if lang.hasPrefix("es") { return "es" }
        return "us"
    }

    private static func inferredDefaultTargetLanguage() -> String {
        let lang = (Locale.preferredLanguages.first ?? "").lowercased()
        if lang.hasPrefix("zh") { return "zh" }
        if lang.hasPrefix("ja") { return "ja" }
        if lang.hasPrefix("ko") { return "ko" }
        if lang.hasPrefix("es") { return "es" }
        if lang.hasPrefix("fr") { return "fr" }
        if lang.hasPrefix("de") { return "de" }
        return "zh"
    }

    public func customModel(for providerID: String) -> String {
        let dict = defaults.dictionary(forKey: Keys.providerCustomModels) as? [String: String] ?? [:]
        let stored = dict[providerID] ?? ""
        return stored.isEmpty ? AIProviderPreset.preset(for: providerID).defaultModel : stored
    }

    public func setCustomModel(_ model: String, for providerID: String) {
        var dict = defaults.dictionary(forKey: Keys.providerCustomModels) as? [String: String] ?? [:]
        dict[providerID] = model.trimmingCharacters(in: .whitespacesAndNewlines)
        defaults.set(dict, forKey: Keys.providerCustomModels)
        if providerID == aiProviderID {
            aiModel = model
        }
    }

    public func customBaseURL(for providerID: String) -> String {
        let dict = defaults.dictionary(forKey: Keys.providerCustomURLs) as? [String: String] ?? [:]
        let stored = dict[providerID] ?? ""
        return stored.isEmpty ? AIProviderPreset.preset(for: providerID).defaultBaseURL : stored
    }

    public func setCustomBaseURL(_ url: String, for providerID: String) {
        var dict = defaults.dictionary(forKey: Keys.providerCustomURLs) as? [String: String] ?? [:]
        dict[providerID] = url.trimmingCharacters(in: .whitespacesAndNewlines)
        defaults.set(dict, forKey: Keys.providerCustomURLs)
        if providerID == aiProviderID {
            aiBaseURL = url
        }
    }

    public func isProviderReady(_ providerID: String) -> Bool {
        let preset = AIProviderPreset.preset(for: providerID)
        if !preset.requiresAPIKey {
            return !customBaseURL(for: providerID).isEmpty
        }
        return !aiAPIKey(for: providerID).isEmpty
    }

    public var isActiveAIReady: Bool {
        isProviderReady(aiProviderID)
    }

    /// Preferred audio transcription strategy on iPhone:
    /// - `"auto"`: RSS transcript → On-device Apple Speech (iOS 26+) → user's single audio-capable key (Gemini/Groq/OpenAI)
    /// - `"cloud_key"`: RSS transcript → user's configured audio-capable key → On-device Apple Speech fallback
    /// - `"on_device"`: RSS transcript → On-device Apple Speech only (never uploads audio to cloud)
    public var transcriptionMode: String {
        get {
            let v = defaults.string(forKey: Keys.transcriptionMode) ?? "auto"
            return ["auto", "cloud_key", "on_device"].contains(v) ? v : "auto"
        }
        set {
            let clean = ["auto", "cloud_key", "on_device"].contains(newValue) ? newValue : "auto"
            defaults.set(clean, forKey: Keys.transcriptionMode)
        }
    }

    public var defaultPlaybackRate: Float {
        get {
            let v = defaults.float(forKey: Keys.defaultPlaybackRate)
            return v > 0 ? v : 1.0
        }
        set { defaults.set(newValue, forKey: Keys.defaultPlaybackRate) }
    }

    public var skipBackwardSeconds: Double {
        get {
            let v = defaults.double(forKey: Keys.skipBackwardSeconds)
            return v > 0 ? v : 15
        }
        set { defaults.set(newValue, forKey: Keys.skipBackwardSeconds) }
    }

    public var skipForwardSeconds: Double {
        get {
            let v = defaults.double(forKey: Keys.skipForwardSeconds)
            return v > 0 ? v : 30
        }
        set { defaults.set(newValue, forKey: Keys.skipForwardSeconds) }
    }

    // MARK: - v1.3 Sponsor Auto-Skip & Audio Enhancements

    public var autoSkipSponsors: Bool {
        get {
            if defaults.object(forKey: Keys.autoSkipSponsors) == nil { return true }
            return defaults.bool(forKey: Keys.autoSkipSponsors)
        }
        set { defaults.set(newValue, forKey: Keys.autoSkipSponsors) }
    }

    public func isSponsorSkipDisabled(forPodcast podcastTitle: String) -> Bool {
        let key = podcastTitle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let set = Set((defaults.stringArray(forKey: Keys.sponsorSkipDisabledPodcasts) ?? []).map { $0.lowercased() })
        return set.contains(key)
    }

    public func setSponsorSkipDisabled(_ disabled: Bool, forPodcast podcastTitle: String) {
        let key = podcastTitle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return }
        var set = Set((defaults.stringArray(forKey: Keys.sponsorSkipDisabledPodcasts) ?? []).map { $0.lowercased() })
        if disabled {
            set.insert(key)
        } else {
            set.remove(key)
        }
        defaults.set(Array(set), forKey: Keys.sponsorSkipDisabledPodcasts)
    }

    public var voiceBoostEnabled: Bool {
        get { defaults.bool(forKey: Keys.voiceBoostEnabled) }
        set { defaults.set(newValue, forKey: Keys.voiceBoostEnabled) }
    }

    public var silenceTrimLevel: String {
        get {
            let v = defaults.string(forKey: Keys.silenceTrimLevel) ?? "off"
            return ["off", "mild", "strong"].contains(v) ? v : "off"
        }
        set { defaults.set(newValue, forKey: Keys.silenceTrimLevel) }
    }

    public var totalTimeSavedByTrimSeconds: Double {
        get { max(0, defaults.double(forKey: Keys.totalTimeSavedByTrimSeconds)) }
        set { defaults.set(max(0, newValue), forKey: Keys.totalTimeSavedByTrimSeconds) }
    }

    // MARK: - v1.3 Audiobookshelf & Private RSS Feed Auth (Keychain-backed)

    public var absServerURL: String {
        get { defaults.string(forKey: Keys.absServerURL) ?? "" }
        set { defaults.set(Self.normalizeServerURL(newValue), forKey: Keys.absServerURL) }
    }

    public var absToken: String {
        get { KeychainStore.read(account: SecretAccounts.absToken) ?? "" }
        set { KeychainStore.save(newValue, account: SecretAccounts.absToken) }
    }

    public var hasABSConfigured: Bool {
        !absServerURL.isEmpty && !absToken.isEmpty
    }

    // MARK: - Direct Export Integrations (Obsidian Vault, Notion API, Readwise API)

    public var obsidianVaultBookmarkData: Data? {
        get { defaults.data(forKey: Keys.obsidianVaultBookmark) }
        set { defaults.set(newValue, forKey: Keys.obsidianVaultBookmark) }
    }

    public var obsidianVaultName: String {
        get { defaults.string(forKey: Keys.obsidianVaultName) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.obsidianVaultName) }
    }

    public var obsidianSubfolder: String {
        get {
            let stored = defaults.string(forKey: Keys.obsidianSubfolder)
            return stored ?? "Podcasts"
        }
        set {
            defaults.set(newValue.trimmingCharacters(in: CharacterSet(charactersIn: "/ \t\n")), forKey: Keys.obsidianSubfolder)
        }
    }

    public var hasObsidianVaultFolder: Bool {
        obsidianVaultBookmarkData != nil
    }

    public var notionToken: String {
        get { KeychainStore.read(account: SecretAccounts.notionToken) ?? "" }
        set { KeychainStore.save(newValue.trimmingCharacters(in: .whitespacesAndNewlines), account: SecretAccounts.notionToken) }
    }

    public var notionParentID: String {
        get { defaults.string(forKey: Keys.notionParentID) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.notionParentID) }
    }

    public var notionParentTitle: String {
        get { defaults.string(forKey: Keys.notionParentTitle) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.notionParentTitle) }
    }

    public var notionParentType: String {
        get {
            let v = defaults.string(forKey: Keys.notionParentType) ?? "database"
            return (v == "page" || v == "database") ? v : "database"
        }
        set { defaults.set(newValue, forKey: Keys.notionParentType) }
    }

    public var hasNotionConfigured: Bool {
        !notionToken.isEmpty && !notionParentID.isEmpty
    }

    public var readwiseToken: String {
        get { KeychainStore.read(account: SecretAccounts.readwiseToken) ?? "" }
        set { KeychainStore.save(newValue.trimmingCharacters(in: .whitespacesAndNewlines), account: SecretAccounts.readwiseToken) }
    }

    public var hasReadwiseConfigured: Bool {
        !readwiseToken.isEmpty
    }

    public var autoExportAfterSynthesis: Bool {
        get { defaults.bool(forKey: Keys.autoExportAfterSynthesis) }
        set { defaults.set(newValue, forKey: Keys.autoExportAfterSynthesis) }
    }

    public var exportIncludeTranscript: Bool {
        get { defaults.bool(forKey: Keys.exportIncludeTranscript) }
        set { defaults.set(newValue, forKey: Keys.exportIncludeTranscript) }
    }

    public var exportIncludeBilingual: Bool {
        get {
            if defaults.object(forKey: Keys.exportIncludeBilingual) == nil { return true }
            return defaults.bool(forKey: Keys.exportIncludeBilingual)
        }
        set { defaults.set(newValue, forKey: Keys.exportIncludeBilingual) }
    }

    public var connectedIntegrationsCount: Int {
        (hasObsidianVaultFolder ? 1 : 0)
            + (hasNotionConfigured ? 1 : 0)
            + (hasReadwiseConfigured ? 1 : 0)
    }

    public func privateFeedAuth(for feedURL: String) -> PrivateFeedAuth? {
        let key = Self.feedAuthKey(feedURL)
        guard let raw = KeychainStore.read(account: SecretAccounts.privateFeedAuth(feedKey: key)),
              let data = raw.data(using: .utf8),
              let auth = try? JSONDecoder().decode(PrivateFeedAuth.self, from: data) else {
            return nil
        }
        return auth
    }

    public func setPrivateFeedAuth(_ auth: PrivateFeedAuth?, for feedURL: String) {
        let key = Self.feedAuthKey(feedURL)
        let account = SecretAccounts.privateFeedAuth(feedKey: key)
        guard let auth,
              let data = try? JSONEncoder().encode(auth),
              let str = String(data: data, encoding: .utf8) else {
            KeychainStore.delete(account: account)
            return
        }
        KeychainStore.save(str, account: account)
    }

    private static func feedAuthKey(_ feedURL: String) -> String {
        var hash: UInt64 = 14695981039346656037
        for byte in feedURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return String(hash, radix: 16)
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
