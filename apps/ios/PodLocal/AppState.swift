import Foundation
import Observation

@Observable
@MainActor
final class AppState {
    let player = AudioPlayerEngine()

    var episodes: [EpisodeSummaryCard] = []
    var episodeDetails: [String: EpisodeDetail] = [:]
    var activeJobs: [PipelineJob] = []
    var pendingSharedItems: [PendingSharedItem] = []

    var isSyncingServer = false
    var serverConnected = false
    var serverStatusMessage: String?
    var bannerMessage: String?
    var selectedTab: Int = 0
    var showNowPlayingSheet = false

    // Deep-link prefill for Library "Add URL" sheet
    var incomingAddURL: String?

    init() {
        loadBundledDemoData()
        reloadPendingSharedItems()
    }

    // MARK: - Demo Bundle Loader (Zero-Config Out of the Box!)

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
                episodeDetails[card.episodeID] = detail
            }
        }

        if episodes.isEmpty {
            episodes = loadedCards
        }
    }

    var allLoadedEpisodeDetails: [EpisodeDetail] {
        episodes.compactMap { episodeDetails[$0.episodeID] }
    }

    // MARK: - Server Sync

    func syncWithServer() async {
        reloadPendingSharedItems()

        guard let client = PodLocalAPIClient.fromSharedConfig() else {
            serverConnected = false
            serverStatusMessage = nil
            loadBundledDemoData()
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
            serverStatusMessage = "Synced \(response.episodes.count) episode\(response.episodes.count == 1 ? "" : "s")"

            // Keep server episodes first; append bundled demos if server library is empty
            if !response.episodes.isEmpty {
                var merged = response.episodes
                let serverIDs = Set(merged.map(\.episodeID))
                for demo in demoCards() where !serverIDs.contains(demo.episodeID) {
                    merged.append(demo)
                }
                episodes = merged
            } else {
                loadBundledDemoData()
            }
        } catch {
            serverConnected = false
            serverStatusMessage = error.localizedDescription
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

    func loadDetail(for episodeID: String) async -> EpisodeDetail? {
        if let cached = episodeDetails[episodeID], cached.isDemo {
            return cached
        }
        if let client = PodLocalAPIClient.fromSharedConfig() {
            if let remote = try? await client.loadEpisode(id: episodeID) {
                episodeDetails[episodeID] = remote
                return remote
            }
        }
        return episodeDetails[episodeID]
    }

    // MARK: - Playback Helpers

    func playEpisode(_ detail: EpisodeDetail, seekTo: Double? = nil) {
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
        }
    }

    func playRSSEpisode(_ ep: RSSEpisode) {
        guard let raw = ep.audioURL, let url = URL(string: raw) else {
            bannerMessage = "This RSS item does not include a playable audio enclosure."
            return
        }
        let track = NowPlayingTrack(
            id: ep.id,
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
            bannerMessage = "Configure your Mac/NAS/Docker PodLocal Server URL in Settings to run local transcription jobs."
            return false
        }
        do {
            let job = try await client.createJob(url: trimmed, backend: backend, llm: llm)
            activeJobs.insert(job, at: 0)
            bannerMessage = "Queued on your PodLocal server (Job \(job.id.prefix(6)))"
            return true
        } catch {
            bannerMessage = "Server job failed: \(error.localizedDescription)"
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
                bannerMessage = "Connected server settings imported."
                Task { await syncWithServer() }
            }
        default:
            break
        }
    }
}
