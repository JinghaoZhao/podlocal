import Foundation

/// Live AI connection tester + standalone on-iPhone Podwise 7-section note synthesis
/// (plus optional Groq Free / OpenAI Whisper audio transcription).
enum AISynthesisService {
    struct ConnectionTestResult: Sendable {
        let ok: Bool
        let latencyMs: Int
        let message: String
    }

    enum SynthesisError: LocalizedError {
        case missingConfiguration(String)
        case invalidEndpoint(String)
        case httpFailure(Int, String)
        case invalidJSON(String)

        var errorDescription: String? {
            switch self {
            case .missingConfiguration(let msg): return msg
            case .invalidEndpoint(let url): return "Invalid API Base URL: \(url)"
            case .httpFailure(_, let detail): return detail
            case .invalidJSON(let detail): return "Could not parse AI notes JSON: \(detail)"
            }
        }
    }

    // MARK: - 1. Live AI Connection Probe

    static func testConnection(
        preset: AIProviderPreset,
        baseURL: String,
        model: String,
        apiKey: String
    ) async -> ConnectionTestResult {
        let cleanedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if preset.requiresAPIKey && cleanedKey.isEmpty {
            return ConnectionTestResult(ok: false, latencyMs: 0, message: "Paste your \(preset.name) API key first.")
        }

        let started = Date()
        do {
            let reply = try await callChatCompletion(
                preset: preset,
                baseURL: baseURL,
                model: model,
                apiKey: cleanedKey,
                systemPrompt: "Reply with exactly: OK",
                userPrompt: "Ping",
                maxTokens: 16
            )
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            let preview = reply.trimmingCharacters(in: .whitespacesAndNewlines)
            return ConnectionTestResult(
                ok: true,
                latencyMs: ms,
                message: "Connected to \(preset.name) (\(model)) in \(ms)ms · \(preview.prefix(24))"
            )
        } catch {
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            return ConnectionTestResult(ok: false, latencyMs: ms, message: error.localizedDescription)
        }
    }

    // MARK: - 1b. Live /models Fetch & Merge with Curated Catalog

    static func fetchAvailableModels(
        preset: AIProviderPreset,
        baseURL: String,
        apiKey: String
    ) async throws -> [AIModelOption] {
        let cleanedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if preset.requiresAPIKey && cleanedKey.isEmpty {
            throw SynthesisError.missingConfiguration("Paste your \(preset.name) API key first to fetch live models.")
        }

        let cleanBase = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(cleanBase)/models") else {
            throw SynthesisError.invalidEndpoint(cleanBase)
        }

        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        switch preset.apiStyle {
        case .openAICompatible:
            if !cleanedKey.isEmpty {
                req.setValue("Bearer \(cleanedKey)", forHTTPHeaderField: "Authorization")
            }
        case .anthropic:
            req.setValue(cleanedKey, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw SynthesisError.missingConfiguration(
                friendlyNetworkError(error, providerName: preset.name, baseURL: cleanBase)
            )
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw SynthesisError.httpFailure(
                http.statusCode,
                friendlyHTTPError(statusCode: http.statusCode, data: data, providerName: preset.name, model: "")
            )
        }

        let rawObj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let rawList: [[String: Any]] = (rawObj?["data"] as? [[String: Any]])
            ?? (rawObj?["models"] as? [[String: Any]])
            ?? []

        let curatedByID = Dictionary(uniqueKeysWithValues: preset.models.map { ($0.id, $0) })
        let excludedSubstrings = [
            "embedding", "embed", "whisper", "tts", "dall-e", "imagen",
            "image", "moderation", "realtime", "transcribe", "rerank", "bge-",
            "veo-", "audio-preview", "sora", "flux", "stable-diffusion",
            ":batch", ":nitro", ":floor"
        ]

        var fetchedIDs: [(id: String, displayName: String?)] = []
        var seen = Set<String>()

        for entry in rawList {
            var rawID = (entry["id"] as? String) ?? (entry["name"] as? String) ?? ""
            rawID = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            if rawID.hasPrefix("models/") {
                rawID = String(rawID.dropFirst("models/".count))
            }
            guard !rawID.isEmpty else { continue }
            let lower = rawID.lowercased()
            if excludedSubstrings.contains(where: { lower.contains($0) }) {
                continue
            }
            if seen.insert(rawID).inserted {
                let display = (entry["display_name"] as? String) ?? (entry["name"] as? String)
                fetchedIDs.append((rawID, display))
            }
        }

        // Preserve curated recommended models first (when available or curated), then live-discovered models
        var result: [AIModelOption] = []
        var addedIDs = Set<String>()

        let fetchedSet = Set(fetchedIDs.map(\.id))
        for curated in preset.models {
            if fetchedSet.isEmpty || fetchedSet.contains(curated.id) || curated.isRecommended {
                result.append(curated)
                addedIDs.insert(curated.id)
            }
        }

        let extraLive = fetchedIDs
            .filter { !addedIDs.contains($0.id) }
            .sorted { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending }
            .prefix(40)

        for item in extraLive {
            if let curated = curatedByID[item.id] {
                result.append(curated)
            } else {
                let niceName: String
                if let disp = item.displayName, !disp.isEmpty, disp != item.id, !disp.hasPrefix("models/") {
                    niceName = disp
                } else {
                    niceName = item.id
                }
                result.append(
                    AIModelOption(
                        id: item.id,
                        name: niceName,
                        detail: "Live model from \(preset.name)",
                        badge: "Live",
                        isRecommended: false
                    )
                )
            }
        }

        return result.isEmpty ? preset.models : result
    }

