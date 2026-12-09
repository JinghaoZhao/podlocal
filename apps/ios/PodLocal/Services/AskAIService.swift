import Foundation

/// 3-tier Ask AI engine:
/// 1. Connected self-hosted PodLocal server (`/api/ask` & `/api/episodes/<id>/ask`)
/// 2. Direct BYO AI (Gemini Free Tier / DeepSeek / OpenRouter / OpenAI / Anthropic) via iOS Keychain key
/// 3. Zero-config 100% offline BM25-style citation retrieval across transcripts & structured notes
enum AskAIService {
    enum Scope {
        case episode(EpisodeDetail)
        case library([EpisodeDetail])
    }

    static func ask(question: String, scope: Scope) async -> AskResponse {
        let cleaned = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            return AskResponse(answer: "Please enter a question.", citations: [], mode: "Offline")
        }

        // 1. Try connected PodLocal server first (skip if episode is bundled demo-only and not on server)
        if let client = PodLocalAPIClient.fromSharedConfig() {
            switch scope {
            case .episode(let ep) where !ep.isDemo:
                if let resp = try? await client.askEpisode(episodeID: ep.episodeID, question: cleaned) {
                    return AskResponse(
                        answer: resp.answer,
                        citations: resp.citations,
                        mode: resp.mode ?? "PodLocal Server",
                        provider: resp.provider ?? "Server"
                    )
                }
            case .library(let eps) where eps.contains(where: { !$0.isDemo }):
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
        let citations = retrieveTopPassages(question: cleaned, episodes: episodes, topK: 6)

        // 2. If user saved a BYO AI Key in Keychain, synthesize a crisp cited answer directly from iPhone!
        let cfg = SharedConfigStore.shared
        let preset = AIProviderPreset.preset(for: cfg.aiProviderID)
        let apiKey = cfg.aiAPIKey(for: preset.id)

        if !apiKey.isEmpty {
            do {
                let answer = try await callBYOLLM(
                    question: cleaned,
                    citations: citations,
                    episodes: episodes,
                    preset: preset,
                    baseURL: cfg.aiBaseURL,
                    model: cfg.aiModel,
                    apiKey: apiKey
                )
                return AskResponse(
                    answer: answer,
                    citations: citations,
                    mode: "BYO \(preset.name)",
                    provider: cfg.aiModel
                )
            } catch {
                let fallback = buildOfflineAnswer(question: cleaned, citations: citations, note: "(\(preset.name) request failed: \(error.localizedDescription) — showing offline cited passages)")
                return AskResponse(answer: fallback, citations: citations, mode: "Offline Cited")
            }
        }

        // 3. Offline Cited BM25 Fallback (zero API key, instant!)
        let offlineAnswer = buildOfflineAnswer(question: cleaned, citations: citations, note: nil)
        return AskResponse(answer: offlineAnswer, citations: citations, mode: "Offline Cited")
    }

    // MARK: - Local Multilingual BM25-Style Retriever

    private struct CandidatePassage {
        let citation: AskCitation
        let searchableText: String
    }

    private static func retrieveTopPassages(question: String, episodes: [EpisodeDetail], topK: Int) -> [AskCitation] {
        let queryTokens = tokenize(question)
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
                            speaker: hl.speaker ?? "Highlight",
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
                            start: qa.start ?? 0,
                            speaker: "Q&A",
                            snippet: "\(qa.question) — \(qa.answer)",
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
            // Mild boost for real timestamped transcript turns
            if item.citation.start > 0 {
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

        if unique.isEmpty {
            return Array(candidates.prefix(min(3, candidates.count)).map(\.citation))
        }
        return unique
    }

    private static func tokenize(_ text: String) -> [String] {
        let lower = text.lowercased()
        var tokens: [String] = []
        var currentASCII = ""

        for scalar in lower.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII {
                currentASCII.unicodeScalars.append(scalar)
            } else {
                if currentASCII.count >= 2 {
                    tokens.append(currentASCII)
                }
                currentASCII = ""
                // CJK bigrams / unigrams for Chinese, Japanese, Korean search
                if (0x4E00...0x9FFF).contains(scalar.value)
                    || (0x3040...0x30FF).contains(scalar.value)
                    || (0xAC00...0xD7AF).contains(scalar.value) {
                    tokens.append(String(scalar))
                }
            }
        }
        if currentASCII.count >= 2 {
            tokens.append(currentASCII)
        }
        return tokens
    }

    private static func buildOfflineAnswer(question: String, citations: [AskCitation], note: String?) -> String {
        guard !citations.isEmpty else {
            return "No matching passages found yet. Try adding more episodes or connecting your PodLocal server in Settings."
        }
        var lines: [String] = []
        if let note {
            lines.append(note)
        }
        lines.append("Top grounded moments matching \"\(question)\":")
        for c in citations.prefix(3) {
            let epPrefix = c.episodeTitle.map { "\($0) · " } ?? ""
            lines.append("• [\(epPrefix)\(c.time)] \(c.speaker): \(String(c.snippet.prefix(200)))")
        }
        lines.append("\nTap any [MM:SS] citation below to jump directly to that moment, or add a free Gemini API key in Settings for full AI synthesis.")
        return lines.joined(separator: "\n")
    }

    // MARK: - Direct BYO AI Calls (OpenAI-Compatible & Anthropic)

    private static func callBYOLLM(
        question: String,
        citations: [AskCitation],
        episodes: [EpisodeDetail],
        preset: AIProviderPreset,
        baseURL: String,
        model: String,
        apiKey: String
    ) async throws -> String {
        let contextLines = citations.enumerated().map { idx, c in
            let epTag = c.episodeTitle ?? "Episode"
            return "[\(idx + 1)] (\(epTag) @ \(c.time), \(c.speaker)): \(c.snippet)"
        }.joined(separator: "\n")

        let epSummaries = episodes.prefix(3).compactMap { ep -> String? in
            guard let sum = ep.notes.summary?.text, !sum.isEmpty else { return nil }
            return "Episode \"\(ep.displayTitle)\": \(String(sum.prefix(500)))"
        }.joined(separator: "\n")

        let systemPrompt = "You are PodLocal AI, a concise podcast research assistant. Answer the user's question grounded strictly in the provided podcast excerpts. Cite timestamps like [MM:SS] inline. Respond in the same language as the user's question."
        let userPrompt = """
        Context Summaries:
        \(epSummaries)

        Relevant Timestamped Excerpts:
        \(contextLines)

        Question: \(question)
        """

        let cleanBase = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        switch preset.apiStyle {
        case .openAICompatible:
            guard let url = URL(string: "\(cleanBase)/chat/completions") else {
                throw PodLocalAPIError.invalidURL(cleanBase)
            }
            var req = URLRequest(url: url, timeoutInterval: 40)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            let body: [String: Any] = [
                "model": model,
                "temperature": 0.2,
                "messages": [
                    ["role": "system", "content": systemPrompt],
                    ["role": "user", "content": userPrompt]
                ]
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                let errText = String(data: data, encoding: .utf8)?.prefix(180) ?? "HTTP \(http.statusCode)"
                throw PodLocalAPIError.httpError(http.statusCode, String(errText))
            }
            let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            if let choices = obj?["choices"] as? [[String: Any]],
               let message = choices.first?["message"] as? [String: Any],
               let content = message["content"] as? String {
                return content.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            throw PodLocalAPIError.decodingError("Missing choices[0].message.content")

        case .anthropic:
            guard let url = URL(string: "\(cleanBase)/messages") else {
                throw PodLocalAPIError.invalidURL(cleanBase)
            }
            var req = URLRequest(url: url, timeoutInterval: 40)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            let body: [String: Any] = [
                "model": model,
                "max_tokens": 1024,
                "system": systemPrompt,
                "messages": [
                    ["role": "user", "content": userPrompt]
                ]
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                let errText = String(data: data, encoding: .utf8)?.prefix(180) ?? "HTTP \(http.statusCode)"
                throw PodLocalAPIError.httpError(http.statusCode, String(errText))
            }
            let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            if let blocks = obj?["content"] as? [[String: Any]],
               let text = blocks.first?["text"] as? String {
                return text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            throw PodLocalAPIError.decodingError("Missing content[0].text")
        }
    }
}
