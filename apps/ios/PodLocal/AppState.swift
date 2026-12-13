import AVFoundation
import Foundation
import Observation

@Observable
@MainActor
final class AppState {
    let player = AudioPlayerEngine()
    let downloads = EpisodeDownloadManager.shared

    var episodes: [EpisodeSummaryCard] = []
    var episodeDetails: [String: EpisodeDetail] = [:]
    var localSavedEpisodeIDs: Set<String> = []
    var subscriptions: [SubscribedPodcast] = []
    var inboxEpisodes: [RSSEpisode] = []
    var isLoadingInbox = false

    var userClipsByEpisode: [String: [EpisodeHighlight]] = [:]
    var shownotesByEpisode: [String: String] = [:]

    // Daily-driver Up Next Queue & Listening Progress
    var upNextQueue: [QueueItem] = []
    var playbackProgressByEpisode: [String: EpisodeProgress] = [:]

    // v1.3 Blue-Ocean State (Sponsor Skip, Study Deck, Morning Briefing, Sheets)
    var lastSkippedSponsor: (segment: SponsorSegment, previousTime: Double)?
    var studyCards: [SavedStudyCard] = []
    var morningBriefing: MorningBriefingDigest?
    var isGeneratingBriefing = false
    var showMorningBriefingSheet = false
    var showResourcesVaultSheet = false
    var showVoiceAskSheet = false

    var activeJobs: [PipelineJob] = []
    var pendingSharedItems: [PendingSharedItem] = []

    // Standalone on-iPhone AI generation state
    private var generationTokens: [String: UUID] = [:]
    var generatingEpisodeIDs: Dictionary<String, UUID>.Keys { generationTokens.keys }
    var generationStatusByEpisode: [String: String] = [:]

    // Player & navigation coordination with @ios-player-builder
    var activeEpisodeDetail: EpisodeDetail?
    var navigateToEpisodeID: String?

    var isSyncingServer = false
    var serverConnected = false
    var serverStatusMessage: String?
    var bannerMessage: String?
    var bannerActionTitle: String?
    var bannerAction: (() -> Void)?
    @ObservationIgnored private var bannerDismissTask: Task<Void, Never>?
    var selectedTab: Int = 0
    var showNowPlayingSheet = false

    // Incremented whenever AI or playback settings change so dependent views refresh immediately
    var settingsVersion: Int = 0

    // Deep-link prefill for Library "Add URL" sheet
    var incomingAddURL: String?

    #if DEBUG
    var previewProviderSheetID: String?
    var previewReaderSection: String?
    var previewPlayerMode: String?
    var previewDiscoverCountry: String?
    var previewAskMode: String?
    var previewOpenABS = false
    #endif

    // In-memory caches to avoid synchronous main-thread disk I/O during rebuildEpisodeList()
    private var savedEpisodeOrder: [String] = []
    private var cachedDemoCards: [EpisodeSummaryCard] = []
    private var serverEpisodesCache: [EpisodeSummaryCard] = []

    init() {
        userClipsByEpisode = LocalLibraryStore.shared.loadUserClips()
        subscriptions = LocalLibraryStore.shared.loadSubscriptions()
        upNextQueue = LocalLibraryStore.shared.loadQueue()
        playbackProgressByEpisode = LocalLibraryStore.shared.loadProgress()
        studyCards = LocalLibraryStore.shared.loadStudyCards()
        morningBriefing = LocalLibraryStore.shared.loadMorningBriefing()

        loadBundledDemoData()
        loadLocalSavedEpisodes()
        rebuildEpisodeList()
        reloadPendingSharedItems()
        wirePlayerCallbacks()

        #if DEBUG
        applyDebugPreviewLaunchArgumentsIfNeeded()
        #endif
    }

    // MARK: - Player Callback Wiring

