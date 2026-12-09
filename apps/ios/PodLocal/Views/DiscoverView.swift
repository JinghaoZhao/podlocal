import SwiftUI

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
                // Country Picker & Quick Picks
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
                                            country == code ? PodLocalTheme.primary : Color(.tertiarySystemGroupedBackground),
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
                            }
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
                                        Text(show.collectionName)
                                            .font(.subheadline.weight(.semibold))
                                            .lineLimit(2)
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
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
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

private struct ShowEpisodesView: View {
    @Environment(AppState.self) private var appState
    let podcast: ITunesPodcast

    @State private var preview: RSSFeedPreview?
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section {
                HStack(alignment: .top, spacing: 14) {
                    PodcastArtworkView(urlString: podcast.bestArtworkURL, title: podcast.collectionName, size: 72, cornerRadius: 14)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(podcast.collectionName)
                            .font(.headline)
                        Text(podcast.artistName)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if let desc = preview?.description, !desc.isEmpty {
                            Text(desc)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                        }
                    }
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
                        VStack(alignment: .leading, spacing: 8) {
                            Text(ep.title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(2)

                            HStack(spacing: 10) {
                                if let pub = ep.published {
                                    Text(pub)
                                }
                                if let dur = ep.durationFormatted {
                                    Text(dur)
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

                            HStack(spacing: 10) {
                                Button {
                                    appState.playRSSEpisode(ep)
                                } label: {
                                    Label("Stream", systemImage: "play.fill")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(PodLocalTheme.primary)
                                .controlSize(.small)
                                .disabled(ep.audioURL == nil)

                                Button {
                                    let target = ep.linkURL ?? ep.audioURL ?? podcast.feedUrl ?? ""
                                    Task {
                                        _ = await appState.submitURLToServer(target)
                                    }
                                } label: {
                                    Label("Send to Server", systemImage: "arrow.up.circle")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Episodes")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadFeed()
        }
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
