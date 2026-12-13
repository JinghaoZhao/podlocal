import SwiftUI

struct DiscoverView: View {
    @Environment(AppState.self) private var appState

    @State private var query = ""
    @State private var country = SharedConfigStore.shared.preferredDiscoverCountry
    @State private var selectedGenreID: Int? = nil

    @State private var chartShows: [ITunesPodcast] = []
    @State private var isLoadingChart = false
    @State private var chartError: String?

    @State private var searchResults: [ITunesPodcast] = []
    @State private var isSearching = false
    @State private var searchError: String?
    @State private var searchDebounceTask: Task<Void, Never>?

    private let countries: [(code: String, flag: String, shortLabel: String, chartTitle: String)] = [
        ("us", "🇺🇸", "US", "United States"),
        ("cn", "🇨🇳", "CN", "China"),
        ("jp", "🇯🇵", "JP", "Japan"),
        ("kr", "🇰🇷", "KR", "Korea"),
        ("gb", "🇬🇧", "UK", "United Kingdom"),
        ("de", "🇩🇪", "DE", "Germany"),
        ("fr", "🇫🇷", "FR", "France"),
        ("es", "🇪🇸", "ES", "Spain")
    ]

    private var isSearchActive: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var currentCountryInfo: (code: String, flag: String, shortLabel: String, chartTitle: String) {
        countries.first(where: { $0.code == country }) ?? countries[0]
    }

    private var currentGenreName: String {
        PodcastGenre.all.first(where: { $0.id == selectedGenreID })?.name ?? "Top All"
    }

    var body: some View {
        NavigationStack {
            List {
                // Country Flags + Genre Filter Bar
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 7) {
                                ForEach(countries, id: \.code) { item in
                                    let selected = country == item.code
                                    Button {
                                        guard country != item.code else { return }
                                        PodLocalHaptics.selection()
                                        country = item.code
                                        SharedConfigStore.shared.preferredDiscoverCountry = item.code
                                    } label: {
                                        Text("\(item.flag) \(item.shortLabel)")
                                            .font(.caption.weight(.semibold))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(
                                                selected ? PodLocalTheme.primarySolid : PodLocalTheme.elevatedSurface,
                                                in: Capsule()
                                            )
                                            .foregroundStyle(selected ? .white : .primary)
                                    }
                                    .podLocalPressable(scale: 0.95)
                                }
                            }
                            .padding(.vertical, 1)
                        }

                        if !isSearchActive {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 7) {
                                    ForEach(PodcastGenre.all, id: \.name) { genre in
                                        let selected = selectedGenreID == genre.id
                                        Button {
                                            guard selectedGenreID != genre.id else { return }
                                            PodLocalHaptics.selection()
                                            selectedGenreID = genre.id
                                        } label: {
                                            HStack(spacing: 4) {
                                                Image(systemName: genre.iconName)
                                                    .font(.system(size: 10, weight: .semibold))
                                                Text(genre.name)
                                                    .font(.caption2.weight(.semibold))
                                            }
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(
                                                selected ? PodLocalTheme.primarySolid : PodLocalTheme.elevatedSurface,
                                                in: Capsule()
                                            )
                                            .foregroundStyle(selected ? .white : .secondary)
                                        }
                                        .podLocalPressable(scale: 0.95)
                                    }
                                }
                                .padding(.vertical, 1)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                }

