import SwiftUI

struct LibraryView: View {
    enum LibraryFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case aiNotes = "AI Notes"
        case saved = "Saved"
        case myClips = "My Clips"

        var id: String { rawValue }
    }

    @Environment(AppState.self) private var appState

    @State private var searchText = ""
    @State private var activeFilter: LibraryFilter = .all
    @State private var showAddURLSheet = false
    @State private var customURL = ""
    @State private var customTitle = ""
    @State private var customShownotes = ""
    @State private var isSubmittingURL = false
    @State private var routedEpisodeCard: EpisodeSummaryCard?

    private var filteredEpisodes: [EpisodeSummaryCard] {
        let base: [EpisodeSummaryCard]
        switch activeFilter {
        case .all:
            base = appState.episodes
        case .aiNotes:
            base = appState.episodes.filter {
                $0.status == "synthesized" || ($0.takeawayCount ?? 0) > 0
            }
        case .saved:
            base = appState.episodes.filter {
                appState.isLocalEpisode(id: $0.episodeID)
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

    var body: some View {
        NavigationStack {
            List {
                // Status / Onboarding Banner
                Section {
                    statusHeaderCard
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
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                        .listRowBackground(Color.clear)
                    } header: {
                        Text("Subscriptions (\(appState.subscriptions.count))")
                    }
                }

                // Filter Pills
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(LibraryFilter.allCases) { filter in
                                let selected = activeFilter == filter
                                Button {
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        activeFilter = filter
                                    }
                                } label: {
                                    Text(filter.rawValue)
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(
                                            selected ? PodLocalTheme.primarySolid : Color(.secondarySystemGroupedBackground),
                                            in: Capsule()
                                        )
                                        .foregroundStyle(selected ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                    .listRowBackground(Color.clear)
                }

                // Pending Share Extension Queue
                if !appState.pendingSharedItems.isEmpty {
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
                                        Label("Sent to Server", systemImage: "checkmark.circle.fill")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(.green)
                                    } else {
                                        Button("Analyze on iPhone") {
                                            let detail = appState.saveURLEpisodeToLibrary(url: item.url, title: item.title)
                                            appState.dismissSharedItem(item)
                                            Task { await appState.generateAINotesOnDevice(for: detail.episodeID) }
                                        }
                                        .font(.caption.weight(.semibold))
                                        .buttonStyle(.borderedProminent)
                                        .tint(PodLocalTheme.primarySolid)
                                        .controlSize(.mini)

                                        if appState.serverConnected {
                                            Button("Send to Server") {
                                                Task {
                                                    let ok = await appState.submitURLToServer(item.url)
                                                    if ok { appState.dismissSharedItem(item) }
                                                }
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

                // Active Remote Transcription Jobs
                if !appState.activeJobs.isEmpty {
                    Section("Server Pipeline Jobs") {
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

                // Episodes List
                Section {
                    if filteredEpisodes.isEmpty {
                        ContentUnavailableView(
                            activeFilter == .myClips ? "No Clips Yet" : "No Matching Episodes",
                            systemImage: activeFilter == .myClips ? "bookmark" : "waveform",
                            description: Text(
                                activeFilter == .myClips
                                    ? "Tap ✨ Clip Highlight in the player or bookmark any transcript turn to save your favorite moments."
                                    : "Try another filter or discover shows in the Discover tab."
                            )
                        )
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(filteredEpisodes) { ep in
                            NavigationLink {
                                EpisodeReaderView(card: ep)
                            } label: {
                                EpisodeRowCard(
                                    card: ep,
                                    isLocalSaved: appState.isLocalEpisode(id: ep.episodeID),
                                    isGenerating: appState.generatingEpisodeIDs.contains(ep.episodeID),
                                    userClipsCount: appState.userClipsCount(for: ep.episodeID)
                                )
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                if appState.isLocalEpisode(id: ep.episodeID) {
                                    Button(role: .destructive) {
                                        appState.deleteLocalEpisode(id: ep.episodeID)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Episodes (\(filteredEpisodes.count))")
                        Spacer()
                        if appState.isSyncingServer {
                            ProgressView()
                                .controlSize(.mini)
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
            .navigationTitle("PodLocal")
            .navigationDestination(item: $routedEpisodeCard) { card in
                EpisodeReaderView(card: card)
            }
            .searchable(text: $searchText, prompt: "Search library…")
            .refreshable {
                await appState.syncWithServer()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showAddURLSheet = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                    }
                    .accessibilityLabel("Add Podcast URL")
                }
            }
            .sheet(isPresented: $showAddURLSheet) {
                addURLSheet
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
            .onChange(of: appState.navigateToEpisodeID) { _, _ in
                routeToPendingEpisodeIfNeeded()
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

    private var statusHeaderCard: some View {
        let _ = appState.settingsVersion
        let aiReady = SharedConfigStore.shared.isActiveAIReady
        let preset = AIProviderPreset.preset(for: SharedConfigStore.shared.aiProviderID)

        return HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill((appState.serverConnected || aiReady) ? Color.green.opacity(0.16) : PodLocalTheme.bilingualBackground)
                    .frame(width: 40, height: 40)
                Image(systemName: appState.serverConnected ? "checkmark.icloud.fill" : (aiReady ? "sparkles" : "waveform.and.magnifyingglass"))
                    .foregroundStyle((appState.serverConnected || aiReady) ? .green : PodLocalTheme.primary)
            }

            VStack(alignment: .leading, spacing: 2) {
                if appState.serverConnected {
                    Text("Synced with PodLocal Server")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(appState.serverStatusMessage ?? SharedConfigStore.shared.serverURL)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if aiReady {
                    Text("Standalone AI · \(preset.name)")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text("Discover any show and tap ✨ AI Notes, or connect a Mac/NAS server anytime.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Standalone · Ready Offline")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text("Explore demos or add a free Gemini/Groq key for on-iPhone AI notes.")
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

    private var addURLSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Paste Apple Podcasts, Xiaoyuzhou, Spotify, YouTube, Overcast, Pocket Casts, or RSS URL", text: $customURL, axis: .vertical)
                        .lineLimit(2...4)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    TextField("Optional Episode Title (for on-iPhone save)", text: $customTitle)

                    TextField("Optional Shownotes or Transcript excerpt (for on-iPhone AI)", text: $customShownotes, axis: .vertical)
                        .lineLimit(2...5)
                } header: {
                    Text("Podcast Episode URL")
                }

                Section {
                    Button {
                        let detail = appState.saveURLEpisodeToLibrary(
                            url: customURL,
                            title: customTitle,
                            shownotes: customShownotes
                        )
                        customURL = ""
                        customTitle = ""
                        customShownotes = ""
                        showAddURLSheet = false
                        Task {
                            if SharedConfigStore.shared.isActiveAIReady {
                                await appState.generateAINotesOnDevice(for: detail.episodeID)
                            }
                        }
                    } label: {
                        HStack {
                            Spacer()
                            Label("Save & Analyze on iPhone", systemImage: "sparkles")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .disabled(customURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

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
                        HStack {
                            Spacer()
                            if isSubmittingURL {
                                ProgressView()
                                    .padding(.trailing, 6)
                            }
                            Label("Send to Mac / NAS Server (75× MLX)", systemImage: "server.rack")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .disabled(customURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSubmittingURL)
                } footer: {
                    Text("On-iPhone analysis uses your configured BYO AI key (Gemini Free / Groq / OpenAI / Claude). Server mode runs full local 75× RT MLX diarization + ASR.")
                }
            }
            .navigationTitle("Add Podcast")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { showAddURLSheet = false }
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
    let userClipsCount: Int

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            PodcastArtworkView(urlString: card.coverURL, title: card.podcastTitle, size: 60, cornerRadius: 12)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(card.podcastTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PodLocalTheme.primary)
                        .lineLimit(1)

                    if card.isDemo {
                        badge("DEMO", tint: PodLocalTheme.primary)
                    } else if isLocalSaved {
                        badge("Saved", tint: .teal)
                    }

                    if card.isBilingual {
                        badge("Bilingual", tint: .blue)
                    }

                    if userClipsCount > 0 {
                        badge("\(userClipsCount) Clip\(userClipsCount == 1 ? "" : "s")", tint: .orange)
                    }
                }

                Text(card.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)

                if isGenerating {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("Generating Podwise AI notes…")
                            .font(.caption)
                            .foregroundStyle(PodLocalTheme.primary)
                    }
                } else if let summary = card.oneLineSummary, !summary.isEmpty {
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                HStack(spacing: 10) {
                    if let dur = card.durationFormatted, !dur.isEmpty {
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
        .accessibilityElement(children: .combine)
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
