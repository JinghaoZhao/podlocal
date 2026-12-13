import AVFoundation
import CoreMedia
import Foundation
import Speech

/// Unified multi-layer podcast transcription engine for PodLocal iOS:
/// 1. Official RSS `<podcast:transcript>` (Podcasting 2.0 JSON, WebVTT, SRT, plain text) — instant & free
/// 2. On-device Apple `SpeechAnalyzer` (iOS 26+) — 100% local, zero API keys, works with any LLM
/// 3. User's existing single audio-capable API key — Google Gemini native audio OR Groq/OpenAI Whisper
///    with automatic 16 kHz mono AAC compression & chunking (no 24 MB cap!)
enum AudioTranscriptionService {
    struct Result: Sendable {
        let turns: [TranscriptTurn]
        let source: String
        let detectedLanguage: String?
    }

    private struct AudioChunk: Sendable {
        let fileURL: URL
        let startOffset: Double
        let duration: Double
    }

    private enum CloudAudioProvider: Sendable {
        case whisper(preset: AIProviderPreset, apiKey: String)
        case gemini(model: String, apiKey: String)

        var displayName: String {
            switch self {
            case .whisper(let preset, _): return preset.name
            case .gemini: return "Google Gemini"
            }
        }
    }

    static var isOnDeviceSpeechSupported: Bool {
        if #available(iOS 26.0, *) {
            return SpeechTranscriber.isAvailable
        }
        return false
    }

    // MARK: - Unified Entry Point

    static func transcribe(
        episode: EpisodeDetail,
        localAudioFileURL: URL?,
        progressHandler: @escaping @Sendable (String) -> Void
    ) async -> Result? {
        // Layer 1: Official RSS <podcast:transcript> (zero cost, instant, often includes speakers)
        if let transcriptURLString = episode.metadata.episode?.transcriptURL,
           let transcriptURL = URL(string: transcriptURLString) {
            progressHandler("Fetching official podcast transcript…")
            if let turns = await fetchRSSTranscript(
                url: transcriptURL,
                mimeType: episode.metadata.episode?.transcriptType
            ), !turns.isEmpty {
                return Result(turns: turns, source: "rss_transcript", detectedLanguage: nil)
            }
        }

        // Resolve audio source for on-device or cloud transcription
        let audioSourceURL: URL? = {
            if let local = localAudioFileURL, FileManager.default.fileExists(atPath: local.path) {
                return local
            }
            if let raw = episode.audioURL, let remote = URL(string: raw) {
                return remote
            }
            return nil
        }()

        guard let audioSourceURL else { return nil }

        let cfg = SharedConfigStore.shared
        let mode = cfg.transcriptionMode
        let cloudProvider = resolveCloudAudioProvider(cfg: cfg)

        // Avoid downloading a remote MP3 if neither on-device Speech nor a cloud audio key is available
        let canRunOnDevice = isOnDeviceSpeechSupported
        let canRunCloud = (mode != "on_device") && (cloudProvider != nil)
        guard canRunOnDevice || canRunCloud else {
            return nil
        }

        // Stream audio to disk once (never loads large MP3s into RAM)
        guard let prepared = await prepareLocalAudioFile(from: audioSourceURL, progressHandler: progressHandler) else {
            return nil
        }
        defer {
            if prepared.shouldCleanup {
                try? FileManager.default.removeItem(at: prepared.fileURL)
            }
        }

        let preferredLocale = inferPreferredLocale(for: episode)

        // Layer 2 & 3 ordering based on user preference (default "auto" = On-Device First, Cloud Key Fallback)
        switch mode {
        case "on_device":
            if canRunOnDevice,
               let localResult = await transcribeOnDeviceIfAvailable(
                   audioFileURL: prepared.fileURL,
                   preferredLocale: preferredLocale,
                   progressHandler: progressHandler
               ) {
                return localResult
            }
            return nil

        case "cloud_key":
            if let cloudProvider,
               let cloudResult = await transcribeWithCloudProvider(
                   cloudProvider,
                   audioFileURL: prepared.fileURL,
                   episode: episode,
                   progressHandler: progressHandler
               ) {
                return cloudResult
            }
            if canRunOnDevice,
               let localResult = await transcribeOnDeviceIfAvailable(
                   audioFileURL: prepared.fileURL,
                   preferredLocale: preferredLocale,
                   progressHandler: progressHandler
               ) {
                return localResult
            }
            return nil

        default: // "auto": On-device Apple Speech first (free, 0 extra keys), cloud key fallback
            if canRunOnDevice,
               let localResult = await transcribeOnDeviceIfAvailable(
                   audioFileURL: prepared.fileURL,
                   preferredLocale: preferredLocale,
                   progressHandler: progressHandler
               ) {
                return localResult
            }
            if let cloudProvider,
               let cloudResult = await transcribeWithCloudProvider(
                   cloudProvider,
                   audioFileURL: prepared.fileURL,
                   episode: episode,
                   progressHandler: progressHandler
               ) {
                return cloudResult
            }
            return nil
        }
    }

    // MARK: - Layer 1: RSS <podcast:transcript> Fetcher & Parsers

    static func fetchRSSTranscript(url: URL, mimeType: String?) async -> [TranscriptTurn]? {
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("PodLocal-iOS/1.4 (+https://github.com/JinghaoZhao/podlocal)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              !data.isEmpty,
              data.count <= 16 * 1024 * 1024 else {
            return nil
        }

        let responseType = http.value(forHTTPHeaderField: "Content-Type") ?? ""
        guard !responseType.lowercased().contains("html") else { return nil }
        return parsePublisherTranscript(data, url: url, contentType: (mimeType ?? responseType).lowercased())
    }

    static func parsePublisherTranscript(_ data: Data, url: URL, contentType: String) -> [TranscriptTurn]? {
        let lowerPath = url.path.lowercased()

        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // A feed can return a JSON error page or a broken subtitle file with HTTP 200.
        // Falling through to plain text would make that response a permanent transcript.
        let isJSON = contentType.contains("json") || lowerPath.hasSuffix(".json")
        if isJSON || trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            let parsed = parsePodcasting2JSON(data)
            if !parsed.isEmpty { return mergeShortAdjacentTurns(parsed) }
            // Bracketed plain-text timestamps are common in publisher transcripts.
            if isJSON || trimmed.hasPrefix("{") || (try? JSONSerialization.jsonObject(with: data)) != nil { return nil }
        }
        if contentType.contains("vtt") || contentType.contains("srt") || contentType.contains("subrip")
            || lowerPath.hasSuffix(".vtt") || lowerPath.hasSuffix(".srt")
            || trimmed.hasPrefix("WEBVTT") || trimmed.contains("-->") {
            let parsed = parseSRTOrVTT(trimmed)
            return parsed.isEmpty ? nil : mergeShortAdjacentTurns(parsed)
        }
        guard !contentType.contains("html"), !contentType.contains("xml"), !contentType.hasPrefix("audio/"),
              !trimmed.lowercased().hasPrefix("<!doctype"), !trimmed.lowercased().hasPrefix("<html"),
              !trimmed.hasPrefix("<?xml"), !trimmed.contains("\0") else { return nil }
        let parsed = parsePlainTextTranscript(trimmed)
        return parsed.isEmpty ? nil : parsed
    }

    private static func parsePodcasting2JSON(_ data: Data) -> [TranscriptTurn] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let rawSegments: [[String: Any]]
        if let dict = root as? [String: Any], let segs = dict["segments"] as? [[String: Any]] {
            rawSegments = segs
        } else if let arr = root as? [[String: Any]] {
            rawSegments = arr
        } else {
            return []
        }

        var turns: [TranscriptTurn] = []
        for (idx, seg) in rawSegments.enumerated() {
            let body = ((seg["body"] as? String) ?? (seg["text"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { continue }
            let start = doubleValue(seg["startTime"] ?? seg["start"]) ?? 0
            let end = doubleValue(seg["endTime"] ?? seg["end"]) ?? start
            guard start.isFinite, end.isFinite, start >= 0, end >= start, end < Double(Int.max) else { continue }
            let speaker = ((seg["speaker"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            turns.append(
                TranscriptTurn(
                    index: idx,
                    speaker: speaker.isEmpty ? "Speaker" : speaker,
                    time: TimeFormatting.formatSeconds(start),
                    start: start,
                    end: max(end, start),
                    text: stripInlineTags(body)
                )
            )
        }
        return turns
    }

    private static func parseSRTOrVTT(_ raw: String) -> [TranscriptTurn] {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let blocks = normalized.components(separatedBy: "\n\n")
        var turns: [TranscriptTurn] = []

        for block in blocks {
            let lines = block
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else { continue }
            if lines[0].hasPrefix("WEBVTT") || lines[0].hasPrefix("NOTE") || lines[0].hasPrefix("STYLE") {
                continue
            }

            guard let timeLineIdx = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let timeParts = lines[timeLineIdx].components(separatedBy: "-->")
            guard timeParts.count >= 2 else { continue }

            let startToken = timeParts[0].trimmingCharacters(in: .whitespaces)
            let endToken = timeParts[1]
                .trimmingCharacters(in: .whitespaces)
                .components(separatedBy: .whitespaces)
                .first ?? ""

            let start = parseCueTimestamp(startToken)
            let end = parseCueTimestamp(endToken)
            guard start.isFinite, end.isFinite, start >= 0, end > start, end < Double(Int.max) else { continue }
            let textLines = Array(lines.dropFirst(timeLineIdx + 1))
            let joinedRaw = textLines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !joinedRaw.isEmpty else { continue }

            var speaker = "Speaker"
            var cleanedText = joinedRaw

            // WebVTT voice tag: <v Speaker Name>Hello...
            if let vRange = cleanedText.range(of: #"<v\s+([^>]+)>"#, options: .regularExpression) {
                let tagStr = String(cleanedText[vRange])
                let extracted = tagStr
                    .replacingOccurrences(of: "<v", with: "", options: .caseInsensitive)
                    .replacingOccurrences(of: ">", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !extracted.isEmpty {
                    speaker = extracted
                }
                cleanedText = cleanedText.replacingOccurrences(of: tagStr, with: "")
                    .replacingOccurrences(of: "</v>", with: "", options: .caseInsensitive)
            }

            cleanedText = stripInlineTags(cleanedText)
            guard !cleanedText.isEmpty else { continue }

            turns.append(
                TranscriptTurn(
                    index: turns.count,
                    speaker: speaker,
                    time: TimeFormatting.formatSeconds(start),
                    start: start,
                    end: max(end, start),
                    text: cleanedText
                )
            )
        }
        return turns
    }

    private static func parsePlainTextTranscript(_ raw: String) -> [TranscriptTurn] {
        let paragraphs = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !paragraphs.isEmpty else { return [] }

        return paragraphs.enumerated().map { idx, line in
            TranscriptTurn(
                index: idx,
                speaker: "Speaker",
                time: "00:00",
                start: 0,
                end: 0,
                text: line
            )
        }
    }

    private static func parseCueTimestamp(_ raw: String) -> Double {
        let cleaned = raw
            .replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = cleaned.split(separator: ":").compactMap { Double($0) }
        switch parts.count {
        case 3:
            return parts[0] * 3600 + parts[1] * 60 + parts[2]
        case 2:
            return parts[0] * 60 + parts[1]
        case 1:
            return parts[0]
        default:
            return 0
        }
    }

    private static func stripInlineTags(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func doubleValue(_ raw: Any?) -> Double? {
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return Double(i) }
        if let s = raw as? String {
            if s.contains(":") { return parseCueTimestamp(s) }
            return Double(s)
        }
        return nil
    }

    // MARK: - Layer 2: On-Device Apple SpeechAnalyzer (iOS 26+)

    private static func transcribeOnDeviceIfAvailable(
        audioFileURL: URL,
        preferredLocale: Locale,
        progressHandler: @escaping @Sendable (String) -> Void
    ) async -> Result? {
        guard #available(iOS 26.0, *) else { return nil }
        return await transcribeWithAppleSpeechAnalyzer(
            audioFileURL: audioFileURL,
            preferredLocale: preferredLocale,
            progressHandler: progressHandler
        )
    }

    @available(iOS 26.0, *)
    private static func transcribeWithAppleSpeechAnalyzer(
        audioFileURL: URL,
        preferredLocale: Locale,
        progressHandler: @escaping @Sendable (String) -> Void
    ) async -> Result? {
        guard SpeechTranscriber.isAvailable else { return nil }

        // Resolve best supported locale
        let candidateLocales: [Locale] = [
            preferredLocale,
            Locale(identifier: "en_US"),
            Locale.current
        ]
        var resolvedLocale: Locale?
        for candidate in candidateLocales {
            if let match = await SpeechTranscriber.supportedLocale(equivalentTo: candidate) {
                resolvedLocale = match
                break
            }
        }
        if resolvedLocale == nil {
            resolvedLocale = await SpeechTranscriber.installedLocales.first
        }
        guard let locale = resolvedLocale else { return nil }

        let transcriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [],
            attributeOptions: [.audioTimeRange]
        )

        // Ensure locale is allocated/reserved in AssetInventory (REQUIRED by iOS 26 SpeechAnalyzer!)
        let reserved = await AssetInventory.reservedLocales
        let alreadyReserved = reserved.contains {
            $0.identifier(.bcp47).lowercased() == locale.identifier(.bcp47).lowercased()
        }
        if !alreadyReserved {
            if reserved.count >= AssetInventory.maximumReservedLocales,
               let oldest = reserved.first {
                _ = await AssetInventory.release(reservedLocale: oldest)
            }
            _ = try? await AssetInventory.reserve(locale: locale)
        }

        // Ensure on-device system model asset is installed (managed by iOS, zero app bundle size)
        let status = await AssetInventory.status(forModules: [transcriber])
        switch status {
        case .unsupported:
            return nil
        case .supported, .downloading:
            progressHandler("Downloading Apple Speech model (one-time)…")
            do {
                if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                    try await request.downloadAndInstall()
                }
            } catch {
                return nil
            }
        case .installed:
            break
        @unknown default:
            break
        }

        // Helper that runs SpeechAnalyzer on a readable local audio file
        func runSpeechAnalyzer(on fileURL: URL) async -> [TranscriptTurn]? {
            guard let audioFile = try? AVAudioFile(forReading: fileURL) else { return nil }
            let runTranscriber = SpeechTranscriber(
                locale: locale,
                transcriptionOptions: [],
                reportingOptions: [],
                attributeOptions: [.audioTimeRange]
            )
            let analyzer = SpeechAnalyzer(
                modules: [runTranscriber],
                options: SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .whileInUse)
            )

            let collectorTask = Task<[TranscriptTurn], Never> {
                var collected: [TranscriptTurn] = []
                do {
                    for try await result in runTranscriber.results {
                        guard result.isFinal else { continue }
                        let text = String(result.text.characters)
                            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !text.isEmpty else { continue }

                        var startSec = CMTimeGetSeconds(result.range.start)
                        var endSec = CMTimeGetSeconds(result.range.end)
                        if !startSec.isFinite || startSec < 0 { startSec = 0 }
                        if !endSec.isFinite || endSec < startSec { endSec = startSec }

                        // Refine start/end from audioTimeRange attribute runs when available
                        var minAttrStart = Double.greatestFiniteMagnitude
                        var maxAttrEnd: Double = 0
                        for run in result.text.runs {
                            if let tr = run.audioTimeRange {
                                let s = CMTimeGetSeconds(tr.start)
                                let e = CMTimeGetSeconds(tr.end)
                                if s.isFinite && s >= 0 { minAttrStart = min(minAttrStart, s) }
                                if e.isFinite && e >= 0 { maxAttrEnd = max(maxAttrEnd, e) }
                            }
                        }
                        if minAttrStart < Double.greatestFiniteMagnitude {
                            startSec = minAttrStart
                            endSec = max(maxAttrEnd, startSec)
                        }

                        collected.append(
                            TranscriptTurn(
                                index: collected.count,
                                speaker: "Speaker",
                                time: TimeFormatting.formatSeconds(startSec),
                                start: startSec,
                                end: endSec,
                                text: text
                            )
                        )
                    }
                } catch {
                    // Interrupted recognition must not be published as a complete transcript.
                    return []
                }
                return collected
            }

            do {
                if let lastSample = try await analyzer.analyzeSequence(from: audioFile) {
                    try await analyzer.finalizeAndFinish(through: lastSample)
                } else {
                    try await analyzer.finalizeAndFinishThroughEndOfInput()
                }
            } catch {
                await analyzer.cancelAndFinishNow()
                collectorTask.cancel()
                return nil
            }

            let rawTurns = await collectorTask.value
            return rawTurns.isEmpty ? nil : rawTurns
        }

        progressHandler("Transcribing on-device with Apple Speech…")

        // Attempt 1: direct file analysis (fast path for standard M4A/WAV/CBR MP3)
        var rawTurns = await runSpeechAnalyzer(on: audioFileURL)

        // Attempt 2: normalize VBR MP3 / unusual podcast containers to clean 16 kHz mono M4A and retry
        if rawTurns == nil {
            progressHandler("Normalizing audio for on-device transcription…")
            let normalizedChunks = await compressAudioToM4AChunks(
                sourceURL: audioFileURL,
                maxChunkSeconds: 7200,
                forceTranscode: true
            )
            defer {
                for chunk in normalizedChunks where chunk.fileURL != audioFileURL {
                    try? FileManager.default.removeItem(at: chunk.fileURL)
                }
            }
            if !normalizedChunks.isEmpty {
                var stitched: [TranscriptTurn] = []
                for chunk in normalizedChunks {
                    progressHandler("Transcribing on-device with Apple Speech…")
                    guard let part = await runSpeechAnalyzer(on: chunk.fileURL) else { return nil }
                    for turn in part {
                        let absStart = turn.start + chunk.startOffset
                        let absEnd = turn.end + chunk.startOffset
                        stitched.append(
                            TranscriptTurn(
                                index: stitched.count,
                                speaker: turn.speaker,
                                time: TimeFormatting.formatSeconds(absStart),
                                start: absStart,
                                end: absEnd,
                                text: turn.text
                            )
                        )
                    }
                }
                if !stitched.isEmpty {
                    rawTurns = stitched
                }
            }
        }

        guard let finalRaw = rawTurns else { return nil }
        let merged = mergeShortAdjacentTurns(finalRaw)
        guard !merged.isEmpty else { return nil }
        return Result(
            turns: merged,
            source: "on_device_speech",
            detectedLanguage: locale.language.languageCode?.identifier
        )
    }

    // MARK: - Layer 3: User's Existing Single Cloud Audio Key (Gemini / Groq / OpenAI)

    private static func resolveCloudAudioProvider(cfg: SharedConfigStore) -> CloudAudioProvider? {
        // Always prioritize the user's currently active provider first so they never need a 2nd key
        let orderedIDs = [cfg.aiProviderID, "gemini", "groq", "openai"]
        var seen = Set<String>()
        for id in orderedIDs where seen.insert(id).inserted {
            let preset = AIProviderPreset.preset(for: id)
            let key = cfg.aiAPIKey(for: id).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }

            if preset.supportsWhisper {
                return .whisper(preset: preset, apiKey: key)
            }
            if preset.supportsNativeAudio {
                let model = cfg.customModel(for: id)
                return .gemini(model: model, apiKey: key)
            }
        }
        return nil
    }

    private static func transcribeWithCloudProvider(
        _ provider: CloudAudioProvider,
        audioFileURL: URL,
        episode: EpisodeDetail,
        progressHandler: @escaping @Sendable (String) -> Void
    ) async -> Result? {
        switch provider {
        case .whisper(let preset, let apiKey):
            return await transcribeViaWhisperChunked(
                audioFileURL: audioFileURL,
                preset: preset,
                apiKey: apiKey,
                progressHandler: progressHandler
            )
        case .gemini(let model, let apiKey):
            return await transcribeViaGeminiNativeAudio(
                audioFileURL: audioFileURL,
                model: model,
                apiKey: apiKey,
                episode: episode,
                progressHandler: progressHandler
            )
        }
    }

    // MARK: - Layer 3a: Groq / OpenAI Whisper with Automatic Compression & Chunking

    private static func transcribeViaWhisperChunked(
        audioFileURL: URL,
        preset: AIProviderPreset,
        apiKey: String,
        progressHandler: @escaping @Sendable (String) -> Void
    ) async -> Result? {
        progressHandler("Compressing audio for \(preset.name)…")
        // 16 kHz mono 24 kbps AAC: 20 minutes ≈ 3.6 MB (well under Groq/OpenAI's 25 MB limit)
        let chunks = await compressAudioToM4AChunks(sourceURL: audioFileURL, maxChunkSeconds: 1200)
        defer {
            for c in chunks where c.fileURL != audioFileURL {
                try? FileManager.default.removeItem(at: c.fileURL)
            }
        }
        guard !chunks.isEmpty else { return nil }

        var allTurns: [TranscriptTurn] = []
        for (idx, chunk) in chunks.enumerated() {
            if chunks.count > 1 {
                progressHandler("Transcribing part \(idx + 1)/\(chunks.count) via \(preset.name)…")
            } else {
                progressHandler("Transcribing audio via \(preset.name)…")
            }
            guard let partTurns = try? await uploadWhisperChunk(
                chunk: chunk,
                preset: preset,
                apiKey: apiKey
            ), !partTurns.isEmpty else { return nil }
            allTurns.append(contentsOf: partTurns)
        }

        let reindexed = mergeShortAdjacentTurns(allTurns)
        guard !reindexed.isEmpty else { return nil }
        return Result(turns: reindexed, source: "whisper_transcript", detectedLanguage: nil)
    }

    private static func uploadWhisperChunk(
        chunk: AudioChunk,
        preset: AIProviderPreset,
        apiKey: String
    ) async throws -> [TranscriptTurn] {
        let maxBytes = 24 * 1024 * 1024
        guard let audioData = try? Data(contentsOf: chunk.fileURL),
              !audioData.isEmpty,
              audioData.count <= maxBytes else {
            return []
        }

        let cleanBase = preset.defaultBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(cleanBase)/audio/transcriptions") else { return [] }

        let ext = chunk.fileURL.pathExtension.lowercased()
        let mimeType = audioMIMEType(for: ext)
        let filename = "chunk." + (ext.isEmpty ? "m4a" : ext)
        let modelName = preset.whisperModel ?? "whisper-large-v3-turbo"

        // Try verbose_json first for accurate segment timestamps; fall back to json if model rejects verbose_json
        for format in ["verbose_json", "json"] {
            let (respData, statusCode) = try await postMultipartTranscription(
                url: url,
                apiKey: apiKey,
                model: modelName,
                responseFormat: format,
                audioData: audioData,
                filename: filename,
                mimeType: mimeType
            )
            if (200..<300).contains(statusCode),
               let obj = try? JSONSerialization.jsonObject(with: respData) as? [String: Any] {
                if let segments = obj["segments"] as? [[String: Any]], !segments.isEmpty {
                    var turns: [TranscriptTurn] = []
                    for seg in segments {
                        let start = ((seg["start"] as? Double) ?? 0) + chunk.startOffset
                        let end = ((seg["end"] as? Double) ?? ((seg["start"] as? Double) ?? 0)) + chunk.startOffset
                        let text = ((seg["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !text.isEmpty else { continue }
                        turns.append(
                            TranscriptTurn(
                                index: turns.count,
                                speaker: "Speaker",
                                time: TimeFormatting.formatSeconds(start),
                                start: start,
                                end: max(end, start),
                                text: text
                            )
                        )
                    }
                    if !turns.isEmpty { return turns }
                }
                if let fullText = obj["text"] as? String {
                    let turns = splitPlainChunkTextIntoTurns(
                        fullText,
                        startOffset: chunk.startOffset,
                        duration: chunk.duration
                    )
                    if !turns.isEmpty { return turns }
                }
            }
            // Only retry with "json" on 400 Bad Request (unsupported response_format)
            if statusCode != 400 {
                break
            }
        }
        return []
    }

    private static func postMultipartTranscription(
        url: URL,
        apiKey: String,
        model: String,
        responseFormat: String,
        audioData: Data,
        filename: String,
        mimeType: String
    ) async throws -> (Data, Int) {
        let boundary = "PodLocalBoundary-\(UUID().uuidString)"
        var body = Data()
        func appendField(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
            body.append(Data("\(value)\r\n".utf8))
        }

        appendField("model", model)
        appendField("response_format", responseFormat)
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n".utf8))
        body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(audioData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var req = URLRequest(url: url, timeoutInterval: 120)
        req.httpMethod = "POST"
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body

        let (respData, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        return (respData, status)
    }

    // MARK: - Layer 3b: Google Gemini Native Audio Transcription (Single Key!)

    private static func transcribeViaGeminiNativeAudio(
        audioFileURL: URL,
        model: String,
        apiKey: String,
        episode: EpisodeDetail,
        progressHandler: @escaping @Sendable (String) -> Void
    ) async -> Result? {
        progressHandler("Compressing audio for Gemini…")
        // 30-min chunks (≈ 5.4 MB mono AAC) keep Gemini output crisp & prevent output token truncation
        let chunks = await compressAudioToM4AChunks(sourceURL: audioFileURL, maxChunkSeconds: 1800)
        defer {
            for c in chunks where c.fileURL != audioFileURL {
                try? FileManager.default.removeItem(at: c.fileURL)
            }
        }
        guard !chunks.isEmpty else { return nil }

        let cleanModel = model.hasPrefix("models/") ? String(model.dropFirst("models/".count)) : model
        var allTurns: [TranscriptTurn] = []

        for (idx, chunk) in chunks.enumerated() {
            if chunks.count > 1 {
                progressHandler("Transcribing part \(idx + 1)/\(chunks.count) with Gemini Audio…")
            } else {
                progressHandler("Transcribing audio with Gemini…")
            }

            guard let uploaded = try? await uploadFileToGemini(fileURL: chunk.fileURL, apiKey: apiKey) else {
                return nil
            }
            defer {
                let fileName = uploaded.name
                Task {
                    await deleteGeminiFile(name: fileName, apiKey: apiKey)
                }
            }

            guard await waitForGeminiFileActive(name: uploaded.name, apiKey: apiKey),
                  let turns = try? await requestGeminiAudioTranscript(
                    fileURI: uploaded.uri,
                    mimeType: uploaded.mimeType,
                    model: cleanModel,
                    apiKey: apiKey,
                    episodeTitle: episode.displayTitle,
                    chunkOffset: chunk.startOffset,
                    chunkDuration: chunk.duration
                  ), !turns.isEmpty else { return nil }
            allTurns.append(contentsOf: turns)
        }

        let merged = mergeShortAdjacentTurns(allTurns)
        guard !merged.isEmpty else { return nil }
        return Result(turns: merged, source: "gemini_audio", detectedLanguage: nil)
    }

    private static func uploadFileToGemini(
        fileURL: URL,
        apiKey: String
    ) async throws -> (name: String, uri: String, mimeType: String)? {
        guard let fileData = try? Data(contentsOf: fileURL), !fileData.isEmpty else { return nil }
        let ext = fileURL.pathExtension.lowercased()
        let mimeType = audioMIMEType(for: ext)

        guard var startComps = URLComponents(string: "https://generativelanguage.googleapis.com/upload/v1beta/files") else {
            return nil
        }
        startComps.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        guard let startURL = startComps.url else { return nil }

        var startReq = URLRequest(url: startURL, timeoutInterval: 30)
        startReq.httpMethod = "POST"
        startReq.setValue("resumable", forHTTPHeaderField: "X-Goog-Upload-Protocol")
        startReq.setValue("start", forHTTPHeaderField: "X-Goog-Upload-Command")
        startReq.setValue("\(fileData.count)", forHTTPHeaderField: "X-Goog-Upload-Header-Content-Length")
        startReq.setValue(mimeType, forHTTPHeaderField: "X-Goog-Upload-Header-Content-Type")
        startReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        startReq.httpBody = try JSONSerialization.data(withJSONObject: [
            "file": ["display_name": "podlocal-chunk.\(ext.isEmpty ? "m4a" : ext)"]
        ])

        let (_, startResp) = try await URLSession.shared.data(for: startReq)
        guard let httpStart = startResp as? HTTPURLResponse,
              (200..<300).contains(httpStart.statusCode),
              let uploadURLStr = httpStart.value(forHTTPHeaderField: "X-Goog-Upload-URL")
                ?? httpStart.value(forHTTPHeaderField: "x-goog-upload-url"),
              let uploadURL = URL(string: uploadURLStr) else {
            return nil
        }

        var uploadReq = URLRequest(url: uploadURL, timeoutInterval: 120)
        uploadReq.httpMethod = "POST"
        uploadReq.setValue("\(fileData.count)", forHTTPHeaderField: "Content-Length")
        uploadReq.setValue("0", forHTTPHeaderField: "X-Goog-Upload-Offset")
        uploadReq.setValue("upload, finalize", forHTTPHeaderField: "X-Goog-Upload-Command")
        uploadReq.setValue(mimeType, forHTTPHeaderField: "Content-Type")
        uploadReq.httpBody = fileData

        let (uploadData, uploadResp) = try await URLSession.shared.data(for: uploadReq)
        guard let httpUpload = uploadResp as? HTTPURLResponse,
              (200..<300).contains(httpUpload.statusCode),
              let root = try? JSONSerialization.jsonObject(with: uploadData) as? [String: Any],
              let fileObj = root["file"] as? [String: Any],
              let name = fileObj["name"] as? String,
              let uri = fileObj["uri"] as? String else {
            return nil
        }
        return (name: name, uri: uri, mimeType: mimeType)
    }

    private static func waitForGeminiFileActive(name: String, apiKey: String) async -> Bool {
        let normalizedName = name.hasPrefix("files/") ? name : "files/\(name)"
        guard var comps = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/\(normalizedName)") else {
            return false
        }
        comps.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        guard let url = comps.url else { return false }

        for _ in 0..<25 {
            var req = URLRequest(url: url, timeoutInterval: 15)
            req.httpMethod = "GET"
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200..<300).contains(http.statusCode),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let state = ((obj["state"] as? String) ?? "").uppercased()
                if state == "ACTIVE" || state.isEmpty {
                    return true
                }
                if state == "FAILED" {
                    return false
                }
            }
            try? await Task.sleep(for: .seconds(1))
        }
        return false
    }

    private static func deleteGeminiFile(name: String, apiKey: String) async {
        let normalizedName = name.hasPrefix("files/") ? name : "files/\(name)"
        guard var comps = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/\(normalizedName)") else {
            return
        }
        comps.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        guard let url = comps.url else { return }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "DELETE"
        _ = try? await URLSession.shared.data(for: req)
    }

    private static func requestGeminiAudioTranscript(
        fileURI: String,
        mimeType: String,
        model: String,
        apiKey: String,
        episodeTitle: String,
        chunkOffset: Double,
        chunkDuration: Double
    ) async throws -> [TranscriptTurn] {
        guard var comps = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else {
            return []
        }
        comps.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        guard let url = comps.url else { return [] }

        let prompt = """
        Transcribe this podcast audio segment ("\(episodeTitle)") accurately in its original spoken language(s), preserving code-switching and technical terms.
        Return ONLY valid raw JSON (no markdown fences) with this exact schema:
        {
          "segments": [
            { "start": 0.0, "end": 12.5, "speaker": "Host", "text": "Verbatim transcript text..." }
          ]
        }
        Rules:
        - `start` and `end` are seconds from the beginning of THIS audio clip (0 to \(Int(max(chunkDuration, 60)))).
        - Group into natural conversational turns (~1-3 sentences per segment).
        - Label speakers consistently (e.g., "Host", "Guest", or their real names if introduced in the audio).
        - Do not summarize or skip sections; produce a faithful transcript.
        """

        let payload: [String: Any] = [
            "contents": [
                [
                    "parts": [
                        ["file_data": ["mime_type": mimeType, "file_uri": fileURI]],
                        ["text": prompt]
                    ]
                ]
            ],
            "generationConfig": [
                "temperature": 0.1,
                "responseMimeType": "application/json",
                "maxOutputTokens": 8192
            ]
        ]

        var req = URLRequest(url: url, timeoutInterval: 180)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = root["candidates"] as? [[String: Any]],
              (candidates.first?["finishReason"] as? String ?? "STOP") == "STOP",
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else {
            return []
        }

        let rawText = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
        let jsonStr = extractJSON(from: rawText)
        guard let jsonData = jsonStr.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let segs = parsed["segments"] as? [[String: Any]] else {
            return []
        }

        var turns: [TranscriptTurn] = []
        for seg in segs {
            let text = ((seg["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let localStart = max(0, doubleValue(seg["start"]) ?? 0)
            let localEnd = max(localStart, doubleValue(seg["end"]) ?? localStart)
            let absStart = localStart + chunkOffset
            let absEnd = localEnd + chunkOffset
            let speaker = ((seg["speaker"] as? String) ?? "Speaker").trimmingCharacters(in: .whitespacesAndNewlines)
            turns.append(
                TranscriptTurn(
                    index: turns.count,
                    speaker: speaker.isEmpty ? "Speaker" : speaker,
                    time: TimeFormatting.formatSeconds(absStart),
                    start: absStart,
                    end: absEnd,
                    text: text
                )
            )
        }
        return turns
    }

    // MARK: - Streaming Download, Low-Bitrate Compression & Time-Range Chunking

    private static func prepareLocalAudioFile(
        from sourceURL: URL,
        progressHandler: @escaping @Sendable (String) -> Void
    ) async -> (fileURL: URL, shouldCleanup: Bool)? {
        if sourceURL.isFileURL {
            guard FileManager.default.fileExists(atPath: sourceURL.path) else { return nil }
            return (sourceURL, false)
        }

        progressHandler("Downloading episode audio…")
        var req = URLRequest(url: sourceURL, timeoutInterval: 120)
        req.setValue("PodLocal-iOS/1.4", forHTTPHeaderField: "User-Agent")

        guard let (tmpURL, resp) = try? await URLSession.shared.download(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            return nil
        }

        let ext = inferAudioExtension(url: sourceURL, mimeType: http.value(forHTTPHeaderField: "Content-Type"))
        let destURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("podlocal-audio-\(UUID().uuidString).\(ext)")
        do {
            if FileManager.default.fileExists(atPath: destURL.path) {
                try FileManager.default.removeItem(at: destURL)
            }
            try FileManager.default.moveItem(at: tmpURL, to: destURL)
            return (destURL, true)
        } catch {
            try? FileManager.default.removeItem(at: tmpURL)
            return nil
        }
    }

    private static func audioMIMEType(for ext: String) -> String {
        ["mp3": "audio/mpeg", "wav": "audio/wav", "flac": "audio/flac",
         "ogg": "audio/ogg", "opus": "audio/ogg", "aac": "audio/aac"][ext] ?? "audio/mp4"
    }

    private static func inferAudioExtension(url: URL, mimeType: String?) -> String {
        let ext = url.pathExtension.lowercased()
        if ["mp3", "m4a", "aac", "wav", "caf", "mp4", "ogg", "flac", "opus", "m4b"].contains(ext) {
            return ext
        }
        let mime = (mimeType ?? "").lowercased()
        if mime.contains("mp4") || mime.contains("m4a") || mime.contains("aac") { return "m4a" }
        if mime.contains("wav") { return "wav" }
        return "mp3"
    }

    /// Transcodes any podcast audio into compact 16 kHz mono 24 kbps AAC `.m4a` chunks (~180 KB/min).
    /// Even a 3-hour stereo MP3 (>200 MB) cleanly splits into small <5 MB chunks without blowing RAM.
    private static func compressAudioToM4AChunks(
        sourceURL: URL,
        maxChunkSeconds: Double,
        forceTranscode: Bool = false
    ) async -> [AudioChunk] {
        let asset = AVURLAsset(url: sourceURL)
        let totalDuration: Double
        if let cmDur = try? await asset.load(.duration) {
            let secs = CMTimeGetSeconds(cmDur)
            totalDuration = (secs.isFinite && secs > 0) ? secs : 0
        } else {
            totalDuration = 0
        }

        let fileSize = (try? FileManager.default.attributesOfItem(atPath: sourceURL.path)[.size] as? Int) ?? 0
        guard totalDuration > 0 else {
            if !forceTranscode && fileSize > 0 && fileSize <= 24 * 1024 * 1024 {
                return [AudioChunk(fileURL: sourceURL, startOffset: 0, duration: 0)]
            }
            return []
        }

        // Fast path: already small and within single-chunk duration
        if !forceTranscode && totalDuration <= maxChunkSeconds && fileSize > 0 && fileSize <= 18 * 1024 * 1024 {
            return [AudioChunk(fileURL: sourceURL, startOffset: 0, duration: totalDuration)]
        }

        var chunks: [AudioChunk] = []
        var offset: Double = 0
        var partIndex = 0

        while offset < totalDuration - 0.5 {
            let segDuration = min(maxChunkSeconds, totalDuration - offset)
            let timeRange = CMTimeRange(
                start: CMTime(seconds: offset, preferredTimescale: 600),
                duration: CMTime(seconds: segDuration, preferredTimescale: 600)
            )
            let outURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("podlocal-chunk-\(partIndex)-\(UUID().uuidString).m4a")

            var ok = await transcodeChunkToMonoAAC(asset: asset, timeRange: timeRange, outputURL: outURL)
            if !ok {
                try? FileManager.default.removeItem(at: outURL)
                ok = await exportChunkWithAssetExportSession(asset: asset, timeRange: timeRange, outputURL: outURL)
            }

            if ok {
                chunks.append(AudioChunk(fileURL: outURL, startOffset: offset, duration: segDuration))
            } else {
                try? FileManager.default.removeItem(at: outURL)
                for chunk in chunks { try? FileManager.default.removeItem(at: chunk.fileURL) }
                chunks.removeAll()
                break
            }
            offset += segDuration
            partIndex += 1
        }

        if !forceTranscode && totalDuration <= maxChunkSeconds && chunks.isEmpty && fileSize > 0 && fileSize <= 24 * 1024 * 1024 {
            return [AudioChunk(fileURL: sourceURL, startOffset: 0, duration: totalDuration)]
        }
        return chunks
    }

    private static func transcodeChunkToMonoAAC(
        asset: AVURLAsset,
        timeRange: CMTimeRange,
        outputURL: URL
    ) async -> Bool {
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio),
              let audioTrack = tracks.first else {
            return false
        }

        do {
            let reader = try AVAssetReader(asset: asset)
            reader.timeRange = timeRange

            let readerSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let readerOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: readerSettings)
            readerOutput.alwaysCopiesSampleData = false
            guard reader.canAdd(readerOutput) else { return false }
            reader.add(readerOutput)

            let writer = try AVAssetWriter(outputURL: outputURL, fileType: .m4a)
            let writerSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 24_000
            ]
            let writerInput = AVAssetWriterInput(mediaType: .audio, outputSettings: writerSettings)
            writerInput.expectsMediaDataInRealTime = false
            guard writer.canAdd(writerInput) else { return false }
            writer.add(writerInput)

            guard reader.startReading(), writer.startWriting() else { return false }
            writer.startSession(atSourceTime: timeRange.start)

            final class TranscodeBox: @unchecked Sendable {
                let reader: AVAssetReader
                let readerOutput: AVAssetReaderTrackOutput
                let writer: AVAssetWriter
                let writerInput: AVAssetWriterInput
                var finished = false
                init(
                    reader: AVAssetReader,
                    readerOutput: AVAssetReaderTrackOutput,
                    writer: AVAssetWriter,
                    writerInput: AVAssetWriterInput
                ) {
                    self.reader = reader
                    self.readerOutput = readerOutput
                    self.writer = writer
                    self.writerInput = writerInput
                }
            }

            let box = TranscodeBox(
                reader: reader,
                readerOutput: readerOutput,
                writer: writer,
                writerInput: writerInput
            )

            return await withCheckedContinuation { continuation in
                let queue = DispatchQueue(label: "podlocal.audio.transcode")
                box.writerInput.requestMediaDataWhenReady(on: queue) {
                    guard !box.finished else { return }
                    while box.writerInput.isReadyForMoreMediaData {
                        if let sample = box.readerOutput.copyNextSampleBuffer() {
                            if !box.writerInput.append(sample) {
                                box.finished = true
                                box.reader.cancelReading()
                                box.writerInput.markAsFinished()
                                box.writer.cancelWriting()
                                continuation.resume(returning: false)
                                return
                            }
                        } else {
                            box.finished = true
                            box.writerInput.markAsFinished()
                            box.writer.finishWriting {
                                let success = box.reader.status == .completed && box.writer.status == .completed
                                continuation.resume(returning: success)
                            }
                            return
                        }
                    }
                }
            }
        } catch {
            return false
        }
    }

    private static func exportChunkWithAssetExportSession(
        asset: AVURLAsset,
        timeRange: CMTimeRange,
        outputURL: URL
    ) async -> Bool {
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            return false
        }
        exporter.timeRange = timeRange
        if #available(iOS 18.0, *) {
            do {
                try await exporter.export(to: outputURL, as: .m4a)
                return true
            } catch {
                return false
            }
        } else {
            exporter.outputURL = outputURL
            exporter.outputFileType = .m4a
            await exporter.export()
            return exporter.status == .completed
        }
    }

    // MARK: - Helpers (Language Detection, Turn Merging, JSON Extraction)

    private static func inferPreferredLocale(for episode: EpisodeDetail) -> Locale {
        if let primary = episode.metadata.language?.primary?.lowercased(), !primary.isEmpty {
            if primary.hasPrefix("zh") { return Locale(identifier: "zh_CN") }
            if primary.hasPrefix("ja") { return Locale(identifier: "ja_JP") }
            if primary.hasPrefix("ko") { return Locale(identifier: "ko_KR") }
            if primary.hasPrefix("en") { return Locale(identifier: "en_US") }
            return Locale(identifier: primary)
        }

        let sample = [
            episode.displayTitle,
            episode.podcastTitle,
            String((episode.metadata.episode?.shownotes ?? episode.notes.summary?.text ?? "").prefix(400))
        ].joined(separator: " ")

        var cjk = 0
        var kana = 0
        var hangul = 0
        var latin = 0
        for scalar in sample.unicodeScalars {
            switch scalar.value {
            case 0x3040...0x30FF: kana += 1
            case 0xAC00...0xD7AF: hangul += 1
            case 0x4E00...0x9FFF: cjk += 1
            case 0x0041...0x007A: latin += 1
            default: break
            }
        }
        if kana >= 4 { return Locale(identifier: "ja_JP") }
        if hangul >= 4 { return Locale(identifier: "ko_KR") }
        if cjk >= 6 && cjk * 3 >= max(latin, 1) { return Locale(identifier: "zh_CN") }
        return Locale(identifier: "en_US")
    }

    private static func mergeShortAdjacentTurns(_ turns: [TranscriptTurn]) -> [TranscriptTurn] {
        guard !turns.isEmpty else { return [] }
        var merged: [TranscriptTurn] = []

        for turn in turns {
            let text = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            if let last = merged.last,
               last.speaker == turn.speaker,
               (turn.start - last.end) <= 2.5,
               (turn.end - last.start) <= 24.0,
               (last.text.count + text.count) <= 240 {
                let separator = needsSpaceBetween(last.text, text) ? " " : ""
                let combined = TranscriptTurn(
                    index: last.index,
                    speaker: last.speaker,
                    time: last.time,
                    start: last.start,
                    end: max(last.end, turn.end),
                    text: last.text + separator + text,
                    translation: last.translation
                )
                merged[merged.count - 1] = combined
            } else {
                merged.append(
                    TranscriptTurn(
                        index: merged.count,
                        speaker: turn.speaker,
                        time: TimeFormatting.formatSeconds(turn.start),
                        start: turn.start,
                        end: max(turn.end, turn.start),
                        text: text,
                        translation: turn.translation
                    )
                )
            }
        }

        return merged.enumerated().map { idx, t in
            TranscriptTurn(
                index: idx,
                speaker: t.speaker,
                time: t.time,
                start: t.start,
                end: t.end,
                text: t.text,
                translation: t.translation
            )
        }
    }

    private static func needsSpaceBetween(_ lhs: String, _ rhs: String) -> Bool {
        guard let lastScalar = lhs.unicodeScalars.last,
              let firstScalar = rhs.unicodeScalars.first else {
            return false
        }
        let isCJK: (UnicodeScalar) -> Bool = { s in
            (0x4E00...0x9FFF).contains(s.value)
                || (0x3000...0x30FF).contains(s.value)
                || (0xFF00...0xFFEF).contains(s.value)
        }
        return !(isCJK(lastScalar) && isCJK(firstScalar))
    }

    private static func splitPlainChunkTextIntoTurns(
        _ text: String,
        startOffset: Double,
        duration: Double
    ) -> [TranscriptTurn] {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }

        // Split by sentence punctuation while keeping chunks around ~180 chars
        let rawPieces = cleaned.components(separatedBy: CharacterSet(charactersIn: ".!?。！？\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var buckets: [String] = []
        var current = ""
        for piece in rawPieces {
            if current.isEmpty {
                current = piece
            } else if current.count + piece.count < 180 {
                current += ". " + piece
            } else {
                buckets.append(current)
                current = piece
            }
        }
        if !current.isEmpty { buckets.append(current) }
        if buckets.isEmpty { buckets = [cleaned] }

        let totalChars = Double(max(buckets.reduce(0) { $0 + $1.count }, 1))
        var cursor = startOffset
        return buckets.enumerated().map { idx, seg in
            let segDur = duration > 0 ? (Double(seg.count) / totalChars) * duration : 0
            let tStart = cursor
            let tEnd = cursor + segDur
            cursor = tEnd
            return TranscriptTurn(
                index: idx,
                speaker: "Speaker",
                time: TimeFormatting.formatSeconds(tStart),
                start: tStart,
                end: tEnd,
                text: seg
            )
        }
    }

    private static func extractJSON(from raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            if let nl = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: nl)...])
            }
            if let endFence = text.range(of: "```", options: .backwards) {
                text = String(text[..<endFence.lowerBound])
            }
        }
        if let first = text.firstIndex(of: "{"),
           let last = text.lastIndex(of: "}") {
            return String(text[first...last])
        }
        return text
    }
}