    // MARK: - 2. Standalone On-iPhone Podwise 7-Section Note Synthesis

    static func synthesizePodwiseNotes(
        for episode: EpisodeDetail,
        shownotesText: String?,
        localAudioFileURL: URL? = nil,
        progressHandler: @escaping @Sendable (String) -> Void
    ) async throws -> EpisodeNotes {
        let cfg = SharedConfigStore.shared
        let preset = AIProviderPreset.preset(for: cfg.aiProviderID)
        let baseURL = cfg.customBaseURL(for: preset.id)
        let model = cfg.customModel(for: preset.id)
        let apiKey = cfg.aiAPIKey(for: preset.id)

        if preset.requiresAPIKey && apiKey.isEmpty {
            throw SynthesisError.missingConfiguration("Add a free Gemini or Groq API key in Settings → AI Providers to generate notes on iPhone.")
        }

        // Gather existing transcript OR optionally transcribe via Groq/OpenAI ASR if audio <= 24 MB
        var transcriptSegments: [TranscriptTurn] = episode.allTurns
        var synthesisSource: String = transcriptSegments.isEmpty ? "shownotes_only" : "existing_transcript"

        if transcriptSegments.isEmpty,
           let whisperCreds = resolveWhisperCredentials(cfg: cfg) {
            let audioSourceURL: URL? = localAudioFileURL ?? episode.audioURL.flatMap { URL(string: $0) }
            if let audioURL = audioSourceURL {
                progressHandler("Transcribing audio via \(whisperCreds.preset.name)…")
                if let transcribed = try? await transcribeViaWhisper(
                    audioURL: audioURL,
                    preset: whisperCreds.preset,
                    apiKey: whisperCreds.apiKey
                ), !transcribed.isEmpty {
                    transcriptSegments = transcribed
                    synthesisSource = "whisper_transcript"
                }
            }
        }

        let targetLang = cfg.targetLanguage
        let wantBilingual = targetLang != "none"
        let targetLangLabel = TargetLanguageOption.all.first(where: { $0.code == targetLang })?.label ?? targetLang

        progressHandler("Synthesizing Podwise notes with \(preset.name)…")

        let sourceMaterial: String
        if !transcriptSegments.isEmpty {
            sourceMaterial = transcriptSegments.prefix(120).map { t in
                "[\(t.time)] \(t.speaker): \(t.text)"
            }.joined(separator: "\n")
        } else {
            let fallbackNotes = [
                shownotesText,
                episode.metadata.podcast?.description,
                episode.notes.summary?.text
            ]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")

            sourceMaterial = fallbackNotes.isEmpty
                ? "Podcast: \(episode.podcastTitle)\nEpisode Title: \(episode.displayTitle)"
                : "Podcast: \(episode.podcastTitle)\nEpisode Title: \(episode.displayTitle)\n\nEpisode Description & Shownotes:\n\(String(fallbackNotes.prefix(12000)))"
        }

        let bilingualRule = wantBilingual
            ? "Include natural \(targetLangLabel) translations in every `translation`, `question_zh`, `answer_zh`, `term_zh`, `description_zh`, and `title_zh` field."
            : "Leave all `translation` and `*_zh` fields as null."

        let systemPrompt = """
        You are PodLocal, an expert podcast intelligence editor replicating Podwise's structured notes.
        Return ONLY valid raw JSON (no markdown fences, no commentary) matching this exact schema:
        {
          "is_bilingual": \(wantBilingual ? "true" : "false"),
          "target_language": "\(targetLang)",
          "speakers": ["Host", "Guest"],
          "summary": { "text": "Concise 3-4 sentence executive summary", "translation": null },
          "takeaways": [
            { "text": "Actionable insight 1", "translation": null }
          ],
          "qas": [
            { "question": "Key question discussed", "question_zh": null, "answer": "Grounded concise answer", "answer_zh": null, "timestamp": "00:00", "start": 0 }
          ],
          "keywords": [
            { "term": "Concept or entity", "term_zh": null, "description": "Clear 1-sentence explanation", "description_zh": null, "category": "Concept" }
          ],
          "highlights": [
            { "time": "00:00", "start": 0, "speaker": "Speaker", "text": "Memorable core quote or thesis", "translation": null }
          ],
          "mindmap": [
            {
              "title": "Part 1: Core Theme",
              "title_zh": null,
              "chapters": [
                {
                  "title": "Topic 1",
                  "title_zh": null,
                  "bullets": [{ "text": "Key point", "translation": null }]
                }
              ]
            }
          ],
          "chapters": [
            { "title": "Chapter Title", "title_zh": null, "time": "00:00", "start": 0, "summary": "1-sentence chapter recap", "summary_zh": null }
          ],
          "sponsor_segments": [
            { "start": 0, "end": 0, "label": "Sponsor Name" }
          ],
          "resources": [
            { "title": "Book, Paper, or Tool Name", "category": "book", "context": "Why it was mentioned", "time": "00:00", "start": 0, "url": null }
          ]
        }
        Requirements:
        - Produce 4-6 crisp takeaways, 3-5 Q&As, 5-8 glossary keywords, 3-5 highlights, 2-3 mindmap parts, and 3-6 logical chapters.
        - Extract any clearly mentioned books, research papers, software tools, or notable websites into `resources` (category: "book", "paper", "tool", "person", or "link"). Leave `[]` if none.
        - Extract any clear ad reads / sponsor reads with start/end seconds into `sponsor_segments`. Leave `[]` if none.
        - \(bilingualRule)
        - Stay strictly faithful to the provided material; do not invent facts.
        """

        let rawReply = try await callChatCompletion(
            preset: preset,
            baseURL: baseURL,
            model: model,
            apiKey: apiKey,
            systemPrompt: systemPrompt,
            userPrompt: sourceMaterial,
            maxTokens: 4096
        )

        let jsonString = extractJSONObject(from: rawReply)
        guard let data = jsonString.data(using: .utf8) else {
            throw SynthesisError.invalidJSON("Empty response")
        }

        let decoded: EpisodeNotes
        do {
            decoded = try JSONDecoder().decode(EpisodeNotes.self, from: data)
        } catch {
            throw SynthesisError.invalidJSON(error.localizedDescription)
        }

        // Attach real Whisper/existing transcript turns onto the generated chapters so synced playback works!
        let mergedChapters = attachTurns(transcriptSegments, to: decoded.chapters, fallbackText: shownotesText)
        return EpisodeNotes(
            isBilingual: wantBilingual || decoded.hasAnyTranslation,
            targetLanguage: targetLang,
            speakers: decoded.speakers.isEmpty ? ["Host"] : decoded.speakers,
            summary: decoded.summary,
            takeaways: decoded.takeaways,
            qas: decoded.qas,
            keywords: decoded.keywords,
            highlights: decoded.highlights,
            mindmap: decoded.mindmap,
            chapters: mergedChapters,
            sponsorSegments: decoded.sponsorSegments.filter { $0.end > $0.start + 3 },
            resources: decoded.resources,
            synthesisSource: synthesisSource
        )
    }

