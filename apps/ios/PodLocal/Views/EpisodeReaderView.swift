import SwiftUI
import UIKit

struct EpisodeReaderView: View {
    enum ReaderSection: String, CaseIterable, Identifiable {
        case summary = "Summary"
        case transcript = "Transcript"
        case takeaways = "Takeaways"
        case qas = "Q&A"
        case keywords = "Glossary"
        case resources = "Resources"
        case highlights = "Highlights"
        case mindmap = "Mindmap"

        var id: String { rawValue }
    }

    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let card: EpisodeSummaryCard

    @State private var detail: EpisodeDetail?
    @State private var isLoading = true
    @State private var selectedSection: ReaderSection = .summary
    @State private var languageMode: LanguageDisplayMode = .bilingual
    @State private var showAskSheet = false

    // In-episode search
    @State private var showInEpisodeSearch = false
    @State private var searchQuery = ""
    @FocusState private var searchFocused: Bool

    // Synced transcript controls (Shadowing strictly OFF by default!)
    @State private var autoFollowTranscript = true
    @State private var shadowingModeEnabled = false

    // Mindmap expand/collapse state
    @State private var expandedMindmapPartIDs: Set<String> = []
    @State private var initializedMindmap = false

    // Multi-format export hub + preview sheet + Permanent Archive sheet + Shareable Quote Card
    @State private var showExportHub = false
    @State private var exportSheetPayload: ExportPayload?
    @State private var archiveResult: PermanentArchiveService.ArchiveResult?
    @State private var quoteCardPayload: QuoteCardPayload?

    private struct ExportPayload: Identifiable {
        let id = UUID()
        let format: EpisodeExporter.Format
        let content: String
        let fileURL: URL?
        let hasContent: Bool
    }

    private var currentDetail: EpisodeDetail? {
        appState.episodeDetails[card.episodeID] ?? detail
    }

    private var showOriginal: Bool {
        languageMode == .bilingual || languageMode == .original
    }

    private var showTranslation: Bool {
        languageMode == .bilingual || languageMode == .translated
    }

    private var isGenerating: Bool {
        appState.generatingEpisodeIDs.contains(card.episodeID)
    }

    private var isThisEpisodeActive: Bool {
        appState.player.currentTrack?.id == card.episodeID
    }

