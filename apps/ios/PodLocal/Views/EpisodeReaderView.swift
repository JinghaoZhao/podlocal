import SwiftUI

struct EpisodeReaderView: View {
    enum ReaderSection: String, CaseIterable, Identifiable {
        case summary = "Summary"
        case takeaways = "Takeaways"
        case qas = "Q&A"
        case keywords = "Glossary"
        case highlights = "Highlights"
        case mindmap = "Mindmap"
        case transcript = "Transcript"

        var id: String { rawValue }
    }

    @Environment(AppState.self) private var appState
    let card: EpisodeSummaryCard

    @State private var detail: EpisodeDetail?
    @State private var isLoading = true
    @State private var selectedSection: ReaderSection = .summary
    @State private var languageMode: LanguageDisplayMode = .bilingual
    @State private var showAskSheet = false

    private var showOriginal: Bool {
        languageMode == .bilingual || languageMode == .original
    }

    private var showTranslation: Bool {
        languageMode == .bilingual || languageMode == .translated
    }

    var body: some View {
        Group {
            if let detail {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        headerCard(detail: detail)

                        if detail.notes.hasAnyTranslation {
                            languagePicker(detail: detail)
                        }

                        sectionPillBar

                        sectionContent(detail: detail)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 120)
                }
                .background(Color(.systemGroupedBackground))
            } else if isLoading {
                ProgressView("Loading episode notes…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(
                    "Unable to Load Episode",
                    systemImage: "exclamationmark.triangle",
                    description: Text("Check your PodLocal server connection in Settings.")
                )
            }
        }
        .navigationTitle(card.podcastTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let detail {
                    Button {
                        showAskSheet = true
                    } label: {
                        Image(systemName: "sparkles")
                    }
                    .accessibilityLabel("Ask This Episode")

                    ShareLink(item: buildShareMarkdown(detail)) {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
            }
        }
        .sheet(isPresented: $showAskSheet) {
            if let detail {
                NavigationStack {
                    AskAIView(fixedEpisode: detail)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Done") { showAskSheet = false }
                            }
                        }
                }
            }
        }
        .task {
            isLoading = true
            detail = await appState.loadDetail(for: card.episodeID)
            if let d = detail, !d.notes.hasAnyTranslation {
                languageMode = .original
            }
            isLoading = false
        }
    }

    // MARK: - Header & Controls

    private func headerCard(detail: EpisodeDetail) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                PodcastArtworkView(
                    urlString: detail.metadata.episode?.coverURL ?? detail.metadata.podcast?.coverURL,
                    title: detail.podcastTitle,
                    size: 76,
                    cornerRadius: 16
                )

                VStack(alignment: .leading, spacing: 6) {
                    Text(detail.podcastTitle)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(PodLocalTheme.primary)
                        .textCase(.uppercase)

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

            HStack(spacing: 10) {
                Button {
                    if appState.player.currentTrack?.id == detail.episodeID {
                        appState.player.togglePlayPause()
                    } else {
                        appState.playEpisode(detail)
                    }
                } label: {
                    let isThisPlaying = appState.player.currentTrack?.id == detail.episodeID && appState.player.isPlaying
                    Label(isThisPlaying ? "Pause Audio" : "Play Episode", systemImage: isThisPlaying ? "pause.fill" : "play.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(PodLocalTheme.primary)

                Button {
                    showAskSheet = true
                } label: {
                    Label("Ask AI", systemImage: "sparkles")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.bordered)
                .tint(PodLocalTheme.primary)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func languagePicker(detail: EpisodeDetail) -> some View {
        let targetName = TargetLanguageOption.label(for: detail.notes.targetLanguage ?? "zh")
        return Picker("Language Mode", selection: $languageMode) {
            Text("Original").tag(LanguageDisplayMode.original)
            Text("Bilingual").tag(LanguageDisplayMode.bilingual)
            Text(targetName).tag(LanguageDisplayMode.translated)
        }
        .pickerStyle(.segmented)
    }

    private var sectionPillBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ReaderSection.allCases) { sec in
                    let active = selectedSection == sec
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            selectedSection = sec
                        }
                    } label: {
                        Text(sec.rawValue)
                            .font(.subheadline.weight(active ? .semibold : .medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                active ? PodLocalTheme.primary : Color(.secondarySystemGroupedBackground),
                                in: Capsule()
                            )
                            .foregroundStyle(active ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - 7 Podwise Sections

    @ViewBuilder
    private func sectionContent(detail: EpisodeDetail) -> some View {
        switch selectedSection {
        case .summary:
            summarySection(detail.notes.summary)
        case .takeaways:
            takeawaysSection(detail.notes.takeaways)
        case .qas:
            qasSection(detail.notes.qas, detail: detail)
        case .keywords:
            keywordsSection(detail.notes.keywords)
        case .highlights:
            highlightsSection(detail.notes.highlights, detail: detail)
        case .mindmap:
            mindmapSection(detail.notes.mindmap)
        case .transcript:
            transcriptSection(detail.notes.chapters, detail: detail)
        }
    }

    @ViewBuilder
    private func bilingualBlock(original: String, translation: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if showOriginal || (translation ?? "").isEmpty {
                Text(original)
                    .font(.body)
                    .lineSpacing(4)
                    .textSelection(.enabled)
            }
            if showTranslation, let translation, !translation.isEmpty {
                Text(translation)
                    .font(.subheadline)
                    .lineSpacing(4)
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

    private func summarySection(_ summary: BilingualText?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let summary, !summary.text.isEmpty {
                bilingualBlock(original: summary.text, translation: summary.translation)
            } else {
                emptyNotePlaceholder("No summary generated for this episode yet.")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func takeawaysSection(_ takeaways: [BilingualText]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if takeaways.isEmpty {
                emptyNotePlaceholder("No key takeaways available.")
            } else {
                ForEach(Array(takeaways.enumerated()), id: \.offset) { idx, item in
                    HStack(alignment: .top, spacing: 10) {
                        Text("\(idx + 1)")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(PodLocalTheme.primary, in: Circle())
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
        VStack(alignment: .leading, spacing: 12) {
            if qas.isEmpty {
                emptyNotePlaceholder("No Q&A pairs available.")
            } else {
                ForEach(qas) { qa in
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
        VStack(alignment: .leading, spacing: 10) {
            if keywords.isEmpty {
                emptyNotePlaceholder("No glossary terms available.")
            } else {
                ForEach(keywords) { kw in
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

    private func highlightsSection(_ highlights: [EpisodeHighlight], detail: EpisodeDetail) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if highlights.isEmpty {
                emptyNotePlaceholder("No highlights extracted.")
            } else {
                ForEach(highlights) { hl in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            if let speaker = hl.speaker, !speaker.isEmpty {
                                Text(speaker)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let ts = hl.time, !ts.isEmpty {
                                TimestampBadge(label: ts) {
                                    appState.playEpisode(detail, seekTo: hl.start ?? TimeFormatting.parseTimestamp(ts))
                                }
                            }
                        }
                        bilingualBlock(original: "“\(hl.text)”", translation: hl.translation)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
    }

    private func mindmapSection(_ parts: [MindmapPart]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if parts.isEmpty {
                emptyNotePlaceholder("No mindmap outline available.")
            } else {
                ForEach(parts) { part in
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(part.chapters) { ch in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(ch.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(PodLocalTheme.primary)
                                    if showTranslation, let zh = ch.titleZh, !zh.isEmpty {
                                        Text(zh)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    ForEach(ch.bullets) { bullet in
                                        HStack(alignment: .top, spacing: 6) {
                                            Text("•")
                                                .foregroundStyle(PodLocalTheme.primary)
                                            bilingualBlock(original: bullet.text, translation: bullet.translation)
                                        }
                                    }
                                }
                                .padding(.top, 6)
                            }
                        }
                    } label: {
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
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
    }

    private func transcriptSection(_ chapters: [EpisodeChapter], detail: EpisodeDetail) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if chapters.isEmpty {
                emptyNotePlaceholder("No transcript chapters available.")
            } else {
                ForEach(chapters) { chapter in
                    VStack(alignment: .leading, spacing: 10) {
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

                        ForEach(chapter.turns) { turn in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(turn.speaker)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(PodLocalTheme.primary)
                                    Spacer()
                                    TimestampBadge(label: turn.time) {
                                        appState.playEpisode(detail, seekTo: turn.start)
                                    }
                                }
                                bilingualBlock(original: turn.text, translation: turn.translation)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }
    }

    private func emptyNotePlaceholder(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 24)
    }

    private func buildShareMarkdown(_ detail: EpisodeDetail) -> String {
        var lines: [String] = [
            "# \(detail.displayTitle)",
            "Podcast: \(detail.podcastTitle)",
            ""
        ]
        if let sum = detail.notes.summary?.text, !sum.isEmpty {
            lines.append("## Summary")
            lines.append(sum)
            lines.append("")
        }
        if !detail.notes.takeaways.isEmpty {
            lines.append("## Takeaways")
            for item in detail.notes.takeaways {
                lines.append("- \(item.text)")
            }
            lines.append("")
        }
        lines.append("Generated with PodLocal — https://github.com/JinghaoZhao/podlocal")
        return lines.joined(separator: "\n")
    }
}