                if isSearchActive {
                    searchResultsSection
                } else {
                    liveChartsSection
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
            .safeAreaInset(edge: .bottom) {
                if appState.player.currentTrack != nil {
                    Color.clear.frame(height: 72)
                }
            }
            .navigationTitle("Discover")
            .searchable(text: $query, prompt: "Search \(currentCountryInfo.chartTitle) podcasts…")
            .onSubmit(of: .search) {
                searchDebounceTask?.cancel()
                Task { await runSearch() }
            }
            .onChange(of: query) { _, newValue in
                searchDebounceTask?.cancel()
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    searchResults = []
                    searchError = nil
                    if chartShows.isEmpty {
                        Task { await loadTopCharts() }
                    }
                } else if trimmed.count >= 2 {
                    searchDebounceTask = Task {
                        try? await Task.sleep(for: .milliseconds(400))
                        guard !Task.isCancelled else { return }
                        await runSearch()
                    }
                }
            }
            .onChange(of: country) { _, _ in
                Task {
                    if isSearchActive {
                        await runSearch()
                    } else {
                        await loadTopCharts()
                    }
                }
            }
            .onChange(of: selectedGenreID) { _, _ in
                guard !isSearchActive else { return }
                Task { await loadTopCharts() }
            }
            .refreshable {
                if isSearchActive {
                    await runSearch()
                } else {
                    await loadTopCharts(forceRefresh: true)
                }
            }
            .task {
                #if DEBUG
                if let previewCountry = appState.previewDiscoverCountry, !previewCountry.isEmpty {
                    country = previewCountry
                    appState.previewDiscoverCountry = nil
                }
                #endif
                if chartShows.isEmpty {
                    await loadTopCharts()
                }
            }
        }
    }

    // MARK: - Live Apple Podcasts Top Charts Section

    @ViewBuilder
    private var liveChartsSection: some View {
        if isLoadingChart && chartShows.isEmpty {
            Section {
                HStack(spacing: 10) {
                    Spacer()
                    ProgressView()
                    Text("Loading \(currentCountryInfo.flag) \(currentCountryInfo.chartTitle) Top Podcasts…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.vertical, 24)
            }
        } else if let chartError, chartShows.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle")
                        Text(chartError)
                    }
                    .font(.footnote)
                    .foregroundStyle(.red)
                    Button("Retry") {
                        Task { await loadTopCharts(forceRefresh: true) }
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                }
                .padding(.vertical, 6)
            }
        } else {
            Section {
                ForEach(Array(chartShows.enumerated()), id: \.element.id) { idx, show in
                    NavigationLink {
                        ShowEpisodesView(podcast: show)
                    } label: {
                        podcastRow(show: show, rank: idx + 1)
                    }
                }
            } header: {
                HStack(spacing: 6) {
                    Text("\(currentCountryInfo.flag) \(currentCountryInfo.chartTitle) · \(currentGenreName)")
                    Spacer()
                    if isLoadingChart {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Text("Apple Top \(chartShows.count)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: - Search Results Section

    @ViewBuilder
    private var searchResultsSection: some View {
        if let searchError {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle")
                        Text(searchError)
                    }
                    .font(.footnote)
                    .foregroundStyle(.red)
                    Button("Retry Search") {
                        Task { await runSearch() }
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                }
                .padding(.vertical, 4)
            }
        }

        if isSearching {
            Section {
                HStack {
                    Spacer()
                    ProgressView("Searching \(currentCountryInfo.flag) Apple Podcasts…")
                    Spacer()
                }
                .padding(.vertical, 16)
            }
        } else if !searchResults.isEmpty {
            Section("Search Results (\(searchResults.count))") {
                ForEach(searchResults) { show in
                    NavigationLink {
                        ShowEpisodesView(podcast: show)
                    } label: {
                        podcastRow(show: show, rank: nil)
                    }
                }
            }
        } else if searchError == nil {
            Section {
                ContentUnavailableView(
                    "No Shows Found",
                    systemImage: "magnifyingglass",
                    description: Text("Try another keyword or switch regions above.")
                )
                .listRowBackground(Color.clear)
            }
        }
    }

    // MARK: - Shared Podcast Chart / Search Row

    private func podcastRow(show: ITunesPodcast, rank: Int?) -> some View {
        HStack(spacing: 11) {
            if let rank {
                Text("#\(rank)")
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(rankColor(rank))
                    .frame(width: 28, alignment: .leading)
            }

            PodcastArtworkView(urlString: show.bestArtworkURL, title: show.collectionName, size: 54, cornerRadius: 11)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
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
                    if let count = show.trackCount, count > 0 {
                        Text("\(count) eps")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }

    private func rankColor(_ rank: Int) -> Color {
        switch rank {
        case 1: return PodLocalTheme.clipTint
        case 2: return PodLocalTheme.primary
        case 3: return PodLocalTheme.secondary
        default: return .secondary
        }
    }

    // MARK: - Network Actions

    private func loadTopCharts(forceRefresh: Bool = false) async {
        chartError = nil
        isLoadingChart = true
        defer { isLoadingChart = false }
        let targetCountry = country
        let targetGenre = selectedGenreID
        do {
            let fetched = try await PodcastDiscoveryService.fetchTopCharts(
                country: targetCountry,
                genreID: targetGenre,
                limit: 25,
                forceRefresh: forceRefresh
            )
            guard country == targetCountry && selectedGenreID == targetGenre else { return }
            chartShows = fetched
        } catch {
            guard country == targetCountry && selectedGenreID == targetGenre else { return }
            chartError = error.localizedDescription
        }
    }

    private func runSearch() async {
        let targetQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetQuery.isEmpty else { return }
        searchError = nil
        isSearching = true
        defer { isSearching = false }
        do {
            let found = try await PodcastDiscoveryService.searchPodcasts(query: targetQuery, country: country)
            guard query.trimmingCharacters(in: .whitespacesAndNewlines) == targetQuery else { return }
            searchResults = found
        } catch {
            guard query.trimmingCharacters(in: .whitespacesAndNewlines) == targetQuery else { return }
            searchError = error.localizedDescription
        }
    }
}

// MARK: - Show Episodes Browser

struct ShowEpisodesView: View {
    @Environment(AppState.self) private var appState
    let podcast: ITunesPodcast

    @State private var preview: RSSFeedPreview?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var selectedPreviewEpisode: RSSEpisode?
    @State private var readerRouteCard: EpisodeSummaryCard?
    @State private var useAI = false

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
                        PodLocalHaptics.impact(.light)
                        appState.toggleSubscription(for: podcast)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isSubscribed ? "checkmark.circle.fill" : "plus.circle.fill")
                            Text(isSubscribed ? "Subscribed" : "Subscribe to Show")
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(isSubscribed ? PodLocalTheme.adaptiveSuccess : PodLocalTheme.primarySolid)
                }
                .padding(.vertical, 4)
            }

            if isLoading {
                Section {
                    HStack {
                        Spacer()
                        ProgressView("Loading episodes…")
                        Spacer()
                    }
                    .padding(.vertical, 20)
                }
            } else if let errorMessage {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle")
                            Text(errorMessage)
                        }
                        .font(.footnote)
                        .foregroundStyle(.red)
                        Button("Retry") {
                            Task { await loadFeed() }
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                    }
                    .padding(.vertical, 4)
                }
            } else if let episodes = preview?.episodes {
                Section("Recent Episodes (\(episodes.count))") {
                    ForEach(episodes) { ep in
                        episodeRow(ep)
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button {
                                    PodLocalHaptics.impact(.light)
                                    appState.playNext(ep)
                                } label: {
                                    Label("Play Next", systemImage: "text.insert")
                                }
                                .tint(PodLocalTheme.primarySolid)
                            }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .safeAreaInset(edge: .bottom) {
            if appState.player.currentTrack != nil {
                Color.clear.frame(height: 72)
            }
        }
        .onChange(of: appState.settingsVersion, initial: true) { _, _ in
            useAI = SharedConfigStore.shared.isActiveAIReady
        }
        .navigationTitle("Episodes")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $readerRouteCard) { card in
            EpisodeReaderView(card: card)
        }
        .sheet(item: $selectedPreviewEpisode) { ep in
            RSSEpisodeDetailSheet(
                episode: ep,
                feedURL: podcast.feedUrl,
                onOpenSavedReader: { card in
                    selectedPreviewEpisode = nil
                    readerRouteCard = card
                }
            )
            .environment(appState)
        }
        .refreshable {
            await loadFeed()
        }
        .task {
            await loadFeed()
        }
    }

    private func episodeRow(_ ep: RSSEpisode) -> some View {
        let epID = appState.localID(for: ep)
        let savedDetail = appState.episodeDetails[epID]
        let isGenerating = appState.generatingEpisodeIDs.contains(epID)
        let useServer = !useAI && appState.serverConnected
        let canRead = savedDetail?.status == "synthesized" || (savedDetail?.allTurns.isEmpty == false && !useAI)
        let canTranscribe = ep.audioURL != nil || ep.transcriptURL != nil
        let readOnly = canRead || (!useAI && !useServer && !canTranscribe)
        let progress = appState.progress(for: epID)
        let dlState = appState.downloadState(for: epID)
        let isCurrentlyPlaying = appState.player.currentTrack?.id == epID && appState.player.isPlaying

        return VStack(alignment: .leading, spacing: 8) {
            // Tapping title / summary opens rich RSSEpisodeDetailSheet BEFORE playing!
            Button {
                selectedPreviewEpisode = ep
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .top, spacing: 6) {
                        Text(ep.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        if progress?.isPlayed == true {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(PodLocalTheme.adaptiveSuccess)
                        }
                    }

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
                        if let rem = progress?.remainingLabel {
                            Text(rem)
                                .fontWeight(.semibold)
                                .foregroundStyle(progress?.isPlayed == true ? PodLocalTheme.adaptiveSuccess : PodLocalTheme.primary)
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                    if let prog = progress, prog.fraction > 0.01 && !prog.isPlayed {
                        EpisodeProgressBar(progress: prog.fraction, height: 3)
                            .padding(.top, 1)
                    }

                    if !ep.summary.isEmpty {
                        Text(ep.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Compact non-overflowing action bar (fits cleanly on 320pt folded Duo to iPad mini)
            HStack(spacing: 8) {
                Button {
                    PodLocalHaptics.impact(.light)
                    if isCurrentlyPlaying {
                        appState.player.pause()
                    } else {
                        appState.playRSSEpisode(ep)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isCurrentlyPlaying ? "pause.fill" : "play.fill")
                            .font(.caption2)
                            .contentTransition(.symbolEffect(.replace))
                        Text(isCurrentlyPlaying ? "Pause" : "Play")
                            .font(.caption.weight(.semibold))
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(PodLocalTheme.primarySolid)
                .controlSize(.small)
                .disabled(ep.audioURL == nil)

                if ep.audioURL != nil {
                    DownloadProgressButton(
                        state: dlState,
                        onStart: { appState.startDownload(for: ep) },
                        onCancel: { appState.cancelDownload(for: epID) },
                        onDelete: { appState.removeDownload(for: epID) }
                    )
                }

                Button {
                    PodLocalHaptics.impact(.medium)
                    let detail = appState.saveRSSEpisodeToLibrary(ep, silent: true)
                    if readOnly {
                        readerRouteCard = detail.toSummaryCard()
                    } else if useServer {
                        let target = ep.linkURL ?? ep.audioURL ?? podcast.feedUrl ?? ""
                        Task { _ = await appState.submitURLToServer(target) }
                    } else {
                        readerRouteCard = detail.toSummaryCard()
                        Task {
                            if useAI {
                                await appState.generateAINotesOnDevice(for: detail.episodeID, shownotes: ep.shownotes)
                            } else {
                                await appState.transcribeOnlyOnDevice(for: detail.episodeID)
                            }
                        }
                    }
                } label: {
                    if isGenerating {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        HStack(spacing: 4) {
                            Image(systemName: readOnly ? "book" : (useAI || useServer ? "sparkles" : "waveform"))
                                .font(.caption2)
                            Text(readOnly ? "Read" : (useAI || useServer ? "AI Notes" : "Transcribe"))
                                .font(.caption.weight(.semibold))
                        }
                    }
                }
                .buttonStyle(.bordered)
                .tint(PodLocalTheme.primary)
                .controlSize(.small)
                .disabled(isGenerating)

                Spacer(minLength: 0)

                Menu {
                    Button {
                        selectedPreviewEpisode = ep
                    } label: {
                        Label("Read Shownotes", systemImage: "doc.text")
                    }
                    Button {
                        appState.playNext(ep)
                    } label: {
                        Label("Play Next", systemImage: "text.insert")
                    }
                    Button {
                        appState.addToQueue(ep)
                    } label: {
                        Label("Add to Queue", systemImage: "text.badge.plus")
                    }
                    if let saved = savedDetail {
                        Button {
                            readerRouteCard = saved.toSummaryCard()
                        } label: {
                            Label("Open in Library Reader", systemImage: "book.pages")
                        }
                    } else {
                        Button {
                            _ = appState.saveRSSEpisodeToLibrary(ep)
                        } label: {
                            Label("Save to Library", systemImage: "bookmark")
                        }
                    }
                    Button {
                        appState.markPlayed(epID, isPlayed: !(progress?.isPlayed ?? false))
                    } label: {
                        Label(
                            progress?.isPlayed == true ? "Mark as Unplayed" : "Mark as Played",
                            systemImage: progress?.isPlayed == true ? "circle" : "checkmark.circle"
                        )
                    }
                    if appState.serverConnected {
                        Divider()
                        Button {
                            let target = ep.linkURL ?? ep.audioURL ?? podcast.feedUrl ?? ""
                            Task { _ = await appState.submitURLToServer(target) }
                        } label: {
                            Label("Transcribe on Companion Server", systemImage: "server.rack")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
                .accessibilityLabel("More Episode Actions")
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
        errorMessage = nil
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

// MARK: - Rich Episode Preview & Shownotes Sheet (Before Playing!)

struct RSSEpisodeDetailSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let episode: RSSEpisode
    let feedURL: String?
    var onOpenSavedReader: ((EpisodeSummaryCard) -> Void)? = nil

    private var episodeID: String {
        appState.localID(for: episode)
    }

    private var savedDetail: EpisodeDetail? {
        appState.episodeDetails[episodeID]
    }

    private var detectedTimestamps: [(label: String, seconds: Double, title: String?)] {
        Self.extractTimestamps(from: episode.shownotes)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Header Card
                    HStack(alignment: .top, spacing: 14) {
                        PodcastArtworkView(urlString: episode.artworkURL, title: episode.showTitle, size: 78, cornerRadius: 16)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(episode.showTitle)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(PodLocalTheme.primary)
                                .textCase(.uppercase)
                                .lineLimit(1)
                            Text(episode.title)
                                .font(.headline)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 10) {
                                if let pub = episode.published {
                                    Text(pub)
                                }
                                if let dur = episode.durationFormatted {
                                    HStack(spacing: 3) {
                                        Image(systemName: "clock")
                                        Text(dur)
                                    }
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }

                    // Primary Actions Row
                    HStack(spacing: 10) {
                        Button {
                            PodLocalHaptics.impact(.medium)
                            appState.playRSSEpisode(episode)
                            dismiss()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "play.fill")
                                Text("Play Episode")
                            }
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(PodLocalTheme.primarySolid)
                        .disabled(episode.audioURL == nil)

                        if episode.audioURL != nil {
                            DownloadProgressButton(
                                state: appState.downloadState(for: episodeID),
                                onStart: { appState.startDownload(for: episode) },
                                onCancel: { appState.cancelDownload(for: episodeID) },
                                onDelete: { appState.removeDownload(for: episodeID) }
                            )
                        }
                    }

                    // Secondary Actions Row
                    HStack(spacing: 8) {
                        Button {
                            PodLocalHaptics.impact(.light)
                            appState.playNext(episode)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "text.insert")
                                Text("Play Next")
                            }
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                        }
                        .buttonStyle(.bordered)
                        .disabled(episode.audioURL == nil)

                        Button {
                            PodLocalHaptics.impact(.light)
                            let saved = appState.saveRSSEpisodeToLibrary(episode)
                            if let onOpenSavedReader {
                                onOpenSavedReader(saved.toSummaryCard())
                            } else {
                                appState.selectedTab = 0
                                appState.navigateToEpisodeID = saved.episodeID
                                dismiss()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "doc.text.magnifyingglass")
                                Text("Notes & Text")
                            }
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                        }
                        .buttonStyle(.bordered)

                        let useAI = SharedConfigStore.shared.isActiveAIReady
                        let needsTranscript = savedDetail?.allTurns.isEmpty != false &&
                            (episode.audioURL != nil || episode.transcriptURL != nil)
                        if savedDetail?.status != "synthesized" && (useAI || needsTranscript) {
                            Button {
                                PodLocalHaptics.impact(.medium)
                                let detail = appState.saveRSSEpisodeToLibrary(episode, silent: true)
                                Task {
                                    if useAI {
                                        await appState.generateAINotesOnDevice(for: detail.episodeID, shownotes: episode.shownotes)
                                    } else {
                                        await appState.transcribeOnlyOnDevice(for: detail.episodeID)
                                    }
                                }
                                if let onOpenSavedReader {
                                    onOpenSavedReader(detail.toSummaryCard())
                                } else {
                                    appState.selectedTab = 0
                                    appState.navigateToEpisodeID = detail.episodeID
                                    dismiss()
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "sparkles")
                                    Text(useAI ? "AI Notes" : "Transcribe")
                                }
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                            }
                            .buttonStyle(.bordered)
                            .tint(PodLocalTheme.primary)
                            .disabled(appState.generatingEpisodeIDs.contains(episodeID))
                        }
                    }

                    // Auto-Detected Clickable Timestamps from Shownotes
                    if !detectedTimestamps.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("JUMP TO CHAPTERS")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(Array(detectedTimestamps.enumerated()), id: \.offset) { _, ts in
                                        TimestampBadge(label: ts.title.map { "\(ts.label) · \($0)" } ?? ts.label) {
                                            PodLocalHaptics.impact(.light)
                                            appState.playRSSEpisode(episode, seekTo: ts.seconds)
                                            dismiss()
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Full Formatted Shownotes
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("SHOWNOTES")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let linkStr = episode.linkURL, let url = URL(string: linkStr) {
                                Link(destination: url) {
                                    HStack(spacing: 3) {
                                        Text("Web Link")
                                        Image(systemName: "arrow.up.right")
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(PodLocalTheme.primary)
                                }
                            }
                        }

                        Text(episode.shownotes.isEmpty ? "No shownotes provided by this feed." : episode.shownotes)
                            .font(.subheadline)
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Episode Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    static func extractTimestamps(from text: String) -> [(label: String, seconds: Double, title: String?)] {
        guard !text.isEmpty,
              let regex = try? NSRegularExpression(
                  pattern: "(?:\\[|\\()?\\b(\\d{1,2}:\\d{2}(?::\\d{2})?)\\b(?:\\]|\\))?(?!\\s*[AaPp][Mm]\\b)",
                  options: []
              ) else {
            return []
        }
        let lines = text.components(separatedBy: .newlines)
        var results: [(String, Double, String?)] = []
        var seen = Set<Int>()

        for line in lines {
            let ns = line as NSString
            guard let match = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
                  match.numberOfRanges >= 2 else { continue }
            let rawTS = ns.substring(with: match.range(at: 1))
            let sec = TimeFormatting.parseTimestamp(rawTS)
            let bucket = Int(sec)
            guard sec < 36_000, seen.insert(bucket).inserted else { continue }
            let afterIdx = match.range.location + match.range.length
            let tail = afterIdx < ns.length ? ns.substring(from: afterIdx) : ""
            let cleanedLabel = tail
                .trimmingCharacters(in: CharacterSet(charactersIn: " —–-:•|\t"))
                .prefix(36)
            results.append((rawTS, sec, cleanedLabel.isEmpty ? nil : String(cleanedLabel)))
            if results.count >= 15 { break }
        }
        return results
    }
}
