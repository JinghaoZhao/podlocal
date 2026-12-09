import SwiftUI

struct AskAIView: View {
    @Environment(AppState.self) private var appState
    let fixedEpisode: EpisodeDetail?

    @State private var selectedScope: Int = 0 // 0 = This Episode (if available), 1 = All Episodes
    @State private var question = ""
    @State private var messages: [AskChatMessage] = []
    @State private var isThinking = false

    private var activeScope: AskAIService.Scope {
        if let ep = fixedEpisode, selectedScope == 0 {
            return .episode(ep)
        }
        return .library(appState.allLoadedEpisodeDetails)
    }

    private var starterPrompts: [String] {
        if fixedEpisode != nil && selectedScope == 0 {
            return [
                "Summarize the top 3 insights in this episode",
                "Why is diarize-first better than transcribe-first?",
                "How does 75× real-time MLX work on Apple Silicon?"
            ]
        }
        return [
            "What do my episodes say about MLX quantization?",
            "Compare local-first audio workflows across episodes",
            "How does Obsidian export work without cloud SaaS?"
        ]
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
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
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
                    .onChange(of: messages.count) { _, _ in
                        if let last = messages.last {
                            withAnimation {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                    }
                }

                Divider()

                composerBar
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .padding(.bottom, appState.player.currentTrack != nil && fixedEpisode == nil ? 64 : 0)
                    .background(.bar)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(fixedEpisode == nil ? "Ask Library" : "Ask Episode")
            .navigationBarTitleDisplayMode(fixedEpisode == nil ? .large : .inline)
            .toolbar {
                if !messages.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Clear") {
                            messages.removeAll()
                        }
                    }
                }
            }
        }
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
                Text("Try asking:")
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
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground).opacity(0.6), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var activeModeSubtitle: String {
        if appState.serverConnected {
            return "Using your connected PodLocal server + clickable [MM:SS] citations"
        }
        let preset = AIProviderPreset.preset(for: SharedConfigStore.shared.aiProviderID)
        if !SharedConfigStore.shared.aiAPIKey(for: preset.id).isEmpty {
            return "Using BYO \(preset.name) (\(SharedConfigStore.shared.aiModel)) · Grounded RAG"
        }
        return "Offline instant BM25 citations active · Add free Gemini key in Settings for AI synthesis"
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
                        .background(PodLocalTheme.primary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
                                    Task {
                                        await appState.jumpToCitation(citation)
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
                .lineLimit(1...4)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))

            Button {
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
        }
    }

    private func sendQuestion() async {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isThinking else { return }

        question = ""
        messages.append(AskChatMessage(isUser: true, text: trimmed))
        isThinking = true

        let response = await AskAIService.ask(question: trimmed, scope: activeScope)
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
                modeLabel: badge.isEmpty ? "Cited RAG" : badge
            )
        )
    }
}
