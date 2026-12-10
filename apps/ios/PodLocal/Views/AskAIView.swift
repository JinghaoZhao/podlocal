import SwiftUI

struct AskAIView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let fixedEpisode: EpisodeDetail?

    @State private var selectedScope: Int = 0 // 0 = This Episode, 1 = All Episodes
    @State private var askMode: AskAIService.AskMode = .quick
    @State private var question = ""
    @State private var messages: [AskChatMessage] = []
    @State private var isThinking = false
    @State private var showClearConfirm = false
    @FocusState private var isComposerFocused: Bool

    private var activeScope: AskAIService.Scope {
        if let ep = fixedEpisode, selectedScope == 0 {
            return .episode(ep)
        }
        return .library(appState.allLoadedEpisodeDetails)
    }

    private var hasLiveAI: Bool {
        _ = appState.settingsVersion
        return appState.serverConnected || SharedConfigStore.shared.isActiveAIReady
    }

    /// Dynamically generated starter prompts tailored to the active episode or user's real library
    private var starterPrompts: [String] {
        if let ep = fixedEpisode, selectedScope == 0 {
            var prompts: [String] = ["Summarize the top 3 insights in \"\(Self.truncateAtWordBoundary(ep.displayTitle, limit: 46))\""]
            if let firstQA = ep.notes.qas.first {
                prompts.append(firstQA.question)
            } else if let firstKW = ep.notes.keywords.first {
                prompts.append("Explain \"\(firstKW.term)\" as discussed in this episode")
            } else {
                prompts.append("What are the most actionable takeaways from this episode?")
            }
            if let firstSpeaker = ep.notes.speakers.first {
                prompts.append("What are \(firstSpeaker)'s strongest arguments and quotes?")
            } else {
                prompts.append("Highlight the most important quotes and timestamps")
            }
            return prompts
        }

        let loaded = appState.allLoadedEpisodeDetails
        if loaded.isEmpty {
            return [
                "How do I add podcasts and generate AI notes?",
                "Summarize key ideas across my saved episodes"
            ]
        }
        if askMode == .compare {
            return [
                "Compare how my episodes approach local AI vs. cloud subscriptions",
                "Where do different speakers agree or disagree on privacy & open-source tools?",
                "Synthesize the top trade-offs discussed across all \(loaded.count) saved episodes"
            ]
        }
        var prompts: [String] = []
        if let first = loaded.first {
            prompts.append("What are the key takeaways from \"\(Self.truncateAtWordBoundary(first.displayTitle, limit: 42))\"?")
        }
        if let kw = loaded.flatMap(\.notes.keywords).first {
            prompts.append("What do my episodes say about \(kw.term)?")
        } else {
            prompts.append("Compare the core themes across my podcast library")
        }
        prompts.append("Find the strongest quotes and timestamps across all \(loaded.count) episodes")
        return prompts
    }

    private static func truncateAtWordBoundary(_ text: String, limit: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        let prefix = String(trimmed.prefix(limit))
        if let lastSpace = prefix.lastIndex(of: " "), prefix.distance(from: prefix.startIndex, to: lastSpace) > limit / 2 {
            let cut = prefix[..<lastSpace].trimmingCharacters(in: CharacterSet(charactersIn: " —–-:,;"))
            return "\(cut)…"
        }
        return "\(prefix.trimmingCharacters(in: .whitespacesAndNewlines))…"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if fixedEpisode != nil {
                    Picker("Scope", selection: $selectedScope) {
                        Text("This Episode").tag(0)
                        Text("All Episodes (\(appState.allLoadedEpisodeDetails.count))").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                } else {
                    Picker("Answer Mode", selection: $askMode) {
                        ForEach(AskAIService.AskMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            if !hasLiveAI {
                                aiSetupNudgeBanner
                            }

                            if messages.isEmpty {
                                emptyStateCard
                            } else {
                                ForEach(messages) { msg in
                                    messageBubble(msg)
                                        .id(msg.id)
                                }
                            }

                            if isThinking {
                                HStack(spacing: 8) {
                                    ProgressView()
                                        .controlSize(.small)
                                    Text("Searching transcripts & grounding answer…")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                        }
                        .padding(16)
                        .padding(.bottom, 16)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onTapGesture {
                        isComposerFocused = false
                    }
                    .onChange(of: messages.count) { _, _ in
                        if let last = messages.last {
                            if reduceMotion {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            } else {
                                withAnimation(PodLocalMotion.scrollFollow) {
                                    proxy.scrollTo(last.id, anchor: .bottom)
                                }
                            }
                        }
                    }
                }

                Divider()

                composerBar
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .padding(.bottom, (!isComposerFocused && appState.player.currentTrack != nil && fixedEpisode == nil) ? 68 : 0)
                    .background(.bar)
            }
            .background(PodLocalTheme.canvasBackground)
            .navigationTitle(fixedEpisode == nil ? "Ask Library" : "Ask Episode")
            .navigationBarTitleDisplayMode(fixedEpisode == nil ? .large : .inline)
            .toolbar {
                if !messages.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Clear") {
                            if messages.count >= 2 {
                                PodLocalHaptics.warning()
                                showClearConfirm = true
                            } else {
                                messages.removeAll()
                            }
                        }
                    }
                }
                if fixedEpisode != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") {
                            isComposerFocused = false
                            dismiss()
                        }
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        isComposerFocused = false
                    }
                }
            }
            .confirmationDialog(
                "Clear Conversation?",
                isPresented: $showClearConfirm,
                titleVisibility: .visible
            ) {
                Button("Clear Chat", role: .destructive) {
                    messages.removeAll()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Removes the current Q&A thread from this screen. Your episodes and highlights stay safe.")
            }
            .onAppear {
                #if DEBUG
                if fixedEpisode == nil, appState.previewAskMode == "compare" {
                    askMode = .compare
                    appState.previewAskMode = nil
                    if messages.isEmpty {
                        question = "Compare how my episodes approach local AI vs. cloud subscriptions"
                        Task { await sendQuestion() }
                    }
                }
                #endif
            }
        }
    }

    private var aiSetupNudgeBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "key.fill")
                .foregroundStyle(PodLocalTheme.primary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Instant Offline Search Active")
                    .font(.caption.weight(.bold))
                Text("Add a free Google Gemini or Groq key in Settings for full AI answers.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button("Settings") {
                isComposerFocused = false
                appState.showNowPlayingSheet = false
                appState.selectedTab = 3
                if fixedEpisode != nil {
                    dismiss()
                }
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.bordered)
            .tint(PodLocalTheme.primary)
            .controlSize(.mini)
        }
        .padding(12)
        .background(PodLocalTheme.bilingualBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var emptyStateCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.title2)
                    .foregroundStyle(PodLocalTheme.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(fixedEpisode == nil ? "Ask Your Entire Podcast Library" : "Ask This Episode")
                        .font(.headline)
                    Text(activeModeSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Suggested Questions:")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                ForEach(starterPrompts, id: \.self) { prompt in
                    Button {
                        question = prompt
                        Task { await sendQuestion() }
                    } label: {
                        HStack {
                            Text(prompt)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption)
                                .foregroundStyle(PodLocalTheme.primary)
                        }
                        .padding(12)
                        .background(PodLocalTheme.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .podLocalPressable(scale: 0.98)
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground).opacity(0.6), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var activeModeSubtitle: String {
        _ = appState.settingsVersion
        if appState.serverConnected {
            return "Synced with your desktop library · Tap any timestamp to listen"
        }
        let store = SharedConfigStore.shared
        let preset = AIProviderPreset.preset(for: store.aiProviderID)
        if store.isProviderReady(preset.id) {
            return "Powered by \(preset.name) (\(preset.displayName(for: store.customModel(for: preset.id))))"
        }
        return "Instant offline timestamp search · No API key needed"
    }

    private func messageBubble(_ msg: AskChatMessage) -> some View {
        VStack(alignment: msg.isUser ? .trailing : .leading, spacing: 8) {
            if msg.isUser {
                HStack {
                    Spacer(minLength: 40)
                    Text(msg.text)
                        .font(.body)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(PodLocalTheme.primarySolid, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    if let mode = msg.modeLabel {
                        Text(mode)
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(PodLocalTheme.bilingualBackground, in: Capsule())
                            .foregroundStyle(PodLocalTheme.primary)
                    }

                    Text(msg.text)
                        .font(.body)
                        .lineSpacing(3)
                        .textSelection(.enabled)

                    if !msg.citations.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Grounded Timestamps")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)

                            ForEach(msg.citations.prefix(4)) { citation in
                                Button {
                                    isComposerFocused = false
                                    PodLocalHaptics.impact(.light)
                                    Task {
                                        await appState.jumpToCitation(citation)
                                        if fixedEpisode != nil {
                                            dismiss()
                                        }
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Image(systemName: "play.fill")
                                                .font(.system(size: 9))
                                                .foregroundStyle(PodLocalTheme.primary)
                                            Text(citation.time)
                                                .font(.caption.monospacedDigit().weight(.bold))
                                                .foregroundStyle(PodLocalTheme.primary)
                                            Text("· \(citation.speaker)")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.primary)
                                            Spacer()
                                        }
                                        if let epTitle = citation.episodeTitle, fixedEpisode == nil {
                                            Text(epTitle)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        Text(citation.snippet)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                    }
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if shouldShowResearchMemoExport(for: msg), let memoURL = researchMemoFileURL(for: msg) {
                        HStack {
                            Spacer()
                            ShareLink(item: memoURL) {
                                HStack(spacing: 4) {
                                    Image(systemName: "doc.text")
                                    Text("Export Research Memo (.md)")
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(PodLocalTheme.primary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(PodLocalTheme.bilingualBackground, in: Capsule())
                            }
                            .podLocalPressable(scale: 0.96)
                        }
                        .padding(.top, 2)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    private var composerBar: some View {
        HStack(spacing: 10) {
            TextField("Ask about this podcast…", text: $question, axis: .vertical)
                .focused($isComposerFocused)
                .lineLimit(1...4)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))

            Button {
                isComposerFocused = false
                Task { await sendQuestion() }
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(
                        question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isThinking
                            ? Color.secondary.opacity(0.4)
                            : PodLocalTheme.primary
                    )
            }
            .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isThinking)
            .podLocalPressable(scale: 0.92)
            .accessibilityLabel("Send Question")
        }
    }

    private func shouldShowResearchMemoExport(for msg: AskChatMessage) -> Bool {
        guard !msg.isUser else { return false }
        if askMode == .compare || (msg.modeLabel?.localizedCaseInsensitiveContains("Compare") == true) {
            return true
        }
        return msg.text.count >= 260 || msg.citations.count >= 2
    }

    private func researchMemoFileURL(for assistantMsg: AskChatMessage) -> URL? {
        guard !assistantMsg.isUser else { return nil }
        let userQuestion: String
        if let idx = messages.firstIndex(where: { $0.id == assistantMsg.id }), idx > 0, messages[idx - 1].isUser {
            userQuestion = messages[idx - 1].text
        } else {
            userQuestion = "Podcast Library Research"
        }
        let md = AskAIService.formatResearchMemoMarkdown(
            question: userQuestion,
            answer: assistantMsg.text,
            citations: assistantMsg.citations
        )
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("podlocal-research-memo-\(assistantMsg.id.uuidString.prefix(8)).md")
        try? md.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func sendQuestion() async {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isThinking else { return }

        question = ""
        messages.append(AskChatMessage(isUser: true, text: trimmed))
        isThinking = true

        let effectiveMode: AskAIService.AskMode = (fixedEpisode == nil) ? askMode : .quick
        let response = await AskAIService.ask(question: trimmed, scope: activeScope, mode: effectiveMode)
        isThinking = false

        let badge = [response.mode, response.provider]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")

        messages.append(
            AskChatMessage(
                isUser: false,
                text: response.answer,
                citations: response.citations,
                modeLabel: badge.isEmpty ? "Cited Answer" : badge
            )
        )
    }
}
