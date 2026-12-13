import Foundation

/// Persistent on-device storage for standalone iPhone episodes, AI-generated notes,
/// user-captured Highlights/Clips, and subscribed podcast shows.
final class LocalLibraryStore: @unchecked Sendable {
    static let shared = LocalLibraryStore()

    private let fm = FileManager.default
    private let storageDirectory: URL?

    init(storageDirectory: URL? = nil) {
        self.storageDirectory = storageDirectory
    }
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
    private let decoder = JSONDecoder()

    private var rootDir: URL {
        let base = storageDirectory ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        let dir = base.appendingPathComponent("PodLocal", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private var episodesDir: URL {
        let dir = rootDir.appendingPathComponent("Episodes", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private var subscriptionsFile: URL {
        rootDir.appendingPathComponent("subscriptions.json")
    }

    private var userClipsFile: URL {
        rootDir.appendingPathComponent("user_clips.json")
    }

    private var upNextQueueFile: URL {
        rootDir.appendingPathComponent("up_next_queue.json")
    }

    private var playbackProgressFile: URL {
        rootDir.appendingPathComponent("playback_progress.json")
    }

    private var studyCardsFile: URL {
        rootDir.appendingPathComponent("study_cards.json")
    }

    private var morningBriefingFile: URL {
        rootDir.appendingPathComponent("morning_briefing.json")
    }

    var importsDir: URL {
        var dir = rootDir.appendingPathComponent("Imports", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return dir
    }

    // MARK: - Saved Standalone Episodes

    func loadAllSavedEpisodes() -> [EpisodeDetail] {
        guard let urls = try? fm.contentsOfDirectory(at: episodesDir, includingPropertiesForKeys: [.contentModificationDateKey]) else {
            return []
        }
        let sorted = urls
            .filter { $0.pathExtension == "json" }
            .sorted { lhs, rhs in
                let ld = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let rd = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return ld > rd
            }
        return sorted.compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? decoder.decode(EpisodeDetail.self, from: data)
        }
    }

    func saveEpisode(_ detail: EpisodeDetail) {
        let safeID = sanitizeFilename(detail.episodeID)
        let url = episodesDir.appendingPathComponent("\(safeID).json")
        if let data = try? encoder.encode(detail) {
            try? data.write(to: url, options: .atomic)
        }
    }

    func deleteEpisode(id: String) {
        let safeID = sanitizeFilename(id)
        let url = episodesDir.appendingPathComponent("\(safeID).json")
        try? fm.removeItem(at: url)
    }

    // MARK: - User-Captured Clips (Works Even on Bundled Demo & Server Episodes!)

    func loadUserClips() -> [String: [EpisodeHighlight]] {
        guard let data = try? Data(contentsOf: userClipsFile),
              let decoded = try? decoder.decode([String: [EpisodeHighlight]].self, from: data) else {
            return [:]
        }
        return decoded
    }

    func saveUserClips(_ clipsByEpisode: [String: [EpisodeHighlight]]) {
        if let data = try? encoder.encode(clipsByEpisode) {
            try? data.write(to: userClipsFile, options: .atomic)
        }
    }

    // MARK: - Podcast Subscriptions

    func loadSubscriptions() -> [SubscribedPodcast] {
        guard let data = try? Data(contentsOf: subscriptionsFile),
              let decoded = try? decoder.decode([SubscribedPodcast].self, from: data) else {
            return []
        }
        return decoded
    }

    func saveSubscriptions(_ shows: [SubscribedPodcast]) {
        if let data = try? encoder.encode(shows) {
            try? data.write(to: subscriptionsFile, options: .atomic)
        }
    }

    // MARK: - Up Next Queue

    func loadQueue() -> [QueueItem] {
        guard let data = try? Data(contentsOf: upNextQueueFile),
              let decoded = try? decoder.decode([QueueItem].self, from: data) else {
            return []
        }
        return decoded
    }

    func saveQueue(_ items: [QueueItem]) {
        if let data = try? encoder.encode(items) {
            try? data.write(to: upNextQueueFile, options: .atomic)
        }
    }

    // MARK: - Listening Progress & Played State

    func loadProgress() -> [String: EpisodeProgress] {
        guard let data = try? Data(contentsOf: playbackProgressFile),
              let decoded = try? decoder.decode([String: EpisodeProgress].self, from: data) else {
            return [:]
        }
        return decoded
    }

    func saveProgress(_ progressByEpisode: [String: EpisodeProgress]) {
        if let data = try? encoder.encode(progressByEpisode) {
            try? data.write(to: playbackProgressFile, options: .atomic)
        }
    }

    // MARK: - Opt-In Study Cards (Anki Deck)

    func loadStudyCards() -> [SavedStudyCard] {
        guard let data = try? Data(contentsOf: studyCardsFile),
              let decoded = try? decoder.decode([SavedStudyCard].self, from: data) else {
            return []
        }
        return decoded
    }

    func saveStudyCards(_ cards: [SavedStudyCard]) {
        if let data = try? encoder.encode(cards) {
            try? data.write(to: studyCardsFile, options: .atomic)
        }
    }

    // MARK: - Morning Briefing Cache

    func loadMorningBriefing() -> MorningBriefingDigest? {
        guard let data = try? Data(contentsOf: morningBriefingFile),
              let decoded = try? decoder.decode(MorningBriefingDigest.self, from: data) else {
            return nil
        }
        return decoded
    }

    func saveMorningBriefing(_ digest: MorningBriefingDigest) {
        if let data = try? encoder.encode(digest) {
            try? data.write(to: morningBriefingFile, options: .atomic)
        }
    }

    private func sanitizeFilename(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let str = String(cleaned)
        return str.isEmpty ? UUID().uuidString : String(str.prefix(80))
    }
}
