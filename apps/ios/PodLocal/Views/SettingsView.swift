import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(AppState.self) private var appState

    @State private var activeProviderID: String = SharedConfigStore.shared.aiProviderID
    @State private var editingPreset: AIProviderPreset?

    @State private var targetLanguage: String = SharedConfigStore.shared.targetLanguage
    @State private var transcriptionMode: String = SharedConfigStore.shared.transcriptionMode
    @State private var defaultSpeed: Float = SharedConfigStore.shared.defaultPlaybackRate
    @State private var skipBackSec: Double = SharedConfigStore.shared.skipBackwardSeconds
    @State private var skipForwardSec: Double = SharedConfigStore.shared.skipForwardSeconds
    @State private var autoSkipSponsors: Bool = SharedConfigStore.shared.autoSkipSponsors

    @State private var showOPMLImporter = false
    @State private var showClearDownloadsConfirm = false
    @State private var navigateToABS = false

    private let speedOptions: [Float] = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5]
    private let skipBackOptions: [Double] = [10, 15, 30]
    private let skipForwardOptions: [Double] = [15, 30, 45]

    private var activePreset: AIProviderPreset {
        AIProviderPreset.preset(for: activeProviderID)
    }

    private var isActiveAIReady: Bool {
        _ = appState.settingsVersion
        return SharedConfigStore.shared.isProviderReady(activeProviderID)
    }

    var body: some View {
        NavigationStack {
            List {
                // 1. Top Status Hero Card
                Section {
                    statusHeroCard
                        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                        .listRowBackground(Color.clear)
                }

                // 2. Visual AI Provider Cards grouped by AIProviderCategory
                ForEach(AIProviderCategory.allCases) { category in
                    let providers = AIProviderPreset.all.filter { $0.category == category }
                    Section {
                        ForEach(providers) { preset in
                            Button {
                                editingPreset = preset
                            } label: {
                                AIProviderRowCard(
                                    preset: preset,
                                    isActive: preset.id == activeProviderID,
                                    isReady: SharedConfigStore.shared.isProviderReady(preset.id),
                                    configuredModel: SharedConfigStore.shared.customModel(for: preset.id)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Text(category.rawValue)
                    } footer: {
                        if category == .freeTier {
                            Text("Tap any provider to paste an API key, pick a model from the list, and verify your connection. Google Gemini and Groq both offer generous free tiers.")
                        }
                    }
                }

                // 3. Playback Preferences
                Section("Playback Preferences") {
                    Picker("Default Playback Speed", selection: $defaultSpeed) {
                        ForEach(speedOptions, id: \.self) { rate in
                            Text(String(format: "%.2g×", rate)).tag(rate)
                        }
                    }
                    .onChange(of: defaultSpeed) { _, newRate in
                        SharedConfigStore.shared.defaultPlaybackRate = newRate
                        appState.player.setPlaybackRate(newRate)
                        appState.notifySettingsChanged()
                    }

                    Picker("Skip Back", selection: $skipBackSec) {
                        ForEach(skipBackOptions, id: \.self) { sec in
                            Text("\(Int(sec)) seconds").tag(sec)
                        }
                    }
                    .onChange(of: skipBackSec) { _, val in
                        SharedConfigStore.shared.skipBackwardSeconds = val
                        appState.notifySettingsChanged()
                    }

                    Picker("Skip Forward", selection: $skipForwardSec) {
                        ForEach(skipForwardOptions, id: \.self) { sec in
                            Text("\(Int(sec)) seconds").tag(sec)
                        }
                    }
                    .onChange(of: skipForwardSec) { _, val in
                        SharedConfigStore.shared.skipForwardSeconds = val
                        appState.notifySettingsChanged()
                    }

                    Toggle(isOn: $autoSkipSponsors) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Auto-Skip AI Sponsor Segments")
                            Text("Jumps over detected ad reads with a 1-tap Undo banner")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(PodLocalTheme.primary)
                    .onChange(of: autoSkipSponsors) { _, enabled in
                        SharedConfigStore.shared.autoSkipSponsors = enabled
                        let podcastTitle = appState.activeEpisodeDetail?.podcastTitle ?? ""
                        appState.player.autoSkipSponsorsEnabled = enabled
                            && !SharedConfigStore.shared.isSponsorSkipDisabled(forPodcast: podcastTitle)
                        appState.notifySettingsChanged()
                    }
                }

                // 4. Reading, Transcription & Bilingual Translation
                Section {
                    Picker("Target Translation Language", selection: $targetLanguage) {
                        ForEach(TargetLanguageOption.all) { opt in
                            Text("\(opt.nativeLabel) (\(opt.label))").tag(opt.code)
                        }
                    }
                    .onChange(of: targetLanguage) { _, val in
                        SharedConfigStore.shared.targetLanguage = val
                        appState.notifySettingsChanged()
                    }

                    Picker("Audio Transcription", selection: $transcriptionMode) {
                        Text("Auto (On-Device First)").tag("auto")
                        Text("Cloud API Key First").tag("cloud_key")
                        Text("On-Device Only (Offline)").tag("on_device")
                    }
                    .onChange(of: transcriptionMode) { _, val in
                        SharedConfigStore.shared.transcriptionMode = val
                        appState.notifySettingsChanged()
                    }
                } header: {
                    Text("Transcription & Bilingual Notes")
                } footer: {
                    Text("Official RSS transcripts are always used first when available. Apple Speech runs locally on supported devices. Cloud transcription uses a Gemini, Groq, or OpenAI key.")
                }

                // 5. Downloads, Storage & OPML Import
                Section("Library & Offline Storage") {
                    HStack {
                        Label("Offline Downloads", systemImage: "arrow.down.circle")
                        Spacer()
                        Text("\(appState.downloads.formattedStorageSize) · \(appState.downloads.downloadedCount) ep\(appState.downloads.downloadedCount == 1 ? "" : "s")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if appState.downloads.downloadedCount > 0 {
                        Button(role: .destructive) {
                            showClearDownloadsConfirm = true
                        } label: {
                            Label("Clear All Downloads", systemImage: "trash")
                        }
                    }

                    Button {
                        showOPMLImporter = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "square.and.arrow.down")
                            Text("Import Subscriptions (OPML)")
                        }
                        .foregroundStyle(PodLocalTheme.primary)
                    }

                    NavigationLink {
                        StudyDeckView()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "rectangle.on.rectangle.angled")
                                .foregroundStyle(PodLocalTheme.primary)
                            Text("Anki Study Deck")
                            Spacer()
                            Text("\(appState.studyCards.count) card\(appState.studyCards.count == 1 ? "" : "s")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // 6. Export & External Integrations (Obsidian, Notion, Readwise, Companion Server, Audiobookshelf)
                Section {
                    NavigationLink {
                        ExportIntegrationsSettingsView()
                    } label: {
                        let _ = appState.settingsVersion
                        let connectedCount = SharedConfigStore.shared.connectedIntegrationsCount
                        HStack(spacing: 10) {
                            Image(systemName: "arrow.up.forward.app.fill")
                                .foregroundStyle(PodLocalTheme.primary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Export & App Integrations")
                                    .font(.subheadline.weight(.medium))
                                Text("Obsidian Vault, Notion API, Readwise & Auto-Sync")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(connectedCount > 0 ? "\(connectedCount) Ready" : "Setup")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    (connectedCount > 0 ? PodLocalTheme.adaptiveSuccess : PodLocalTheme.primary).opacity(0.14),
                                    in: Capsule()
                                )
                                .foregroundStyle(connectedCount > 0 ? PodLocalTheme.adaptiveSuccess : PodLocalTheme.primary)
                        }
                        .padding(.vertical, 2)
                    }

                    NavigationLink {
                        CompanionServerView()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "desktopcomputer")
                                .foregroundStyle(PodLocalTheme.primary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Mac / NAS Companion Server")
                                    .font(.subheadline.weight(.medium))
                                Text("Optional desktop sync & local transcription")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(appState.serverConnected ? "Connected" : "Off")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    (appState.serverConnected ? PodLocalTheme.adaptiveSuccess : Color.secondary).opacity(0.14),
                                    in: Capsule()
                                )
                                .foregroundStyle(appState.serverConnected ? PodLocalTheme.adaptiveSuccess : .secondary)
                        }
                        .padding(.vertical, 2)
                    }

                    NavigationLink {
                        AudiobookshelfSettingsView()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "books.vertical")
                                .foregroundStyle(PodLocalTheme.primary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Audiobookshelf")
                                    .font(.subheadline.weight(.medium))
                                Text("Connect self-hosted podcast server")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            let absReady = SharedConfigStore.shared.hasABSConfigured
                            Text(absReady ? "Configured" : "Off")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    (absReady ? PodLocalTheme.adaptiveSuccess : Color.secondary).opacity(0.14),
                                    in: Capsule()
                                )
                                .foregroundStyle(absReady ? PodLocalTheme.adaptiveSuccess : .secondary)
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("Integrations (Optional)")
                }

                // 7. About & Open Source
                Section("About PodLocal") {
                    if let repoURL = URL(string: "https://github.com/JinghaoZhao/podlocal") {
                        Link(destination: repoURL) {
                            Label("Open-Source on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                        }
                    }
                    if let demoURL = URL(string: "https://podlocal.madvincent.app/") {
                        Link(destination: demoURL) {
                            Label("Live Web Demo", systemImage: "globe")
                        }
                    }
                    HStack {
                        Text("Privacy")
                        Spacer()
                        Text("Private by Design · Keys in iOS Keychain")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Version")
                        Spacer()
                        Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.4")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .safeAreaInset(edge: .bottom) {
                if appState.player.currentTrack != nil {
                    Color.clear.frame(height: 72)
                }
            }
            .navigationTitle("Settings")
            .navigationDestination(isPresented: $navigateToABS) {
                AudiobookshelfSettingsView()
            }
            .sheet(item: $editingPreset) { preset in
                ProviderSetupSheet(
                    preset: preset,
                    isActiveProvider: preset.id == activeProviderID,
                    onUpdated: { newlyActivated in
                        if newlyActivated {
                            let changedProvider = activeProviderID != preset.id
                            activeProviderID = preset.id
                            SharedConfigStore.shared.aiProviderID = preset.id
                            if changedProvider || SharedConfigStore.shared.isProviderReady(preset.id) {
                                appState.showBanner("\(preset.name) is now active")
                            }
                        }
                        appState.notifySettingsChanged()
                    }
                )
            }
            .confirmationDialog(
                "Clear All Offline Downloads?",
                isPresented: $showClearDownloadsConfirm,
                titleVisibility: .visible
            ) {
                Button("Clear \(appState.downloads.formattedStorageSize)", role: .destructive) {
                    appState.clearAllDownloads()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Downloaded audio files will be removed from this device. Your notes and saved clips stay untouched.")
            }
            .fileImporter(
                isPresented: $showOPMLImporter,
                allowedContentTypes: [
                    .xml,
                    UTType(filenameExtension: "opml") ?? .xml
                ],
                allowsMultipleSelection: false
            ) { result in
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
            .onAppear {
                activeProviderID = SharedConfigStore.shared.aiProviderID
                targetLanguage = SharedConfigStore.shared.targetLanguage
                defaultSpeed = SharedConfigStore.shared.defaultPlaybackRate
                skipBackSec = SharedConfigStore.shared.skipBackwardSeconds
                skipForwardSec = SharedConfigStore.shared.skipForwardSeconds
                autoSkipSponsors = SharedConfigStore.shared.autoSkipSponsors
                #if DEBUG
                if let previewID = appState.previewProviderSheetID {
                    editingPreset = AIProviderPreset.preset(for: previewID)
                    appState.previewProviderSheetID = nil
                }
                if appState.previewOpenABS {
                    navigateToABS = true
                    appState.previewOpenABS = false
                }
                #endif
            }
        }
    }

    // MARK: - Top Status Hero Card

    private var statusHeroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                editingPreset = activePreset
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(PodLocalTheme.brandGradient)
                            .frame(width: 44, height: 44)
                        Image(systemName: activePreset.iconName)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("ACTIVE AI PROVIDER")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                        Text(activePreset.name)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(activePreset.displayName(for: SharedConfigStore.shared.customModel(for: activePreset.id)))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    HStack(spacing: 4) {
                        Circle()
                            .fill(isActiveAIReady ? PodLocalTheme.adaptiveSuccess : PodLocalTheme.clipTint)
                            .frame(width: 7, height: 7)
                        Text(isActiveAIReady ? "Ready" : "Add Key")
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        (isActiveAIReady ? PodLocalTheme.adaptiveSuccess : PodLocalTheme.clipTint).opacity(0.14),
                        in: Capsule()
                    )
                    .foregroundStyle(isActiveAIReady ? PodLocalTheme.adaptiveSuccess : PodLocalTheme.clipTint)
                }
            }
            .buttonStyle(.plain)

            Divider()

            HStack(spacing: 10) {
                statusPill(
                    icon: appState.serverConnected ? "checkmark.icloud.fill" : "ipad.and.iphone",
                    text: appState.serverConnected ? "Desktop Synced" : "On-Device",
                    tint: appState.serverConnected ? PodLocalTheme.adaptiveSuccess : PodLocalTheme.primary
                )

                statusPill(
                    icon: "globe",
                    text: "Lang: \(TargetLanguageOption.label(for: targetLanguage))",
                    tint: PodLocalTheme.secondary
                )

                Spacer()
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(PodLocalTheme.primary.opacity(0.18), lineWidth: 1)
        )
    }

    private func statusPill(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.caption2.weight(.semibold))
            Text(text)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(tint.opacity(0.12), in: Capsule())
        .foregroundStyle(tint)
    }
}

// MARK: - Optional Mac / NAS Companion Server Sub-Screen

private struct StudyDeckView: View {
    @Environment(AppState.self) private var appState

    private var exportURL: URL? {
        guard !appState.studyCards.isEmpty else { return nil }
        let tsv = EpisodeExporter.exportStudyCardsToAnkiTSV(appState.studyCards)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("podlocal-anki-study-deck.tsv")
        try? tsv.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    var body: some View {
        List {
            if appState.studyCards.isEmpty {
                ContentUnavailableView(
                    "No Study Cards Yet",
                    systemImage: "rectangle.on.rectangle.angled",
                    description: Text("Turn on Shadowing inside any episode's Transcript and tap + Anki on a sentence to save flashcards here.")
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(appState.studyCards) { card in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text(card.speaker)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(PodLocalTheme.primary)
                            Text("· \(card.time)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        Text(card.front)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                        if !card.back.isEmpty {
                            Text(card.back)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(PodLocalTheme.bilingualBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        Text(card.episodeTitle)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    .padding(.vertical, 4)
                }
                .onDelete { offsets in
                    for idx in offsets {
                        appState.deleteStudyCard(id: appState.studyCards[idx].id)
                    }
                }
            }
        }
        .navigationTitle("Anki Study Deck")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let fileURL = exportURL {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: fileURL) {
                        HStack(spacing: 4) {
                            Image(systemName: "square.and.arrow.up")
                            Text("Export for Anki")
                        }
                        .font(.subheadline.weight(.medium))
                    }
                }
            }
        }
    }
}

private struct AudiobookshelfSettingsView: View {
    @Environment(AppState.self) private var appState

    @State private var serverURL: String = SharedConfigStore.shared.absServerURL
    @State private var apiToken: String = SharedConfigStore.shared.absToken
    @State private var isTesting = false
    @State private var statusMessage: String?
    @State private var connectionOK = false
    @State private var libraries: [ABSLibrary] = []
    @State private var selectedLibraryID: String?
    @State private var episodes: [ABSEpisodeItem] = []
    @State private var isLoadingEpisodes = false
    @State private var showDisconnectConfirm = false
    @State private var errorShakeTrigger = 0

    var body: some View {
        Form {
            Section {
                TextField("https://abs.example.com or http://192.168.1.20:13378", text: $serverURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)

                SecureField("Audiobookshelf API Token (Keychain)", text: $apiToken)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                HStack {
                    Button {
                        testAndLoadLibraries()
                    } label: {
                        HStack(spacing: 8) {
                            if isTesting {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "antenna.radiowaves.left.and.right")
                            }
                            Text("Test & Load Libraries")
                                .fontWeight(.semibold)
                        }
                    }
                    .disabled(
                        isTesting
                            || serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || apiToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )

                    Spacer()

                    if !serverURL.isEmpty || !apiToken.isEmpty {
                        Button("Disconnect", role: .destructive) {
                            PodLocalHaptics.warning()
                            showDisconnectConfirm = true
                        }
                        .font(.footnote)
                    }
                }

                if let statusMessage {
                    HStack(spacing: 6) {
                        Image(systemName: connectionOK ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        Text(statusMessage)
                    }
                    .font(.footnote)
                    .foregroundStyle(connectionOK ? PodLocalTheme.adaptiveSuccess : .red)
                    .podLocalErrorShake(trigger: errorShakeTrigger)
                }
            } header: {
                Text("Audiobookshelf Server")
            } footer: {
                Text("Connect your self-hosted Audiobookshelf server to browse podcast libraries, stream with Bearer auth, and import episodes for PodLocal AI notes. Your token stays in iOS Keychain.")
            }

            if !libraries.isEmpty {
                Section("Podcast Libraries (\(libraries.count))") {
                    ForEach(libraries) { lib in
                        Button {
                            selectedLibraryID = lib.id
                            loadEpisodes(libraryID: lib.id)
                        } label: {
                            HStack {
                                Image(systemName: "folder.fill")
                                    .foregroundStyle(PodLocalTheme.primary)
                                Text(lib.name)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if selectedLibraryID == lib.id {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(PodLocalTheme.primary)
                                }
                            }
                        }
                    }
                }
            }

            if isLoadingEpisodes {
                Section("Episodes") {
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Loading Audiobookshelf episodes…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if !episodes.isEmpty {
                Section("Episodes (\(episodes.count))") {
                    ForEach(episodes) { ep in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(ep.podcastTitle)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(PodLocalTheme.primary)
                                    .lineLimit(1)
                                Text(ep.title)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(2)
                                if ep.durationSeconds > 0 {
                                    Text(TimeFormatting.formatSeconds(ep.durationSeconds))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button("Import") {
                                PodLocalHaptics.impact(.light)
                                _ = appState.importABSEpisode(ep)
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.borderedProminent)
                            .tint(PodLocalTheme.primarySolid)
                            .controlSize(.small)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Audiobookshelf")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "Disconnect Audiobookshelf?",
            isPresented: $showDisconnectConfirm,
            titleVisibility: .visible
        ) {
            Button("Disconnect Server", role: .destructive) {
                serverURL = ""
                apiToken = ""
                SharedConfigStore.shared.absServerURL = ""
                SharedConfigStore.shared.absToken = ""
                libraries = []
                episodes = []
                selectedLibraryID = nil
                statusMessage = nil
                connectionOK = false
                appState.notifySettingsChanged()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Clears saved server address and API token from this device. Local episodes stay on this device.")
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
    }

    private func testAndLoadLibraries() {
        let normalized = SharedConfigStore.normalizeServerURL(serverURL)
        serverURL = normalized
        SharedConfigStore.shared.absServerURL = normalized
        SharedConfigStore.shared.absToken = apiToken
        appState.notifySettingsChanged()

        isTesting = true
        statusMessage = nil

        Task {
            defer { isTesting = false }
            do {
                let config = try await AudiobookshelfClient.testConnection(baseURL: normalized, token: apiToken)
                let libs = try await AudiobookshelfClient.fetchPodcastLibraries(baseURL: normalized, token: apiToken)
                connectionOK = true
                libraries = libs
                let displayUser = config.username ?? "Connected"
                statusMessage = "Signed in as \(displayUser) · \(libs.count) podcast librar\(libs.count == 1 ? "y" : "ies")"
                if let first = libs.first {
                    selectedLibraryID = first.id
                    loadEpisodes(libraryID: first.id)
                }
            } catch {
                connectionOK = false
                statusMessage = error.localizedDescription
                errorShakeTrigger += 1
                PodLocalHaptics.warning()
            }
        }
    }

    private func loadEpisodes(libraryID: String) {
        let normalized = SharedConfigStore.normalizeServerURL(serverURL)
        isLoadingEpisodes = true
        Task {
            defer { isLoadingEpisodes = false }
            do {
                episodes = try await AudiobookshelfClient.fetchLibraryEpisodes(
                    baseURL: normalized,
                    token: apiToken,
                    libraryID: libraryID
                )
            } catch {
                statusMessage = "Failed to load episodes: \(error.localizedDescription)"
            }
        }
    }
}

private struct CompanionServerView: View {
    @Environment(AppState.self) private var appState

    @State private var serverURL: String = SharedConfigStore.shared.serverURL
    @State private var serverToken: String = SharedConfigStore.shared.serverToken
    @State private var isTestingServer = false
    @State private var serverTestResult: String?
    @State private var serverTestOK = false
    @State private var copiedCLIHint = false
    @State private var showDisconnectConfirm = false
    @State private var errorShakeTrigger = 0

    private static func isLocalhostURL(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        return lower.contains("localhost") || lower.contains("127.0.0.1")
    }

    var body: some View {
        Form {
            Section {
                TextField("http://192.168.1.10:8765 or Tailscale URL", text: $serverURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)

                #if !targetEnvironment(macCatalyst)
                if Self.isLocalhostURL(serverURL) {
                    Label(
                        "On iPhone, localhost points to the phone itself. Use your Mac/NAS LAN IP (e.g. http://192.168.1.10:8765) or Tailscale IP.",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(PodLocalTheme.clipTint)
                }
                #endif

                SecureField("Optional Bearer Token (Keychain)", text: $serverToken)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                HStack {
                    Button {
                        saveAndTestServer()
                    } label: {
                        HStack(spacing: 8) {
                            if isTestingServer {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "antenna.radiowaves.left.and.right")
                            }
                            Text("Test Server Connection")
                                .fontWeight(.semibold)
                        }
                    }
                    .disabled(isTestingServer || serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Spacer()

                    if !serverURL.isEmpty {
                        Button("Disconnect", role: .destructive) {
                            PodLocalHaptics.warning()
                            showDisconnectConfirm = true
                        }
                        .font(.footnote)
                    }
                }

                if let serverTestResult {
                    Label(
                        serverTestResult,
                        systemImage: serverTestOK ? "checkmark.circle.fill" : "xmark.octagon.fill"
                    )
                    .font(.footnote)
                    .foregroundStyle(serverTestOK ? PodLocalTheme.adaptiveSuccess : .red)
                    .podLocalErrorShake(trigger: errorShakeTrigger)
                }
            } header: {
                Text("Server Address")
            } footer: {
                Text("PodLocal works standalone. Optionally connect a Mac, NAS, or Docker PodLocal server over Wi-Fi or Tailscale to sync your desktop library and run Apple Silicon local transcription.")
            }

            Section("Quick Start on Mac / NAS") {
                Button {
                    UIPasteboard.general.string = "podlocal ui --host 0.0.0.0 --port 8765"
                    PodLocalHaptics.impact(.light)
                    copiedCLIHint = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copiedCLIHint = false
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Terminal Command")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text("podlocal ui --host 0.0.0.0 --port 8765")
                                .font(.caption.monospaced())
                                .foregroundStyle(.primary)
                        }
                        Spacer()
                        Image(systemName: copiedCLIHint ? "checkmark" : "doc.on.doc")
                            .font(.caption)
                            .foregroundStyle(copiedCLIHint ? PodLocalTheme.adaptiveSuccess : PodLocalTheme.primary)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Companion Server")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "Disconnect Companion Server?",
            isPresented: $showDisconnectConfirm,
            titleVisibility: .visible
        ) {
            Button("Disconnect Server", role: .destructive) {
                serverURL = ""
                serverToken = ""
                SharedConfigStore.shared.serverURL = ""
                SharedConfigStore.shared.serverToken = ""
                serverTestResult = nil
                appState.notifySettingsChanged()
                Task { await appState.syncWithServer() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Clears saved server address and token. Local episodes stay on this device.")
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
    }

    private func saveAndTestServer() {
        let normalized = SharedConfigStore.normalizeServerURL(serverURL)
        serverURL = normalized
        SharedConfigStore.shared.serverURL = normalized
        SharedConfigStore.shared.serverToken = serverToken
        appState.notifySettingsChanged()

        isTestingServer = true
        serverTestResult = nil

        Task {
            defer { isTestingServer = false }
            let client = PodLocalAPIClient(baseURL: normalized, token: serverToken)
            do {
                let health = try await client.checkHealth()
                serverTestOK = true
                serverTestResult = "Connected (\(health.status)) — syncing library…"
                await appState.syncWithServer()
            } catch {
                serverTestOK = false
                serverTestResult = error.localizedDescription
                errorShakeTrigger += 1
                PodLocalHaptics.warning()
            }
        }
    }
}

// MARK: - AI Provider Row Card

private struct AIProviderRowCard: View {
    let preset: AIProviderPreset
    let isActive: Bool
    let isReady: Bool
    let configuredModel: String

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isActive ? PodLocalTheme.primarySolid : PodLocalTheme.bilingualBackground)
                    .frame(width: 38, height: 38)
                Image(systemName: preset.iconName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isActive ? .white : PodLocalTheme.primary)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(preset.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(preset.badge)
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            preset.category == .freeTier
                                ? PodLocalTheme.adaptiveSuccess.opacity(0.14)
                                : PodLocalTheme.bilingualBackground,
                            in: Capsule()
                        )
                        .foregroundStyle(preset.category == .freeTier ? PodLocalTheme.adaptiveSuccess : PodLocalTheme.primary)
                }

                Text(preset.tagline)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                HStack(spacing: 8) {
                    Text(preset.displayName(for: configuredModel))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)

                    if isReady {
                        HStack(spacing: 3) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption2)
                            Text(preset.requiresAPIKey ? "Key Saved" : "Configured")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(PodLocalTheme.adaptiveSuccess)
                    }
                }
            }

            Spacer(minLength: 4)

            if isActive {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(PodLocalTheme.primary)
            } else {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

// MARK: - Provider Setup Sheet

private struct ProviderSetupSheet: View {
    @Environment(\.dismiss) private var dismiss

    let preset: AIProviderPreset
    let isActiveProvider: Bool
    let onUpdated: (Bool) -> Void

    @State private var model: String = ""
    @State private var availableModels: [AIModelOption] = []
    @State private var isFetchingModels = false
    @State private var modelFetchMessage: String?
    @State private var modelFetchError: String?
    @State private var showCustomModelInput = false
    @State private var baseURL: String = ""
    @State private var apiKeyInput: String = ""
    @State private var showAPIKey = false
    @State private var savedKeyMask: String = ""
    @State private var showAdvanced: Bool = false
    @State private var isTesting = false
    @State private var testResult: AISynthesisService.ConnectionTestResult?
    @State private var showRemoveKeyConfirm = false
    @State private var errorShakeTrigger = 0

    private var displayedModels: [AIModelOption] {
        let base = availableModels.isEmpty ? preset.models : availableModels
        let currentID = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !currentID.isEmpty && !base.contains(where: { $0.id == currentID }) {
            return [
                AIModelOption(
                    id: currentID,
                    name: currentID,
                    detail: "Custom selected model",
                    badge: "Custom"
                )
            ] + base
        }
        return base
    }

    var body: some View {
        NavigationStack {
            Form {
                // Header Summary
                Section {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(PodLocalTheme.brandGradient)
                                .frame(width: 46, height: 46)
                            Image(systemName: preset.iconName)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.white)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(preset.name)
                                    .font(.headline)
                                Text(preset.badge)
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(PodLocalTheme.bilingualBackground, in: Capsule())
                                    .foregroundStyle(PodLocalTheme.primary)
                            }
                            Text(preset.tagline)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)

                    if !isActiveProvider && (!preset.requiresAPIKey || !savedKeyMask.isEmpty) {
                        Button {
                            PodLocalHaptics.success()
                            persistChanges(forceActivate: true)
                            dismiss()
                        } label: {
                            HStack(spacing: 6) {
                                Spacer()
                                Image(systemName: "checkmark.circle.fill")
                                Text("Set \(preset.name) as Active")
                                    .fontWeight(.semibold)
                                Spacer()
                            }
                        }
                        .foregroundStyle(PodLocalTheme.primary)
                    }
                }

                // API Key Section
                if preset.requiresAPIKey {
                    Section {
                        HStack(spacing: 8) {
                            Group {
                                if showAPIKey {
                                    TextField(
                                        savedKeyMask.isEmpty ? "Paste \(preset.name) API Key" : "Saved: \(savedKeyMask)",
                                        text: $apiKeyInput
                                    )
                                } else {
                                    SecureField(
                                        savedKeyMask.isEmpty ? "Paste \(preset.name) API Key" : "Saved: \(savedKeyMask)",
                                        text: $apiKeyInput
                                    )
                                }
                            }
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                            Button {
                                showAPIKey.toggle()
                            } label: {
                                Image(systemName: showAPIKey ? "eye.slash" : "eye")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(showAPIKey ? "Hide API Key" : "Show API Key")

                            Button {
                                if let pasted = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                                   !pasted.isEmpty {
                                    PodLocalHaptics.impact(.light)
                                    apiKeyInput = pasted
                                    fetchLiveModels(silentIfEmpty: true)
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "doc.on.clipboard")
                                        .font(.caption)
                                    Text("Paste")
                                        .font(.caption.weight(.semibold))
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        if !savedKeyMask.isEmpty {
                            HStack {
                                Label("Stored securely in iOS Keychain (\(savedKeyMask))", systemImage: "lock.shield.fill")
                                    .font(.caption)
                                    .foregroundStyle(PodLocalTheme.adaptiveSuccess)
                                Spacer()
                                Button("Remove", role: .destructive) {
                                    PodLocalHaptics.warning()
                                    showRemoveKeyConfirm = true
                                }
                                .font(.caption)
                            }
                        }

                        if let url = URL(string: preset.keyURL) {
                            Link(destination: url) {
                                HStack {
                                    Label(preset.keyCTA, systemImage: "key.fill")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(PodLocalTheme.primary)
                                    Spacer()
                                    Image(systemName: "arrow.up.right.square")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: {
                        Text("API Key")
                    } footer: {
                        if preset.supportsNativeAudio {
                            Text("All-in-one: \(preset.name) supports both full audio transcription and structured AI notes with this single key.")
                        } else if preset.supportsWhisper {
                            Text("All-in-one: \(preset.name) supports both long-audio Whisper transcription and AI notes with this single key.")
                        } else {
                            Text("On supported devices, choose on-device transcription to send only text to \(preset.name).")
                        }
                    }
                } else {
                    Section {
                        Label("No API key required for local Ollama / LM Studio / vLLM endpoints.", systemImage: "checkmark.shield.fill")
                            .font(.footnote)
                            .foregroundStyle(PodLocalTheme.adaptiveSuccess)
                        if let url = URL(string: preset.keyURL) {
                            Link(destination: url) {
                                Label(preset.keyCTA, systemImage: "arrow.down.circle")
                                    .foregroundStyle(PodLocalTheme.primary)
                            }
                        }
                    } header: {
                        Text("Local Endpoint")
                    }
                }

                // Selectable Model List + Live /models Fetch (Zero Manual Typing!)
                Section {
                    ForEach(displayedModels) { option in
                        let selected = model == option.id
                        Button {
                            PodLocalHaptics.selection()
                            model = option.id
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(option.name)
                                            .font(.subheadline.weight(selected ? .bold : .semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        if let badge = option.badge, !badge.isEmpty {
                                            Text(badge)
                                                .font(.system(size: 10, weight: .bold))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(
                                                    (option.isRecommended || badge == "Free")
                                                        ? PodLocalTheme.adaptiveSuccess.opacity(0.14)
                                                        : PodLocalTheme.bilingualBackground,
                                                    in: Capsule()
                                                )
                                                .foregroundStyle(
                                                    (option.isRecommended || badge == "Free")
                                                        ? PodLocalTheme.adaptiveSuccess
                                                        : PodLocalTheme.primary
                                                )
                                        }
                                    }
                                    Text(option.detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }

                                Spacer(minLength: 6)

                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(selected ? PodLocalTheme.primary : Color.secondary.opacity(0.35))
                            }
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    if let fetchMsg = modelFetchMessage {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(PodLocalTheme.adaptiveSuccess)
                            Text(fetchMsg)
                                .font(.caption)
                                .foregroundStyle(PodLocalTheme.adaptiveSuccess)
                        }
                    }

                    if let fetchErr = modelFetchError {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(PodLocalTheme.clipTint)
                            Text(fetchErr)
                                .font(.caption)
                                .foregroundStyle(PodLocalTheme.clipTint)
                        }
                    }

                    DisclosureGroup("Custom Model ID (Advanced)", isExpanded: $showCustomModelInput) {
                        TextField("Enter custom model ID", text: $model)
                            .font(.subheadline.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                } header: {
                    HStack {
                        Text("Select Model")
                        Spacer()
                        Button {
                            fetchLiveModels(silentIfEmpty: false)
                        } label: {
                            HStack(spacing: 4) {
                                if isFetchingModels {
                                    ProgressView()
                                        .controlSize(.mini)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.caption2.weight(.semibold))
                                }
                                Text(isFetchingModels ? "Fetching…" : "Refresh Live Models")
                                    .font(.caption2.weight(.semibold))
                            }
                            .foregroundStyle(PodLocalTheme.primary)
                        }
                        .buttonStyle(.plain)
                        .disabled(isFetchingModels)
                        .textCase(nil)
                    }
                } footer: {
                    Text("Tap any model to select it. Live models sync automatically from \(preset.name) once your key is added.")
                }

                // Advanced Base URL (Auto-expanded for Ollama / Custom)
                Section {
                    DisclosureGroup("Advanced (Base URL)", isExpanded: $showAdvanced) {
                        TextField("API Base URL", text: $baseURL)
                            .font(.subheadline.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)

                        #if !targetEnvironment(macCatalyst)
                        if baseURL.lowercased().contains("localhost") || baseURL.lowercased().contains("127.0.0.1") {
                            Label(
                                "On iPhone, localhost refers to the phone itself — use your Mac/NAS LAN or Tailscale IP (e.g. http://192.168.1.10:11434/v1).",
                                systemImage: "exclamationmark.triangle.fill"
                            )
                            .font(.caption)
                            .foregroundStyle(PodLocalTheme.clipTint)
                        }
                        #endif

                        if baseURL != preset.defaultBaseURL {
                            Button("Reset to Default URL") {
                                baseURL = preset.defaultBaseURL
                            }
                            .font(.caption)
                        }
                    }
                }

                // Live Connection Test (Non-Mutating!)
                Section("Verify Connection") {
                    Button {
                        runConnectionTest()
                    } label: {
                        HStack {
                            Spacer()
                            if isTesting {
                                ProgressView()
                                    .controlSize(.small)
                                    .padding(.trailing, 6)
                                Text("Testing \(preset.name)…")
                            } else {
                                Image(systemName: "bolt.horizontal.circle.fill")
                                Text("Test AI Connection")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(isTesting)

                    if let res = testResult {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: res.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(res.ok ? PodLocalTheme.adaptiveSuccess : .red)
                            Text(res.message)
                                .font(.footnote)
                                .foregroundStyle(res.ok ? PodLocalTheme.adaptiveSuccess : .red)
                        }
                        .podLocalErrorShake(trigger: errorShakeTrigger)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(preset.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        persistChanges(forceActivate: false)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
            }
            .confirmationDialog(
                "Remove \(preset.name) API Key?",
                isPresented: $showRemoveKeyConfirm,
                titleVisibility: .visible
            ) {
                Button("Remove Key", role: .destructive) {
                    SharedConfigStore.shared.setAIAPIKey("", for: preset.id)
                    savedKeyMask = ""
                    apiKeyInput = ""
                    testResult = nil
                    modelFetchMessage = nil
                    modelFetchError = nil
                    availableModels = preset.models
                    onUpdated(false)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Removes this key from iOS Keychain on this device.")
            }
            .onAppear {
                let store = SharedConfigStore.shared
                model = store.customModel(for: preset.id)
                availableModels = preset.models
                baseURL = store.customBaseURL(for: preset.id)
                savedKeyMask = KeychainStore.masked(store.aiAPIKey(for: preset.id))
                showAdvanced = !preset.requiresAPIKey
                if !preset.requiresAPIKey || !store.aiAPIKey(for: preset.id).isEmpty {
                    fetchLiveModels(silentIfEmpty: true)
                }
            }
            .task(id: apiKeyInput) {
                let trimmed = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
                guard preset.requiresAPIKey, trimmed.count >= 16 else { return }
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
                fetchLiveModels(silentIfEmpty: true)
            }
            .onSubmit {
                if !apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    fetchLiveModels(silentIfEmpty: true)
                }
            }
        }
    }

    private func effectiveAPIKey() -> String {
        let typed = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return typed }
        return SharedConfigStore.shared.aiAPIKey(for: preset.id)
    }

    private func persistChanges(forceActivate: Bool) {
        let store = SharedConfigStore.shared
        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        store.setCustomModel(cleanModel.isEmpty ? preset.defaultModel : cleanModel, for: preset.id)
        store.setCustomBaseURL(cleanURL.isEmpty ? preset.defaultBaseURL : cleanURL, for: preset.id)

        let typedKey = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let savedNewKey = !typedKey.isEmpty
        if savedNewKey {
            store.setAIAPIKey(typedKey, for: preset.id)
            savedKeyMask = KeychainStore.masked(typedKey)
            apiKeyInput = ""
        }

        // Principle #1: Automatically activate when user enters a key or saves a keyless local provider
        let shouldActivate = forceActivate || savedNewKey || !preset.requiresAPIKey || isActiveProvider
        if shouldActivate {
            store.aiProviderID = preset.id
            store.aiModel = store.customModel(for: preset.id)
            store.aiBaseURL = store.customBaseURL(for: preset.id)
        }
        onUpdated(shouldActivate)
    }

    private func fetchLiveModels(silentIfEmpty: Bool = false) {
        let trimmedURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetURL = trimmedURL.isEmpty ? preset.defaultBaseURL : trimmedURL
        let key = effectiveAPIKey()

        if preset.requiresAPIKey && key.isEmpty {
            if !silentIfEmpty {
                modelFetchError = "Paste your \(preset.name) API key first to fetch live models."
            }
            return
        }

        isFetchingModels = true
        modelFetchMessage = nil
        modelFetchError = nil

        Task {
            defer { isFetchingModels = false }
            do {
                let fetched = try await AISynthesisService.fetchAvailableModels(
                    preset: preset,
                    baseURL: targetURL,
                    apiKey: key
                )
                availableModels = fetched
                modelFetchMessage = "Synced \(fetched.count) live models from \(preset.name)."
            } catch {
                if !silentIfEmpty {
                    modelFetchError = error.localizedDescription
                }
            }
        }
    }

    private func runConnectionTest() {
        isTesting = true
        testResult = nil

        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let testModel = trimmedModel.isEmpty ? preset.defaultModel : trimmedModel
        let testURL = trimmedURL.isEmpty ? preset.defaultBaseURL : trimmedURL
        let key = effectiveAPIKey()

        Task {
            let result = await AISynthesisService.testConnection(
                preset: preset,
                baseURL: testURL,
                model: testModel,
                apiKey: key
            )
            isTesting = false
            testResult = result
            if result.ok {
                PodLocalHaptics.success()
            } else {
                errorShakeTrigger += 1
                PodLocalHaptics.warning()
            }
        }
    }
}

// MARK: - Direct Export & App Integrations Settings (Obsidian Vault, Notion API, Readwise API)

struct ExportIntegrationsSettingsView: View {
    @Environment(AppState.self) private var appState

    // Auto-export & content options
    @State private var autoExport: Bool = SharedConfigStore.shared.autoExportAfterSynthesis
    @State private var includeBilingual: Bool = SharedConfigStore.shared.exportIncludeBilingual
    @State private var includeTranscript: Bool = SharedConfigStore.shared.exportIncludeTranscript

    // Obsidian
    @State private var obsidianVaultName: String = SharedConfigStore.shared.obsidianVaultName
    @State private var obsidianSubfolder: String = SharedConfigStore.shared.obsidianSubfolder
    @State private var hasObsidianFolder: Bool = SharedConfigStore.shared.hasObsidianVaultFolder
    @State private var showVaultFolderPicker = false
    @State private var obsidianStatus: String?

    // Notion
    @State private var notionTokenInput: String = ""
    @State private var hasSavedNotionToken: Bool = !SharedConfigStore.shared.notionToken.isEmpty
    @State private var notionParentID: String = SharedConfigStore.shared.notionParentID
    @State private var notionParentTitle: String = SharedConfigStore.shared.notionParentTitle
    @State private var notionParentType: String = SharedConfigStore.shared.notionParentType
    @State private var notionTargets: [ExportIntegrationsService.NotionTarget] = []
    @State private var isLoadingNotion = false
    @State private var notionStatus: (ok: Bool, text: String)?

    // Readwise
    @State private var readwiseTokenInput: String = ""
    @State private var hasSavedReadwiseToken: Bool = SharedConfigStore.shared.hasReadwiseConfigured
    @State private var isTestingReadwise = false
    @State private var readwiseStatus: (ok: Bool, text: String)?

    var body: some View {
        Form {
            // 1. Auto-Sync & Export Content Preferences
            Section {
                Toggle(isOn: $autoExport) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-Sync After AI Notes")
                        Text("Automatically push to connected Obsidian Vault, Notion & Readwise")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(PodLocalTheme.primary)
                .onChange(of: autoExport) { _, val in
                    SharedConfigStore.shared.autoExportAfterSynthesis = val
                    appState.notifySettingsChanged()
                }

                Toggle("Include Bilingual Translations", isOn: $includeBilingual)
                    .tint(PodLocalTheme.primary)
                    .onChange(of: includeBilingual) { _, val in
                        SharedConfigStore.shared.exportIncludeBilingual = val
                        appState.notifySettingsChanged()
                    }

                Toggle("Include Full Transcript", isOn: $includeTranscript)
                    .tint(PodLocalTheme.primary)
                    .onChange(of: includeTranscript) { _, val in
                        SharedConfigStore.shared.exportIncludeTranscript = val
                        appState.notifySettingsChanged()
                    }
            } header: {
                Text("Sync Behavior & Template")
            } footer: {
                Text("Zero copy/paste: once connected below, you can push notes in 1 tap or let PodLocal sync automatically after generating notes.")
            }

            // 2. Obsidian Direct Vault Sync
            Section {
                HStack {
                    Label("Obsidian Vault Folder", systemImage: "folder.badge.gearshape")
                        .foregroundStyle(PodLocalTheme.primary)
                    Spacer()
                    Text(hasObsidianFolder ? (obsidianVaultName.isEmpty ? "Connected" : obsidianVaultName) : "Not Selected")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(hasObsidianFolder ? PodLocalTheme.adaptiveSuccess : .secondary)
                }

                Button {
                    showVaultFolderPicker = true
                } label: {
                    Label(hasObsidianFolder ? "Change Obsidian Vault Folder" : "Select Obsidian Vault Folder (iCloud / Local)", systemImage: "folder.badge.plus")
                        .foregroundStyle(PodLocalTheme.primary)
                }

                HStack {
                    Text("Subfolder")
                    Spacer()
                    TextField("Podcasts", text: $obsidianSubfolder)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onChange(of: obsidianSubfolder) { _, val in
                            SharedConfigStore.shared.obsidianSubfolder = val
                        }
                }

                if !hasObsidianFolder {
                    HStack {
                        Text("Vault Name (URI fallback)")
                        Spacer()
                        TextField("Optional", text: $obsidianVaultName)
                            .multilineTextAlignment(.trailing)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .onChange(of: obsidianVaultName) { _, val in
                                SharedConfigStore.shared.obsidianVaultName = val
                            }
                    }
                } else {
                    Button("Disconnect Vault Folder", role: .destructive) {
                        ExportIntegrationsService.clearObsidianVaultFolder()
                        hasObsidianFolder = false
                        obsidianStatus = "Disconnected Vault folder (will use obsidian:// URI)."
                        appState.notifySettingsChanged()
                    }
                }

                if let obsidianStatus {
                    Text(obsidianStatus)
                        .font(.caption)
                        .foregroundStyle(PodLocalTheme.adaptiveSuccess)
                }
            } header: {
                Text("Obsidian")
            } footer: {
                Text("Selecting your iCloud Drive Obsidian Vault lets PodLocal write .md notes silently in the background without switching apps. Without a folder selected, PodLocal uses obsidian://new.")
            }

            // 3. Notion Direct API Sync
            Section {
                if hasSavedNotionToken {
                    HStack {
                        Label("Integration Secret saved in Keychain", systemImage: "lock.shield.fill")
                            .font(.caption)
                            .foregroundStyle(PodLocalTheme.adaptiveSuccess)
                        Spacer()
                        Button("Remove", role: .destructive) {
                            SharedConfigStore.shared.notionToken = ""
                            SharedConfigStore.shared.notionParentID = ""
                            SharedConfigStore.shared.notionParentTitle = ""
                            hasSavedNotionToken = false
                            notionParentID = ""
                            notionParentTitle = ""
                            notionTargets = []
                            notionStatus = nil
                            appState.notifySettingsChanged()
                        }
                        .font(.caption)
                    }
                }

                SecureField(hasSavedNotionToken ? "Paste new Notion token to replace…" : "ntn_... or secret_...", text: $notionTokenInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                Button {
                    loadNotionTargets()
                } label: {
                    HStack(spacing: 8) {
                        if isLoadingNotion {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                        Text(isLoadingNotion ? "Fetching Notion Databases & Pages…" : "Connect & Load Databases / Pages")
                    }
                    .foregroundStyle(PodLocalTheme.primary)
                }
                .disabled(isLoadingNotion)

                if !notionParentID.isEmpty {
                    HStack {
                        Label("Target \(notionParentType == "database" ? "Database" : "Page")", systemImage: notionParentType == "database" ? "tablecells" : "doc.text")
                        Spacer()
                        Text(notionParentTitle.isEmpty ? String(notionParentID.prefix(8)) : notionParentTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PodLocalTheme.adaptiveSuccess)
                            .lineLimit(1)
                    }
                }

                if !notionTargets.isEmpty {
                    ForEach(notionTargets) { target in
                        let selected = target.id == notionParentID
                        Button {
                            PodLocalHaptics.selection()
                            notionParentID = target.id
                            notionParentTitle = target.title
                            notionParentType = target.type
                            SharedConfigStore.shared.notionParentID = target.id
                            SharedConfigStore.shared.notionParentTitle = target.title
                            SharedConfigStore.shared.notionParentType = target.type
                            notionStatus = (true, "Selected \(target.type == "database" ? "Database" : "Page"): \(target.title)")
                            appState.notifySettingsChanged()
                        } label: {
                            HStack(spacing: 8) {
                                Text(target.icon ?? (target.type == "database" ? "🗂️" : "📄"))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(target.title)
                                        .font(.subheadline.weight(selected ? .bold : .regular))
                                        .foregroundStyle(.primary)
                                    Text(target.type == "database" ? "Database (auto-maps properties)" : "Page (creates sub-page)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if selected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(PodLocalTheme.adaptiveSuccess)
                                }
                            }
                        }
                    }
                }

                if let notionStatus {
                    Label(notionStatus.text, systemImage: notionStatus.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(notionStatus.ok ? PodLocalTheme.adaptiveSuccess : .orange)
                }

                if let url = URL(string: "https://www.notion.so/profile/integrations") {
                    Link(destination: url) {
                        Label("Create Free Notion Integration Token →", systemImage: "arrow.up.right.square")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PodLocalTheme.primary)
                    }
                }
            } header: {
                Text("Notion (Direct API)")
            } footer: {
                Text("In Notion, create an Internal Integration, then open your Podcast Database → ··· → Connections and connect it so it appears in the list above.")
            }

            // 4. Readwise Direct API Sync
            Section {
                if hasSavedReadwiseToken {
                    HStack {
                        Label("Readwise Token saved in Keychain", systemImage: "lock.shield.fill")
                            .font(.caption)
                            .foregroundStyle(PodLocalTheme.adaptiveSuccess)
                        Spacer()
                        Button("Remove", role: .destructive) {
                            SharedConfigStore.shared.readwiseToken = ""
                            hasSavedReadwiseToken = false
                            readwiseStatus = nil
                            appState.notifySettingsChanged()
                        }
                        .font(.caption)
                    }
                }

                SecureField(hasSavedReadwiseToken ? "Paste new Readwise token to replace…" : "Readwise Access Token", text: $readwiseTokenInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                Button {
                    verifyAndSaveReadwise()
                } label: {
                    HStack(spacing: 8) {
                        if isTestingReadwise {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "checkmark.seal")
                        }
                        Text(isTestingReadwise ? "Verifying Readwise Token…" : "Verify & Save Readwise Token")
                    }
                    .foregroundStyle(PodLocalTheme.primary)
                }
                .disabled(isTestingReadwise)

                if let readwiseStatus {
                    Label(readwiseStatus.text, systemImage: readwiseStatus.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(readwiseStatus.ok ? PodLocalTheme.adaptiveSuccess : .orange)
                }

                if let url = URL(string: "https://readwise.io/access_token") {
                    Link(destination: url) {
                        Label("Get Your Readwise Access Token →", systemImage: "arrow.up.right.square")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PodLocalTheme.primary)
                    }
                }
            } header: {
                Text("Readwise (Direct API)")
            } footer: {
                Text("Pushes clipped highlights and takeaways directly to your Readwise library with episode timestamps — and automatically flows to Notion, Obsidian, or Logseq via Readwise.")
            }
        }
        .navigationTitle("Export Integrations")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $showVaultFolderPicker,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let folderURL = urls.first else { return }
                do {
                    let name = try ExportIntegrationsService.saveObsidianVaultFolder(url: folderURL)
                    obsidianVaultName = name
                    hasObsidianFolder = true
                    obsidianStatus = "Connected to Vault \"\(name)\"!"
                    PodLocalHaptics.success()
                    appState.notifySettingsChanged()
                } catch {
                    obsidianStatus = "Could not save folder permission: \(error.localizedDescription)"
                }
            case .failure(let err):
                obsidianStatus = err.localizedDescription
            }
        }
    }

    private func loadNotionTargets() {
        let candidate = notionTokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokenToUse = candidate.isEmpty ? SharedConfigStore.shared.notionToken : candidate
        guard !tokenToUse.isEmpty else {
            notionStatus = (false, "Paste your Notion Integration Token first.")
            return
        }

        isLoadingNotion = true
        notionStatus = nil
        Task {
            do {
                let found = try await ExportIntegrationsService.fetchNotionTargets(token: tokenToUse)
                SharedConfigStore.shared.notionToken = tokenToUse
                hasSavedNotionToken = true
                notionTokenInput = ""
                notionTargets = found
                if found.isEmpty {
                    notionStatus = (false, "Token is valid, but no shared Databases or Pages found. Share a Database with your integration in Notion first.")
                } else {
                    notionStatus = (true, "Found \(found.count) destination\(found.count == 1 ? "" : "s"). Tap one below to select.")
                    if notionParentID.isEmpty, let first = found.first {
                        notionParentID = first.id
                        notionParentTitle = first.title
                        notionParentType = first.type
                        SharedConfigStore.shared.notionParentID = first.id
                        SharedConfigStore.shared.notionParentTitle = first.title
                        SharedConfigStore.shared.notionParentType = first.type
                    }
                    PodLocalHaptics.success()
                }
                appState.notifySettingsChanged()
            } catch {
                notionStatus = (false, error.localizedDescription)
                PodLocalHaptics.warning()
            }
            isLoadingNotion = false
        }
    }

    private func verifyAndSaveReadwise() {
        let candidate = readwiseTokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokenToUse = candidate.isEmpty ? SharedConfigStore.shared.readwiseToken : candidate
        isTestingReadwise = true
        readwiseStatus = nil
        Task {
            let res = await ExportIntegrationsService.testReadwiseToken(tokenToUse)
            if res.ok {
                SharedConfigStore.shared.readwiseToken = tokenToUse
                hasSavedReadwiseToken = true
                readwiseTokenInput = ""
                PodLocalHaptics.success()
                appState.notifySettingsChanged()
            } else {
                PodLocalHaptics.warning()
            }
            readwiseStatus = (res.ok, res.message)
            isTestingReadwise = false
        }
    }
}