    private var cleanedQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        Group {
            if let ep = currentDetail {
                ScrollViewReader { proxy in
                    ZStack(alignment: .bottomTrailing) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                headerCard(detail: ep)

                                if selectedSection == .summary && (needsAIGeneration(ep) || isGenerating) {
                                    generateAINotesBanner(detail: ep)
                                }

                                if ep.notes.hasAnyTranslation {
                                    languagePicker(detail: ep)
                                }

                                sectionPillBar(detail: ep)
                                    .id("reader-sections")

                                sectionContent(detail: ep)
                                    .transition(.opacity)
                            }
                            .frame(maxWidth: 680, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.top, 10)
                            .padding(.bottom, 140)
                            .frame(maxWidth: .infinity)
                        }
                        .safeAreaInset(edge: .top, spacing: 0) {
                            if showInEpisodeSearch {
                                searchFieldBar
                                    .frame(maxWidth: 680)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity)
                                    .background(.regularMaterial)
                                    .transition(PodLocalMotion.inlineRevealTransition(reduceMotion: reduceMotion))
                                    .onAppear { searchFocused = true }
                            }
                        }
                        .onChange(of: cleanedQuery) { _, _ in
                            proxy.scrollTo("reader-sections", anchor: .top)
                        }
                        .background(PodLocalTheme.canvasBackground)
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 12).onChanged { _ in
                                if selectedSection == .transcript && autoFollowTranscript {
                                    autoFollowTranscript = false
                                }
                            }
                        )
                        .onChange(of: activeTurnID(in: ep)) { _, newTurnID in
                            guard selectedSection == .transcript,
                                  autoFollowTranscript, !showInEpisodeSearch,
                                  isThisEpisodeActive,
                                  let targetID = newTurnID else { return }
                            if reduceMotion {
                                proxy.scrollTo(targetID, anchor: .center)
                            } else {
                                withAnimation(PodLocalMotion.scrollFollow) {
                                    proxy.scrollTo(targetID, anchor: .center)
                                }
                            }
                        }

                        Group {
                            if selectedSection == .transcript,
                               isThisEpisodeActive,
                               !autoFollowTranscript, !showInEpisodeSearch,
                               let targetID = activeTurnID(in: ep) {
                                Button {
                                    PodLocalHaptics.selection()
                                    autoFollowTranscript = true
                                    if reduceMotion {
                                        proxy.scrollTo(targetID, anchor: .center)
                                    } else {
                                        withAnimation(PodLocalMotion.scrollFollow) {
                                            proxy.scrollTo(targetID, anchor: .center)
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "location.fill")
                                            .font(.caption2.weight(.bold))
                                        Text("Jump to Live")
                                            .font(.caption.weight(.semibold))
                                    }
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 9)
                                    .background(PodLocalTheme.primarySolid, in: Capsule())
                                    .shadow(color: .black.opacity(0.22), radius: 8, y: 4)
                                }
                                .podLocalPressable(scale: 0.94)
                                .padding(.trailing, 18)
                                .padding(.bottom, appState.player.currentTrack != nil ? 92 : 20)
                                .transition(PodLocalMotion.floatingPillTransition(reduceMotion: reduceMotion))
                            }
                        }
                        .podLocalAnimation(PodLocalMotion.present, value: autoFollowTranscript)
                    }
                }
            } else if isLoading {
                ProgressView("Loading episode notes…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(
                    "Unable to Load Episode",
                    systemImage: "exclamationmark.triangle",
                    description: Text("This episode could not be loaded right now. Pull to refresh in Library or try again.")
                )
            }
        }
        .onChange(of: currentDetail?.status) { old, new in
            if old == "saved", new == "transcribed", selectedSection == .summary,
               !showInEpisodeSearch, !SharedConfigStore.shared.isActiveAIReady {
                selectedSection = .transcript
            }
        }
        .navigationTitle(card.podcastTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let ep = currentDetail {
                    Button {
                        PodLocalMotion.perform(PodLocalMotion.expand, reduceMotion: reduceMotion) {
                            showInEpisodeSearch.toggle()
                            if !showInEpisodeSearch {
                                searchFocused = false
                                searchQuery = ""
                            }
                        }
                    } label: {
                        Image(systemName: showInEpisodeSearch ? "magnifyingglass.circle.fill" : "magnifyingglass")
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .accessibilityLabel(showInEpisodeSearch ? "Close Search" : "Search Inside Episode")
                    .keyboardShortcut("f", modifiers: .command)

                    Menu {
                        Section("Playback & Queue") {
                            Button {
                                PodLocalHaptics.impact(.light)
                                appState.playNext(ep)
                            } label: {
                                Label("Play Next", systemImage: "text.insert")
                            }
                            Button {
                                PodLocalHaptics.impact(.light)
                                appState.addToQueue(ep)
                            } label: {
                                Label("Add to Queue", systemImage: "text.badge.plus")
                            }
                            let played = appState.progress(for: ep.episodeID)?.isPlayed ?? false
                            Button {
                                PodLocalHaptics.selection()
                                appState.markPlayed(ep.episodeID, isPlayed: !played)
                            } label: {
                                Label(played ? "Mark as Unplayed" : "Mark as Played", systemImage: played ? "circle" : "checkmark.circle")
                            }
                        }
                        Section("Export & Sync") {
                            Button {
                                showExportHub = true
                            } label: {
                                Label("Send to Obsidian, Notion, Readwise…", systemImage: "arrow.up.forward.app")
                            }
                            Button {
                                do {
                                    archiveResult = try appState.buildPermanentArchive(for: ep)
                                } catch {
                                    appState.showBanner("Archive failed: \(error.localizedDescription)")
                                }
                            } label: {
                                Label("Export Permanent Archive", systemImage: "archivebox")
                            }
                        }
                        Section("AI Notes") {
                            Button {
                                Task {
                                    await appState.generateAINotesOnDevice(for: ep.episodeID)
                                }
                            } label: {
                                Label("Regenerate / Translate AI Notes", systemImage: "sparkles")
                            }
                            .disabled(isGenerating)
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Export and AI Actions")
                }
            }
        }
        .sheet(isPresented: $showAskSheet) {
            if let ep = currentDetail {
                AskAIView(fixedEpisode: ep)
            }
        }
        .sheet(isPresented: $showExportHub) {
            if let ep = currentDetail {
                EpisodeExportHubSheet(
                    detail: ep,
                    onSelectRawFormat: { format in
                        showExportHub = false
                        let content = EpisodeExporter.export(ep, format: format)
                        let fileURL = EpisodeExporter.exportToTemporaryFile(ep, format: format)
                        PodLocalDelightTracker.recordValueMoment()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            exportSheetPayload = ExportPayload(format: format, content: content, fileURL: fileURL, hasContent: true)
                        }
                    },
                    onSelectArchive: {
                        showExportHub = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            do {
                                archiveResult = try appState.buildPermanentArchive(for: ep)
                                PodLocalDelightTracker.recordValueMoment()
                            } catch {
                                appState.showBanner("Archive failed: \(error.localizedDescription)")
                            }
                        }
                    }
                )
                .environment(appState)
            }
        }
        .sheet(item: $exportSheetPayload) { payload in
            ExportPreviewSheet(
                format: payload.format,
                content: payload.content,
                fileURL: payload.fileURL,
                hasContent: payload.hasContent
            )
        }
        .sheet(item: $archiveResult) { result in
            PermanentArchiveSheet(result: result)
        }
        .sheet(item: $quoteCardPayload) { payload in
            ShareableQuoteCardSheet(payload: payload)
        }
        .task {
            isLoading = true
            let loaded = await appState.loadDetail(for: card.episodeID)
            detail = loaded
            if let d = loaded {
                if d.status == "transcribed" && !d.allTurns.isEmpty {
                    selectedSection = .transcript
                }
                if !d.notes.hasAnyTranslation {
                    languageMode = .original
                }
                if !initializedMindmap {
                    expandedMindmapPartIDs = Set(d.notes.mindmap.map(\.id))
                    initializedMindmap = true
                }
            }
            #if DEBUG
            if let sectionArg = appState.previewReaderSection {
                switch sectionArg {
                case "transcript": selectedSection = .transcript
                case "mindmap": selectedSection = .mindmap
                case "highlights": selectedSection = .highlights
                case "takeaways": selectedSection = .takeaways
                default: selectedSection = .summary
                }
                appState.previewReaderSection = nil
            }
            #endif
            isLoading = false
        }
    }

    private func needsAIGeneration(_ detail: EpisodeDetail) -> Bool {
        detail.notes.takeaways.isEmpty
            && detail.notes.qas.isEmpty
            && detail.notes.keywords.isEmpty
            && detail.notes.mindmap.isEmpty
    }

    private func activeTurnID(in detail: EpisodeDetail) -> String? {
        guard selectedSection == .transcript, isThisEpisodeActive, !showInEpisodeSearch else { return nil }
        return appState.player.activeTurn(in: detail.allTurns)?.id
    }

    // MARK: - Compact Header + Live Progress

    private func headerCard(detail: EpisodeDetail) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                PodcastArtworkView(
                    urlString: detail.metadata.episode?.coverURL ?? detail.metadata.podcast?.coverURL,
                    title: detail.podcastTitle,
                    size: 68,
                    cornerRadius: 14
                )

                VStack(alignment: .leading, spacing: 5) {
                    Text(detail.podcastTitle)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(PodLocalTheme.primary)
                        .textCase(.uppercase)
                        .lineLimit(1)

                    Text(detail.displayTitle)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 10) {
                        Label(detail.durationFormatted, systemImage: "clock")
                        if !detail.notes.speakers.isEmpty {
                            Label(detail.notes.speakers.joined(separator: ", "), systemImage: "person.2")
                                .lineLimit(1)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            // Live Playing Progress Bar when active
            if isThisEpisodeActive {
                VStack(spacing: 4) {
                    ProgressView(value: appState.player.progress)
                        .tint(PodLocalTheme.primary)
                    HStack {
                        Text(TimeFormatting.formatSeconds(appState.player.currentTime))
                        Spacer()
                        Text("-\(TimeFormatting.formatSeconds(max(0, appState.player.duration - appState.player.currentTime)))")
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                Button {
                    PodLocalHaptics.impact(.light)
                    if isThisEpisodeActive {
                        appState.player.togglePlayPause()
                    } else {
                        appState.playEpisode(detail)
                    }
                } label: {
                    let isPlaying = isThisEpisodeActive && appState.player.isPlaying
                    HStack(spacing: 6) {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .contentTransition(.symbolEffect(.replace))
                        Text(isPlaying ? "Pause" : "Play")
                            .lineLimit(1)
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                }
                .buttonStyle(.borderedProminent)
                .tint(PodLocalTheme.primarySolid)
                .layoutPriority(1)
                .disabled(!detail.hasAudio && detail.audioURL == nil && !detail.isDemo && !isThisEpisodeActive)

                Button {
                    PodLocalHaptics.impact(.light)
                    showAskSheet = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                        Text("Ask AI")
                            .lineLimit(1)
                    }
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                }
                .buttonStyle(.bordered)
                .tint(PodLocalTheme.primary)

                if !detail.isDemo && detail.audioURL != nil {
                    DownloadProgressButton(
                        state: appState.downloadState(for: detail.episodeID),
                        onStart: { appState.startDownload(for: detail) },
                        onCancel: { appState.cancelDownload(for: detail.episodeID) },
                        onDelete: { appState.removeDownload(for: detail.episodeID) }
                    )
                }

                Button {
                    PodLocalHaptics.impact(.light)
                    showExportHub = true
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Export & Sync to Apps")
            }
        }
        .padding(14)
        .background(PodLocalTheme.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(PodLocalTheme.subtleBorder, lineWidth: 0.75)
        )
    }

    // MARK: - Standalone On-iPhone AI Note Generation Banner

    private func generateAINotesBanner(detail: EpisodeDetail) -> some View {
        let _ = appState.settingsVersion
        let aiReady = SharedConfigStore.shared.isActiveAIReady
        let activePreset = AIProviderPreset.preset(for: SharedConfigStore.shared.aiProviderID)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.title3)
                    .foregroundStyle(PodLocalTheme.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isGenerating ? "Processing Episode…" : "Generate Structured AI Notes")
                        .font(.subheadline.weight(.bold))
                    Text(
                        isGenerating
                            ? (appState.generationStatusByEpisode[detail.episodeID] ?? "Synthesizing…")
                            : (aiReady
                                ? "Uses \(activePreset.name) (\(activePreset.displayName(for: SharedConfigStore.shared.customModel(for: activePreset.id))))."
                                : "Choose an AI provider in Settings to generate notes.")
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            if isGenerating {
                ProgressView()
                    .tint(PodLocalTheme.primary)
            } else if aiReady {
                Button {
                    Task {
                        await appState.generateAINotesOnDevice(for: detail.episodeID)
                    }
                } label: {
                    Label("Generate AI Notes", systemImage: "sparkles")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.borderedProminent)
                .tint(PodLocalTheme.primarySolid)
            } else {
                VStack(spacing: 8) {
                    if detail.allTurns.isEmpty && (detail.audioURL != nil || detail.metadata.episode?.transcriptURL != nil) {
                        Button {
                            selectedSection = .transcript
                            Task {
                                await appState.transcribeOnlyOnDevice(for: detail.episodeID)
                            }
                        } label: {
                            Label("Transcribe Audio", systemImage: "waveform")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(PodLocalTheme.primarySolid)
                    }
                    Button {
                        appState.selectedTab = 3
                    } label: {
                        Label("Set Up AI in Settings", systemImage: "key.fill")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.bordered)
                    .tint(PodLocalTheme.primary)
                }
            }
        }
        .padding(14)
        .background(PodLocalTheme.bilingualBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(PodLocalTheme.bilingualBorder, lineWidth: 1)
        )
        .podLocalPulse(isActive: isGenerating)
    }

    private func languagePicker(detail: EpisodeDetail) -> some View {
        let targetCode = detail.notes.targetLanguage ?? SharedConfigStore.shared.targetLanguage
        let targetName = TargetLanguageOption.label(for: targetCode == "none" ? "zh" : targetCode)
        return Picker("Language Mode", selection: $languageMode) {
            Text("Original").tag(LanguageDisplayMode.original)
            Text("Bilingual").tag(LanguageDisplayMode.bilingual)
            Text(targetName).tag(LanguageDisplayMode.translated)
        }
        .pickerStyle(.segmented)
    }

    private func visibleSections(for detail: EpisodeDetail) -> [ReaderSection] {
        ReaderSection.allCases.filter { sec in
            if sec == .summary || sec == selectedSection { return true }
            switch sec {
            case .summary: return true
            case .takeaways: return !detail.notes.takeaways.isEmpty
            case .qas: return !detail.notes.qas.isEmpty
            case .keywords: return !detail.notes.keywords.isEmpty
            case .resources: return !detail.notes.resources.isEmpty
            case .highlights: return !detail.notes.highlights.isEmpty
            case .mindmap: return !detail.notes.mindmap.isEmpty
            case .transcript: return !detail.allTurns.isEmpty || detail.audioURL != nil || detail.metadata.episode?.transcriptURL != nil
            }
        }
    }

    private func sectionPillBar(detail: EpisodeDetail) -> some View {
        ScrollViewReader { pillProxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(visibleSections(for: detail)) { sec in
                        let active = selectedSection == sec
                        let badgeCount = sectionCount(sec, detail: detail)
                        Button {
                            PodLocalHaptics.selection()
                            PodLocalMotion.perform(PodLocalMotion.contentSwap, reduceMotion: reduceMotion) {
                                selectedSection = sec
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text(sec.rawValue)
                                if let count = badgeCount, count > 0 {
                                    Text("\(count)")
                                        .font(.caption2.monospacedDigit().weight(.bold))
                                        .contentTransition(.numericText())
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(
                                            active ? Color.white.opacity(0.22) : Color.secondary.opacity(0.14),
                                            in: Capsule()
                                        )
                                }
                            }
                            .font(.subheadline.weight(active ? .semibold : .medium))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(
                                active ? PodLocalTheme.primarySolid : PodLocalTheme.elevatedSurface,
                                in: Capsule()
                            )
                            .foregroundStyle(active ? .white : .primary)
                        }
                        .podLocalPressable(scale: 0.95)
                        .id(sec)
                    }
                }
                .padding(.vertical, 2)
            }
            .onAppear {
                pillProxy.scrollTo(selectedSection, anchor: .center)
            }
            .onChange(of: selectedSection) { _, newSection in
                if reduceMotion {
                    pillProxy.scrollTo(newSection, anchor: .center)
                } else {
                    withAnimation(PodLocalMotion.scrollFollow) {
                        pillProxy.scrollTo(newSection, anchor: .center)
                    }
                }
            }
        }
    }

    private func sectionCount(_ section: ReaderSection, detail: EpisodeDetail) -> Int? {
        switch section {
        case .summary: return nil
        case .takeaways: return detail.notes.takeaways.count
        case .qas: return detail.notes.qas.count
        case .keywords: return detail.notes.keywords.count
        case .resources: return detail.notes.resources.count
        case .highlights: return detail.notes.highlights.count
        case .mindmap: return detail.notes.mindmap.count
        case .transcript: return detail.allTurns.count
        }
    }

    private var searchFieldBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(selectedSection == .transcript ? "Search words, speakers or timestamps" : "Search " + selectedSection.rawValue, text: $searchQuery)
                .focused($searchFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Structured Episode Sections

    @ViewBuilder
    private func sectionContent(detail: EpisodeDetail) -> some View {
        switch selectedSection {
        case .summary:
            summarySection(detail)
        case .takeaways:
            takeawaysSection(detail.notes.takeaways)
        case .qas:
            qasSection(detail.notes.qas, detail: detail)
        case .keywords:
            keywordsSection(detail.notes.keywords)
        case .resources:
            resourcesSection(detail.notes.resources, detail: detail)
        case .highlights:
            highlightsSection(detail.notes.highlights, detail: detail)
        case .mindmap:
            mindmapSection(detail.notes.mindmap)
        case .transcript:
            transcriptSection(detail.notes.chapters, detail: detail)
        }
    }

    private func matchesSearch(_ texts: String?...) -> Bool {
        guard !cleanedQuery.isEmpty else { return true }
        return texts.compactMap { $0 }.contains { $0.localizedCaseInsensitiveContains(cleanedQuery) }
    }

    @ViewBuilder
    private func bilingualBlock(original: String, translation: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if showOriginal || (translation ?? "").isEmpty {
                Text(original)
                    .font(.body)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if showTranslation, let translation, !translation.isEmpty {
                Text(translation)
                    .font(.subheadline)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PodLocalTheme.bilingualBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(PodLocalTheme.bilingualBorder, lineWidth: 0.8)
                    )
                    .textSelection(.enabled)
            }
        }
    }

    private func summarySection(_ detail: EpisodeDetail) -> some View {
        let summary = detail.notes.summary
        let rawShownotes = (detail.metadata.episode?.shownotes ?? appState.shownotesByEpisode[detail.episodeID] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let shownoteTimestamps = RSSEpisodeDetailSheet.extractTimestamps(from: rawShownotes)

        return VStack(alignment: .leading, spacing: 14) {
            // Honest Synthesis Source Disclosure Pill
            if let source = detail.notes.synthesisSource {
                let disclosure: (isAudio: Bool, label: String) = {
                    if detail.status == "transcribed" { return (true, "Transcript ready · AI notes not generated") }
                    switch source {
                    case "transcript_excerpts":
                        return (true, "AI notes based on excerpts from across the episode")
                    case "rss_transcript":
                        return (true, "Synthesized from Official RSS Transcript")
                    case "on_device_speech":
                        return (true, "Synthesized from On-Device Apple Speech Transcript")
                    case "gemini_audio":
                        return (true, "Synthesized from Full Audio (Gemini)")
                    case "whisper_transcript", "existing_transcript":
                        return (true, "Synthesized from Full Audio Transcript")
                    default:
                        return (false, "AI notes based on the episode description only")
                    }
                }()
                HStack(spacing: 8) {
                    Image(systemName: disclosure.isAudio ? "waveform.circle.fill" : "doc.text.fill")
                        .font(.caption)
                    Text(disclosure.label)
                        .font(.caption2.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if !disclosure.isAudio && detail.allTurns.isEmpty && (detail.audioURL != nil || detail.metadata.episode?.transcriptURL != nil) && !isGenerating {
                        Button {
                            PodLocalHaptics.impact(.medium)
                            selectedSection = .transcript
                            Task {
                                await appState.transcribeOnlyOnDevice(for: detail.episodeID)
                            }
                        } label: {
                            Label("Transcribe", systemImage: "waveform")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(PodLocalTheme.primarySolid, in: Capsule())
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .foregroundStyle(disclosure.isAudio ? PodLocalTheme.adaptiveSuccess : .secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            // Executive Summary Card
            VStack(alignment: .leading, spacing: 10) {
                if !cleanedQuery.isEmpty, let summary, !matchesSearch(summary.text, summary.translation) {
                    emptyNotePlaceholder("Summary does not match \"\(cleanedQuery)\".")
                } else if let summary, !summary.text.isEmpty {
                    if !cleanedQuery.isEmpty {
                        Label("Matched \"\(cleanedQuery)\" in Summary", systemImage: "magnifyingglass")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(PodLocalTheme.primary)
                    }
                    bilingualBlock(original: summary.text, translation: summary.translation)
                } else {
                    emptyNotePlaceholder("No summary generated for this episode yet.")
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            // Original Episode Shownotes Card (always accessible before & after AI generation!)
            if !rawShownotes.isEmpty && (cleanedQuery.isEmpty || matchesSearch(rawShownotes)) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Original Shownotes")
                            .font(.subheadline.weight(.bold))
                        Spacer()
                        if let link = detail.metadata.canonicalURL, let url = URL(string: link) {
                            Link(destination: url) {
                                HStack(spacing: 3) {
                                    Text("Episode Link")
                                    Image(systemName: "arrow.up.right")
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(PodLocalTheme.primary)
                            }
                        }
                    }

                    if !shownoteTimestamps.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 7) {
                                ForEach(Array(shownoteTimestamps.enumerated()), id: \.offset) { _, ts in
                                    TimestampBadge(label: ts.label) {
                                        PodLocalHaptics.impact(.light)
                                        appState.playEpisode(detail, seekTo: ts.seconds)
                                    }
                                }
                            }
                        }
                    }

                    Text(rawShownotes)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    private func takeawaysSection(_ takeaways: [BilingualText]) -> some View {
        let filtered = takeaways.filter { matchesSearch($0.text, $0.translation) }
        return VStack(alignment: .leading, spacing: 12) {
            if filtered.isEmpty {
                emptyNotePlaceholder(cleanedQuery.isEmpty ? "No key takeaways available." : "No takeaways match \"\(cleanedQuery)\".")
            } else {
                ForEach(Array(filtered.enumerated()), id: \.offset) { idx, item in
                    HStack(alignment: .top, spacing: 10) {
                        Text("\(idx + 1)")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(PodLocalTheme.primarySolid, in: Circle())
                            .padding(.top, 2)

                        bilingualBlock(original: item.text, translation: item.translation)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
    }

    private func qasSection(_ qas: [EpisodeQA], detail: EpisodeDetail) -> some View {
        let filtered = qas.filter { matchesSearch($0.question, $0.questionZh, $0.answer, $0.answerZh) }
        return VStack(alignment: .leading, spacing: 12) {
            if filtered.isEmpty {
                emptyNotePlaceholder(cleanedQuery.isEmpty ? "No Q&A pairs available." : "No Q&As match \"\(cleanedQuery)\".")
            } else {
                ForEach(filtered) { qa in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top) {
                            Text("Q: \(qa.question)")
                                .font(.subheadline.weight(.bold))
                            Spacer(minLength: 6)
                            if let ts = qa.timestamp, !ts.isEmpty {
                                TimestampBadge(label: ts) {
                                    appState.playEpisode(detail, seekTo: qa.start ?? TimeFormatting.parseTimestamp(ts))
                                }
                            }
                        }
                        if showTranslation, let qzh = qa.questionZh, !qzh.isEmpty {
                            Text(qzh)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(PodLocalTheme.primary)
                        }
                        Divider()
                        bilingualBlock(original: qa.answer, translation: qa.answerZh)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
    }

    private func keywordsSection(_ keywords: [EpisodeKeyword]) -> some View {
        let filtered = keywords.filter { matchesSearch($0.term, $0.termZh, $0.description, $0.descriptionZh) }
        return VStack(alignment: .leading, spacing: 10) {
            if filtered.isEmpty {
                emptyNotePlaceholder(cleanedQuery.isEmpty ? "No glossary terms available." : "No terms match \"\(cleanedQuery)\".")
            } else {
                ForEach(filtered) { kw in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(kw.term)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(PodLocalTheme.primary)
                            if showTranslation, let tzh = kw.termZh, !tzh.isEmpty {
                                Text(tzh)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let cat = kw.category, !cat.isEmpty {
                                Text(cat)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.12), in: Capsule())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        bilingualBlock(original: kw.description, translation: kw.descriptionZh)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
    }

    private func resourcesSection(_ resources: [MentionedResource], detail: EpisodeDetail) -> some View {
        let filtered = resources.filter { matchesSearch($0.title, $0.context, $0.category) }
        return VStack(alignment: .leading, spacing: 10) {
            if filtered.isEmpty {
                emptyNotePlaceholder(cleanedQuery.isEmpty ? "No mentioned books, papers, or tools extracted yet." : "No resources match \"\(cleanedQuery)\".")
            } else {
                ForEach(filtered) { res in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            HStack(spacing: 4) {
                                Image(systemName: res.iconName)
                                    .font(.caption2.weight(.semibold))
                                Text(res.displayCategory)
                                    .font(.caption2.weight(.bold))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(PodLocalTheme.bilingualBackground, in: Capsule())
                            .foregroundStyle(PodLocalTheme.primary)

                            Spacer()

                            if let ts = res.time, !ts.isEmpty {
                                TimestampBadge(label: ts) {
                                    PodLocalHaptics.impact(.light)
                                    appState.playEpisode(detail, seekTo: res.start ?? TimeFormatting.parseTimestamp(ts))
                                }
                            }
                        }

                        Text(res.title)
                            .font(.subheadline.weight(.bold))
                            .fixedSize(horizontal: false, vertical: true)

                        if !res.context.isEmpty {
                            Text(res.context)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        if let raw = res.url, let url = URL(string: raw) {
                            Link(destination: url) {
                                HStack(spacing: 3) {
                                    Text("Open Link")
                                    Image(systemName: "arrow.up.right")
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(PodLocalTheme.primary)
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
    }

    private func highlightsSection(_ highlights: [EpisodeHighlight], detail: EpisodeDetail) -> some View {
        let filtered = highlights.filter { matchesSearch($0.text, $0.translation, $0.speaker) }
        return VStack(alignment: .leading, spacing: 12) {
            if filtered.isEmpty {
                emptyNotePlaceholder(cleanedQuery.isEmpty ? "No highlights yet. Bookmark any transcript turn or tap Clip Highlight in the player!" : "No highlights match \"\(cleanedQuery)\".")
            } else {
                ForEach(filtered) { hl in
                    let isClip = hl.isUserClip == true
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            if isClip {
                                Label("My Clip", systemImage: "bookmark.fill")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(PodLocalTheme.clipTint.opacity(0.16), in: Capsule())
                                    .foregroundStyle(PodLocalTheme.clipTint)
                            } else {
                                Label("AI Highlight", systemImage: "sparkles")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(PodLocalTheme.bilingualBackground, in: Capsule())
                                    .foregroundStyle(PodLocalTheme.primary)
                            }

                            if let speaker = hl.speaker, !speaker.isEmpty {
                                Text(speaker)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer()

                            if let ts = hl.time, !ts.isEmpty {
                                TimestampBadge(label: ts) {
                                    appState.playEpisode(detail, seekTo: hl.start ?? TimeFormatting.parseTimestamp(ts))
                                }
                            }

                            Button {
                                PodLocalHaptics.impact(.light)
                                quoteCardPayload = QuoteCardPayload(
                                    quote: hl.text,
                                    translation: hl.translation,
                                    speaker: hl.speaker,
                                    timestamp: hl.time,
                                    episodeTitle: detail.displayTitle,
                                    podcastTitle: detail.podcastTitle,
                                    isUserClip: isClip
                                )
                            } label: {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(isClip ? PodLocalTheme.clipTint : PodLocalTheme.primary)
                                    .frame(width: 32, height: 32)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Share Quote Card")

                            if isClip {
                                Button(role: .destructive) {
                                    PodLocalHaptics.warning()
                                    appState.deleteUserClip(hl, in: detail.episodeID, allowUndo: true)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                        .foregroundStyle(.red.opacity(0.85))
                                        .frame(width: 36, height: 36)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .padding(.leading, 4)
                                .accessibilityLabel("Delete Clip")
                            }
                        }
                        bilingualBlock(original: "“\(hl.text)”", translation: hl.translation)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(isClip ? PodLocalTheme.clipTint.opacity(0.35) : Color.clear, lineWidth: 1)
                    )
                }
            }
        }
    }

    private func mindmapSection(_ parts: [MindmapPart]) -> some View {
        let branchColors: [Color] = [PodLocalTheme.primary, PodLocalTheme.secondary, .teal, .indigo, PodLocalTheme.clipTint]
        let filteredParts: [MindmapPart] = cleanedQuery.isEmpty
            ? parts
            : parts.compactMap { part in
                let partMatch = matchesSearch(part.title, part.titleZh)
                let matchingChapters = part.chapters.compactMap { ch -> MindmapChapter? in
                    let chMatch = matchesSearch(ch.title, ch.titleZh)
                    let bullets = (partMatch || chMatch)
                        ? ch.bullets
                        : ch.bullets.filter { matchesSearch($0.text, $0.translation) }
                    if partMatch || chMatch || !bullets.isEmpty {
                        return MindmapChapter(title: ch.title, titleZh: ch.titleZh, bullets: bullets)
                    }
                    return nil
                }
                if partMatch || !matchingChapters.isEmpty {
                    return MindmapPart(title: part.title, titleZh: part.titleZh, chapters: matchingChapters)
                }
                return nil
            }
        let allExpanded = !filteredParts.isEmpty && filteredParts.allSatisfy { expandedMindmapPartIDs.contains($0.id) }

        return VStack(alignment: .leading, spacing: 12) {
            if filteredParts.isEmpty {
                emptyNotePlaceholder(cleanedQuery.isEmpty ? "No mindmap outline available." : "No mindmap nodes match \"\(cleanedQuery)\".")
            } else {
                HStack {
                    Text("\(filteredParts.count) Core Branches")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        PodLocalMotion.perform(PodLocalMotion.expand, reduceMotion: reduceMotion) {
                            if allExpanded {
                                expandedMindmapPartIDs.removeAll()
                            } else {
                                expandedMindmapPartIDs = Set(filteredParts.map(\.id))
                            }
                        }
                    } label: {
                        Label(allExpanded ? "Collapse All" : "Expand All", systemImage: allExpanded ? "chevron.up.square" : "chevron.down.square")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                ForEach(Array(filteredParts.enumerated()), id: \.element.id) { idx, part in
                    let branchTint = branchColors[idx % branchColors.count]
                    let isExpanded = Binding<Bool>(
                        get: { !cleanedQuery.isEmpty || expandedMindmapPartIDs.contains(part.id) },
                        set: { expanded in
                            if expanded {
                                expandedMindmapPartIDs.insert(part.id)
                            } else {
                                expandedMindmapPartIDs.remove(part.id)
                            }
                        }
                    )

                    DisclosureGroup(isExpanded: isExpanded) {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(part.chapters) { ch in
                                HStack(alignment: .top, spacing: 10) {
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(branchTint.opacity(0.65))
                                        .frame(width: 3)

                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(ch.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(branchTint)
                                        if showTranslation, let zh = ch.titleZh, !zh.isEmpty {
                                            Text(zh)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        ForEach(ch.bullets) { bullet in
                                            HStack(alignment: .top, spacing: 6) {
                                                Circle()
                                                    .fill(branchTint)
                                                    .frame(width: 5, height: 5)
                                                    .padding(.top, 7)
                                                bilingualBlock(original: bullet.text, translation: bullet.translation)
                                            }
                                        }
                                    }
                                }
                                .padding(.top, 6)
                            }
                        }
                    } label: {
                        HStack(spacing: 10) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(branchTint)
                                .frame(width: 5, height: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(part.title)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.primary)
                                if showTranslation, let zh = part.titleZh, !zh.isEmpty {
                                    Text(zh)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
    }

    private func transcriptSection(_ chapters: [EpisodeChapter], detail: EpisodeDetail) -> some View {
        let currentActiveID = activeTurnID(in: detail)
        let results = Transcript.filtered(chapters, query: cleanedQuery)

        return LazyVStack(alignment: .leading, spacing: 14) {
            if detail.allTurns.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "waveform")
                        .font(.title2)
                        .foregroundStyle(PodLocalTheme.primary)
                    Text(isGenerating ? (appState.generationStatusByEpisode[detail.episodeID] ?? "Transcribing audio…") : "No Synced Transcript Yet")
                        .font(.subheadline.weight(.bold))
                    Text("Checks for a publisher transcript first, then uses your transcription settings. Playback is optional.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    if isGenerating {
                        ProgressView()
                            .tint(PodLocalTheme.primary)
                    } else if detail.audioURL != nil || detail.metadata.episode?.transcriptURL != nil {
                        VStack(spacing: 8) {
                            Button {
                                PodLocalHaptics.impact(.medium)
                                Task {
                                    await appState.transcribeOnlyOnDevice(for: detail.episodeID)
                                }
                            } label: {
                                Label("Transcribe Audio", systemImage: "waveform")
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 9)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(PodLocalTheme.primarySolid)

                            if SharedConfigStore.shared.isActiveAIReady {
                                Button {
                                    PodLocalHaptics.impact(.light)
                                    Task {
                                        await appState.generateAINotesOnDevice(for: detail.episodeID)
                                    }
                                } label: {
                                    Label("Transcribe & Regenerate AI Notes", systemImage: "sparkles")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                                .tint(PodLocalTheme.primary)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(20)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                // Auto-Follow & Opt-In Shadowing Control Bar (Shadowing OFF by default — zero clutter!)
                HStack(spacing: 8) {
                    if cleanedQuery.isEmpty {
                        Label("Transcript", systemImage: "waveform")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    } else {
                        let total = results.reduce(0) { $0 + $1.turns.count }
                        Text(total == 1 ? "1 match" : "\(total) matches")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        PodLocalHaptics.selection()
                        PodLocalMotion.perform(PodLocalMotion.expand, reduceMotion: reduceMotion) {
                            shadowingModeEnabled.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: shadowingModeEnabled ? "graduationcap.fill" : "graduationcap")
                                .contentTransition(.symbolEffect(.replace))
                            Text("Shadowing")
                        }
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            shadowingModeEnabled ? PodLocalTheme.primarySolid : PodLocalTheme.elevatedSurface,
                            in: Capsule()
                        )
                        .foregroundStyle(shadowingModeEnabled ? .white : .secondary)
                    }
                    .podLocalPressable(scale: 0.95)

                    if isThisEpisodeActive && !showInEpisodeSearch {
                        Button {
                            PodLocalHaptics.selection()
                            PodLocalMotion.perform(PodLocalMotion.quick, reduceMotion: reduceMotion) {
                                autoFollowTranscript.toggle()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: autoFollowTranscript ? "location.fill" : "location")
                                    .contentTransition(.symbolEffect(.replace))
                                Text("Auto-Follow")
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                autoFollowTranscript ? PodLocalTheme.primarySolid : PodLocalTheme.elevatedSurface,
                                in: Capsule()
                            )
                            .foregroundStyle(autoFollowTranscript ? .white : .secondary)
                        }
                        .podLocalPressable(scale: 0.95)
                    }
                }

                if results.isEmpty {
                    emptyNotePlaceholder("No transcript matches for “\(cleanedQuery)”.")
                }
                ForEach(results) { chapter in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(chapter.title)
                                    .font(.subheadline.weight(.bold))
                                if showTranslation, let zh = chapter.titleZh, !zh.isEmpty {
                                    Text(zh)
                                        .font(.caption)
                                        .foregroundStyle(PodLocalTheme.primary)
                                }
                            }
                            Spacer()
                            if let ts = chapter.time, !ts.isEmpty {
                                TimestampBadge(label: ts) {
                                    appState.playEpisode(detail, seekTo: chapter.start ?? TimeFormatting.parseTimestamp(ts))
                                }
                            }
                        }

                        if let sum = chapter.summary, !sum.isEmpty {
                            Text(sum)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 6)

                    ForEach(chapter.turns) { turn in
                        let isActive = currentActiveID == turn.id
                        let isBookmarked = appState.isTurnHighlighted(turn, in: detail.episodeID)

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                if isActive {
                                    Image(systemName: "waveform")
                                        .font(.caption.bold())
                                        .foregroundStyle(PodLocalTheme.primary)
                                        .symbolEffect(.variableColor.iterative, isActive: appState.player.isPlaying)
                                }
                                Text(turn.speaker)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(PodLocalTheme.primary)

                                Spacer()

                                if shadowingModeEnabled {
                                    let inDeck = appState.isTurnInStudyDeck(turn, episodeID: detail.episodeID)
                                    Button {
                                        let added = appState.toggleStudyCard(from: turn, episodeID: detail.episodeID)
                                        if added {
                                            PodLocalHaptics.success()
                                        } else {
                                            PodLocalHaptics.selection()
                                        }
                                    } label: {
                                        HStack(spacing: 3) {
                                            Image(systemName: inDeck ? "checkmark.circle.fill" : "rectangle.on.rectangle.angled")
                                                .contentTransition(.symbolEffect(.replace))
                                            Text(inDeck ? "Saved" : "Study Card")
                                        }
                                        .font(.caption2.weight(.bold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(
                                            inDeck ? PodLocalTheme.adaptiveSuccess.opacity(0.16) : PodLocalTheme.bilingualBackground,
                                            in: Capsule()
                                        )
                                        .foregroundStyle(inDeck ? PodLocalTheme.adaptiveSuccess : PodLocalTheme.primary)
                                    }
                                    .podLocalPressable(scale: 0.94)
                                    .accessibilityLabel(inDeck ? "Remove from Study Deck" : "Save Turn to Study Deck")
                                }

                                Button {
                                    PodLocalHaptics.impact(.light)
                                    appState.toggleTurnHighlight(turn, in: detail.episodeID)
                                } label: {
                                    Image(systemName: isBookmarked ? "bookmark.fill" : "bookmark")
                                        .font(.caption.weight(.semibold))
                                        .contentTransition(.symbolEffect(.replace))
                                        .foregroundStyle(isBookmarked ? PodLocalTheme.clipTint : .secondary)
                                        .frame(width: 28, height: 28)
                                }
                                .podLocalPressable(scale: 0.90)
                                .accessibilityLabel(isBookmarked ? "Remove Clip Bookmark" : "Bookmark Turn as Clip")

                                TimestampBadge(label: turn.time) {
                                    appState.playEpisode(detail, seekTo: turn.start)
                                }
                            }

                            bilingualBlock(original: turn.text, translation: turn.translation)
                        }
                        .id(turn.id)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            isActive ? PodLocalTheme.bilingualBackground : Color(.tertiarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(isActive ? PodLocalTheme.primary.opacity(0.65) : Color.clear, lineWidth: 1.4)
                        )
                    }
                }
            }
        }
    }

    private func emptyNotePlaceholder(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 24)
            .padding(.horizontal, 12)
    }
}

extension PermanentArchiveService.ArchiveResult: Identifiable {
    var id: URL { folderURL }
}

private struct PermanentArchiveSheet: View {
    @Environment(\.dismiss) private var dismiss
    let result: PermanentArchiveService.ArchiveResult

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Image(systemName: "archivebox.fill")
                                .font(.title2)
                                .foregroundStyle(PodLocalTheme.primary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Permanent Archive Ready")
                                    .font(.headline)
                                Text("Zero lock-in folder you can save to Files, iCloud Drive, or Obsidian.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("Included Files (\(result.includedFiles.count))") {
                    ForEach(result.includedFiles, id: \.self) { filename in
                        HStack(spacing: 8) {
                            Image(systemName: iconForFilename(filename))
                                .font(.caption)
                                .foregroundStyle(PodLocalTheme.primary)
                            Text(filename)
                                .font(.subheadline.monospaced())
                        }
                    }
                }

                Section {
                    ShareLink(item: result.folderURL) {
                        HStack(spacing: 6) {
                            Spacer()
                            Image(systemName: "square.and.arrow.up")
                            Text("Save or Share Archive Folder")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .foregroundStyle(PodLocalTheme.primary)
                }
            }
            .navigationTitle("Permanent Archive")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func iconForFilename(_ name: String) -> String {
        if name.hasSuffix(".md") { return "doc.richtext" }
        if name.hasSuffix(".json") { return "curlybraces" }
        if name.hasSuffix(".srt") { return "captions.bubble" }
        if name.hasSuffix(".tsv") { return "rectangle.on.rectangle.angled" }
        return "waveform"
    }
}

// MARK: - Multi-Format Export Preview Sheet (Copy + Native File Share)

private struct ExportPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let format: EpisodeExporter.Format
    let content: String
    let fileURL: URL?
    let hasContent: Bool
    @State private var copied = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !hasContent {
                    ContentUnavailableView(
                        "Nothing to Export Yet",
                        systemImage: format.iconName,
                        description: Text("Generate AI Notes or transcribe this episode first to export \(format.rawValue).")
                    )
                } else {
                    ScrollView {
                        Text(content)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                    }
                    .background(Color(.secondarySystemGroupedBackground))

                    Divider()

                    HStack(spacing: 12) {
                        Button {
                            UIPasteboard.general.string = content
                            PodLocalHaptics.impact(.light)
                            copied = true
                            Task {
                                try? await Task.sleep(for: .seconds(2))
                                copied = false
                            }
                        } label: {
                            Label(copied ? "Copied!" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.bordered)

                        if let fileURL {
                            ShareLink(item: fileURL) {
                                Label("Share File", systemImage: "square.and.arrow.up")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(PodLocalTheme.primarySolid)
                        } else {
                            ShareLink(item: content) {
                                Label("Share", systemImage: "square.and.arrow.up")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(PodLocalTheme.primarySolid)
                        }
                    }
                    .padding(14)
                    .background(.bar)
                }
            }
            .navigationTitle(format.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Podwise-Style Direct Export & Sync Hub Sheet

private struct EpisodeExportHubSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    let detail: EpisodeDetail
    let onSelectRawFormat: (EpisodeExporter.Format) -> Void
    let onSelectArchive: () -> Void

    @State private var activeTaskID: String?
    @State private var feedback: (ok: Bool, message: String, openURL: URL?)?
    @State private var showIntegrationsSetup = false

    var body: some View {
        let _ = appState.settingsVersion
        let cfg = SharedConfigStore.shared
        let readyFormats = EpisodeExporter.Format.allCases.filter { EpisodeExporter.hasContent(for: detail, format: $0) }

        NavigationStack {
            List {
                if let feedback {
                    Section {
                        HStack(spacing: 10) {
                            Image(systemName: feedback.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(feedback.ok ? PodLocalTheme.adaptiveSuccess : .orange)
                            Text(feedback.message)
                                .font(.footnote.weight(.medium))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            if let url = feedback.openURL {
                                Button("Open") {
                                    openURL(url)
                                }
                                .font(.caption.weight(.bold))
                                .buttonStyle(.bordered)
                                .tint(PodLocalTheme.primary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                // Section 1: 1-Tap Direct App Integrations
                Section {
                    // Obsidian
                    directPushRow(
                        id: "obsidian",
                        icon: "doc.richtext.fill",
                        iconColor: PodLocalTheme.primary,
                        title: "Obsidian",
                        subtitle: cfg.hasObsidianVaultFolder
                            ? "Silent write to \(cfg.obsidianVaultName)/\(cfg.obsidianSubfolder)"
                            : "Open directly via obsidian://new",
                        badge: cfg.hasObsidianVaultFolder ? "Vault Direct" : "URI"
                    ) {
                        await runDirectAction(id: "obsidian") {
                            try await ExportIntegrationsService.exportToObsidian(detail)
                        }
                    }

                    // Notion
                    directPushRow(
                        id: "notion",
                        icon: "square.stack.3d.up.fill",
                        iconColor: .primary,
                        title: "Notion",
                        subtitle: cfg.hasNotionConfigured
                            ? "Create rich page in \(cfg.notionParentTitle.isEmpty ? "Notion" : cfg.notionParentTitle)"
                            : "Tap to connect your Notion database (1-time)",
                        badge: cfg.hasNotionConfigured ? "Connected" : "Setup"
                    ) {
                        if cfg.hasNotionConfigured {
                            await runDirectAction(id: "notion") {
                                try await ExportIntegrationsService.exportToNotion(detail)
                            }
                        } else {
                            showIntegrationsSetup = true
                        }
                    }

                    // Readwise
                    directPushRow(
                        id: "readwise",
                        icon: "highlighter",
                        iconColor: .orange,
                        title: "Readwise",
                        subtitle: cfg.hasReadwiseConfigured
                            ? "Push highlights & takeaways with timestamps"
                            : "Tap to paste Readwise Access Token (1-time)",
                        badge: cfg.hasReadwiseConfigured ? "Connected" : "Setup"
                    ) {
                        if cfg.hasReadwiseConfigured {
                            await runDirectAction(id: "readwise") {
                                try await ExportIntegrationsService.exportToReadwise(detail)
                            }
                        } else {
                            showIntegrationsSetup = true
                        }
                    }

                    // Apple Notes / Craft Rich Text
                    directPushRow(
                        id: "rich_text",
                        icon: "note.text",
                        iconColor: .yellow,
                        title: "Copy Rich Text (Apple Notes / Craft)",
                        subtitle: "Formatted headings, quotes & bullets — zero raw Markdown",
                        badge: "Instant"
                    ) {
                        let outcome = ExportIntegrationsService.copyRichTextForAppleNotes(detail)
                        PodLocalDelightTracker.recordValueMoment()
                        PodLocalHaptics.success()
                        feedback = (true, outcome.message, nil)
                    }

                    // Bear
                    directPushRow(
                        id: "bear",
                        icon: "pawprint.fill",
                        iconColor: .red,
                        title: "Open in Bear",
                        subtitle: "Creates a tagged note via bear://x-callback-url",
                        badge: nil
                    ) {
                        await runDirectAction(id: "bear") {
                            try await ExportIntegrationsService.openInBear(detail)
                        }
                    }

                    // AnkiMobile
                    if !detail.notes.keywords.isEmpty || !detail.notes.qas.isEmpty {
                        directPushRow(
                            id: "anki",
                            icon: "rectangle.on.rectangle.angled",
                            iconColor: .blue,
                            title: "Send Card to AnkiMobile",
                            subtitle: "Quick add via anki:// (or export .tsv below for full deck)",
                            badge: nil
                        ) {
                            await runDirectAction(id: "anki") {
                                try await ExportIntegrationsService.openInAnkiMobile(detail)
                            }
                        }
                    }
                } header: {
                    Text("Send Directly to App")
                } footer: {
                    Text("Connect Obsidian Vault, Notion, or Readwise once to unlock 1-tap sync and optional Auto-Sync after generating notes.")
                }

                // Section 2: Raw Files, Subtitles & Permanent Archive
                Section("Files, Subtitles & Archive") {
                    ForEach(readyFormats) { format in
                        Button {
                            onSelectRawFormat(format)
                        } label: {
                            Label(format.rawValue, systemImage: format.iconName)
                                .foregroundStyle(.primary)
                        }
                    }

                    Button {
                        onSelectArchive()
                    } label: {
                        Label("Export Permanent Archive Folder", systemImage: "archivebox")
                            .foregroundStyle(.primary)
                    }
                }

                // Section 3: Configure Integrations
                Section {
                    Button {
                        showIntegrationsSetup = true
                    } label: {
                        Label("Configure Integrations & Auto-Sync…", systemImage: "slider.horizontal.3")
                            .foregroundStyle(PodLocalTheme.primary)
                            .fontWeight(.semibold)
                    }
                }

                // Section 4: High-delight one-time open-source Star prompt (only visible after first export)
                Section {
                    GentleStarPromptCard()
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                        .listRowBackground(Color.clear)
                }
            }
            .navigationTitle("Export & Sync")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .sheet(isPresented: $showIntegrationsSetup) {
                NavigationStack {
                    ExportIntegrationsSettingsView()
                        .environment(appState)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Done") { showIntegrationsSetup = false }
                                    .fontWeight(.semibold)
                            }
                        }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func directPushRow(
        id: String,
        icon: String,
        iconColor: Color,
        title: String,
        subtitle: String,
        badge: String?,
        action: @escaping () async -> Void
    ) -> some View {
        let isBusy = activeTaskID == id
        return Button {
            guard activeTaskID == nil else { return }
            Task { await action() }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(iconColor)
                    .frame(width: 28, height: 28)
                    .background(iconColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer()

                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                } else if let badge {
                    let isPositive = badge == "Connected" || badge == "Vault Direct" || badge == "Instant"
                    Text(badge)
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            (isPositive ? PodLocalTheme.adaptiveSuccess : PodLocalTheme.primary).opacity(0.14),
                            in: Capsule()
                        )
                        .foregroundStyle(isPositive ? PodLocalTheme.adaptiveSuccess : PodLocalTheme.primary)
                }
            }
            .padding(.vertical, 3)
        }
        .disabled(activeTaskID != nil)
    }

    private func runDirectAction(
        id: String,
        work: () async throws -> ExportIntegrationsService.ExportOutcome
    ) async {
        activeTaskID = id
        feedback = nil
        defer { activeTaskID = nil }
        do {
            let outcome = try await work()
            PodLocalDelightTracker.recordValueMoment()
            PodLocalHaptics.success()
            feedback = (true, outcome.message, outcome.openURL)
        } catch {
            PodLocalHaptics.warning()
            feedback = (false, error.localizedDescription, nil)
        }
    }
}
