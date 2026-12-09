import Foundation
import Observation

@Observable
@MainActor
final class AppState {
    let player = AudioPlayerEngine()

    var episodes: [EpisodeSummaryCard] = []
    var episodeDetails: [String: EpisodeDetail] = [:]
    var localSavedEpisodeIDs: Set<String> = []
    var subscriptions: [SubscribedPodcast] = []
    var userClipsByEpisode: [String: [EpisodeHighlight]] = [:]
    var shownotesByEpisode: [String: String] = [:]

    var activeJobs: [PipelineJob] = []
    var pendingSharedItems: [PendingSharedItem] = []

    // Standalone on-iPhone AI generation state
    var generatingEpisodeIDs: Set<String> = []
    var generationStatusByEpisode: [String: String] = [:]

    // Player & navigation coordination with @ios-player-builder
    var activeEpisodeDetail: EpisodeDetail?
    var navigateToEpisodeID: String?

    var isSyncingServer = false
    var serverConnected = false
    var serverStatusMessage: String?
    var bannerMessage: String?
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
    #endif

    private var serverEpisodesCache: [EpisodeSummaryCard] = []

    init() {
        userClipsByEpisode = LocalLibraryStore.shared.loadUserClips()
        subscriptions = LocalLibraryStore.shared.loadSubscriptions()
        loadBundledDemoData()
        loadLocalSavedEpisodes()
        rebuildEpisodeList()
        reloadPendingSharedItems()
        #if DEBUG
        applyDebugPreviewLaunchArgumentsIfNeeded()
        #endif
    }

    // MARK: - Demo & On-Device Library Persistence

    func loadBundledDemoData() {
        var loadedCards: [EpisodeSummaryCard] = []

        if let indexURL = Bundle.main.url(forResource: "episodes", withExtension: "json"),
           let data = try? Data(contentsOf: indexURL),
           let list = try? JSONDecoder().decode(EpisodeListResponse.self, from: data) {
            loadedCards = list.episodes
        }

        for card in loadedCards {
            if let epURL = Bundle.main.url(forResource: card.episodeID, withExtension: "json"),
               let data = try? Data(contentsOf: epURL),
               let detail = try? JSONDecoder().decode(EpisodeDetail.self, from: data) {
                episodeDetails[card.episodeID] = mergeUserClips(into: detail)
            }
        }
    }

    private func loadLocalSavedEpisodes() {
        let saved = LocalLibraryStore.shared.loadAllSavedEpisodes()
        localSavedEpisodeIDs = Set(saved.map(\.episodeID))
        for detail in saved {
            episodeDetails[detail.episodeID] = mergeUserClips(into: detail)
        }
    }

    private func demoCards() -> [EpisodeSummaryCard] {
        guard let indexURL = Bundle.main.url(forResource: "episodes", withExtension: "json"),
              let data = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode(EpisodeListResponse.self, from: data) else {
            return []
        }
        return list.episodes
    }

