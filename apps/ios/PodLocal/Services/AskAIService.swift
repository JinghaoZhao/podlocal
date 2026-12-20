import Foundation

/// 3-tier Ask AI engine:
/// 1. Connected self-hosted PodLocal server (`/api/ask` & `/api/episodes/<id>/ask`)
/// 2. Direct BYO AI (Gemini Free Tier / Groq / DeepSeek / OpenRouter / OpenAI / xAI / Mistral / Ollama)
/// 3. Zero-config 100% offline BM25-style citation retrieval across transcripts & structured notes
enum AskAIService {
    enum Scope {
        case episode(EpisodeDetail)
        case library([EpisodeDetail])
    }

    enum AskMode: String, CaseIterable, Identifiable {
        case quick = "Quick Answer"
        case compare = "Compare & Debate"

        var id: String { rawValue }
    }

    static func ask(question: String, scope: Scope, mode: AskMode = .quick) async -> AskResponse {
        let cleaned = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            return AskResponse(answer: "Please enter a question.", citations: [], mode: "Offline")
        }

        // 1. Try connected PodLocal server first for server-synced episodes
        if let client = PodLocalAPIClient.fromSharedConfig() {
            switch scope {
            case .episode(let ep) where !ep.isDemo && !ep.episodeID.hasPrefix("rss-") && !ep.episodeID.hasPrefix("url-"):
                if let resp = try? await client.askEpisode(episodeID: ep.episodeID, question: cleaned) {
                    return AskResponse(
                        answer: resp.answer,
                        citations: resp.citations,
                        mode: resp.mode ?? "PodLocal Server",
                        provider: resp.provider ?? "Server"
                    )
                }
            case .library(let eps) where eps.contains(where: { !$0.isDemo && !$0.episodeID.hasPrefix("rss-") && !$0.episodeID.hasPrefix("url-") }):
                if let resp = try? await client.askLibrary(question: cleaned) {
                    return AskResponse(
                        answer: resp.answer,
                        citations: resp.citations,
                        mode: resp.mode ?? "PodLocal Server",
                        provider: resp.provider ?? "Server"
                    )
                }
            default:
                break
            }
        }

        // Retrieve top grounded passages locally (always fast, 100% offline!)
        let episodes: [EpisodeDetail]
        switch scope {
        case .episode(let ep): episodes = [ep]
        case .library(let list): episodes = list
        }
        let topK = mode == .compare ? 10 : 6
        let citations = retrieveTopPassages(question: cleaned, episodes: episodes, topK: topK)

        // 2. Direct AI (supports per-provider custom Base URL & Model + keyless Ollama/local endpoints!)
        let cfg = SharedConfigStore.shared
        let preset = AIProviderPreset.preset(for: cfg.aiProviderID)
        let baseURL = cfg.customBaseURL(for: preset.id)
        let model = cfg.customModel(for: preset.id)
        let apiKey = cfg.aiAPIKey(for: preset.id)

        let canCallProvider = !baseURL.isEmpty && (!preset.requiresAPIKey || !apiKey.isEmpty)
        if canCallProvider {
            do {
                let answer = try await callBYOLLM(
                    question: cleaned,
                    citations: citations,
                    episodes: episodes,
                    mode: mode,
                    preset: preset,
                    baseURL: baseURL,
                    model: model,
                    apiKey: apiKey
                )
                return AskResponse(
                    answer: answer,
                    citations: citations,
                    mode: mode == .compare ? "Compare & Debate · \(preset.name)" : preset.name,
                    provider: preset.displayName(for: model)
                )
            } catch {
                let fallback = buildOfflineAnswer(
                    question: cleaned,
                    citations: citations,
                    mode: mode,
                    note: "(\(preset.name) couldn't respond right now: \(error.localizedDescription) — showing matching moments from your library)"
                )
                return AskResponse(answer: fallback, citations: citations, mode: mode == .compare ? "Compare & Debate" : "Instant Search")
            }
        }