    // MARK: - 2b. Morning Briefing Cross-Subscription Daily Digest

    static func generateMorningBriefing(
        libraryEpisodes: [EpisodeDetail],
        inboxEpisodes: [RSSEpisode]
    ) async -> MorningBriefingDigest {
        // Build compact source pool across latest inbox + library
        var pool: [(id: String, title: String, show: String, summary: String, dur: String?, isInbox: Bool, audio: String?)] = []
        for ep in inboxEpisodes.prefix(8) {
            pool.append((ep.id, ep.title, ep.showTitle, ep.summary, ep.durationFormatted, true, ep.audioURL))
        }
        for detail in libraryEpisodes.prefix(6) {
            let sum = detail.notes.summary?.text ?? detail.metadata.podcast?.description ?? ""
            pool.append((detail.episodeID, detail.displayTitle, detail.podcastTitle, String(sum.prefix(320)), detail.durationFormatted, false, detail.audioURL))
        }

        guard !pool.isEmpty else {
            return MorningBriefingDigest(
                headline: "Your Morning Briefing is Ready to Personalize",
                mustListen: [],
                crossShowThemes: ["Subscribe to shows in Discover to receive daily cross-show briefings."],
                skipOrSkim: []
            )
        }

        let cfg = SharedConfigStore.shared
        let preset = AIProviderPreset.preset(for: cfg.aiProviderID)
        let baseURL = cfg.customBaseURL(for: preset.id)
        let model = cfg.customModel(for: preset.id)
        let apiKey = cfg.aiAPIKey(for: preset.id)

        if !baseURL.isEmpty && (!preset.requiresAPIKey || !apiKey.isEmpty) {
            let listing = pool.enumerated().map { idx, item in
                "[\(idx)] ID=\(item.id) | Show=\(item.show) | Title=\(item.title) | Dur=\(item.dur ?? "N/A") | Summary=\(item.summary)"
            }.joined(separator: "\n")

            let sys = """
            You are a sharp podcast editor creating a 3-minute Morning Briefing across the user's podcasts.
            Return ONLY raw JSON:
            {
              "headline": "Punchy 1-sentence theme for today's queue",
              "must_listen": [
                { "index": 0, "reason": "1-sentence high-signal reason to listen" }
              ],
              "cross_show_themes": ["Theme connecting multiple shows"],
              "skip_or_skim": [
                { "index": 1, "reason": "1-sentence takeaway so the user can safely skip or skim" }
              ]
            }
            Pick up to 3 must_listen items, 2-4 cross_show_themes, and up to 3 skip_or_skim items.
            """

            if let reply = try? await callChatCompletion(
                preset: preset,
                baseURL: baseURL,
                model: model,
                apiKey: apiKey,
                systemPrompt: sys,
                userPrompt: listing,
                maxTokens: 1200
            ) {
                let jsonStr = extractJSONObject(from: reply)
                if let data = jsonStr.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    let headline = (obj["headline"] as? String) ?? "Today's Podcast Briefing"
                    let themes = (obj["cross_show_themes"] as? [String]) ?? []

                    func parsePicks(_ raw: Any?) -> [BriefingPick] {
                        guard let arr = raw as? [[String: Any]] else { return [] }
                        return arr.compactMap { row in
                            guard let idx = row["index"] as? Int, idx >= 0, idx < pool.count else { return nil }
                            let item = pool[idx]
                            let reason = (row["reason"] as? String) ?? item.summary
                            return BriefingPick(
                                episodeID: item.id,
                                title: item.title,
                                podcastTitle: item.show,
                                reason: reason,
                                durationFormatted: item.dur,
                                isRSSInbox: item.isInbox,
                                audioURL: item.audio
                            )
                        }
                    }

                    let must = parsePicks(obj["must_listen"])
                    let skim = parsePicks(obj["skip_or_skim"])
                    if !must.isEmpty || !skim.isEmpty {
                        return MorningBriefingDigest(
                            headline: headline,
                            mustListen: must,
                            crossShowThemes: themes,
                            skipOrSkim: skim
                        )
                    }
                }
            }
        }