    private func rebuildEpisodeList() {
        var merged: [EpisodeSummaryCard] = []
        var seen = Set<String>()

        // 1. Server episodes first when connected
        for card in serverEpisodesCache where seen.insert(card.episodeID).inserted {
            merged.append(enrichedCard(card))
        }

        // 2. Locally saved standalone episodes (newest first from LocalLibraryStore)
        let savedDetails = LocalLibraryStore.shared.loadAllSavedEpisodes()
        for detail in savedDetails where seen.insert(detail.episodeID).inserted {
            let withClips = mergeUserClips(into: detail)
            episodeDetails[detail.episodeID] = withClips
            merged.append(withClips.toSummaryCard())
        }

        // 3. Bundled rich demo episodes (always available out of the box!)
        for demo in demoCards() where seen.insert(demo.episodeID).inserted {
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

    // MARK: - Standalone RSS & On-Device AI Pipeline

    @discardableResult
    func saveRSSEpisodeToLibrary(_ ep: RSSEpisode) -> EpisodeDetail {
        let epID = stableLocalID(prefix: "rss", raw: ep.id)
        if !ep.summary.isEmpty {
            shownotesByEpisode[epID] = ep.summary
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
                    coverURL: ep.artworkURL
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
        showBanner("Saved \"\(ep.title)\" to Library")
        return detail
    }

    @discardableResult
    func saveURLEpisodeToLibrary(url: String, title: String? = nil, shownotes: String? = nil) -> EpisodeDetail {
        let cleanedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let epID = stableLocalID(prefix: "url", raw: cleanedURL)
        let fallbackTitle = (title?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? URL(string: cleanedURL)?.lastPathComponent.replacingOccurrences(of: "-", with: " ").capitalized
            ?? "Saved Podcast Episode"
        let hostName = URL(string: cleanedURL)?.host?.replacingOccurrences(of: "www.", with: "") ?? "Podcast"
        let cleanNotes = shownotes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !cleanNotes.isEmpty {
            shownotesByEpisode[epID] = cleanNotes
        }

        let isDirectAudio = cleanedURL.lowercased().hasSuffix(".mp3")
            || cleanedURL.lowercased().hasSuffix(".m4a")
            || cleanedURL.lowercased().hasSuffix(".wav")

        let detail = EpisodeDetail(
            episodeID: epID,
            isDemo: false,
            status: "saved",
            hasAudio: isDirectAudio,
            audioURL: isDirectAudio ? cleanedURL : nil,
            metadata: EpisodeMetadata(
                sourcePlatform: hostName,
                episodeID: epID,
                canonicalURL: cleanedURL,
                podcast: PodcastMeta(title: hostName, description: cleanNotes.isEmpty ? nil : cleanNotes),
                episode: EpisodeMeta(title: fallbackTitle)
            ),
            notes: EpisodeNotes(
                targetLanguage: SharedConfigStore.shared.targetLanguage,
                summary: cleanNotes.isEmpty ? nil : BilingualText(text: cleanNotes)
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
        if let desc = persisted.metadata.podcast?.description, !desc.isEmpty {
            shownotesByEpisode[persisted.episodeID] = desc
        }
        persistLocalEpisode(persisted)
        let merged = episodeDetails[persisted.episodeID] ?? persisted
        activeEpisodeDetail = merged
        return merged
    }

    func generateAINotesOnDevice(for episodeID: String, shownotes: String? = nil) async {
        guard !generatingEpisodeIDs.contains(episodeID) else { return }
        if episodeDetails[episodeID] == nil, activeEpisodeDetail?.episodeID == episodeID {
            _ = persistActiveStreamingEpisodeIfNeeded()
        }
        guard let current = await loadDetail(for: episodeID) else {
            showBanner("Episode not found.")
            return
        }

        generatingEpisodeIDs.insert(episodeID)
        generationStatusByEpisode[episodeID] = "Preparing AI synthesis…"
        defer {
            generatingEpisodeIDs.remove(episodeID)
            generationStatusByEpisode.removeValue(forKey: episodeID)
        }

        let sourceNotes = shownotes
            ?? shownotesByEpisode[episodeID]
            ?? current.metadata.podcast?.description
            ?? current.notes.summary?.text

        do {
            let generatedNotes = try await AISynthesisService.synthesizePodwiseNotes(
                for: current,
                shownotesText: sourceNotes
            ) { [weak self] step in
                Task { @MainActor [weak self] in
                    self?.generationStatusByEpisode[episodeID] = step
                }
            }

            let updated = current.withUpdatedNotes(generatedNotes, status: "synthesized")
            let merged = mergeUserClips(into: updated)

            if !merged.isDemo {
                LocalLibraryStore.shared.saveEpisode(updated)
                localSavedEpisodeIDs.insert(episodeID)
            }
            episodeDetails[episodeID] = merged
            if player.currentTrack?.id == episodeID {
                activeEpisodeDetail = merged
            }
            rebuildEpisodeList()
            showBanner("Podwise AI notes ready for \"\(merged.displayTitle)\"")
        } catch {
            showBanner(error.localizedDescription)
        }
    }

    func deleteLocalEpisode(id: String) {
        guard localSavedEpisodeIDs.contains(id) else { return }
        LocalLibraryStore.shared.deleteEpisode(id: id)
        localSavedEpisodeIDs.remove(id)
        episodeDetails.removeValue(forKey: id)
        if activeEpisodeDetail?.episodeID == id {
            activeEpisodeDetail = nil
        }
        rebuildEpisodeList()
    }

    private func persistLocalEpisode(_ detail: EpisodeDetail) {
        LocalLibraryStore.shared.saveEpisode(detail)
        localSavedEpisodeIDs.insert(detail.episodeID)
        let merged = mergeUserClips(into: detail)
        episodeDetails[detail.episodeID] = merged
        rebuildEpisodeList()
    }

    // MARK: - Subscriptions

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
        }
    }

    func removeSubscription(feedURL: String) {
        subscriptions.removeAll { $0.feedURL == feedURL }
        LocalLibraryStore.shared.saveSubscriptions(subscriptions)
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

    func deleteUserClip(_ clip: EpisodeHighlight, in episodeID: String) {
        var list = userClipsByEpisode[episodeID] ?? []
        list.removeAll { $0.id == clip.id }
        userClipsByEpisode[episodeID] = list
        LocalLibraryStore.shared.saveUserClips(userClipsByEpisode)
        refreshCachedEpisodeWithClips(episodeID)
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
            chapters: detail.notes.chapters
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

    // MARK: - Playback Helpers

    func playEpisode(_ detail: EpisodeDetail, seekTo: Double? = nil) {
        let merged = mergeUserClips(into: detail)
        episodeDetails[detail.episodeID] = merged
        activeEpisodeDetail = merged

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
            player.play(track: track, seekTo: seekTo)
            return
        }

        if let raw = detail.audioURL, let directURL = URL(string: raw),
           raw.hasPrefix("http://") || raw.hasPrefix("https://") {
            let track = NowPlayingTrack(
                id: detail.episodeID,
                title: detail.displayTitle,
                podcastTitle: detail.podcastTitle,
                artworkURL: detail.metadata.episode?.coverURL ?? detail.metadata.podcast?.coverURL,
                audioURL: directURL,
                authHeaders: [:],
                fallbackDuration: detail.durationSeconds
            )
            player.play(track: track, seekTo: seekTo)
            return
        }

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
            player.play(track: track, seekTo: seekTo)
            return
        }

        showBanner("No playable audio URL available for this episode.")
    }

    func playRSSEpisode(_ ep: RSSEpisode) {
        guard let raw = ep.audioURL, let url = URL(string: raw) else {
            showBanner("This RSS item does not include a playable audio enclosure.")
            return
        }
        let localID = stableLocalID(prefix: "rss", raw: ep.id)
        if let saved = episodeDetails[localID] {
            activeEpisodeDetail = saved
        } else {
            activeEpisodeDetail = EpisodeDetail(
                episodeID: localID,
                isDemo: false,
                status: "streaming",
                hasAudio: true,
                audioURL: raw,
                metadata: EpisodeMetadata(
                    sourcePlatform: "rss",
                    episodeID: localID,
                    canonicalURL: ep.linkURL ?? raw,
                    podcast: PodcastMeta(title: ep.showTitle, description: ep.summary, coverURL: ep.artworkURL),
                    episode: EpisodeMeta(
                        title: ep.title,
                        pubDateUTC: ep.published,
                        durationSeconds: ep.durationSeconds,
                        durationFormatted: ep.durationFormatted,
                        coverURL: ep.artworkURL
                    )
                ),
                notes: EpisodeNotes(summary: ep.summary.isEmpty ? nil : BilingualText(text: ep.summary))
            )
        }
        let track = NowPlayingTrack(
            id: localID,
            title: ep.title,
            podcastTitle: ep.showTitle,
            artworkURL: ep.artworkURL,
            audioURL: url,
            authHeaders: [:],
            fallbackDuration: ep.durationSeconds
        )
        player.play(track: track)
    }

    func jumpToCitation(_ citation: AskCitation) async {
        guard let epID = citation.episodeID else {
            player.seek(to: citation.start)
            return
        }
        if let detail = await loadDetail(for: epID) {
            playEpisode(detail, seekTo: citation.start)
        }
    }

    // MARK: - Remote Pipeline Submission & Share Queue

    func submitURLToServer(_ rawURL: String, backend: String = "senko", llm: String = "auto") async -> Bool {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard let client = PodLocalAPIClient.fromSharedConfig() else {
            showBanner("Configure your Mac/NAS/Docker PodLocal Server URL in Settings to run local MLX jobs.")
            return false
        }
        do {
            let job = try await client.createJob(url: trimmed, backend: backend, llm: llm)
            activeJobs.insert(job, at: 0)
            showBanner("Queued on your PodLocal server (Job \(job.id.prefix(6)))")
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

    func showBanner(_ message: String) {
        bannerMessage = message
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            if self?.bannerMessage == message {
                self?.bannerMessage = nil
            }
        }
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
                selectedTab = 0
                incomingAddURL = target
                reloadPendingSharedItems()
            }
        case "connect":
            if let serverURL = queryItems.first(where: { $0.name == "url" })?.value, !serverURL.isEmpty {
                SharedConfigStore.shared.serverURL = serverURL
                if let token = queryItems.first(where: { $0.name == "token" })?.value {
                    SharedConfigStore.shared.serverToken = token
                }
                selectedTab = 3
                notifySettingsChanged()
                showBanner("Connected server settings imported.")
                Task { await syncWithServer() }
            }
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
        default:
            break
        }
    }
    #endif
}