        // 3. Offline Instant Passage Search (zero API key, instant!)
        let offlineAnswer = buildOfflineAnswer(question: cleaned, citations: citations, mode: mode, note: nil)
        return AskResponse(answer: offlineAnswer, citations: citations, mode: mode == .compare ? "Compare & Debate" : "Instant Search")
    }

    static func formatResearchMemoMarkdown(question: String, answer: String, citations: [AskCitation]) -> String {
        var lines: [String] = [
            "# Podcast Research Memo",
            "",
            "**Question:** \(question)",
            "",
            answer,
            ""
        ]
        if !citations.isEmpty {
            lines.append("## Timestamped Citations")
            for c in citations {
                let ep = c.episodeTitle.map { "\($0) · " } ?? ""
                lines.append("- **[\(ep)\(c.time)] \(c.speaker)**: \(c.snippet)")
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Local Multilingual BM25-Style Retriever

    private struct CandidatePassage {
        let citation: AskCitation
        let searchableText: String
    }

    private static func retrieveTopPassages(question: String, episodes: [EpisodeDetail], topK: Int) -> [AskCitation] {
        let stopWords: Set<String> = ["the", "of", "to", "in", "at", "and", "or", "is", "this", "that",
                                      "are", "was", "do", "did", "for", "what", "how", "does", "about", "it"]
        let queryTokens = Set(tokenize(question)).subtracting(stopWords)
        guard !queryTokens.isEmpty else { return [] }
        var candidates: [CandidatePassage] = []

        for ep in episodes {
            let epTitle = ep.displayTitle

            for turn in ep.allTurns {
                let combined = "\(turn.speaker) \(turn.text) \(turn.translation ?? "")"
                candidates.append(
                    CandidatePassage(
                        citation: AskCitation(
                            time: turn.time,
                            start: turn.start,
                            speaker: turn.speaker,
                            snippet: turn.text,
                            episodeID: ep.episodeID,
                            episodeTitle: epTitle
                        ),
                        searchableText: combined
                    )
                )
            }

            for hl in ep.notes.highlights {
                let combined = "\(hl.speaker ?? "") \(hl.text) \(hl.translation ?? "")"
                candidates.append(
                    CandidatePassage(
                        citation: AskCitation(
                            time: hl.time ?? TimeFormatting.formatSeconds(hl.start ?? 0),
                            start: hl.start ?? TimeFormatting.parseTimestamp(hl.time ?? "00:00"),
                            speaker: hl.speaker ?? (hl.isUserClip == true ? "My Clip" : "Highlight"),
                            snippet: hl.text,
                            episodeID: ep.episodeID,
                            episodeTitle: epTitle
                        ),
                        searchableText: combined
                    )
                )
            }

            for qa in ep.notes.qas {
                let combined = "\(qa.question) \(qa.questionZh ?? "") \(qa.answer) \(qa.answerZh ?? "")"
                candidates.append(
                    CandidatePassage(
                        citation: AskCitation(
                            time: qa.timestamp ?? "00:00",
                            start: qa.start ?? TimeFormatting.parseTimestamp(qa.timestamp ?? "00:00"),
                            speaker: "Q&A",
                            snippet: "\(qa.question) — \(qa.answer)",
                            episodeID: ep.episodeID,
                            episodeTitle: epTitle
                        ),
                        searchableText: combined
                    )
                )
            }

            for tk in ep.notes.takeaways {
                let combined = "\(tk.text) \(tk.translation ?? "")"
                candidates.append(
                    CandidatePassage(
                        citation: AskCitation(
                            time: "00:00",
                            start: 0,
                            speaker: "Takeaway",
                            snippet: tk.text,
                            episodeID: ep.episodeID,
                            episodeTitle: epTitle
                        ),
                        searchableText: combined
                    )
                )
            }

            if let sum = ep.notes.summary, !sum.text.isEmpty {
                candidates.append(
                    CandidatePassage(
                        citation: AskCitation(
                            time: "00:00",
                            start: 0,
                            speaker: "Summary",
                            snippet: sum.text,
                            episodeID: ep.episodeID,
                            episodeTitle: epTitle
                        ),
                        searchableText: "\(epTitle) \(sum.text) \(sum.translation ?? "")"
                    )
                )
            }
        }

        let scored: [(Double, AskCitation)] = candidates.map { item in
            let docTokens = tokenize(item.searchableText)
            let docSet = Set(docTokens)
            var score = 0.0
            for qt in queryTokens {
                if docSet.contains(qt) {
                    score += qt.count >= 4 ? 3.0 : 1.5
                } else if item.searchableText.localizedCaseInsensitiveContains(qt) {
                    score += 1.0
                }
            }
            if score > 0 && item.searchableText.localizedCaseInsensitiveContains(question) { score += 8 }
            if score > 0 && item.citation.start > 0 {
                score += 0.25
            }
            return (score, item.citation)
        }

        let sorted = scored
            .sorted { $0.0 > $1.0 }
            .filter { $0.0 > 0.3 }

        var unique: [AskCitation] = []
        var seen = Set<String>()
        for (_, citation) in sorted {
            let key = "\(citation.episodeID ?? "")|\(citation.time)|\(citation.snippet.prefix(36))"
            if seen.insert(key).inserted {
                unique.append(citation)
                if unique.count >= topK { break }
            }
        }

        return unique
    }

    private static func tokenize(_ text: String) -> [String] {
        let lower = text.lowercased()
        var tokens: [String] = []
        var currentASCII = ""
        var previousCJK: String?

        for scalar in lower.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII {
                previousCJK = nil
                currentASCII.unicodeScalars.append(scalar)
            } else {
                if currentASCII.count >= 2 {
                    tokens.append(currentASCII)
                }
                currentASCII = ""
                if (0x4E00...0x9FFF).contains(scalar.value)
                    || (0x3040...0x30FF).contains(scalar.value)
                    || (0xAC00...0xD7AF).contains(scalar.value) {
                    let next = String(scalar)
                    if let previousCJK { tokens.append(previousCJK + next) }
                    previousCJK = next
                } else {
                    previousCJK = nil
                }
            }
        }
        if currentASCII.count >= 2 {
            tokens.append(currentASCII)
        }
        if tokens.isEmpty, let previousCJK { return [previousCJK] }
        return tokens
    }

    private static func buildOfflineAnswer(question: String, citations: [AskCitation], mode: AskMode, note: String?) -> String {
        guard !citations.isEmpty else {
            return "No matching passages. Try another keyword or check whether the episode has a transcript."
        }
        var lines: [String] = []
        if let note {
            lines.append(note)
        }
        if mode == .compare {
            let grouped = Dictionary(grouping: citations, by: { $0.episodeTitle ?? "Episode" })
            lines.append("## Consensus & Common Ground")
            lines.append("Found \(citations.count) matching moments across \(grouped.count) episode\(grouped.count == 1 ? "" : "s") for \"\(question)\".")
            lines.append("")
            lines.append("## Perspectives by Episode")
            for (epTitle, list) in grouped.sorted(by: { $0.key < $1.key }) {
                lines.append("• **\(epTitle)**:")
                for c in list.prefix(2) {
                    lines.append("  – [\(c.time)] \(c.speaker): \(String(c.snippet.prefix(160)))")
                }
            }
            lines.append("\nAdd a free Gemini or Groq key in Settings for full AI synthesis of agreements and contradictions.")
            return lines.joined(separator: "\n")
        }
        lines.append("Top matching moments for \"\(question)\":")
        for c in citations.prefix(3) {
            let epPrefix = c.episodeTitle.map { "\($0) · " } ?? ""
            lines.append("• [\(epPrefix)\(c.time)] \(c.speaker): \(String(c.snippet.prefix(200)))")
        }
        lines.append("\nTap any timestamp below to jump right to that moment, or add a free Gemini or Groq key in Settings for full AI answers.")
        return lines.joined(separator: "\n")
    }

    // MARK: - Direct AI Calls (Delegated to AISynthesisService)

    private static func callBYOLLM(
        question: String,
        citations: [AskCitation],
        episodes: [EpisodeDetail],
        mode: AskMode,
        preset: AIProviderPreset,
        baseURL: String,
        model: String,
        apiKey: String
    ) async throws -> String {
        let contextLines = citations.enumerated().map { idx, c in
            let epTag = c.episodeTitle ?? "Episode"
            return "[\(idx + 1)] (\(epTag) @ \(c.time), \(c.speaker)): \(c.snippet)"
        }.joined(separator: "\n")

        let epSummaries = episodes.prefix(4).compactMap { ep -> String? in
            guard let sum = ep.notes.summary?.text, !sum.isEmpty else { return nil }
            return "Episode \"\(ep.displayTitle)\": \(String(sum.prefix(450)))"
        }.joined(separator: "\n")

        let systemPrompt: String
        if mode == .compare {
            systemPrompt = """
            You are PodLocal Research Editor. Compare perspectives across the provided podcast excerpts and structure your response cleanly into:
            ## Consensus
            (Where guests/episodes agree)
            ## Divergent Views & Trade-offs
            (Where speakers disagree, emphasize different trade-offs, or offer contrasting advice)
            ## Key Takeaways
            (Actionable synthesis)
            Cite exact [Show/Episode · MM:SS] timestamps inline. Respond in the same language as the user's question.
            """
        } else {
            systemPrompt = "You are PodLocal AI, a concise podcast research assistant. Answer the user's question grounded strictly in the provided podcast excerpts. Cite timestamps like [MM:SS] inline. Respond in the same language as the user's question."
        }
        let userPrompt = """
        Context Summaries:
        \(epSummaries)

        Relevant Timestamped Excerpts:
        \(contextLines)

        Question: \(question)
        """

        return try await AISynthesisService.callChatCompletion(
            preset: preset,
            baseURL: baseURL,
            model: model,
            apiKey: apiKey,
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            maxTokens: 1024
        )
    }
}