    private func wirePlayerCallbacks() {
        player.setHasNextTrack(!upNextQueue.isEmpty)

        player.onProgressUpdate = { [weak self] episodeID, currentTime, duration in
            guard let self else { return }
            self.recordPlaybackProgress(episodeID: episodeID, position: currentTime, duration: duration)
        }

        player.onPlaybackDidFinish = { [weak self] episodeID, stoppedBySleepTimer in
            guard let self else { return }
            let dur = max(self.player.duration, self.episodeDetails[episodeID]?.durationSeconds ?? 0)
            self.recordPlaybackProgress(episodeID: episodeID, position: dur, duration: dur, forcePlayed: true)
            if !stoppedBySleepTimer {
                self.advanceToNextQueuedEpisode()
            }
        }

        player.onNextTrackCommand = { [weak self] in
            self?.advanceToNextQueuedEpisode()
        }

        player.onSponsorSkipped = { [weak self] segment, previousTime in
            guard let self else { return }
            self.lastSkippedSponsor = (segment, previousTime)
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(6))
                if self?.lastSkippedSponsor?.segment.id == segment.id {
                    self?.lastSkippedSponsor = nil
                }
            }
        }
    }

    // MARK: - v1.3 Sponsor Skip Undo, Study Cards, Resources, Briefing, Local Import & ABS

    func undoLastSponsorSkip() {
        guard let skipped = lastSkippedSponsor else { return }
        lastSkippedSponsor = nil
        player.undoSponsorSkip(to: skipped.previousTime, keepSkippedID: skipped.segment.id)
        showBanner("Returned to \(TimeFormatting.formatSeconds(skipped.previousTime))")
    }

    func isTurnInStudyDeck(_ turn: TranscriptTurn, episodeID: String) -> Bool {
        studyCards.contains(where: { $0.episodeID == episodeID && $0.front == turn.text })
    }

    @discardableResult
    func toggleStudyCard(from turn: TranscriptTurn, episodeID: String) -> Bool {
        if let idx = studyCards.firstIndex(where: { $0.episodeID == episodeID && $0.front == turn.text }) {
            studyCards.remove(at: idx)
            LocalLibraryStore.shared.saveStudyCards(studyCards)
            showBanner("Removed from Study Deck")
            return false
        } else {
            saveStudyCard(from: turn, episodeID: episodeID)
            return true
        }
    }

    func saveStudyCard(from turn: TranscriptTurn, episodeID: String) {
        let epTitle = episodeDetails[episodeID]?.displayTitle ?? activeEpisodeDetail?.displayTitle ?? "Podcast"
        if studyCards.contains(where: { $0.episodeID == episodeID && $0.front == turn.text }) {
            showBanner("Already in your Study Deck")
            return
        }
        let card = SavedStudyCard(
            episodeID: episodeID,
            episodeTitle: epTitle,
            front: turn.text,
            back: turn.translation ?? "",
            speaker: turn.speaker,
            time: turn.time
        )
        studyCards.insert(card, at: 0)
        LocalLibraryStore.shared.saveStudyCards(studyCards)
        showBanner("Added to Study Deck (\(studyCards.count))")
    }

    func deleteStudyCard(id: UUID) {
        studyCards.removeAll { $0.id == id }
        LocalLibraryStore.shared.saveStudyCards(studyCards)
    }

    struct VaultResourceEntry: Identifiable, Hashable {
        var id: String { "\(episodeID)|\(resource.id)" }
        let episodeID: String
        let episodeTitle: String
        let podcastTitle: String
        let resource: MentionedResource
    }

    var allMentionedResources: [VaultResourceEntry] {
        var entries: [VaultResourceEntry] = []
        for ep in allLoadedEpisodeDetails {
            for res in ep.notes.resources {
                entries.append(
                    VaultResourceEntry(
                        episodeID: ep.episodeID,
                        episodeTitle: ep.displayTitle,
                        podcastTitle: ep.podcastTitle,
                        resource: res
                    )
                )
            }
        }
        return entries
    }

    func refreshMorningBriefing() async {
        guard !isGeneratingBriefing else { return }
        isGeneratingBriefing = true
        defer { isGeneratingBriefing = false }

        if !subscriptions.isEmpty && inboxEpisodes.isEmpty {
            await refreshSubscriptionsInbox()
        }
        let digest = await AISynthesisService.generateMorningBriefing(
            libraryEpisodes: allLoadedEpisodeDetails,
            inboxEpisodes: inboxEpisodes
        )
        morningBriefing = digest
        LocalLibraryStore.shared.saveMorningBriefing(digest)
    }

    func playMorningBriefingOrFirstEpisode() {
        if let firstPick = morningBriefing?.mustListen.first {
            playBriefingPick(firstPick)
            return
        }
        if let firstCard = episodes.first, let detail = episodeDetails[firstCard.episodeID] {
            playEpisode(detail)
        }
    }

    func playBriefingPick(_ pick: BriefingPick) {
        if let detail = episodeDetails[pick.episodeID] {
            playEpisode(detail)
            return
        }
        if let inboxEp = inboxEpisodes.first(where: { $0.id == pick.episodeID }) {
            playRSSEpisode(inboxEp)
            return
        }
        if let raw = pick.audioURL, let url = URL(string: raw) {
            let track = NowPlayingTrack(
                id: pick.episodeID,
                title: pick.title,
                podcastTitle: pick.podcastTitle,
                artworkURL: nil,
                audioURL: url,
                authHeaders: [:],
                fallbackDuration: 0
            )
            player.play(track: track)
        }
    }

    func importLocalAudioFile(from sourceURL: URL) async throws -> EpisodeDetail {
        let fm = FileManager.default
        let ext = sourceURL.pathExtension.isEmpty ? "mp3" : sourceURL.pathExtension.lowercased()
        let baseTitle = sourceURL.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let epID = "local-\(UUID().uuidString.prefix(10).lowercased())"
        var destURL = LocalLibraryStore.shared.importsDir.appendingPathComponent("\(epID).\(ext)")

        if fm.fileExists(atPath: destURL.path) {
            try fm.removeItem(at: destURL)
        }
        try fm.copyItem(at: sourceURL, to: destURL)

        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? destURL.setResourceValues(values)

        let asset = AVURLAsset(url: destURL)
        let durationSec: Double
        if let cm = try? await asset.load(.duration), cm.seconds.isFinite && cm.seconds > 0 {
            durationSec = cm.seconds
        } else {
            durationSec = 0
        }

        let detail = EpisodeDetail(
            episodeID: epID,
            isDemo: false,
            status: "saved",
            hasAudio: true,
            audioURL: destURL.absoluteString,
            metadata: EpisodeMetadata(
                sourcePlatform: "local_audio",
                episodeID: epID,
                podcast: PodcastMeta(title: "Imported Audio"),
                episode: EpisodeMeta(
                    title: baseTitle.isEmpty ? "Imported Audio" : baseTitle,
                    durationSeconds: durationSec > 0 ? durationSec : nil,
                    durationFormatted: durationSec > 0 ? TimeFormatting.formatSeconds(durationSec) : nil
                ),
                audio: AudioMeta(url: destURL.absoluteString, measuredDurationSeconds: durationSec)
            ),
            notes: EpisodeNotes(targetLanguage: SharedConfigStore.shared.targetLanguage),
            availableExports: ["obsidian", "notion", "readwise", "anki", "srt"]
        )
        persistLocalEpisode(detail)
        showBanner("Imported \"\(detail.displayTitle)\" for offline listening")
        return detail
    }

    @discardableResult
    func importABSEpisode(_ item: ABSEpisodeItem) -> EpisodeDetail {
        let epID = stableLocalID(prefix: "abs", raw: item.id)
        let detail = EpisodeDetail(
            episodeID: epID,
            isDemo: false,
            status: "saved",
            hasAudio: true,
            audioURL: item.streamPath,
            metadata: EpisodeMetadata(
                sourcePlatform: "audiobookshelf",
                episodeID: epID,
                podcast: PodcastMeta(
                    title: item.podcastTitle,
                    author: item.author,
                    description: item.description,
                    coverURL: item.coverURL
                ),
                episode: EpisodeMeta(
                    title: item.title,
                    pubDateUTC: item.publishedAt,
                    durationSeconds: item.durationSeconds > 0 ? item.durationSeconds : nil,
                    durationFormatted: item.durationSeconds > 0 ? TimeFormatting.formatSeconds(item.durationSeconds) : nil,
                    coverURL: item.coverURL,
                    shownotes: item.description.isEmpty ? nil : item.description
                ),
                audio: AudioMeta(url: item.streamPath, measuredDurationSeconds: item.durationSeconds)
            ),
            notes: EpisodeNotes(
                targetLanguage: SharedConfigStore.shared.targetLanguage,
                summary: item.description.isEmpty ? nil : BilingualText(text: String(item.description.prefix(360)))
            ),
            availableExports: ["obsidian", "notion", "readwise", "anki", "srt"]
        )
        persistLocalEpisode(detail)
        showBanner("Imported \"\(item.title)\" from Audiobookshelf")
        return detail
    }

    func buildPermanentArchive(for detail: EpisodeDetail) throws -> PermanentArchiveService.ArchiveResult {
        let localAudio: URL?
        if let dl = downloads.localFileURL(for: detail.episodeID) {
            localAudio = dl
        } else if let raw = detail.audioURL, raw.hasPrefix("file://"), let fileURL = URL(string: raw) {
            localAudio = fileURL
        } else if let wav = Bundle.main.url(forResource: detail.episodeID, withExtension: "wav") {
            localAudio = wav
        } else {
            localAudio = nil
        }
        return try PermanentArchiveService.buildArchive(for: detail, localAudioURL: localAudio)
    }

    // MARK: - Demo & On-Device Library Persistence (Zero Main-Thread Disk Jank)

    func loadBundledDemoData() {
        var loadedCards: [EpisodeSummaryCard] = []

        if let indexURL = Bundle.main.url(forResource: "episodes", withExtension: "json"),
           let data = try? Data(contentsOf: indexURL),
           let list = try? JSONDecoder().decode(EpisodeListResponse.self, from: data) {
            loadedCards = list.episodes
        }
        cachedDemoCards = loadedCards

        for card in loadedCards {
            if let epURL = Bundle.main.url(forResource: card.episodeID, withExtension: "json"),
               let data = try? Data(contentsOf: epURL),
               let detail = try? JSONDecoder().decode(EpisodeDetail.self, from: data) {
                let enriched = enrichDemoEpisodeIfNeeded(detail)
                episodeDetails[card.episodeID] = mergeUserClips(into: enriched)
            }
        }
    }

    private func enrichDemoEpisodeIfNeeded(_ detail: EpisodeDetail) -> EpisodeDetail {
        guard detail.isDemo else { return detail }
        var resources = detail.notes.resources
        var sponsors = detail.notes.sponsorSegments

        if resources.isEmpty {
            if detail.episodeID.contains("apple-silicon") {
                resources = [
                    MentionedResource(title: "Apple MLX Framework", category: "tool", context: "Drives 75× real-time 8-bit Qwen3-ASR inference on Apple Silicon unified memory.", time: "00:29:20", start: 1760, url: "https://github.com/ml-explore/mlx"),
                    MentionedResource(title: "Senko CoreML Diarization", category: "tool", context: "Zero-token Pyannote segmentation + CAM++ speaker embeddings on Apple Neural Engine.", time: "00:14:05", start: 845, url: "https://github.com/narcotic-sh/senko"),
                    MentionedResource(title: "Qwen3-ASR Technical Report", category: "paper", context: "Multilingual speech recognition architecture excelling at English & Mandarin code-switching.", time: "00:31:15", start: 1875),
                    MentionedResource(title: "Obsidian Local Vaults", category: "tool", context: "Plain Markdown personal knowledge management with bidirectional [[wikilinks]].", time: "00:43:00", start: 2580, url: "https://obsidian.md")
                ]
            } else {
                resources = [
                    MentionedResource(title: "Ollama Local LLM Runner", category: "tool", context: "本地零订阅运行开源大模型的轻量引擎，用于自动生成播客结构化笔记。", time: "00:12:00", start: 720, url: "https://ollama.com"),
                    MentionedResource(title: "Building a Second Brain", category: "book", context: "探讨如何把播客精华沉淀到长期可检索的本地 Obsidian 知识库。", time: "00:28:10", start: 1690)
                ]
            }
        }

        if sponsors.isEmpty && detail.episodeID.contains("apple-silicon") {
            sponsors = [
                SponsorSegment(id: "demo-sponsor-1", start: 6.0, end: 11.0, label: "Sample Mid-Roll Sponsor")
            ]
        }

        let updatedNotes = EpisodeNotes(
            isBilingual: detail.notes.isBilingual,
            targetLanguage: detail.notes.targetLanguage,
            speakers: detail.notes.speakers,
            summary: detail.notes.summary,
            takeaways: detail.notes.takeaways,
            qas: detail.notes.qas,
            keywords: detail.notes.keywords,
            highlights: detail.notes.highlights,
            mindmap: detail.notes.mindmap,
            chapters: detail.notes.chapters,
            sponsorSegments: sponsors,
            resources: resources,
            synthesisSource: detail.notes.synthesisSource ?? "existing_transcript"
        )
        return detail.withUpdatedNotes(updatedNotes)
    }

    private func loadLocalSavedEpisodes() {
        let saved = LocalLibraryStore.shared.loadAllSavedEpisodes()
        savedEpisodeOrder = saved.map(\.episodeID)
        localSavedEpisodeIDs = Set(savedEpisodeOrder)
        for detail in saved {
            episodeDetails[detail.episodeID] = mergeUserClips(into: detail)
            if let notes = detail.metadata.episode?.shownotes, !notes.isEmpty {
                shownotesByEpisode[detail.episodeID] = notes
            }
        }
    }

    private func rebuildEpisodeList() {
        var merged: [EpisodeSummaryCard] = []
        var seen = Set<String>()

        // 1. Server episodes first when connected
        for card in serverEpisodesCache where seen.insert(card.episodeID).inserted {
            merged.append(enrichedCard(card))
        }

        // 2. Locally saved standalone episodes (from in-memory cache, newest first)
        for id in savedEpisodeOrder where seen.insert(id).inserted {
            if let detail = episodeDetails[id] {
                merged.append(detail.toSummaryCard())
            }
        }

        // 3. Bundled rich demo episodes (always available out of the box!)
        for demo in cachedDemoCards where seen.insert(demo.episodeID).inserted {
            if let cached = episodeDetails[demo.episodeID] {
                merged.append(cached.toSummaryCard())
            } else {
                merged.append(enrichedCard(demo))
            }
        }

        episodes = merged
    }

    private func enrichedCard(_ card: EpisodeSummaryCard) -> EpisodeSummaryCard {
        let clipsCount = userClipsByEpisode[card.episodeID]?.count ?? 0
        guard clipsCount > 0 else { return card }
        return EpisodeSummaryCard(
            episodeID: card.episodeID,
            title: card.title,
            podcastTitle: card.podcastTitle,
            sourcePlatform: card.sourcePlatform,
            canonicalURL: card.canonicalURL,
            publishedDate: card.publishedDate,
            durationSeconds: card.durationSeconds,
            durationFormatted: card.durationFormatted,
            coverURL: card.coverURL,
            isBilingual: card.isBilingual,
            primaryLanguage: card.primaryLanguage,
            speakers: card.speakers,
            status: card.status,
            hasAudio: card.hasAudio,
            isDemo: card.isDemo,
            oneLineSummary: card.oneLineSummary,
            chapterCount: card.chapterCount,
            turnCount: card.turnCount,
            takeawayCount: card.takeawayCount,
            highlightCount: (card.highlightCount ?? 0) + clipsCount
        )
    }

    var allLoadedEpisodeDetails: [EpisodeDetail] {
        episodes.compactMap { episodeDetails[$0.episodeID] }
    }

    struct UnifiedUserClip: Identifiable {
        var id: String { "\(episodeID)|\(clip.id)" }
        let episodeID: String
        let episodeTitle: String
        let podcastTitle: String
        let clip: EpisodeHighlight
    }

    var allUserClips: [UnifiedUserClip] {
        var items: [UnifiedUserClip] = []
        for ep in episodes {
            let clips = userClipsByEpisode[ep.episodeID] ?? []
            for c in clips {
                items.append(
                    UnifiedUserClip(
                        episodeID: ep.episodeID,
                        episodeTitle: ep.title,
                        podcastTitle: ep.podcastTitle,
                        clip: c
                    )
                )
            }
        }
        return items
    }

    func localID(for ep: RSSEpisode) -> String {
        stableLocalID(prefix: "rss", raw: ep.id)
    }

    func isLocalEpisode(id: String) -> Bool {
        localSavedEpisodeIDs.contains(id)
    }

    func hasUserClips(for episodeID: String) -> Bool {
        !(userClipsByEpisode[episodeID] ?? []).isEmpty
    }

    func userClipsCount(for episodeID: String) -> Int {
        (userClipsByEpisode[episodeID] ?? []).count
    }

    func notifySettingsChanged() {
        settingsVersion += 1
    }

    // MARK: - Up Next Queue (Section 3C Contract)

    var totalQueueRemainingSeconds: Double {
        upNextQueue.reduce(0) { acc, item in
            let prog = playbackProgressByEpisode[item.episodeID]
            let rem = prog.map(\.remainingSeconds) ?? item.durationSeconds
            return acc + max(rem, 0)
        }
    }

    func playNext(_ detail: EpisodeDetail) {
        guard let item = makeQueueItem(from: detail) else {
            showBanner("This episode does not have playable audio.")
            return
        }
        insertQueueItem(item, atFront: true)
        showBanner("Playing Next: \(item.title)")
    }

    func addToQueue(_ detail: EpisodeDetail) {
        guard let item = makeQueueItem(from: detail) else {
            showBanner("This episode does not have playable audio.")
            return
        }
        insertQueueItem(item, atFront: false)
        showBanner("Added to Up Next: \(item.title)")
    }

    func playNext(_ ep: RSSEpisode) {
        let saved = saveRSSEpisodeToLibrary(ep, silent: true)
        guard let item = makeQueueItem(from: saved) else {
            showBanner("This episode does not have playable audio.")
            return
        }
        insertQueueItem(item, atFront: true)
        showBanner("Playing Next: \(ep.title)")
    }

    func addToQueue(_ ep: RSSEpisode) {
        let saved = saveRSSEpisodeToLibrary(ep, silent: true)
        guard let item = makeQueueItem(from: saved) else {
            showBanner("This episode does not have playable audio.")
            return
        }
        insertQueueItem(item, atFront: false)
        showBanner("Added to Up Next: \(ep.title)")
    }

    func removeFromQueue(episodeID: String) {
        upNextQueue.removeAll { $0.episodeID == episodeID }
        persistQueue()
    }

    func moveQueueItems(from source: IndexSet, to destination: Int) {
        var copy = upNextQueue
        let moving = source.map { copy[$0] }
        for index in source.sorted(by: >) {
            copy.remove(at: index)
        }
        let adjustedDest = destination - source.filter { $0 < destination }.count
        let safeDest = min(max(adjustedDest, 0), copy.count)
        copy.insert(contentsOf: moving, at: safeDest)
        upNextQueue = copy
        persistQueue()
    }

    func clearQueue() {
        upNextQueue.removeAll()
        persistQueue()
    }

    func playQueuedItem(_ item: QueueItem) {
        removeFromQueue(episodeID: item.episodeID)
        if let detail = episodeDetails[item.episodeID] {
            playEpisode(detail)
            return
        }
        if let localURL = downloads.localFileURL(for: item.episodeID) {
            let track = NowPlayingTrack(
                id: item.episodeID,
                title: item.title,
                podcastTitle: item.podcastTitle,
                artworkURL: item.artworkURL,
                audioURL: localURL,
                authHeaders: [:],
                fallbackDuration: item.durationSeconds
            )
            player.play(track: track)
            return
        }
        if let url = URL(string: item.audioURL) {
            let track = NowPlayingTrack(
                id: item.episodeID,
                title: item.title,
                podcastTitle: item.podcastTitle,
                artworkURL: item.artworkURL,
                audioURL: url,
                authHeaders: [:],
                fallbackDuration: item.durationSeconds
            )
            player.play(track: track)
        }
    }

    func advanceToNextQueuedEpisode() {
        guard let next = upNextQueue.first else {
            player.setHasNextTrack(false)
            return
        }
        playQueuedItem(next)
    }

    private func insertQueueItem(_ item: QueueItem, atFront: Bool) {
        upNextQueue.removeAll { $0.episodeID == item.episodeID }
        if atFront {
            upNextQueue.insert(item, at: 0)
        } else {
            upNextQueue.append(item)
        }
        persistQueue()
    }

    private func persistQueue() {
        LocalLibraryStore.shared.saveQueue(upNextQueue)
        player.setHasNextTrack(!upNextQueue.isEmpty)
    }

    private func makeQueueItem(from detail: EpisodeDetail) -> QueueItem? {
        let resolvedAudio: String?
        if let wav = Bundle.main.url(forResource: detail.episodeID, withExtension: "wav") {
            resolvedAudio = wav.absoluteString
        } else if let local = downloads.localFileURL(for: detail.episodeID) {
            resolvedAudio = local.absoluteString
        } else if let raw = detail.audioURL, !raw.isEmpty {
            resolvedAudio = raw
        } else if let client = PodLocalAPIClient.fromSharedConfig(),
                  let serverURL = client.resolvedAudioURL(episodeID: detail.episodeID, rawAudioURL: detail.audioURL) {
            resolvedAudio = serverURL.absoluteString
        } else {
            resolvedAudio = nil
        }

        guard let audioStr = resolvedAudio else { return nil }
        return QueueItem(
            episodeID: detail.episodeID,
            title: detail.displayTitle,
            podcastTitle: detail.podcastTitle,
            artworkURL: detail.metadata.episode?.coverURL ?? detail.metadata.podcast?.coverURL,
            audioURL: audioStr,
            durationSeconds: detail.durationSeconds
        )
    }

    // MARK: - Listening Progress & Played State (Section 3C Contract)

    func progress(for episodeID: String) -> EpisodeProgress? {
        playbackProgressByEpisode[episodeID]
    }

    func markPlayed(_ episodeID: String, isPlayed: Bool) {
        let knownDuration = playbackProgressByEpisode[episodeID]?.durationSeconds
            ?? episodeDetails[episodeID]?.durationSeconds
            ?? 0
        if isPlayed {
            playbackProgressByEpisode[episodeID] = EpisodeProgress(
                positionSeconds: knownDuration,
                durationSeconds: knownDuration,
                isPlayed: true,
                lastPlayedAt: Date()
            )
            SharedConfigStore.shared.savePlaybackPosition(knownDuration, for: episodeID)
        } else {
            playbackProgressByEpisode[episodeID] = EpisodeProgress(
                positionSeconds: 0,
                durationSeconds: knownDuration,
                isPlayed: false,
                lastPlayedAt: Date()
            )
            SharedConfigStore.shared.savePlaybackPosition(0, for: episodeID)
        }
        LocalLibraryStore.shared.saveProgress(playbackProgressByEpisode)
    }

    private func recordPlaybackProgress(
        episodeID: String,
        position: Double,
        duration: Double,
        forcePlayed: Bool = false
    ) {
        guard position.isFinite, position >= 0 else { return }
        let knownDur = max(duration, episodeDetails[episodeID]?.durationSeconds ?? 0)
        let reachedEnd: Bool
        if forcePlayed {
            reachedEnd = true
        } else if knownDur > 30 {
            reachedEnd = (position / knownDur) >= 0.95 || (knownDur - position) <= 15
        } else {
            reachedEnd = false
        }

        let current = playbackProgressByEpisode[episodeID]
        let updated = EpisodeProgress(
            positionSeconds: reachedEnd ? knownDur : position,
            durationSeconds: knownDur,
            isPlayed: reachedEnd ? true : (position < 3 ? false : (current?.isPlayed ?? false)),
            lastPlayedAt: Date()
        )
        playbackProgressByEpisode[episodeID] = updated
        LocalLibraryStore.shared.saveProgress(playbackProgressByEpisode)
    }

    // MARK: - Offline Downloads (Section 3C Contract)

    func downloadState(for episodeID: String) -> DownloadState {
        downloads.state(for: episodeID)
    }

    func startDownload(for detail: EpisodeDetail) {
        if detail.isDemo {
            showBanner("Demo audio is already bundled offline.")
            return
        }
        let remoteURL: URL?
        var headers: [String: String] = [:]
        if let raw = detail.audioURL, let direct = URL(string: raw),
           raw.hasPrefix("http://") || raw.hasPrefix("https://") {
            remoteURL = direct
        } else if let client = PodLocalAPIClient.fromSharedConfig(),
                  let serverURL = client.resolvedAudioURL(episodeID: detail.episodeID, rawAudioURL: detail.audioURL) {
            remoteURL = serverURL
            headers = client.audioAuthHeaders
        } else {
            remoteURL = nil
        }

        guard let remoteURL else {
            showBanner("No downloadable audio URL available for this episode.")
            return
        }
        downloads.download(episodeID: detail.episodeID, from: remoteURL, authHeaders: headers)
    }

    func startDownload(for ep: RSSEpisode) {
        let saved = saveRSSEpisodeToLibrary(ep, silent: true)
        startDownload(for: saved)
    }

    func cancelDownload(for episodeID: String) {
        downloads.cancelDownload(for: episodeID)
    }

    func removeDownload(for episodeID: String) {
        downloads.deleteDownload(for: episodeID)
        showBanner("Removed offline download")
    }

    func clearAllDownloads() {
        downloads.clearAllDownloads()
        showBanner("Cleared all offline downloads")
    }

    // MARK: - Server Sync

    func syncWithServer() async {
        reloadPendingSharedItems()

        guard let client = PodLocalAPIClient.fromSharedConfig() else {
            serverConnected = false
            serverStatusMessage = nil
            serverEpisodesCache = []
            rebuildEpisodeList()
            return
        }

        isSyncingServer = true
        defer { isSyncingServer = false }

        do {
            _ = try await client.checkHealth()
            let response = try await client.listEpisodes()
            let jobs = (try? await client.listJobs()) ?? []

            serverConnected = true
            activeJobs = jobs
            serverEpisodesCache = response.episodes
            serverStatusMessage = "Synced \(response.episodes.count) episode\(response.episodes.count == 1 ? "" : "s")"
            rebuildEpisodeList()
        } catch {
            serverConnected = false
            serverStatusMessage = error.localizedDescription
            rebuildEpisodeList()
        }
    }

    func loadDetail(for episodeID: String) async -> EpisodeDetail? {
        if let cached = episodeDetails[episodeID], cached.isDemo || localSavedEpisodeIDs.contains(episodeID) {
            let merged = mergeUserClips(into: cached)
            episodeDetails[episodeID] = merged
            return merged
        }
        if let client = PodLocalAPIClient.fromSharedConfig() {
            if let remote = try? await client.loadEpisode(id: episodeID) {
                let merged = mergeUserClips(into: remote)
                episodeDetails[episodeID] = merged
                if player.currentTrack?.id == episodeID {
                    activeEpisodeDetail = merged
                }
                return merged
            }
        }
        if let cached = episodeDetails[episodeID] {
            return mergeUserClips(into: cached)
        }
        return nil
    }

    // MARK: - Standalone RSS, Smart URL Import & On-Device AI Pipeline

    @discardableResult
    func saveRSSEpisodeToLibrary(_ ep: RSSEpisode, silent: Bool = false) -> EpisodeDetail {
        let epID = localID(for: ep)
        let richNotes = ep.shownotes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !richNotes.isEmpty {
            shownotesByEpisode[epID] = richNotes
        }

        if let existing = episodeDetails[epID] {
            return existing
        }

        let summaryText = ep.summary.trimmingCharacters(in: .whitespacesAndNewlines)

        let detail = EpisodeDetail(
            episodeID: epID,
            isDemo: false,
            status: "saved",
            hasAudio: ep.audioURL != nil,
            audioURL: ep.audioURL,
            metadata: EpisodeMetadata(
                sourcePlatform: "rss",
                episodeID: epID,
                canonicalURL: ep.linkURL ?? ep.audioURL,
                podcast: PodcastMeta(
                    title: ep.showTitle,
                    description: summaryText.isEmpty ? nil : summaryText,
                    coverURL: ep.artworkURL
                ),
                episode: EpisodeMeta(
                    title: ep.title,
                    pubDateUTC: ep.published,
                    durationSeconds: ep.durationSeconds > 0 ? ep.durationSeconds : nil,
                    durationFormatted: ep.durationFormatted,
                    coverURL: ep.artworkURL,
                    shownotes: richNotes.isEmpty ? nil : richNotes,
                    transcriptURL: ep.transcriptURL,
                    transcriptType: ep.transcriptType
                ),
                audio: AudioMeta(
                    url: ep.audioURL,
                    measuredDurationSeconds: ep.durationSeconds > 0 ? ep.durationSeconds : nil
                )
            ),
            notes: EpisodeNotes(
                isBilingual: false,
                targetLanguage: SharedConfigStore.shared.targetLanguage,
                speakers: [],
                summary: summaryText.isEmpty ? nil : BilingualText(text: summaryText),
                chapters: []
            ),
            availableExports: ["obsidian", "notion", "readwise", "anki", "srt"]
        )

        persistLocalEpisode(detail)
        if !silent {
            showBanner("Saved \"\(ep.title)\" to Library")
        }
        return detail
    }

    /// Extracts the first HTTP(S) URL from messy pasted share text (e.g. Xiaoyuzhou, Apple Podcasts, Overcast).
    static func extractFirstHTTPURL(from rawText: String) -> (url: String, leftoverTitle: String?) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ("", nil) }

        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let range = NSRange(trimmed.startIndex..., in: trimmed)
            let matches = detector.matches(in: trimmed, options: [], range: range)
            for match in matches {
                if let foundURL = match.url,
                   let scheme = foundURL.scheme?.lowercased(),
                   (scheme == "http" || scheme == "https"),
                   let swiftRange = Range(match.range, in: trimmed) {
                    let urlString = foundURL.absoluteString
                    var leftover = trimmed
                    leftover.removeSubrange(swiftRange)
                    let cleanedLeftover = leftover
                        .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                        .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ":-–—|[]【】《》\"'")))
                    return (urlString, cleanedLeftover.count >= 3 ? cleanedLeftover : nil)
                }
            }
        }
        return (trimmed, nil)
    }

    /// Strips embedded `https://user:pass@host/...` Basic Auth credentials and stores them safely in Keychain.
    private static func stripAndStoreEmbeddedFeedAuth(from rawURL: String) -> String {
        guard var comps = URLComponents(string: rawURL),
              let user = comps.user, !user.isEmpty else {
            return rawURL
        }
        let password = comps.password ?? ""
        comps.user = nil
        comps.password = nil
        let sanitized = comps.url?.absoluteString ?? rawURL
        SharedConfigStore.shared.setPrivateFeedAuth(
            PrivateFeedAuth(username: user, password: password),
            for: sanitized
        )
        return sanitized
    }

    /// Smart universal URL resolver for Share Sheet & Add Podcast:
    /// 1. Apple Podcasts show OR exact episode (`?i=<trackId>`) -> iTunes Lookup + RSS cross-match
    /// 2. Direct RSS / Atom feed -> import latest episode + subscribe
    /// 3. Podcast episode pages (Xiaoyuzhou `__NEXT_DATA__`, Pocket Casts/Substack JSON-LD, Overcast `<audio>` & RSS autodiscovery)
    /// 4. Spotify & audio-less pages -> automatic cross-platform public RSS match via iTunes Search
    func resolveAndSaveURL(url rawURL: String, title: String? = nil, shownotes: String? = nil) async -> EpisodeDetail {
        let extracted = Self.extractFirstHTTPURL(from: rawURL)
        let cleaned = Self.stripAndStoreEmbeddedFeedAuth(from: extracted.url)
        let effectiveTitle = (title?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? extracted.leftoverTitle
        consumeMatchingPendingSharedItem(url: rawURL.trimmingCharacters(in: .whitespacesAndNewlines))
        consumeMatchingPendingSharedItem(url: cleaned)

        if let saved = episodeDetails[stableLocalID(prefix: "url", raw: cleaned)],
           saved.status == "synthesized" || !saved.allTurns.isEmpty {
            return saved
        }
        // Do not download a complete audio file into the RSS parser. Keep signed query parameters.
        if Transcript.isAudioLink(cleaned) {
            return saveURLEpisodeToLibrary(url: cleaned, title: effectiveTitle, shownotes: shownotes)
        }
        let lowerURL = cleaned.lowercased()

        // 1. Apple Podcasts show OR exact episode link (`?i=<trackId>`)
        if lowerURL.contains("podcasts.apple.com"),
           let appleResult = try? await PodcastDiscoveryService.lookupApplePodcastOrEpisode(fromURL: cleaned) {
            if let show = appleResult.show, let feedURL = show.feedUrl, !isSubscribed(feedURL: feedURL) {
                toggleSubscription(for: show)
            }
            if let matched = appleResult.matchedEpisode {
                return saveRSSEpisodeToLibrary(matched)
            }
        }

        // 2. Direct RSS / XML feed URL -> import latest episode + subscribe
        if let preview = try? await PodcastDiscoveryService.fetchFeedEpisodes(feedURL: cleaned, limit: 1),
           let latest = preview.episodes.first {
            let sub = SubscribedPodcast(
                collectionID: abs(cleaned.hashValue),
                title: preview.title.isEmpty ? "Podcast" : preview.title,
                author: "RSS Feed",
                feedURL: cleaned,
                artworkURL: preview.artworkURL
            )
            if !subscriptions.contains(where: { $0.feedURL == cleaned }) {
                subscriptions.insert(sub, at: 0)
                LocalLibraryStore.shared.saveSubscriptions(subscriptions)
            }
            return saveRSSEpisodeToLibrary(latest)
        }

        // 3. Direct webpage (Xiaoyuzhou, Spotify, Overcast, Pocket Casts, Substack, Castro, Snipd, web players)
        if let og = await PodcastDiscoveryService.fetchWebpageMetadata(urlString: cleaned) {
            let resolvedTitle = og.title ?? effectiveTitle
            let resolvedNotes = [shownotes, og.shownotes, og.description]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first(where: { !$0.isEmpty })

            // If page lacks direct MP3 (e.g. Spotify) OR advertises an RSS feed, try cross-matching public RSS for direct MP3 + <podcast:transcript>!
            if og.audioURL == nil || og.rssFeedURL != nil,
               let lookupTitle = resolvedTitle, !lookupTitle.isEmpty,
               let rssMatch = await PodcastDiscoveryService.resolvePublicRSSMatch(
                   episodeTitle: lookupTitle,
                   podcastTitle: og.siteName,
                   discoveredRSSURL: og.rssFeedURL
               ) {
                if let show = rssMatch.show, let feedURL = show.feedUrl, !isSubscribed(feedURL: feedURL) {
                    toggleSubscription(for: show)
                }
                return saveRSSEpisodeToLibrary(rssMatch.episode)
            }

            return saveURLEpisodeToLibrary(
                url: cleaned,
                title: resolvedTitle,
                shownotes: resolvedNotes,
                overrideAudioURL: og.audioURL,
                overrideCoverURL: og.imageURL,
                overridePodcastTitle: og.siteName,
                overrideDurationSeconds: og.durationSeconds,
                overrideTranscriptURL: og.transcriptURL,
                overrideTranscriptType: og.transcriptType
            )
        }

        // 4. Fallback: try cross-platform RSS lookup if we at least have a shared title (e.g. Spotify share text without OG fetch)
        if let effectiveTitle, effectiveTitle.count >= 4,
           let rssMatch = await PodcastDiscoveryService.resolvePublicRSSMatch(
               episodeTitle: effectiveTitle,
               podcastTitle: nil
           ) {
            if let show = rssMatch.show, let feedURL = show.feedUrl, !isSubscribed(feedURL: feedURL) {
                toggleSubscription(for: show)
            }
            return saveRSSEpisodeToLibrary(rssMatch.episode)
        }

        // 5. Direct episode URL or MP3 link
        return saveURLEpisodeToLibrary(url: cleaned, title: effectiveTitle, shownotes: shownotes)
    }

    /// Seamless 1-step handler for links shared from Apple Podcasts, Xiaoyuzhou, Spotify, Overcast, Pocket Casts, etc.:
    /// resolves the episode, routes straight into the reader, and kicks off AI Notes (or free on-device transcription when 0 API keys).
    func importAndAutoAnalyzeSharedURL(url rawURL: String, title: String? = nil) async {
        selectedTab = 0
        showBanner("Importing shared podcast episode…")
        let detail = await resolveAndSaveURL(url: rawURL, title: title)
        await openImportedEpisode(detail)
    }

    func openImportedEpisode(_ detail: EpisodeDetail) async {
        selectedTab = 0
        navigateToEpisodeID = detail.episodeID
        if detail.status == "synthesized" {
            showBanner("Opened existing notes")
        } else if SharedConfigStore.shared.isActiveAIReady {
            await generateAINotesOnDevice(for: detail.episodeID)
        } else if detail.allTurns.isEmpty && (detail.audioURL != nil || detail.metadata.episode?.transcriptURL != nil) {
            await transcribeOnlyOnDevice(for: detail.episodeID)
        } else if detail.audioURL == nil && detail.metadata.episode?.transcriptURL == nil {
            showBanner("Imported \"\(detail.displayTitle)\" (no public audio stream found — shownotes saved)")
        }
    }

    @discardableResult
    func saveURLEpisodeToLibrary(
        url: String,
        title: String? = nil,
        shownotes: String? = nil,
        overrideAudioURL: String? = nil,
        overrideCoverURL: String? = nil,
        overridePodcastTitle: String? = nil,
        overrideDurationSeconds: Double? = nil,
        overrideTranscriptURL: String? = nil,
        overrideTranscriptType: String? = nil
    ) -> EpisodeDetail {
        let cleanedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        consumeMatchingPendingSharedItem(url: cleanedURL)
        let epID = stableLocalID(prefix: "url", raw: cleanedURL)
        let previous = episodeDetails[epID]
        let fallbackTitle = (title?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? previous?.displayTitle
            ?? URL(string: cleanedURL)?.lastPathComponent.replacingOccurrences(of: "-", with: " ").capitalized
            ?? "Saved Podcast Episode"
        let hostName = (overridePodcastTitle?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? previous?.podcastTitle
            ?? URL(string: cleanedURL)?.host?.replacingOccurrences(of: "www.", with: "")
            ?? "Podcast"
        let incomingNotes = shownotes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanNotes = incomingNotes.isEmpty ? (previous?.metadata.episode?.shownotes ?? "") : incomingNotes
        if !cleanNotes.isEmpty {
            shownotesByEpisode[epID] = cleanNotes
        }

        let resolvedAudio = overrideAudioURL ?? (Transcript.isAudioLink(cleanedURL) ? cleanedURL : previous?.audioURL)
        // A second share must not replace generated content with an empty import.
        if let previous {
            let hasNewSource = (previous.audioURL == nil && resolvedAudio != nil)
                || (previous.metadata.episode?.transcriptURL == nil && overrideTranscriptURL != nil)
                || (previous.metadata.episode?.shownotes == nil && !cleanNotes.isEmpty)
            if previous.status != "saved" || !previous.allTurns.isEmpty || !hasNewSource {
                return previous
            }
        }
        let coverURL = overrideCoverURL ?? previous?.metadata.episode?.coverURL
        let durSec = (overrideDurationSeconds ?? 0) > 0 ? overrideDurationSeconds : previous?.metadata.episode?.durationSeconds
        let durFmt = durSec.map { TimeFormatting.formatSeconds($0) }

        let detail = EpisodeDetail(
            episodeID: epID,
            isDemo: false,
            status: "saved",
            hasAudio: resolvedAudio != nil,
            audioURL: resolvedAudio,
            metadata: EpisodeMetadata(
                sourcePlatform: hostName,
                episodeID: epID,
                canonicalURL: cleanedURL,
                podcast: PodcastMeta(title: hostName, description: cleanNotes.isEmpty ? nil : cleanNotes, coverURL: coverURL),
                episode: EpisodeMeta(
                    title: fallbackTitle,
                    durationSeconds: durSec,
                    durationFormatted: durFmt,
                    coverURL: coverURL,
                    shownotes: cleanNotes.isEmpty ? nil : cleanNotes,
                    transcriptURL: overrideTranscriptURL ?? previous?.metadata.episode?.transcriptURL,
                    transcriptType: overrideTranscriptType ?? previous?.metadata.episode?.transcriptType
                ),
                audio: resolvedAudio != nil ? AudioMeta(url: resolvedAudio, measuredDurationSeconds: durSec) : nil
            ),
            notes: EpisodeNotes(
                targetLanguage: SharedConfigStore.shared.targetLanguage,
                summary: cleanNotes.isEmpty ? nil : BilingualText(text: String(cleanNotes.prefix(360)))
            ),
            availableExports: ["obsidian", "notion", "readwise", "anki", "srt"]
        )

        persistLocalEpisode(detail)
        return detail
    }

    @discardableResult
    func persistActiveStreamingEpisodeIfNeeded() -> EpisodeDetail? {
        guard let active = activeEpisodeDetail else { return nil }
        if active.isDemo {
            return episodeDetails[active.episodeID] ?? active
        }
        if localSavedEpisodeIDs.contains(active.episodeID) || episodes.contains(where: { $0.episodeID == active.episodeID }) {
            return episodeDetails[active.episodeID] ?? active
        }
        let persisted = EpisodeDetail(
            episodeID: active.episodeID,
            isDemo: false,
            status: active.status == "streaming" ? "saved" : active.status,
            hasAudio: active.hasAudio,
            audioURL: active.audioURL,
            metadata: active.metadata,
            notes: active.notes,
            availableExports: active.availableExports.isEmpty ? ["obsidian", "notion", "readwise", "anki", "srt"] : active.availableExports
        )
        if let desc = persisted.metadata.episode?.shownotes ?? persisted.metadata.podcast?.description, !desc.isEmpty {
            shownotesByEpisode[persisted.episodeID] = desc
        }
        persistLocalEpisode(persisted)
        let merged = episodeDetails[persisted.episodeID] ?? persisted
        activeEpisodeDetail = merged
        return merged
    }

    private func finishGeneration(_ id: String, token: UUID) {
        guard generationTokens[id] == token else { return }
        generationTokens[id] = nil
        generationStatusByEpisode[id] = nil
    }

    private func publishAnalysis(_ updated: EpisodeDetail) -> EpisodeDetail {
        let merged = mergeUserClips(into: updated)
        if !merged.isDemo {
            LocalLibraryStore.shared.saveEpisode(updated)
            if localSavedEpisodeIDs.insert(updated.episodeID).inserted {
                savedEpisodeOrder.insert(updated.episodeID, at: 0)
            }
        }
        episodeDetails[updated.episodeID] = merged
        if player.currentTrack?.id == updated.episodeID { activeEpisodeDetail = merged }
        rebuildEpisodeList()
        return merged
    }

    func generateAINotesOnDevice(for episodeID: String, shownotes: String? = nil) async {
        guard generationTokens[episodeID] == nil else { return }
        let token = UUID()
        generationTokens[episodeID] = token
        generationStatusByEpisode[episodeID] = "Preparing AI synthesis…"
        defer { finishGeneration(episodeID, token: token) }

        if episodeDetails[episodeID] == nil, activeEpisodeDetail?.episodeID == episodeID {
            _ = persistActiveStreamingEpisodeIfNeeded()
        }
        guard let current = await loadDetail(for: episodeID) else {
            showBanner("Episode not found.")
            return
        }
        guard generationTokens[episodeID] == token else { return }

        let sourceNotes = shownotes
            ?? current.metadata.episode?.shownotes
            ?? shownotesByEpisode[episodeID]
            ?? current.metadata.podcast?.description
            ?? current.notes.summary?.text

        let localAudio = downloads.localFileURL(for: episodeID)

        do {
            let generatedNotes = try await AISynthesisService.synthesizePodwiseNotes(
                for: current,
                shownotesText: sourceNotes,
                onTranscript: { [weak self] result in
                    guard let self, self.generationTokens[episodeID] == token else { throw CancellationError() }
                    self.saveTranscript(result, for: current)
                },
                localAudioFileURL: localAudio
            ) { [weak self] step in
                Task { @MainActor [weak self] in
                    guard self?.generationTokens[episodeID] == token else { return }
                    self?.generationStatusByEpisode[episodeID] = step
                }
            }

            guard generationTokens[episodeID] == token else { return }
            let merged = publishAnalysis(current.withUpdatedNotes(generatedNotes, status: "synthesized"))
            let export = await ExportIntegrationsService.autoExportIfEnabled(merged)
            guard generationTokens[episodeID] == token else { return }
            if !export.failed.isEmpty {
                showBanner("Notes ready · Could not finish syncing to " + export.failed.joined(separator: " & "))
            } else if export.synced.isEmpty {
                showBanner("AI notes ready for \"\(merged.displayTitle)\"")
            } else {
                showBanner("AI notes ready · Synced to \(export.synced.joined(separator: " & "))")
            }
        } catch {
            guard generationTokens[episodeID] == token else { return }
            if current.allTurns.isEmpty, episodeDetails[episodeID]?.allTurns.isEmpty == false {
                showBanner("Transcript ready. AI notes failed: " + error.localizedDescription)
            } else {
                showBanner(error.localizedDescription)
            }
        }
    }

    /// Standalone zero-API-key audio transcription (RSS transcript → On-device Apple Speech iOS 26+ → single-key cloud fallback).
    func transcribeOnlyOnDevice(for episodeID: String) async {
        guard generationTokens[episodeID] == nil else { return }
        let token = UUID()
        generationTokens[episodeID] = token
        generationStatusByEpisode[episodeID] = "Preparing transcription…"
        defer { finishGeneration(episodeID, token: token) }

        if episodeDetails[episodeID] == nil, activeEpisodeDetail?.episodeID == episodeID {
            _ = persistActiveStreamingEpisodeIfNeeded()
        }
        guard let current = await loadDetail(for: episodeID) else {
            showBanner("Episode not found.")
            return
        }
        guard generationTokens[episodeID] == token else { return }
        guard current.allTurns.isEmpty else {
            showBanner("Transcript already available")
            return
        }

        let localAudio = downloads.localFileURL(for: episodeID)
        guard let result = await AudioTranscriptionService.transcribe(
            episode: current,
            localAudioFileURL: localAudio,
            progressHandler: { [weak self] step in
                Task { @MainActor [weak self] in
                    guard self?.generationTokens[episodeID] == token else { return }
                    self?.generationStatusByEpisode[episodeID] = step
                }
            }
        ), !result.turns.isEmpty else {
            guard generationTokens[episodeID] == token else { return }
            if AudioTranscriptionService.isOnDeviceSpeechSupported {
                showBanner("Could not transcribe this audio. Try downloading the episode first or check your connection.")
            } else {
                showBanner("Apple Speech is unavailable here. Check the transcription options in Settings.")
            }
            return
        }

        guard generationTokens[episodeID] == token else { return }
        saveTranscript(result, for: current)
        let sourceLabel: String
        switch result.source {
        case "rss_transcript": sourceLabel = "Official RSS transcript loaded"
        case "on_device_speech": sourceLabel = "On-device transcript ready (\(result.turns.count) lines)"
        case "gemini_audio": sourceLabel = "Gemini audio transcript ready (\(result.turns.count) lines)"
        default: sourceLabel = "Transcript ready (\(result.turns.count) lines)"
        }
        showBanner(sourceLabel)
    }

    private func saveTranscript(_ result: AudioTranscriptionService.Result, for current: EpisodeDetail) {
        let uniqueSpeakers = Array(Set(result.turns.map(\.speaker))).sorted()
        let chapters = Transcript.chapters(current.notes.chapters, with: result.turns)
        let updatedNotes = EpisodeNotes(
            isBilingual: current.notes.isBilingual,
            targetLanguage: current.notes.targetLanguage ?? SharedConfigStore.shared.targetLanguage,
            speakers: current.notes.speakers.isEmpty ? (uniqueSpeakers.isEmpty ? ["Speaker"] : uniqueSpeakers) : current.notes.speakers,
            summary: current.notes.summary,
            takeaways: current.notes.takeaways,
            qas: current.notes.qas,
            keywords: current.notes.keywords,
            highlights: current.notes.highlights,
            mindmap: current.notes.mindmap,
            chapters: chapters,
            sponsorSegments: current.notes.sponsorSegments,
            resources: current.notes.resources,
            synthesisSource: result.source
        )

        let updated = current.withUpdatedNotes(updatedNotes, status: current.status == "saved" ? "transcribed" : current.status)
        _ = publishAnalysis(updated)
    }

    func deleteLocalEpisode(id: String) {
        guard localSavedEpisodeIDs.contains(id) else { return }
        generationTokens[id] = nil
        generationStatusByEpisode[id] = nil
        shownotesByEpisode[id] = nil
        LocalLibraryStore.shared.deleteEpisode(id: id)
        downloads.deleteDownload(for: id)
        removeFromQueue(episodeID: id)
        localSavedEpisodeIDs.remove(id)
        savedEpisodeOrder.removeAll { $0 == id }
        episodeDetails.removeValue(forKey: id)
        if activeEpisodeDetail?.episodeID == id {
            activeEpisodeDetail = nil
        }
        rebuildEpisodeList()
    }

    private func persistLocalEpisode(_ detail: EpisodeDetail) {
        LocalLibraryStore.shared.saveEpisode(detail)
        if !localSavedEpisodeIDs.contains(detail.episodeID) {
            savedEpisodeOrder.insert(detail.episodeID, at: 0)
        }
        localSavedEpisodeIDs.insert(detail.episodeID)
        let merged = mergeUserClips(into: detail)
        episodeDetails[detail.episodeID] = merged
        rebuildEpisodeList()
    }

    // MARK: - Subscriptions, Inbox & OPML Import

    func isSubscribed(feedURL: String?) -> Bool {
        guard let feedURL, !feedURL.isEmpty else { return false }
        return subscriptions.contains(where: { $0.feedURL == feedURL })
    }

    func toggleSubscription(for podcast: ITunesPodcast) {
        guard let feedURL = podcast.feedUrl, !feedURL.isEmpty else {
            showBanner("This podcast has no public RSS feed URL.")
            return
        }
        if let idx = subscriptions.firstIndex(where: { $0.feedURL == feedURL }) {
            let removed = subscriptions.remove(at: idx)
            LocalLibraryStore.shared.saveSubscriptions(subscriptions)
            showBanner("Unsubscribed from \(removed.title)")
        } else {
            let sub = SubscribedPodcast(
                collectionID: podcast.collectionId,
                title: podcast.collectionName,
                author: podcast.artistName,
                feedURL: feedURL,
                artworkURL: podcast.bestArtworkURL,
                genre: podcast.primaryGenreName
            )
            subscriptions.insert(sub, at: 0)
            LocalLibraryStore.shared.saveSubscriptions(subscriptions)
            showBanner("Subscribed to \(sub.title)")
            Task { await refreshSubscriptionsInbox() }
        }
    }

    func removeSubscription(feedURL: String) {
        guard let idx = subscriptions.firstIndex(where: { $0.feedURL == feedURL }) else { return }
        let removed = subscriptions.remove(at: idx)
        LocalLibraryStore.shared.saveSubscriptions(subscriptions)
        showBanner("Unsubscribed from \(removed.title)", actionTitle: "Undo") { [weak self] in
            guard let self else { return }
            if !self.subscriptions.contains(where: { $0.feedURL == removed.feedURL }) {
                self.subscriptions.insert(removed, at: min(idx, self.subscriptions.count))
                LocalLibraryStore.shared.saveSubscriptions(self.subscriptions)
                self.showBanner("Restored \(removed.title)")
            }
        }
    }

    func refreshSubscriptionsInbox() async {
        guard !subscriptions.isEmpty else {
            inboxEpisodes = []
            return
        }
        isLoadingInbox = true
        defer { isLoadingInbox = false }
        inboxEpisodes = await PodcastDiscoveryService.fetchSubscriptionsInbox(subscriptions: subscriptions, perShowLimit: 3)
    }

    @discardableResult
    func importOPML(from data: Data) throws -> Int {
        let parsed = try OPMLImportService.parse(data: data)
        var existingURLs = Set(subscriptions.map { $0.feedURL.lowercased() })
        var added = 0
        for show in parsed {
            let key = show.feedURL.lowercased()
            if existingURLs.insert(key).inserted {
                subscriptions.append(show)
                added += 1
            }
        }
        if added > 0 {
            LocalLibraryStore.shared.saveSubscriptions(subscriptions)
            showBanner("Imported \(added) podcast subscription\(added == 1 ? "" : "s")")
            Task { await refreshSubscriptionsInbox() }
        } else {
            showBanner("All feeds in this OPML file are already subscribed.")
        }
        return added
    }

    // MARK: - User Highlight Clips (Synced Across Player & Reader!)

    @discardableResult
    func captureCurrentMomentHighlight() -> EpisodeHighlight? {
        guard let track = player.currentTrack else { return nil }
        let persistedActive = persistActiveStreamingEpisodeIfNeeded()
        let epID = track.id
        let nowSec = max(0, player.currentTime)
        let formattedTime = TimeFormatting.formatSeconds(nowSec)

        let detail = persistedActive ?? activeEpisodeDetail ?? episodeDetails[epID]
        let matchingTurn = detail.flatMap { player.activeTurn(in: $0.allTurns) ?? Self.findActiveTurn(at: nowSec, in: $0.allTurns) }

        let clip = EpisodeHighlight(
            time: matchingTurn?.time ?? formattedTime,
            start: matchingTurn?.start ?? nowSec,
            speaker: matchingTurn?.speaker ?? track.podcastTitle,
            text: matchingTurn?.text ?? "Clipped moment at \(formattedTime) in \"\(track.title)\"",
            translation: matchingTurn?.translation,
            isUserClip: true
        )

        var list = userClipsByEpisode[epID] ?? []
        if !list.contains(where: { $0.id == clip.id }) {
            list.insert(clip, at: 0)
            userClipsByEpisode[epID] = list
            LocalLibraryStore.shared.saveUserClips(userClipsByEpisode)
            refreshCachedEpisodeWithClips(epID)
        }
        showBanner("Saved clip at \(clip.time ?? formattedTime)")
        return clip
    }

    @discardableResult
    func toggleTurnHighlight(_ turn: TranscriptTurn, in episodeID: String) -> Bool {
        var list = userClipsByEpisode[episodeID] ?? []
        if let idx = list.firstIndex(where: { matchesTurn($0, turn) }) {
            list.remove(at: idx)
            userClipsByEpisode[episodeID] = list
            LocalLibraryStore.shared.saveUserClips(userClipsByEpisode)
            refreshCachedEpisodeWithClips(episodeID)
            return false
        } else {
            let clip = EpisodeHighlight(
                time: turn.time,
                start: turn.start,
                speaker: turn.speaker,
                text: turn.text,
                translation: turn.translation,
                isUserClip: true
            )
            list.insert(clip, at: 0)
            userClipsByEpisode[episodeID] = list
            LocalLibraryStore.shared.saveUserClips(userClipsByEpisode)
            refreshCachedEpisodeWithClips(episodeID)
            showBanner("Bookmarked highlight at \(turn.time)")
            return true
        }
    }

    func isTurnHighlighted(_ turn: TranscriptTurn, in episodeID: String) -> Bool {
        let list = userClipsByEpisode[episodeID] ?? []
        return list.contains(where: { matchesTurn($0, turn) })
    }

    func deleteUserClip(_ clip: EpisodeHighlight, in episodeID: String, allowUndo: Bool = true) {
        var list = userClipsByEpisode[episodeID] ?? []
        guard let idx = list.firstIndex(where: { $0.id == clip.id }) else { return }
        let removed = list.remove(at: idx)
        userClipsByEpisode[episodeID] = list
        LocalLibraryStore.shared.saveUserClips(userClipsByEpisode)
        refreshCachedEpisodeWithClips(episodeID)

        if allowUndo {
            showBanner("Clip deleted", actionTitle: "Undo") { [weak self] in
                guard let self else { return }
                var restored = self.userClipsByEpisode[episodeID] ?? []
                if !restored.contains(where: { $0.id == removed.id }) {
                    restored.insert(removed, at: min(idx, restored.count))
                    self.userClipsByEpisode[episodeID] = restored
                    LocalLibraryStore.shared.saveUserClips(self.userClipsByEpisode)
                    self.refreshCachedEpisodeWithClips(episodeID)
                    self.showBanner("Clip restored")
                }
            }
        }
    }

    private func matchesTurn(_ clip: EpisodeHighlight, _ turn: TranscriptTurn) -> Bool {
        if clip.text == turn.text { return true }
        if let cStart = clip.start, abs(cStart - turn.start) < 0.5 && clip.speaker == turn.speaker {
            return true
        }
        return false
    }

    private func mergeUserClips(into detail: EpisodeDetail) -> EpisodeDetail {
        let userClips = userClipsByEpisode[detail.episodeID] ?? []
        if userClips.isEmpty && !detail.notes.highlights.contains(where: { $0.isUserClip == true }) {
            return detail
        }
        let baseHighlights = detail.notes.highlights.filter { $0.isUserClip != true }
        let baseIDs = Set(baseHighlights.map(\.id))
        let dedupedClips = userClips.filter { !baseIDs.contains($0.id) }
        let combined = dedupedClips + baseHighlights

        let updatedNotes = EpisodeNotes(
            isBilingual: detail.notes.isBilingual,
            targetLanguage: detail.notes.targetLanguage,
            speakers: detail.notes.speakers,
            summary: detail.notes.summary,
            takeaways: detail.notes.takeaways,
            qas: detail.notes.qas,
            keywords: detail.notes.keywords,
            highlights: combined,
            mindmap: detail.notes.mindmap,
            chapters: detail.notes.chapters,
            sponsorSegments: detail.notes.sponsorSegments,
            resources: detail.notes.resources,
            synthesisSource: detail.notes.synthesisSource
        )
        return detail.withUpdatedNotes(updatedNotes)
    }

    private func refreshCachedEpisodeWithClips(_ episodeID: String) {
        if let existing = episodeDetails[episodeID] {
            let refreshed = mergeUserClips(into: existing)
            episodeDetails[episodeID] = refreshed
            if player.currentTrack?.id == episodeID {
                activeEpisodeDetail = refreshed
            }
        }
        rebuildEpisodeList()
    }

    static func findActiveTurn(at time: Double, in turns: [TranscriptTurn]) -> TranscriptTurn? {
        guard !turns.isEmpty else { return nil }
        if let exact = turns.first(where: { time >= $0.start && time <= max($0.end, $0.start + 1.0) }) {
            return exact
        }
        return turns.last(where: { $0.start <= time }) ?? turns.first
    }

    // MARK: - Shownotes & Demo Honesty (Section 3C Contract)

    func isActiveTrackDemoPreview() -> Bool {
        guard let active = activeEpisodeDetail else {
            return player.currentTrack?.id.hasPrefix("demo-") ?? false
        }
        return active.isDemo
    }

    func activeEpisodeShownotes() -> String? {
        guard let detail = activeEpisodeDetail ?? (player.currentTrack.flatMap { episodeDetails[$0.id] }) else {
            return nil
        }

        if let stored = detail.metadata.episode?.shownotes?.trimmingCharacters(in: .whitespacesAndNewlines),
           !stored.isEmpty {
            return stored
        }
        if let cached = shownotesByEpisode[detail.episodeID]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !cached.isEmpty {
            return cached
        }

        var sections: [String] = []
        if let summary = detail.notes.summary?.text.trimmingCharacters(in: .whitespacesAndNewlines),
           !summary.isEmpty {
            sections.append(summary)
        } else if let desc = detail.metadata.podcast?.description?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !desc.isEmpty {
            sections.append(desc)
        }

        if !detail.notes.chapters.isEmpty {
            var chapterLines: [String] = ["Chapters & Timestamps"]
            for ch in detail.notes.chapters {
                let ts = ch.time ?? TimeFormatting.formatSeconds(ch.start ?? 0)
                chapterLines.append("\(ts) — \(ch.title)")
                if let chSum = ch.summary, !chSum.isEmpty {
                    chapterLines.append(chSum)
                }
            }
            sections.append(chapterLines.joined(separator: "\n"))
        }

        if !detail.notes.speakers.isEmpty {
            sections.append("Speakers: \(detail.notes.speakers.joined(separator: ", "))")
        }

        if let link = detail.metadata.canonicalURL, !link.isEmpty {
            sections.append("Episode Link: \(link)")
        }

        let combined = sections.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return combined.isEmpty ? nil : combined
    }

    // MARK: - Offline-First Playback Helpers

    func playEpisode(_ detail: EpisodeDetail, seekTo: Double? = nil) {
        let merged = mergeUserClips(into: detail)
        episodeDetails[detail.episodeID] = merged
        activeEpisodeDetail = merged
        lastSkippedSponsor = nil

        // Sync Sponsor Auto-Skip segments & per-show opt-out into AudioPlayerEngine
        player.configureSponsors(merged.notes.sponsorSegments, podcastTitle: merged.podcastTitle)

        // Auto-resume saved playback position when user taps Play without an explicit timestamp
        var effectiveSeek = seekTo
        if effectiveSeek == nil {
            let savedProg = playbackProgressByEpisode[detail.episodeID]
            let isPlayed = savedProg?.isPlayed ?? false
            if isPlayed {
                markPlayed(detail.episodeID, isPlayed: false)
            } else {
                let candidate = savedProg?.positionSeconds ?? SharedConfigStore.shared.savedPlaybackPosition(for: detail.episodeID)
                let dur = max(savedProg?.durationSeconds ?? 0, detail.durationSeconds)
                if candidate > 5 && (dur <= 0 || candidate < dur - 15) {
                    effectiveSeek = candidate
                }
            }
        }

        // Demo WAV preview honesty: if user seeks past the 24s demo audio preview, wrap gracefully + inform
        if detail.isDemo, let requested = effectiveSeek, requested > 22.0 {
            effectiveSeek = 12.0
            if seekTo != nil {
                showBanner("Demo Audio Preview (24s) · Stream any real podcast from Discover for full-length seeking")
            }
        }

        // 1. Offline downloaded file OR imported local file ALWAYS wins first!
        if let downloadedURL = downloads.localFileURL(for: detail.episodeID) {
            let track = NowPlayingTrack(
                id: detail.episodeID,
                title: detail.displayTitle,
                podcastTitle: detail.podcastTitle,
                artworkURL: detail.metadata.episode?.coverURL ?? detail.metadata.podcast?.coverURL,
                audioURL: downloadedURL,
                authHeaders: [:],
                fallbackDuration: detail.durationSeconds
            )
            player.play(track: track, seekTo: effectiveSeek)
            return
        }

        if let raw = detail.audioURL, raw.hasPrefix("file://"), let localFileURL = URL(string: raw) {
            let track = NowPlayingTrack(
                id: detail.episodeID,
                title: detail.displayTitle,
                podcastTitle: detail.podcastTitle,
                artworkURL: detail.metadata.episode?.coverURL ?? detail.metadata.podcast?.coverURL,
                audioURL: localFileURL,
                authHeaders: [:],
                fallbackDuration: detail.durationSeconds
            )
            player.play(track: track, seekTo: effectiveSeek)
            return
        }

        // 2. Bundled demo audio
        if let localWav = Bundle.main.url(forResource: detail.episodeID, withExtension: "wav") {
            let track = NowPlayingTrack(
                id: detail.episodeID,
                title: detail.displayTitle,
                podcastTitle: detail.podcastTitle,
                artworkURL: detail.metadata.episode?.coverURL ?? detail.metadata.podcast?.coverURL,
                audioURL: localWav,
                authHeaders: [:],
                fallbackDuration: detail.durationSeconds
            )
            player.play(track: track, seekTo: effectiveSeek)
            return
        }

        // 3. Direct remote HTTP stream (including Audiobookshelf Bearer auth when applicable)
        if let raw = detail.audioURL, let directURL = URL(string: raw),
           raw.hasPrefix("http://") || raw.hasPrefix("https://") {
            var headers: [String: String] = [:]
            if detail.metadata.sourcePlatform == "audiobookshelf" {
                let token = SharedConfigStore.shared.absToken
                if !token.isEmpty {
                    headers["Authorization"] = "Bearer \(token)"
                }
            }
            let track = NowPlayingTrack(
                id: detail.episodeID,
                title: detail.displayTitle,
                podcastTitle: detail.podcastTitle,
                artworkURL: detail.metadata.episode?.coverURL ?? detail.metadata.podcast?.coverURL,
                audioURL: directURL,
                authHeaders: headers,
                fallbackDuration: detail.durationSeconds
            )
            player.play(track: track, seekTo: effectiveSeek)
            return
        }

        // 4. Optional self-hosted companion server stream
        if let client = PodLocalAPIClient.fromSharedConfig(),
           let remoteURL = client.resolvedAudioURL(episodeID: detail.episodeID, rawAudioURL: detail.audioURL) {
            let track = NowPlayingTrack(
                id: detail.episodeID,
                title: detail.displayTitle,
                podcastTitle: detail.podcastTitle,
                artworkURL: detail.metadata.episode?.coverURL ?? detail.metadata.podcast?.coverURL,
                audioURL: remoteURL,
                authHeaders: client.audioAuthHeaders,
                fallbackDuration: detail.durationSeconds
            )
            player.play(track: track, seekTo: effectiveSeek)
            return
        }

        showBanner("No playable audio URL available for this episode.")
    }

    func playRSSEpisode(_ ep: RSSEpisode, seekTo: Double? = nil) {
        let localEpID = localID(for: ep)
        let richNotes = ep.shownotes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !richNotes.isEmpty {
            shownotesByEpisode[localEpID] = richNotes
        }

        if let saved = episodeDetails[localEpID] {
            playEpisode(saved, seekTo: seekTo)
            return
        }

        let audioURL: URL?
        if let local = downloads.localFileURL(for: localEpID) {
            audioURL = local
        } else if let raw = ep.audioURL, let remote = URL(string: raw) {
            audioURL = remote
        } else {
            audioURL = nil
        }

        guard let playableURL = audioURL else {
            showBanner("This episode does not include a playable audio file.")
            return
        }

        activeEpisodeDetail = EpisodeDetail(
            episodeID: localEpID,
            isDemo: false,
            status: "streaming",
            hasAudio: true,
            audioURL: ep.audioURL,
            metadata: EpisodeMetadata(
                sourcePlatform: "rss",
                episodeID: localEpID,
                canonicalURL: ep.linkURL ?? ep.audioURL,
                podcast: PodcastMeta(title: ep.showTitle, description: ep.summary, coverURL: ep.artworkURL),
                episode: EpisodeMeta(
                    title: ep.title,
                    pubDateUTC: ep.published,
                    durationSeconds: ep.durationSeconds,
                    durationFormatted: ep.durationFormatted,
                    coverURL: ep.artworkURL,
                    shownotes: richNotes.isEmpty ? nil : richNotes,
                    transcriptURL: ep.transcriptURL,
                    transcriptType: ep.transcriptType
                )
            ),
            notes: EpisodeNotes(summary: ep.summary.isEmpty ? nil : BilingualText(text: ep.summary))
        )

        let track = NowPlayingTrack(
            id: localEpID,
            title: ep.title,
            podcastTitle: ep.showTitle,
            artworkURL: ep.artworkURL,
            audioURL: playableURL,
            authHeaders: [:],
            fallbackDuration: ep.durationSeconds
        )
        player.play(track: track, seekTo: seekTo)
    }

    func jumpToCitation(_ citation: AskCitation) async {
        guard let epID = citation.episodeID else {
            player.seek(to: citation.start)
            showBanner("Jumped to \(citation.time)")
            return
        }
        if let detail = await loadDetail(for: epID) {
            playEpisode(detail, seekTo: citation.start)
            showBanner("Jumped to \(citation.time)")
        }
    }

    // MARK: - Remote Pipeline Submission & Share Queue

    func submitURLToServer(_ rawURL: String, backend: String = "senko", llm: String = "auto") async -> Bool {
        let extracted = Self.extractFirstHTTPURL(from: rawURL)
        let trimmed = extracted.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard let client = PodLocalAPIClient.fromSharedConfig() else {
            showBanner("Connect a Mac/NAS Companion Server in Settings to transcribe remotely.")
            return false
        }
        do {
            let job = try await client.createJob(url: trimmed, backend: backend, llm: llm)
            activeJobs.insert(job, at: 0)
            consumeMatchingPendingSharedItem(url: rawURL.trimmingCharacters(in: .whitespacesAndNewlines))
            consumeMatchingPendingSharedItem(url: trimmed)
            showBanner("Transcribing on your Companion Server…")
            return true
        } catch {
            showBanner("Server job failed: \(error.localizedDescription)")
            return false
        }
    }

    func reloadPendingSharedItems() {
        pendingSharedItems = SharedConfigStore.shared.loadPendingSharedItems()
    }

    func dismissSharedItem(_ item: PendingSharedItem) {
        SharedConfigStore.shared.removeSharedItem(id: item.id)
        reloadPendingSharedItems()
    }

    private func consumeMatchingPendingSharedItem(url: String) {
        let matches = pendingSharedItems.filter { $0.url == url }
        for item in matches {
            SharedConfigStore.shared.removeSharedItem(id: item.id)
        }
        if !matches.isEmpty {
            reloadPendingSharedItems()
        }
    }

    func showBanner(_ message: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        bannerDismissTask?.cancel()
        bannerMessage = message
        bannerActionTitle = actionTitle
        bannerAction = action
        let durationSeconds: Double = action != nil ? 5.0 : 3.5
        bannerDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(durationSeconds))
            guard !Task.isCancelled else { return }
            if self?.bannerMessage == message {
                self?.dismissBanner()
            }
        }
    }

    func triggerBannerAction() {
        let handler = bannerAction
        dismissBanner()
        handler?()
    }

    func dismissBanner() {
        bannerDismissTask?.cancel()
        bannerDismissTask = nil
        bannerMessage = nil
        bannerActionTitle = nil
        bannerAction = nil
    }

    // MARK: - Deep Links (podlocal://add?url=... or podlocal://connect?url=...&token=...)

    func handleIncomingURL(_ url: URL) {
        guard url.scheme?.lowercased() == "podlocal" else { return }
        let host = url.host?.lowercased() ?? ""
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryItems = comps?.queryItems ?? []

        switch host {
        case "add":
            if let target = queryItems.first(where: { $0.name == "url" })?.value, !target.isEmpty {
                let sharedTitle = queryItems.first(where: { $0.name == "title" })?.value
                reloadPendingSharedItems()
                Task { [weak self] in
                    await self?.importAndAutoAnalyzeSharedURL(url: target, title: sharedTitle)
                }
            }
        case "connect":
            if let serverURL = queryItems.first(where: { $0.name == "url" })?.value, !serverURL.isEmpty {
                SharedConfigStore.shared.serverURL = serverURL
                if let token = queryItems.first(where: { $0.name == "token" })?.value {
                    SharedConfigStore.shared.serverToken = token
                }
                selectedTab = 3
                notifySettingsChanged()
                showBanner("Companion Server settings imported.")
                Task { await syncWithServer() }
            }
        case "briefing":
            selectedTab = 0
            showMorningBriefingSheet = true
        case "clip":
            if player.currentTrack != nil {
                _ = captureCurrentMomentHighlight()
            } else {
                playMorningBriefingOrFirstEpisode()
            }
        case "voice-ask":
            showNowPlayingSheet = true
            showVoiceAskSheet = true
        default:
            break
        }
    }

    private func stableLocalID(prefix: String, raw: String) -> String {
        var hash: UInt64 = 14695981039346656037
        for byte in raw.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return "\(prefix)-\(String(hash, radix: 16))"
    }

    #if DEBUG
    private func applyDebugPreviewLaunchArgumentsIfNeeded() {
        let args = ProcessInfo.processInfo.arguments
        if let cIdx = args.firstIndex(of: "--preview-country"), cIdx + 1 < args.count {
            previewDiscoverCountry = args[cIdx + 1].lowercased()
        }
        guard let idx = args.firstIndex(of: "--preview-screen"), idx + 1 < args.count else {
            return
        }
        let target = args[idx + 1].lowercased()
        let firstDemo = episodes.first.flatMap { episodeDetails[$0.episodeID] }

        func stageDemoPlayback(at seconds: Double = 15.0) {
            guard let demo = firstDemo else { return }
            playEpisode(demo, seekTo: seconds)
            player.pause()
            player.currentTime = seconds
            playbackProgressByEpisode[demo.episodeID] = EpisodeProgress(
                positionSeconds: 1120,
                durationSeconds: demo.durationSeconds,
                isPlayed: false
            )
        }

        switch target {
        case "settings":
            selectedTab = 3
        case "settings-provider":
            selectedTab = 3
            previewProviderSheetID = "gemini"
        case "discover":
            selectedTab = 1
        case "ask":
            selectedTab = 2
        case "library-playing":
            selectedTab = 0
            stageDemoPlayback()
        case "reader":
            selectedTab = 0
            stageDemoPlayback()
            previewReaderSection = "summary"
            navigateToEpisodeID = firstDemo?.episodeID
        case "reader-transcript":
            selectedTab = 0
            stageDemoPlayback()
            previewReaderSection = "transcript"
            navigateToEpisodeID = firstDemo?.episodeID
        case "reader-mindmap":
            selectedTab = 0
            stageDemoPlayback()
            previewReaderSection = "mindmap"
            navigateToEpisodeID = firstDemo?.episodeID
        case "player":
            selectedTab = 0
            stageDemoPlayback()
            previewPlayerMode = "player"
            showNowPlayingSheet = true
        case "player-live-art":
            selectedTab = 0
            stageDemoPlayback()
            if let current = player.currentTrack {
                let remoteArt = "https://is1-ssl.mzstatic.com/image/thumb/Podcasts112/v4/a9/7f/7a/a97f7a8f-4451-05bc-bacc-637773b1b06a/mza_16067595309054880476.png/600x600bb.jpg"
                player.currentTrack = NowPlayingTrack(
                    id: current.id,
                    title: "国内巨头入局机器人赛道的幕后故事：从研发到商业化落地",
                    podcastTitle: "声动早咖啡",
                    artworkURL: remoteArt,
                    audioURL: current.audioURL,
                    authHeaders: current.authHeaders,
                    fallbackDuration: current.fallbackDuration
                )
            }
            previewPlayerMode = "player"
            showNowPlayingSheet = true
        case "player-shownotes":
            selectedTab = 0
            stageDemoPlayback()
            previewPlayerMode = "shownotes"
            showNowPlayingSheet = true
        case "player-transcript":
            selectedTab = 0
            stageDemoPlayback()
            previewPlayerMode = "transcript"
            showNowPlayingSheet = true
        case "player-chapters":
            selectedTab = 0
            stageDemoPlayback()
            previewPlayerMode = "chapters"
            showNowPlayingSheet = true
        case "player-queue":
            selectedTab = 0
            stageDemoPlayback()
            if upNextQueue.isEmpty {
                for card in episodes.dropFirst() {
                    if let d = episodeDetails[card.episodeID], let item = makeQueueItem(from: d) {
                        upNextQueue.append(item)
                    }
                }
            }
            previewPlayerMode = "queue"
            showNowPlayingSheet = true
        case "player-speed":
            selectedTab = 0
            stageDemoPlayback()
            previewPlayerMode = "speed"
            showNowPlayingSheet = true
        case "player-voice-ask":
            selectedTab = 0
            stageDemoPlayback()
            previewPlayerMode = "voice-ask"
            showNowPlayingSheet = true
        case "player-sponsor-toast":
            selectedTab = 0
            stageDemoPlayback()
            if let seg = firstDemo?.notes.sponsorSegments.first {
                lastSkippedSponsor = (seg, 5.0)
            }
            previewPlayerMode = "player"
            showNowPlayingSheet = true
        case "briefing":
            selectedTab = 0
            if morningBriefing == nil {
                morningBriefing = MorningBriefingDigest(
                    headline: "Local AI Audio & On-Device Inference Lead Today's Queue",
                    mustListen: episodes.prefix(2).map { ep in
                        BriefingPick(
                            episodeID: ep.episodeID,
                            title: ep.title,
                            podcastTitle: ep.podcastTitle,
                            reason: ep.oneLineSummary ?? "High-signal technical episode ready in your library.",
                            durationFormatted: ep.durationFormatted
                        )
                    },
                    crossShowThemes: [
                        "Apple Silicon unified memory unlocks 75× local speech transcription",
                        "Zero-lock-in Markdown & Obsidian knowledge workflows beat SaaS paywalls"
                    ],
                    skipOrSkim: []
                )
            }
            showMorningBriefingSheet = true
        case "resources":
            selectedTab = 0
            showResourcesVaultSheet = true
        case "ask-compare":
            selectedTab = 2
            previewAskMode = "compare"
        case "settings-abs":
            selectedTab = 3
            previewOpenABS = true
        default:
            break
        }
    }
    #endif
}
