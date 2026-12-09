import SwiftUI
import UIKit

struct DiscoverView: View {
    @Environment(AppState.self) private var appState

    @State private var query = ""
    @State private var country = "us"
    @State private var results: [ITunesPodcast] = []
    @State private var isSearching = false
    @State private var errorMessage: String?

    private let countries = [
        ("us", "🇺🇸 US"),
        ("cn", "🇨🇳 CN"),
        ("jp", "🇯🇵 JP"),
        ("kr", "🇰🇷 KR"),
        ("gb", "🇬🇧 UK"),
        ("de", "🇩🇪 DE")
    ]

    private let quickTopics = ["Lex Fridman", "Acquired", "Huberman Lab", "Dwarkesh", "Latent Space", "硅谷101"]

    var body: some View {
        NavigationStack {
            List {
                // Country Picker
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(countries, id: \.0) { code, label in
                                Button {
                                    country = code
                                    if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                                        Task { await runSearch() }
                                    }
                                } label: {
                                    Text(label)
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            country == code ? PodLocalTheme.primarySolid : Color(.tertiarySystemGroupedBackground),
                                            in: Capsule()
                                        )
                                        .foregroundStyle(country == code ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                }

                if results.isEmpty && !isSearching {
                    Section("Popular Shows — Tap to Browse") {
                        ForEach(quickTopics, id: \.self) { topic in
                            Button {
                                query = topic
                                Task { await runSearch() }
                            } label: {
                                HStack {
                                    Image(systemName: "magnifyingglass")
                                        .foregroundStyle(PodLocalTheme.primary)
                                    Text(topic)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Image(systemName: "arrow.up.left")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                if isSearching {
                    Section {
                        HStack {
                            Spacer()
                            ProgressView("Searching Apple Podcasts…")
                            Spacer()
                        }
                        .padding(.vertical, 16)
                    }
                }

                if !results.isEmpty {
                    Section("Podcast Shows (\(results.count))") {
                        ForEach(results) { show in
                            NavigationLink {
                                ShowEpisodesView(podcast: show)
                            } label: {
                                HStack(spacing: 12) {
                                    PodcastArtworkView(urlString: show.bestArtworkURL, title: show.collectionName, size: 54, cornerRadius: 11)
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(show.collectionName)
                                                .font(.subheadline.weight(.semibold))
                                                .lineLimit(2)
                                            if appState.isSubscribed(feedURL: show.feedUrl) {
                                                Image(systemName: "checkmark.seal.fill")
                                                    .font(.caption)
                                                    .foregroundStyle(PodLocalTheme.primary)
                                            }
                                        }
                                        Text(show.artistName)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        HStack(spacing: 8) {
                                            if let genre = show.primaryGenreName {
                                                Text(genre)
                                            }
                                            if let count = show.trackCount {
                                                Text("\(count) episodes")
                                            }
                                        }
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                    }
                                }
                                .padding(.vertical, 4)
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .safeAreaInset(edge: .bottom) {
                if appState.player.currentTrack != nil {
                    Color.clear.frame(height: 72)
                }
            }
            .navigationTitle("Discover")
            .searchable(text: $query, prompt: "Search global podcasts…")
            .onSubmit(of: .search) {
                Task { await runSearch() }
            }
        }
    }

    private func runSearch() async {
        errorMessage = nil
        isSearching = true
        defer { isSearching = false }
        do {
            results = try await PodcastDiscoveryService.searchPodcasts(query: query, country: country)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct ShowEpisodesView: View {
    @Environment(AppState.self) private var appState
    let podcast: ITunesPodcast

    @State private var preview: RSSFeedPreview?
    @State private var isLoading = true
    @State private var errorMessage: String?

    private var isSubscribed: Bool {
        appState.isSubscribed(feedURL: podcast.feedUrl)
    }

    var body: some View {
        List {
            // Show Header with Subscribe Button
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 14) {
                        PodcastArtworkView(urlString: podcast.bestArtworkURL, title: podcast.collectionName, size: 74, cornerRadius: 15)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(podcast.collectionName)
                                .font(.headline)
                            Text(podcast.artistName)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            if let genre = podcast.primaryGenreName {
                                Text(genre)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(PodLocalTheme.bilingualBackground, in: Capsule())
                                    .foregroundStyle(PodLocalTheme.primary)
                            }
                        }
                    }

                    if let desc = preview?.description, !desc.isEmpty {
                        Text(desc)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        appState.toggleSubscription(for: podcast)
                    } label: {
                        Label(
                            isSubscribed ? "Subscribed" : "Subscribe to Show",
                            systemImage: isSubscribed ? "checkmark.circle.fill" : "plus.circle.fill"
                        )
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(isSubscribed ? .green : PodLocalTheme.primarySolid)
                }
                .padding(.vertical, 4)
            }

            if isLoading {
                Section {
                    HStack {
                        Spacer()
                        ProgressView("Loading RSS episodes…")
                        Spacer()
                    }
                    .padding(.vertical, 20)
                }
            } else if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            } else if let episodes = preview?.episodes {
                Section("Recent Episodes (\(episodes.count))") {
                    ForEach(episodes) { ep in
                        episodeRow(ep)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .bottom) {
            if appState.player.currentTrack != nil {
                Color.clear.frame(height: 72)
            }
        }
        .navigationTitle("Episodes")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadFeed()
        }
    }

    private func episodeRow(_ ep: RSSEpisode) -> some View {
        let savedDetail = appState.episodes.first(where: { $0.title == ep.title && $0.podcastTitle == ep.showTitle })
        let isGenerating = savedDetail.map { appState.generatingEpisodeIDs.contains($0.episodeID) } ?? false

        return VStack(alignment: .leading, spacing: 8) {
            Text(ep.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)

            HStack(spacing: 10) {
                if let pub = ep.published {
                    Text(pub)
                }
                if let dur = ep.durationFormatted {
                    HStack(spacing: 3) {
                        Image(systemName: "clock")
                        Text(dur)
                    }
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)

            if !ep.summary.isEmpty {
                Text(ep.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            HStack(spacing: 8) {
                Button {
                    appState.playRSSEpisode(ep)
                } label: {
                    Label("Play", systemImage: "play.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(PodLocalTheme.primarySolid)
                .controlSize(.small)
                .disabled(ep.audioURL == nil)

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    _ = appState.saveRSSEpisodeToLibrary(ep)
                } label: {
                    Label(savedDetail != nil ? "Saved" : "Save", systemImage: savedDetail != nil ? "checkmark" : "bookmark")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    let detail = appState.saveRSSEpisodeToLibrary(ep)
                    Task {
                        if SharedConfigStore.shared.isActiveAIReady {
                            await appState.generateAINotesOnDevice(for: detail.episodeID, shownotes: ep.summary)
                        } else if appState.serverConnected {
                            let target = ep.linkURL ?? ep.audioURL ?? podcast.feedUrl ?? ""
                            _ = await appState.submitURLToServer(target)
                        } else {
                            appState.showBanner("Saved! Add a free Gemini/Groq key in Settings for 1-tap AI notes.")
                            appState.selectedTab = 3
                        }
                    }
                } label: {
                    if isGenerating {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Label("AI Notes", systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                    }
                }
                .buttonStyle(.bordered)
                .tint(PodLocalTheme.primary)
                .controlSize(.small)
                .disabled(isGenerating)

                if appState.serverConnected {
                    Button {
                        let target = ep.linkURL ?? ep.audioURL ?? podcast.feedUrl ?? ""
                        Task { _ = await appState.submitURLToServer(target) }
                    } label: {
                        Image(systemName: "server.rack")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("Send to Mac or NAS Server")
                }
            }
        }
        .padding(.vertical, 6)
    }

    private func loadFeed() async {
        guard let feedURL = podcast.feedUrl else {
            errorMessage = "This podcast does not publish a public RSS feed URL."
            isLoading = false
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            preview = try await PodcastDiscoveryService.fetchFeedEpisodes(
                feedURL: feedURL,
                fallbackShowTitle: podcast.collectionName,
                fallbackArtwork: podcast.bestArtworkURL
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