        // Instant zero-key offline briefing fallback
        let topPicks = pool.prefix(3).map { item in
            BriefingPick(
                episodeID: item.id,
                title: item.title,
                podcastTitle: item.show,
                reason: item.summary.isEmpty ? "Fresh episode ready in your library." : String(item.summary.prefix(150)),
                durationFormatted: item.dur,
                isRSSInbox: item.isInbox,
                audioURL: item.audio
            )
        }
        let skimPicks = pool.dropFirst(3).prefix(3).map { item in
            BriefingPick(
                episodeID: item.id,
                title: item.title,
                podcastTitle: item.show,
                reason: item.summary.isEmpty ? "Queue for later or skim the AI notes." : String(item.summary.prefix(130)),
                durationFormatted: item.dur,
                isRSSInbox: item.isInbox,
                audioURL: item.audio
            )
        }
        let uniqueShows = Array(Set(pool.map(\.show))).prefix(3)
        let themes = [
            "Covering \(pool.count) recent episodes across \(uniqueShows.joined(separator: ", "))",
            "Connect a free Gemini or Groq key in Settings to synthesize AI cross-show trends."
        ]

        return MorningBriefingDigest(
            headline: "Today's \(pool.count)-Episode Briefing",
            mustListen: Array(topPicks),
            crossShowThemes: themes,
            skipOrSkim: Array(skimPicks)
        )
    }

    // MARK: - 3. Optional Whisper Transcription via Groq Free / OpenAI

    private static func resolveWhisperCredentials(cfg: SharedConfigStore) -> (preset: AIProviderPreset, apiKey: String)? {
        // Prefer active provider if it supports Whisper; otherwise check Groq (free!) then OpenAI
        let orderedIDs = [cfg.aiProviderID, "groq", "openai"]
        for id in orderedIDs {
            let preset = AIProviderPreset.preset(for: id)
            if preset.supportsWhisper {
                let key = cfg.aiAPIKey(for: id)
                if !key.isEmpty {
                    return (preset, key)
                }
            }
        }
        return nil
    }

    private static func transcribeViaWhisper(
        audioURL: URL,
        preset: AIProviderPreset,
        apiKey: String
    ) async throws -> [TranscriptTurn] {
        let maxBytes = 24 * 1024 * 1024
        let audioData: Data

        if audioURL.isFileURL {
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: audioURL.path),
                  let fileSize = attrs[.size] as? Int,
                  fileSize <= maxBytes,
                  let localData = try? Data(contentsOf: audioURL) else {
                return []
            }
            audioData = localData
        } else {
            // Check Content-Length first when available
            var headReq = URLRequest(url: audioURL, timeoutInterval: 10)
            headReq.httpMethod = "HEAD"
            if let (_, headResp) = try? await URLSession.shared.data(for: headReq),
               let http = headResp as? HTTPURLResponse,
               let lenStr = http.value(forHTTPHeaderField: "Content-Length"),
               let bytes = Int64(lenStr),
               bytes > Int64(maxBytes) {
                return []
            }

            // Stream with strict 24 MB hard cap so huge MP3s without Content-Length never blow RAM
            var getReq = URLRequest(url: audioURL, timeoutInterval: 45)
            getReq.setValue("PodLocal-iOS/1.2", forHTTPHeaderField: "User-Agent")
            let (asyncBytes, audioResp) = try await URLSession.shared.bytes(for: getReq)
            guard let httpAudio = audioResp as? HTTPURLResponse,
                  (200..<300).contains(httpAudio.statusCode) else {
                return []
            }
            if audioResp.expectedContentLength > Int64(maxBytes) {
                return []
            }
            var collected = Data()
            collected.reserveCapacity(min(Int(max(audioResp.expectedContentLength, 0)), 4 * 1024 * 1024))
            for try await byte in asyncBytes {
                collected.append(byte)
                if collected.count > maxBytes {
                    return []
                }
            }
            audioData = collected
        }

        let cleanBase = preset.defaultBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(cleanBase)/audio/transcriptions") else { return [] }

        let boundary = "PodLocalBoundary-\(UUID().uuidString)"
        var body = Data()
        func appendField(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
            body.append(Data("\(value)\r\n".utf8))
        }

        appendField("model", preset.whisperModel ?? "whisper-large-v3-turbo")
        appendField("response_format", "verbose_json")
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"episode.mp3\"\r\n".utf8))
        body.append(Data("Content-Type: audio/mpeg\r\n\r\n".utf8))
        body.append(audioData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var req = URLRequest(url: url, timeoutInterval: 90)
        req.httpMethod = "POST"
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body

        let (respData, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: respData) as? [String: Any],
              let segments = obj["segments"] as? [[String: Any]] else {
            return []
        }

        var turns: [TranscriptTurn] = []
        for (idx, seg) in segments.enumerated() {
            let start = (seg["start"] as? Double) ?? 0
            let end = (seg["end"] as? Double) ?? start
            let text = ((seg["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            turns.append(
                TranscriptTurn(
                    index: idx,
                    speaker: "Speaker",
                    time: TimeFormatting.formatSeconds(start),
                    start: start,
                    end: end,
                    text: text
                )
            )
        }
        return turns
    }

    // MARK: - Low-Level Provider Client

    static func callChatCompletion(
        preset: AIProviderPreset,
        baseURL: String,
        model: String,
        apiKey: String,
        systemPrompt: String,
        userPrompt: String,
        maxTokens: Int
    ) async throws -> String {
        let cleanBase = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        switch preset.apiStyle {
        case .openAICompatible:
            guard let url = URL(string: "\(cleanBase)/chat/completions") else {
                throw SynthesisError.invalidEndpoint(cleanBase)
            }
            var req = URLRequest(url: url, timeoutInterval: 60)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if !apiKey.isEmpty {
                req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
            let payload: [String: Any] = [
                "model": model,
                "temperature": 0.2,
                "max_tokens": maxTokens,
                "messages": [
                    ["role": "system", "content": systemPrompt],
                    ["role": "user", "content": userPrompt]
                ]
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (data, response): (Data, URLResponse)
            do {
                (data, response) = try await URLSession.shared.data(for: req)
            } catch {
                throw SynthesisError.missingConfiguration(
                    friendlyNetworkError(error, providerName: preset.name, baseURL: cleanBase)
                )
            }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw SynthesisError.httpFailure(
                    http.statusCode,
                    friendlyHTTPError(statusCode: http.statusCode, data: data, providerName: preset.name, model: model)
                )
            }
            let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            if let choices = obj?["choices"] as? [[String: Any]],
               let message = choices.first?["message"] as? [String: Any],
               let content = message["content"] as? String {
                return content.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            throw SynthesisError.invalidJSON("Missing choices[0].message.content")

        case .anthropic:
            guard let url = URL(string: "\(cleanBase)/messages") else {
                throw SynthesisError.invalidEndpoint(cleanBase)
            }
            var req = URLRequest(url: url, timeoutInterval: 60)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            let payload: [String: Any] = [
                "model": model,
                "max_tokens": maxTokens,
                "system": systemPrompt,
                "messages": [
                    ["role": "user", "content": userPrompt]
                ]
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (data, response): (Data, URLResponse)
            do {
                (data, response) = try await URLSession.shared.data(for: req)
            } catch {
                throw SynthesisError.missingConfiguration(
                    friendlyNetworkError(error, providerName: preset.name, baseURL: cleanBase)
                )
            }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw SynthesisError.httpFailure(
                    http.statusCode,
                    friendlyHTTPError(statusCode: http.statusCode, data: data, providerName: preset.name, model: model)
                )
            }
            let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            if let blocks = obj?["content"] as? [[String: Any]],
               let text = blocks.first?["text"] as? String {
                return text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            throw SynthesisError.invalidJSON("Missing content[0].text")
        }
    }

    private static func friendlyHTTPError(statusCode: Int, data: Data, providerName: String, model: String) -> String {
        switch statusCode {
        case 401, 403:
            return "Invalid \(providerName) API key — check for missing characters or extra spaces and verify key permissions."
        case 404:
            return "Model '\(model)' was not found on \(providerName). Pick a suggested model chip or verify the Base URL."
        case 429:
            return "\(providerName) rate limit or free quota reached. Wait a moment or switch to another free preset (Gemini / Groq)."
        case 500...599:
            return "\(providerName) service is temporarily unavailable (HTTP \(statusCode)). Please retry in a few seconds."
        default:
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let err = obj["error"] as? [String: Any],
               let msg = err["message"] as? String, !msg.isEmpty {
                return String(msg.prefix(180))
            }
            return "Unexpected response from \(providerName) (HTTP \(statusCode))."
        }
    }

    private static func friendlyNetworkError(_ error: Error, providerName: String, baseURL: String) -> String {
        let lowerURL = baseURL.lowercased()
        let isLocalTarget = lowerURL.contains("localhost") || lowerURL.contains("127.0.0.1")
        if isLocalTarget {
            return "Cannot reach \(baseURL) from iPhone — localhost points to your phone itself. Use your Mac/NAS LAN IP (e.g. http://192.168.1.10:11434/v1) or Tailscale IP."
        }
        if let urlErr = error as? URLError {
            switch urlErr.code {
            case .notConnectedToInternet:
                return "Your iPhone appears offline. Reconnect to Wi-Fi or cellular data to reach \(providerName)."
            case .timedOut:
                return "Connection to \(providerName) timed out. If using a LAN/Tailscale server, verify it is running and iOS Local Network permission is enabled."
            case .cannotConnectToHost, .cannotFindHost:
                return "Could not reach \(providerName) (\(baseURL)). Check the URL, LAN/Tailscale IP, and iOS Settings → PodLocal → Local Network."
            default:
                break
            }
        }
        return "Network error reaching \(providerName): \(error.localizedDescription)"
    }

    private static func extractJSONObject(from raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            if let firstNewline = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: firstNewline)...])
            }
            if let closing = text.range(of: "```", options: .backwards) {
                text = String(text[..<closing.lowerBound])
            }
        }
        if let firstBrace = text.firstIndex(of: "{"),
           let lastBrace = text.lastIndex(of: "}") {
            return String(text[firstBrace...lastBrace])
        }
        return text
    }

    private static func attachTurns(
        _ turns: [TranscriptTurn],
        to chapters: [EpisodeChapter],
        fallbackText: String?
    ) -> [EpisodeChapter] {
        if !turns.isEmpty {
            if chapters.isEmpty {
                return [
                    EpisodeChapter(title: "Full Transcript", time: "00:00", start: 0, turns: turns)
                ]
            }
            let sortedChapters = chapters.sorted { ($0.start ?? 0) < ($1.start ?? 0) }
            var buckets: [[TranscriptTurn]] = Array(repeating: [], count: sortedChapters.count)
            for turn in turns {
                var targetIdx = 0
                for (i, ch) in sortedChapters.enumerated() {
                    if (ch.start ?? 0) <= turn.start + 1 {
                        targetIdx = i
                    }
                }
                buckets[targetIdx].append(turn)
            }
            return sortedChapters.enumerated().map { idx, ch in
                EpisodeChapter(
                    title: ch.title,
                    titleZh: ch.titleZh,
                    time: ch.time ?? TimeFormatting.formatSeconds(ch.start ?? 0),
                    start: ch.start ?? 0,
                    summary: ch.summary,
                    summaryZh: ch.summaryZh,
                    turns: buckets[idx]
                )
            }
        }

        if !chapters.isEmpty {
            return chapters
        }

        if let notes = fallbackText, !notes.isEmpty {
            return [
                EpisodeChapter(
                    title: "Episode Shownotes",
                    time: "00:00",
                    start: 0,
                    turns: [
                        TranscriptTurn(index: 0, speaker: "Shownotes", time: "00:00", start: 0, end: 0, text: notes)
                    ]
                )
            ]
        }
        return []
    }
}
