import SwiftUI

struct LibraryView: View {
    @Environment(AppState.self) private var appState
    @State private var searchText = ""
    @State private var showAddURLSheet = false
    @State private var customURL = ""
    @State private var isSubmittingURL = false

    private var filteredEpisodes: [EpisodeSummaryCard] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return appState.episodes }
        return appState.episodes.filter { ep in
            ep.title.localizedCaseInsensitiveContains(q)
                || ep.podcastTitle.localizedCaseInsensitiveContains(q)
                || (ep.oneLineSummary ?? "").localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                // Server Status / Onboarding Banner
                Section {
                    serverStatusCard
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                }

                // Pending Share Extension Items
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
                                        Button("Send to Server") {
                                            Task {
                                                let ok = await appState.submitURLToServer(item.url)
                                                if ok {
                                                    appState.dismissSharedItem(item)
                                                }
                                            }
                                        }
                                        .font(.caption.weight(.semibold))
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.mini)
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
                    ForEach(filteredEpisodes) { ep in
                        NavigationLink {
                            EpisodeReaderView(card: ep)
                        } label: {
                            EpisodeRowCard(card: ep)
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
            .navigationTitle("PodLocal")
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
        }
    }

    private var serverStatusCard: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(appState.serverConnected ? Color.green.opacity(0.16) : PodLocalTheme.bilingualBackground)
                    .frame(width: 40, height: 40)
                Image(systemName: appState.serverConnected ? "checkmark.icloud.fill" : "waveform.and.magnifyingglass")
                    .foregroundStyle(appState.serverConnected ? .green : PodLocalTheme.primary)
            }

            VStack(alignment: .leading, spacing: 2) {
                if appState.serverConnected {
                    Text("Connected to PodLocal Server")
                        .font(.subheadline.weight(.semibold))
                    Text(appState.serverStatusMessage ?? SharedConfigStore.shared.serverURL)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("Standalone Mode · Ready Offline")
                        .font(.subheadline.weight(.semibold))
                    Text("Explore bundled bilingual notes, stream from Discover, or connect your Mac/NAS in Settings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 4)

            if !appState.serverConnected {
                Button("Connect") {
                    appState.selectedTab = 3
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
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
                } header: {
                    Text("Episode or RSS URL")
                } footer: {
                    Text("Submits directly to your connected Mac/NAS/Docker PodLocal server for 75× RT local MLX transcription & bilingual notes.")
                }

                Section {
                    Button {
                        Task {
                            isSubmittingURL = true
                            let ok = await appState.submitURLToServer(customURL)
                            isSubmittingURL = false
                            if ok {
                                customURL = ""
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
                            Text("Start Local Server Pipeline")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .disabled(customURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSubmittingURL)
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
        .presentationDetents([.medium])
    }
}

private struct EpisodeRowCard: View {
    let card: EpisodeSummaryCard

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            PodcastArtworkView(urlString: card.coverURL, title: card.podcastTitle, size: 60, cornerRadius: 12)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(card.podcastTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PodLocalTheme.primary)
                        .lineLimit(1)

                    if card.isDemo {
                        Text("DEMO")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(PodLocalTheme.bilingualBackground, in: Capsule())
                            .foregroundStyle(PodLocalTheme.primary)
                    }

                    if card.isBilingual {
                        Text("Bilingual")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.blue.opacity(0.12), in: Capsule())
                            .foregroundStyle(.blue)
                    }
                }

                Text(card.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)

                if let summary = card.oneLineSummary, !summary.isEmpty {
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                HStack(spacing: 10) {
                    if let dur = card.durationFormatted, !dur.isEmpty {
                        Label(dur, systemImage: "clock")
                    }
                    if let chapters = card.chapterCount, chapters > 0 {
                        Label("\(chapters) ch", systemImage: "list.bullet")
                    }
                    if let takeaways = card.takeawayCount, takeaways > 0 {
                        Label("\(takeaways) notes", systemImage: "sparkles")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 4)
    }
}
