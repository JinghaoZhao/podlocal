import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    enum LibraryFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case upNext = "Up Next"
        case downloaded = "Downloaded"
        case aiNotes = "AI Notes"
        case myClips = "My Clips"

        var id: String { rawValue }
    }

    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var searchText = ""
    @State private var activeFilter: LibraryFilter = .all
    @State private var showAddURLSheet = false
    @State private var showOPMLImporter = false
    @State private var showAudioFileImporter = false
    @State private var addTargetServer = false
    @State private var customURL = ""
    @State private var customTitle = ""
    @State private var customShownotes = ""
    @State private var showOptionalDetails = false
    @State private var showPrivateFeedAuth = false
    @State private var privateFeedUsername = ""
    @State private var privateFeedPassword = ""
    @State private var isSubmittingURL = false
    @State private var routedEpisodeCard: EpisodeSummaryCard?
    @State private var previewInboxEpisode: RSSEpisode?
    @State private var pendingDeleteEpisode: EpisodeSummaryCard?
    @State private var showClearQueueConfirm = false

    private var filteredEpisodes: [EpisodeSummaryCard] {
        let base: [EpisodeSummaryCard]
        switch activeFilter {
        case .all:
            base = appState.episodes
        case .upNext:
            let queueIDs = Set(appState.upNextQueue.map(\.episodeID))
            base = appState.episodes.filter { queueIDs.contains($0.episodeID) }
        case .downloaded:
            base = appState.episodes.filter {
                $0.isDemo || appState.downloads.isDownloaded($0.episodeID)
            }
        case .aiNotes:
            base = appState.episodes.filter {
                $0.status == "synthesized" || ($0.takeawayCount ?? 0) > 0
            }
        case .myClips:
            base = appState.episodes.filter {
                appState.hasUserClips(for: $0.episodeID)
            }
        }

        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter { ep in
            ep.title.localizedCaseInsensitiveContains(q)
                || ep.podcastTitle.localizedCaseInsensitiveContains(q)
                || (ep.oneLineSummary ?? "").localizedCaseInsensitiveContains(q)
        }
    }

    private var filteredClips: [AppState.UnifiedUserClip] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let clips = appState.allUserClips
        guard !q.isEmpty else { return clips }
        return clips.filter { item in
            item.clip.text.localizedCaseInsensitiveContains(q)
                || (item.clip.translation ?? "").localizedCaseInsensitiveContains(q)
                || item.episodeTitle.localizedCaseInsensitiveContains(q)
                || item.podcastTitle.localizedCaseInsensitiveContains(q)
        }
    }

    private var shouldShowStatusHeader: Bool {
        let _ = appState.settingsVersion
        let aiOrServerReady = SharedConfigStore.shared.isActiveAIReady || appState.serverConnected
        let hasUserContent = !appState.subscriptions.isEmpty || !appState.localSavedEpisodeIDs.isEmpty
        return !(aiOrServerReady && hasUserContent) || appState.isSyncingServer
    }

    var body: some View {
        @Bindable var bindableState = appState

        NavigationStack {
            List {
                // Status / Onboarding Banner (auto-collapses once active!) + Quick Actions
                Section {
                    VStack(spacing: 10) {
                        if shouldShowStatusHeader {
                            statusHeaderCard
                        }
                        quickInsightsRow
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .listRowBackground(Color.clear)
                }

                // Subscriptions Shelf
                if !appState.subscriptions.isEmpty {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(appState.subscriptions) { sub in
                                    NavigationLink {
                                        ShowEpisodesView(podcast: sub.toITunesPodcast())
                                    } label: {
                                        VStack(alignment: .leading, spacing: 6) {
                                            PodcastArtworkView(
                                                urlString: sub.artworkURL,
                                                title: sub.title,
                                                size: 74,
                                                cornerRadius: 14
                                            )
                                            Text(sub.title)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(2)
                                                .frame(width: 74, alignment: .leading)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button(role: .destructive) {
                                            appState.removeSubscription(feedURL: sub.feedURL)
                                        } label: {
                                            Label("Unsubscribe", systemImage: "minus.circle")
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                        .listRowBackground(Color.clear)
                    } header: {
                        HStack {
                            Text("Subscriptions (\(appState.subscriptions.count))")
                            Spacer()
                            if appState.isLoadingInbox {
                                ProgressView()
                                    .controlSize(.mini)
                            }
                        }
                    }
                }

                // Latest from Subscriptions Inbox (when subscribed & on All filter)
                if activeFilter == .all && !appState.inboxEpisodes.isEmpty {
                    Section("Latest from Subscriptions") {
                        ForEach(appState.inboxEpisodes.prefix(6)) { ep in
                            Button {
                                previewInboxEpisode = ep
                            } label: {
                                HStack(spacing: 11) {
                                    PodcastArtworkView(urlString: ep.artworkURL, title: ep.showTitle, size: 46, cornerRadius: 10)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(ep.showTitle)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(PodLocalTheme.primary)
                                            .lineLimit(1)
                                        Text(ep.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                        HStack(spacing: 8) {
                                            if let pub = ep.published { Text(pub) }
                                            if let dur = ep.durationFormatted { Text(dur) }
                                        }
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 4)
                                    Button {
                                        PodLocalHaptics.impact(.light)
                                        appState.playRSSEpisode(ep)
                                    } label: {
                                        Image(systemName: "play.circle.fill")
                                            .font(.title2)
                                            .foregroundStyle(PodLocalTheme.primary)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Play \(ep.title)")
                                }
                                .padding(.vertical, 2)
                            }
                            .buttonStyle(.plain)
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

                // Filter Pills
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(LibraryFilter.allCases) { filter in
                                let selected = activeFilter == filter
                                let badge = filterBadgeCount(filter)
                                Button {
                                    PodLocalHaptics.selection()
                                    PodLocalMotion.perform(PodLocalMotion.contentSwap, reduceMotion: reduceMotion) {
                                        activeFilter = filter
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(filter.rawValue)
                                        if let badge, badge > 0 {
                                            Text("\(badge)")
                                                .font(.caption2.monospacedDigit().weight(.bold))
                                                .contentTransition(.numericText())
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(
                                                    selected ? Color.white.opacity(0.22) : Color.secondary.opacity(0.14),
                                                    in: Capsule()
                                                )
                                        }
                                    }
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(
                                        selected ? PodLocalTheme.primarySolid : PodLocalTheme.elevatedSurface,
                                        in: Capsule()
                                    )
                                    .foregroundStyle(selected ? .white : .primary)
                                }
                                .podLocalPressable(scale: 0.95)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                    .listRowBackground(Color.clear)
                }

                // Pending Share Sheet Items
                if !appState.pendingSharedItems.isEmpty && activeFilter == .all {
                    Section("Shared via Share Sheet") {
                        ForEach(appState.pendingSharedItems) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.title ?? item.url)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(2)
                                Text(item.url)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                HStack(spacing: 10) {
                                    if item.submittedToServer {
                                        HStack(spacing: 4) {
                                            Image(systemName: "checkmark.circle.fill")
                                            Text("Sent to Server")
                                        }
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(PodLocalTheme.adaptiveSuccess)
                                    } else {
                                        Button("Import & Analyze") {
                                            Task {
                                                let detail = await appState.resolveAndSaveURL(url: item.url, title: item.title)
                                                if SharedConfigStore.shared.isActiveAIReady {
                                                    await appState.generateAINotesOnDevice(for: detail.episodeID)
                                                }
                                            }
                                        }
                                        .font(.caption.weight(.semibold))
                                        .buttonStyle(.borderedProminent)
                                        .tint(PodLocalTheme.primarySolid)
                                        .controlSize(.mini)

                                        if appState.serverConnected {
                                            Button("Send to Server") {
                                                Task { _ = await appState.submitURLToServer(item.url) }
                                            }
                                            .font(.caption.weight(.semibold))
                                            .buttonStyle(.bordered)
                                            .controlSize(.mini)
                                        }
                                    }
                                    Spacer()
                                    Button("Dismiss", role: .destructive) {
                                        appState.dismissSharedItem(item)
                                    }
                                    .font(.caption)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                // Active Remote Transcription Jobs (only when Companion Server has active jobs)
                if !appState.activeJobs.isEmpty && activeFilter == .all {
                    Section("Companion Server Jobs") {
                        ForEach(appState.activeJobs.prefix(4)) { job in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(job.stage ?? job.status.capitalized)
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    if let pct = job.percent {
                                        Text("\(Int(pct))%")
                                            .font(.caption.monospacedDigit().weight(.semibold))
                                            .foregroundStyle(PodLocalTheme.primary)
                                    }
                                }
                                if let pct = job.percent {
                                    ProgressView(value: min(max(pct / 100.0, 0), 1))
                                        .tint(PodLocalTheme.primary)
                                }
                                if let url = job.url {
                                    Text(url)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                // Main Content Switcher: Up Next Queue | Unified Clips Feed | Episodes List
                if activeFilter == .upNext {
                    upNextSection
                } else if activeFilter == .myClips {
                    unifiedClipsSection
                } else {
                    episodesSection
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
            .safeAreaInset(edge: .bottom) {
                if appState.player.currentTrack != nil {
                    Color.clear.frame(height: 72)
                }
            }
            .navigationTitle("PodLocal")
            .navigationDestination(item: $routedEpisodeCard) { card in
                EpisodeReaderView(card: card)
            }
            .searchable(text: $searchText, prompt: "Search library & clips…")
            .refreshable {
                await appState.syncWithServer()
                await appState.refreshSubscriptionsInbox()
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            addTargetServer = false
                            showAddURLSheet = true
                        } label: {
                            Label("Add Podcast URL or RSS", systemImage: "link.badge.plus")
                        }
                        Button {
                            showAudioFileImporter = true
                        } label: {
                            Label("Import Local Audio (MP3 / M4A / WAV)", systemImage: "waveform.badge.plus")
                        }
                        Button {
                            showOPMLImporter = true
                        } label: {
                            Label("Import OPML Subscriptions", systemImage: "square.and.arrow.down")
                        }
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                    }
                    .accessibilityLabel("Add Podcast, Audio File, or Import OPML")
                }
            }
            .sheet(isPresented: $showAddURLSheet) {
                addURLSheet
            }
            .sheet(isPresented: $bindableState.showMorningBriefingSheet) {
                MorningBriefingView()
            }
            .sheet(isPresented: $bindableState.showResourcesVaultSheet) {
                ResourcesVaultView()
            }
            .confirmationDialog(
                "Delete \"\(pendingDeleteEpisode?.title ?? "Episode")\"?",
                isPresented: Binding(
                    get: { pendingDeleteEpisode != nil },
                    set: { if !$0 { pendingDeleteEpisode = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Delete Episode", role: .destructive) {
                    if let target = pendingDeleteEpisode {
                        PodLocalHaptics.warning()
                        appState.deleteLocalEpisode(id: target.episodeID)
                        pendingDeleteEpisode = nil
                    }
                }
                Button("Cancel", role: .cancel) {
                    pendingDeleteEpisode = nil
                }
            } message: {
                Text("This removes the saved episode, offline audio, and AI notes from your iPhone.")
            }
            .confirmationDialog(
                "Clear Up Next Queue?",
                isPresented: $showClearQueueConfirm,
                titleVisibility: .visible
            ) {
                Button("Clear \(appState.upNextQueue.count) Episode\(appState.upNextQueue.count == 1 ? "" : "s")", role: .destructive) {
                    PodLocalHaptics.warning()
                    appState.clearQueue()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Removes all \(appState.upNextQueue.count) queued episodes. Your current episode keeps playing.")
            }
            .sheet(item: $previewInboxEpisode) { ep in
                RSSEpisodeDetailSheet(
                    episode: ep,
                    feedURL: nil,
                    onOpenSavedReader: { card in
                        previewInboxEpisode = nil
                        routedEpisodeCard = card
                    }
                )
                .environment(appState)
            }
            .fileImporter(
                isPresented: $showAudioFileImporter,
                allowedContentTypes: [.audio, .mp3, .mpeg4Audio, .wav],
                allowsMultipleSelection: false
            ) { result in
                handleLocalAudioImportResult(result)
            }
            .fileImporter(
                isPresented: $showOPMLImporter,
                allowedContentTypes: [
                    .xml,
                    UTType(filenameExtension: "opml") ?? .xml
                ],
                allowsMultipleSelection: false
            ) { result in
                handleOPMLImportResult(result)
            }
            .onChange(of: appState.incomingAddURL) { _, newValue in
                if let newValue, !newValue.isEmpty {
                    customURL = newValue
                    showAddURLSheet = true
                    appState.incomingAddURL = nil
                }
            }
            .onAppear {
                routeToPendingEpisodeIfNeeded()
            }
            .task {
                if !appState.subscriptions.isEmpty && appState.inboxEpisodes.isEmpty {
                    await appState.refreshSubscriptionsInbox()
                }
            }
            .onChange(of: appState.navigateToEpisodeID) { _, _ in
                routeToPendingEpisodeIfNeeded()
            }
        }
    }

    private func filterBadgeCount(_ filter: LibraryFilter) -> Int? {
        switch filter {
        case .all: return nil
        case .upNext: return appState.upNextQueue.count
        case .downloaded: return appState.downloads.downloadedCount
        case .aiNotes: return nil
        case .myClips: return appState.allUserClips.count
        }
    }

    // MARK: - Up Next Queue Section

    private var upNextSection: some View {
        Section {
            if appState.upNextQueue.isEmpty {
                ContentUnavailableView(
                    "Up Next Is Empty",
                    systemImage: "text.line.first.and.arrowtriangle.forward",
                    description: Text("Swipe right on any episode in Library or Discover to Play Next.")
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(appState.upNextQueue) { item in
                    Button {
                        PodLocalHaptics.impact(.light)
                        appState.playQueuedItem(item)
                    } label: {
                        HStack(spacing: 11) {
                            PodcastArtworkView(urlString: item.artworkURL, title: item.podcastTitle, size: 48, cornerRadius: 10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.podcastTitle)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(PodLocalTheme.primary)
                                    .lineLimit(1)
                                Text(item.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                if item.durationSeconds > 0 {
                                    Text(TimeFormatting.formatSeconds(item.durationSeconds))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Image(systemName: "play.fill")
                                .font(.caption)
                                .foregroundStyle(PodLocalTheme.primary)
                        }
                        .padding(.vertical, 2)
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { offsets in
                    for idx in offsets {
                        appState.removeFromQueue(episodeID: appState.upNextQueue[idx].episodeID)
                    }
                }
                .onMove { source, dest in
                    appState.moveQueueItems(from: source, to: dest)
                }
            }
        } header: {
            HStack {
                Text("Up Next (\(appState.upNextQueue.count))")
                Spacer()
                if !appState.upNextQueue.isEmpty {
                    Button("Clear", role: .destructive) {
                        PodLocalHaptics.warning()
                        showClearQueueConfirm = true
                    }
                    .font(.caption.weight(.semibold))
                    .textCase(nil)
                }
            }
        }
    }

    // MARK: - Unified Snipd-Style My Clips Feed

    private var unifiedClipsSection: some View {
        Section("My Saved Clips (\(filteredClips.count))") {
            if filteredClips.isEmpty {
                ContentUnavailableView(
                    "No Saved Clips Yet",
                    systemImage: "bookmark",
                    description: Text("Tap Clip Moment in the player or bookmark any transcript turn to build your personal podcast highlight library.")
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(filteredClips) { item in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Text(item.podcastTitle)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(PodLocalTheme.primary)
                                .lineLimit(1)
                            Spacer()
                            if let ts = item.clip.time, !ts.isEmpty {
                                TimestampBadge(label: ts) {
                                    PodLocalHaptics.impact(.light)
                                    Task {
                                        if let detail = await appState.loadDetail(for: item.episodeID) {
                                            appState.playEpisode(detail, seekTo: item.clip.start ?? TimeFormatting.parseTimestamp(ts))
                                        }
                                    }
                                }
                            }
                            ShareLink(item: "“\(item.clip.text)”\n— \(item.episodeTitle) (\(item.podcastTitle))") {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28, height: 28)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Share Clip")
                        }

                        Text("“\(item.clip.text)”")
                            .font(.subheadline)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)

                        if let tr = item.clip.translation, !tr.isEmpty {
                            Text(tr)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(PodLocalTheme.bilingualBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }

                        HStack {
                            Text(item.episodeTitle)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                            Spacer()
                            Button(role: .destructive) {
                                PodLocalHaptics.warning()
                                appState.deleteUserClip(item.clip, in: item.episodeID, allowUndo: true)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(.red.opacity(0.85))
                                    .frame(width: 36, height: 36)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Delete Clip")
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    // MARK: - Episodes List Section

    private var episodesSection: some View {
        Section {
            if filteredEpisodes.isEmpty {
                ContentUnavailableView(
                    activeFilter == .downloaded ? "No Offline Downloads" : "No Matching Episodes",
                    systemImage: activeFilter == .downloaded ? "arrow.down.circle" : "waveform",
                    description: Text(
                        activeFilter == .downloaded
                            ? "Download any episode from Discover or Library to listen offline on flights and subways."
                            : "Try another filter or explore top shows in Discover."
                    )
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(filteredEpisodes) { ep in
                    let prog = appState.progress(for: ep.episodeID)
                    let isDownloaded = appState.downloads.isDownloaded(ep.episodeID)
                    let isPlayingThis = appState.player.currentTrack?.id == ep.episodeID && appState.player.isPlaying

                    NavigationLink {
                        EpisodeReaderView(card: ep)
                    } label: {
                        EpisodeRowCard(
                            card: ep,
                            isLocalSaved: appState.isLocalEpisode(id: ep.episodeID),
                            isGenerating: appState.generatingEpisodeIDs.contains(ep.episodeID),
                            isDownloaded: isDownloaded,
                            isCurrentlyPlaying: isPlayingThis,
                            userClipsCount: appState.userClipsCount(for: ep.episodeID),
                            progress: prog,
                            onPlayTap: {
                                PodLocalHaptics.impact(.light)
                                if isPlayingThis {
                                    appState.player.pause()
                                } else {
                                    Task {
                                        if let detail = await appState.loadDetail(for: ep.episodeID) {
                                            appState.playEpisode(detail)
                                        }
                                    }
                                }
                            }
                        )
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        Button {
                            PodLocalHaptics.impact(.light)
                            Task {
                                if let detail = await appState.loadDetail(for: ep.episodeID) {
                                    appState.playNext(detail)
                                }
                            }
                        } label: {
                            Label("Play Next", systemImage: "text.insert")
                        }
                        .tint(PodLocalTheme.primarySolid)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if appState.isLocalEpisode(id: ep.episodeID) {
                            Button {
                                PodLocalHaptics.warning()
                                pendingDeleteEpisode = ep
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .tint(.red)
                        }
                        Button {
                            PodLocalHaptics.selection()
                            appState.markPlayed(ep.episodeID, isPlayed: !(prog?.isPlayed ?? false))
                        } label: {
                            Label(
                                prog?.isPlayed == true ? "Unplayed" : "Played",
                                systemImage: prog?.isPlayed == true ? "circle" : "checkmark.circle"
                            )
                        }
                        .tint(PodLocalTheme.adaptiveSuccess)
                    }
                    .contextMenu {
                        Button {
                            Task {
                                if let d = await appState.loadDetail(for: ep.episodeID) {
                                    appState.playNext(d)
                                }
                            }
                        } label: {
                            Label("Play Next", systemImage: "text.insert")
                        }
                        Button {
                            Task {
                                if let d = await appState.loadDetail(for: ep.episodeID) {
                                    appState.addToQueue(d)
                                }
                            }
                        } label: {
                            Label("Add to Queue", systemImage: "text.badge.plus")
                        }
                        if !ep.isDemo {
                            if isDownloaded {
                                Button(role: .destructive) {
                                    appState.removeDownload(for: ep.episodeID)
                                } label: {
                                    Label("Remove Offline Download", systemImage: "trash")
                                }
                            } else {
                                Button {
                                    Task {
                                        if let d = await appState.loadDetail(for: ep.episodeID) {
                                            appState.startDownload(for: d)
                                        }
                                    }
                                } label: {
                                    Label("Download for Offline", systemImage: "arrow.down.circle")
                                }
                            }
                        }
                        Button {
                            appState.markPlayed(ep.episodeID, isPlayed: !(prog?.isPlayed ?? false))
                        } label: {
                            Label(
                                prog?.isPlayed == true ? "Mark as Unplayed" : "Mark as Played",
                                systemImage: prog?.isPlayed == true ? "circle" : "checkmark.circle"
                            )
                        }
                        if appState.isLocalEpisode(id: ep.episodeID) {
                            Divider()
                            Button(role: .destructive) {
                                PodLocalHaptics.warning()
                                pendingDeleteEpisode = ep
                            } label: {
                                Label("Delete Episode", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        } header: {
            HStack {
                Text("Episodes (\(filteredEpisodes.count))")
                Spacer()
                if activeFilter == .downloaded && appState.downloads.totalDownloadedBytes > 0 {
                    Text(appState.downloads.formattedStorageSize)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                } else if appState.isSyncingServer {
                    ProgressView()
                        .controlSize(.mini)
                }
            }
        }
    }

    private func routeToPendingEpisodeIfNeeded() {
        guard let epID = appState.navigateToEpisodeID else { return }
        if let card = appState.episodes.first(where: { $0.episodeID == epID }) {
            routedEpisodeCard = card
        } else if let active = appState.activeEpisodeDetail, active.episodeID == epID {
            routedEpisodeCard = active.toSummaryCard()
        }
        appState.navigateToEpisodeID = nil
    }

    private func handleLocalAudioImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let fileURL = urls.first else { return }
            Task {
                let access = fileURL.startAccessingSecurityScopedResource()
                defer {
                    if access { fileURL.stopAccessingSecurityScopedResource() }
                }
                do {
                    _ = try await appState.importLocalAudioFile(from: fileURL)
                    showAddURLSheet = false
                } catch {
                    appState.showBanner("Audio import failed: \(error.localizedDescription)")
                }
            }
        case .failure(let error):
            appState.showBanner("Audio import cancelled: \(error.localizedDescription)")
        }
    }

    private var quickInsightsRow: some View {
        let resourceCount = appState.allMentionedResources.count
        return HStack(spacing: 10) {
            Button {
                PodLocalHaptics.impact(.light)
                appState.showMorningBriefingSheet = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "sun.max.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PodLocalTheme.clipTint)
                        .frame(width: 28, height: 28)
                        .background(PodLocalTheme.clipTint.opacity(0.14), in: Circle())
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Morning Briefing")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                        Text("2-min daily digest")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .background(PodLocalTheme.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(PodLocalTheme.subtleBorder, lineWidth: 0.75)
                )
            }
            .podLocalPressable(scale: 0.97)

            Button {
                PodLocalHaptics.impact(.light)
                appState.showResourcesVaultSheet = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "books.vertical.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PodLocalTheme.primary)
                        .frame(width: 28, height: 28)
                        .background(PodLocalTheme.bilingualBackground, in: Circle())
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Resources Vault")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                        Text("\(resourceCount) book\(resourceCount == 1 ? "" : "s") & tool\(resourceCount == 1 ? "" : "s")")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .background(PodLocalTheme.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(PodLocalTheme.subtleBorder, lineWidth: 0.75)
                )
            }
            .podLocalPressable(scale: 0.97)
        }
    }

    private func handleOPMLImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let fileURL = urls.first else { return }
            let access = fileURL.startAccessingSecurityScopedResource()
            defer {
                if access { fileURL.stopAccessingSecurityScopedResource() }
            }
            do {
                let data = try Data(contentsOf: fileURL)
                _ = try appState.importOPML(from: data)
            } catch {
                appState.showBanner(error.localizedDescription)
            }
        case .failure(let error):
            appState.showBanner("OPML import cancelled: \(error.localizedDescription)")
        }
    }

    private var statusHeaderCard: some View {
        let _ = appState.settingsVersion
        let aiReady = SharedConfigStore.shared.isActiveAIReady
        let preset = AIProviderPreset.preset(for: SharedConfigStore.shared.aiProviderID)

        return HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill((appState.serverConnected || aiReady) ? PodLocalTheme.adaptiveSuccess.opacity(0.16) : PodLocalTheme.bilingualBackground)
                    .frame(width: 40, height: 40)
                Image(systemName: appState.serverConnected ? "checkmark.icloud.fill" : (aiReady ? "sparkles" : "waveform.and.magnifyingglass"))
                    .foregroundStyle((appState.serverConnected || aiReady) ? PodLocalTheme.adaptiveSuccess : PodLocalTheme.primary)
            }

            VStack(alignment: .leading, spacing: 2) {
                if appState.serverConnected {
                    Text("Companion Server Synced")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(appState.serverStatusMessage ?? "Your desktop library is synced.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if aiReady {
                    Text("AI Ready · \(preset.name)")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text("Explore top charts in Discover, download episodes offline, and generate bilingual notes.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Ready Offline")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text("Explore bilingual demos or add a free Gemini or Groq key for instant AI podcast notes.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 4)

            if !appState.serverConnected && !aiReady {
                Button("Set Up AI") {
                    appState.selectedTab = 3
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .tint(PodLocalTheme.primary)
                .controlSize(.small)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private static func looksLikePrivateMemberHost(_ text: String) -> Bool {
        let lower = text.lowercased()
        return ["patreon.com", "supercast.com", "memberful", "supportingcast.fm", "glow.fm"].contains { lower.contains($0) }
    }

    private var addURLSheet: some View {
        NavigationStack {
            Form {
                if appState.serverConnected {
                    Section {
                        Picker("Destination", selection: $addTargetServer) {
                            Text("On This iPhone").tag(false)
                            Text("Mac / Server").tag(true)
                        }
                        .pickerStyle(.segmented)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 2, trailing: 0))
                }

                Section {
                    TextField("Paste Apple Podcasts, Xiaoyuzhou, RSS, or audio link", text: $customURL, axis: .vertical)
                        .lineLimit(2...4)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .onChange(of: customURL) { _, newValue in
                            if Self.looksLikePrivateMemberHost(newValue) && !showPrivateFeedAuth {
                                PodLocalMotion.perform(PodLocalMotion.expand, reduceMotion: reduceMotion) {
                                    showPrivateFeedAuth = true
                                }
                            }
                        }

                    if !addTargetServer {
                        DisclosureGroup("Optional Title or Shownotes", isExpanded: $showOptionalDetails) {
                            TextField("Episode Title", text: $customTitle)
                            TextField("Shownotes or Transcript", text: $customShownotes, axis: .vertical)
                                .lineLimit(2...5)
                        }
                        .font(.subheadline)

                        DisclosureGroup("Private Feed Login (Patreon / Member RSS)", isExpanded: $showPrivateFeedAuth) {
                            TextField("Username", text: $privateFeedUsername)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            SecureField("Password or Feed Token", text: $privateFeedPassword)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                        .font(.subheadline)
                    }
                } header: {
                    HStack {
                        Text(addTargetServer ? "Companion Server Link" : "Podcast Link or RSS Feed")
                        Spacer()
                        Button {
                            if let pasted = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                               !pasted.isEmpty {
                                PodLocalHaptics.impact(.light)
                                customURL = pasted
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "doc.on.clipboard")
                                Text("Paste Link")
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PodLocalTheme.primary)
                            .textCase(nil)
                        }
                        .buttonStyle(.plain)
                    }
                } footer: {
                    Text(
                        addTargetServer
                            ? "Queues full local transcription on your connected Mac/NAS Companion Server."
                            : "Paste share text or a direct link — PodLocal automatically cleans extra text, fetches artwork & audio, and stores any private feed login in iOS Keychain."
                    )
                }

                Section {
                    if addTargetServer {
                        Button {
                            Task {
                                isSubmittingURL = true
                                let ok = await appState.submitURLToServer(customURL)
                                isSubmittingURL = false
                                if ok {
                                    customURL = ""
                                    customTitle = ""
                                    customShownotes = ""
                                    showAddURLSheet = false
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Spacer()
                                if isSubmittingURL {
                                    ProgressView()
                                        .padding(.trailing, 4)
                                }
                                Image(systemName: "server.rack")
                                Text("Send to Companion Server")
                                    .fontWeight(.semibold)
                                Spacer()
                            }
                        }
                        .disabled(customURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSubmittingURL)
                    } else {
                        Button {
                            Task {
                                isSubmittingURL = true
                                let extracted = AppState.extractFirstHTTPURL(from: customURL)
                                let targetURL = extracted.url
                                let trimmedUser = privateFeedUsername.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !trimmedUser.isEmpty || !privateFeedPassword.isEmpty {
                                    SharedConfigStore.shared.setPrivateFeedAuth(
                                        PrivateFeedAuth(username: trimmedUser, password: privateFeedPassword),
                                        for: targetURL
                                    )
                                }
                                let detail = await appState.resolveAndSaveURL(
                                    url: customURL,
                                    title: customTitle,
                                    shownotes: customShownotes
                                )
                                isSubmittingURL = false
                                customURL = ""
                                customTitle = ""
                                customShownotes = ""
                                privateFeedUsername = ""
                                privateFeedPassword = ""
                                showOptionalDetails = false
                                showPrivateFeedAuth = false
                                showAddURLSheet = false
                                if SharedConfigStore.shared.isActiveAIReady {
                                    await appState.generateAINotesOnDevice(for: detail.episodeID)
                                } else {
                                    appState.showBanner("Saved \"\(detail.displayTitle)\"! Add a free Gemini or Groq key in Settings for AI notes.")
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Spacer()
                                if isSubmittingURL {
                                    ProgressView()
                                        .padding(.trailing, 4)
                                }
                                Image(systemName: "sparkles")
                                Text("Save & Analyze on iPhone")
                                    .fontWeight(.semibold)
                                Spacer()
                            }
                        }
                        .disabled(customURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSubmittingURL)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Add Podcast")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { showAddURLSheet = false }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct EpisodeRowCard: View {
    let card: EpisodeSummaryCard
    let isLocalSaved: Bool
    let isGenerating: Bool
    let isDownloaded: Bool
    let isCurrentlyPlaying: Bool
    let userClipsCount: Int
    let progress: EpisodeProgress?
    let onPlayTap: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                PodcastArtworkView(urlString: card.coverURL, title: card.podcastTitle, size: 62, cornerRadius: 12)

                Button(action: onPlayTap) {
                    Image(systemName: isCurrentlyPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 10, weight: .bold))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(PodLocalTheme.primarySolid, in: Circle())
                        .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                }
                .podLocalPressable(scale: 0.90)
                .offset(x: 4, y: 4)
                .accessibilityLabel(isCurrentlyPlaying ? "Pause \(card.title)" : "Play \(card.title)")
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(card.podcastTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PodLocalTheme.primary)
                        .lineLimit(1)

                    if card.isDemo {
                        badge("DEMO", tint: PodLocalTheme.primary)
                    } else if isDownloaded {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(PodLocalTheme.adaptiveSuccess)
                    } else if isLocalSaved {
                        badge("Saved", tint: .teal)
                    }

                    if userClipsCount > 0 {
                        badge("\(userClipsCount) Clip\(userClipsCount == 1 ? "" : "s")", tint: PodLocalTheme.clipTint)
                    } else if card.isBilingual {
                        badge("Bilingual", tint: PodLocalTheme.secondary)
                    }
                }

                Text(card.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(progress?.isPlayed == true ? .secondary : .primary)
                    .lineLimit(2)

                if isGenerating {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("Generating AI notes…")
                            .font(.caption)
                            .foregroundStyle(PodLocalTheme.primary)
                    }
                } else if let summary = card.oneLineSummary, !summary.isEmpty {
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                if let prog = progress, prog.fraction > 0.01 && !prog.isPlayed {
                    EpisodeProgressBar(progress: prog.fraction, height: 3)
                        .padding(.top, 2)
                }

                HStack(spacing: 10) {
                    if let rem = progress?.remainingLabel {
                        HStack(spacing: 3) {
                            Image(systemName: progress?.isPlayed == true ? "checkmark.circle.fill" : "clock.arrow.circlepath")
                            Text(rem)
                        }
                        .fontWeight(.semibold)
                        .foregroundStyle(progress?.isPlayed == true ? PodLocalTheme.adaptiveSuccess : PodLocalTheme.primary)
                    } else if let dur = card.durationFormatted, !dur.isEmpty {
                        HStack(spacing: 3) {
                            Image(systemName: "clock")
                            Text(dur)
                        }
                    }
                    if let chapters = card.chapterCount, chapters > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "list.bullet")
                            Text("\(chapters) ch")
                        }
                    }
                    if let takeaways = card.takeawayCount, takeaways > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "sparkles")
                            Text("\(takeaways) notes")
                        }
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 4)
    }

    private func badge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .bold))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
            .foregroundStyle(tint)
    }
}
