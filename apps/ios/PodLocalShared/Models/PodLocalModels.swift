import Foundation

// MARK: - Canonical PodLocal API & Demo Models

public struct EpisodeListResponse: Codable, Sendable {
    public let episodes: [EpisodeSummaryCard]
    public let demoMode: Bool?
    public let total: Int?

    enum CodingKeys: String, CodingKey {
        case episodes
        case demoMode = "demo_mode"
        case total
    }
}

public struct EpisodeSummaryCard: Codable, Identifiable, Hashable, Sendable {
    public var id: String { episodeID }

    public let episodeID: String
    public let title: String
    public let podcastTitle: String
    public let sourcePlatform: String?
    public let canonicalURL: String?
    public let publishedDate: String?
    public let durationSeconds: Double?
    public let durationFormatted: String?
    public let coverURL: String?
    public let isBilingual: Bool
    public let primaryLanguage: String?
    public let speakers: [String]
    public let status: String
    public let hasAudio: Bool
    public let isDemo: Bool
    public let oneLineSummary: String?
    public let chapterCount: Int?
    public let turnCount: Int?
    public let takeawayCount: Int?
    public let highlightCount: Int?

    enum CodingKeys: String, CodingKey {
        case episodeID = "episode_id"
        case title
        case podcastTitle = "podcast_title"
        case sourcePlatform = "source_platform"
        case canonicalURL = "canonical_url"
        case publishedDate = "published_date"
        case durationSeconds = "duration_seconds"
        case durationFormatted = "duration_formatted"
        case coverURL = "cover_url"
        case isBilingual = "is_bilingual"
        case primaryLanguage = "primary_language"
        case speakers
        case status
        case hasAudio = "has_audio"
        case isDemo = "is_demo"
        case oneLineSummary = "one_line_summary"
        case chapterCount = "chapter_count"
        case turnCount = "turn_count"
        case takeawayCount = "takeaway_count"
        case highlightCount = "highlight_count"
    }

    public init(
        episodeID: String,
        title: String,
        podcastTitle: String,
        sourcePlatform: String? = nil,
        canonicalURL: String? = nil,
        publishedDate: String? = nil,
        durationSeconds: Double? = nil,
        durationFormatted: String? = nil,
        coverURL: String? = nil,
        isBilingual: Bool = false,
        primaryLanguage: String? = nil,
        speakers: [String] = [],
        status: String = "ready",
        hasAudio: Bool = true,
        isDemo: Bool = false,
        oneLineSummary: String? = nil,
        chapterCount: Int? = nil,
        turnCount: Int? = nil,
        takeawayCount: Int? = nil,
        highlightCount: Int? = nil
    ) {
        self.episodeID = episodeID
        self.title = title
        self.podcastTitle = podcastTitle
        self.sourcePlatform = sourcePlatform
        self.canonicalURL = canonicalURL
        self.publishedDate = publishedDate
        self.durationSeconds = durationSeconds
        self.durationFormatted = durationFormatted
        self.coverURL = coverURL
        self.isBilingual = isBilingual
        self.primaryLanguage = primaryLanguage
        self.speakers = speakers
        self.status = status
        self.hasAudio = hasAudio
        self.isDemo = isDemo
        self.oneLineSummary = oneLineSummary
        self.chapterCount = chapterCount
        self.turnCount = turnCount
        self.takeawayCount = takeawayCount
        self.highlightCount = highlightCount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        episodeID = try c.decode(String.self, forKey: .episodeID)
        title = (try? c.decode(String.self, forKey: .title)) ?? episodeID
        podcastTitle = (try? c.decode(String.self, forKey: .podcastTitle)) ?? "Podcast"
        sourcePlatform = try? c.decode(String.self, forKey: .sourcePlatform)
        canonicalURL = try? c.decode(String.self, forKey: .canonicalURL)
        publishedDate = try? c.decode(String.self, forKey: .publishedDate)
        durationSeconds = try? c.decode(Double.self, forKey: .durationSeconds)
        durationFormatted = try? c.decode(String.self, forKey: .durationFormatted)
        coverURL = try? c.decode(String.self, forKey: .coverURL)
        isBilingual = (try? c.decode(Bool.self, forKey: .isBilingual)) ?? false
        primaryLanguage = try? c.decode(String.self, forKey: .primaryLanguage)
        speakers = (try? c.decode([String].self, forKey: .speakers)) ?? []
        status = (try? c.decode(String.self, forKey: .status)) ?? "ready"
        hasAudio = (try? c.decode(Bool.self, forKey: .hasAudio)) ?? false
        isDemo = (try? c.decode(Bool.self, forKey: .isDemo)) ?? false
        oneLineSummary = try? c.decode(String.self, forKey: .oneLineSummary)
        chapterCount = try? c.decode(Int.self, forKey: .chapterCount)
        turnCount = try? c.decode(Int.self, forKey: .turnCount)
        takeawayCount = try? c.decode(Int.self, forKey: .takeawayCount)
        highlightCount = try? c.decode(Int.self, forKey: .highlightCount)
    }
}

public struct EpisodeDetail: Codable, Identifiable, Sendable {
    public var id: String { episodeID }

    public let episodeID: String
    public let isDemo: Bool
    public let status: String
    public let hasAudio: Bool
    public let audioURL: String?
    public let metadata: EpisodeMetadata
    public let notes: EpisodeNotes
    public let availableExports: [String]

    enum CodingKeys: String, CodingKey {
        case episodeID = "episode_id"
        case isDemo = "is_demo"
        case status
        case hasAudio = "has_audio"
        case audioURL = "audio_url"
        case metadata
        case notes
        case availableExports = "available_exports"
    }

    public init(
        episodeID: String,
        isDemo: Bool = false,
        status: String = "ready",
        hasAudio: Bool = true,
        audioURL: String? = nil,
        metadata: EpisodeMetadata = EpisodeMetadata(),
        notes: EpisodeNotes = EpisodeNotes(),
        availableExports: [String] = []
    ) {
        self.episodeID = episodeID
        self.isDemo = isDemo
        self.status = status
        self.hasAudio = hasAudio
        self.audioURL = audioURL
        self.metadata = metadata
        self.notes = notes
        self.availableExports = availableExports
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        episodeID = try c.decode(String.self, forKey: .episodeID)
        isDemo = (try? c.decode(Bool.self, forKey: .isDemo)) ?? false
        status = (try? c.decode(String.self, forKey: .status)) ?? "ready"
        hasAudio = (try? c.decode(Bool.self, forKey: .hasAudio)) ?? false
        audioURL = try? c.decode(String.self, forKey: .audioURL)
        metadata = (try? c.decode(EpisodeMetadata.self, forKey: .metadata)) ?? EpisodeMetadata()
        notes = (try? c.decode(EpisodeNotes.self, forKey: .notes)) ?? EpisodeNotes()
        availableExports = (try? c.decode([String].self, forKey: .availableExports)) ?? []
    }

    public func toSummaryCard() -> EpisodeSummaryCard {
        EpisodeSummaryCard(
            episodeID: episodeID,
            title: displayTitle,
            podcastTitle: podcastTitle,
            sourcePlatform: metadata.sourcePlatform,
            canonicalURL: metadata.canonicalURL,
            publishedDate: metadata.episode?.pubDateUTC,
            durationSeconds: durationSeconds > 0 ? durationSeconds : nil,
            durationFormatted: durationSeconds > 0 ? durationFormatted : nil,
            coverURL: metadata.episode?.coverURL ?? metadata.podcast?.coverURL,
            isBilingual: notes.isBilingual || notes.hasAnyTranslation,
            primaryLanguage: metadata.language?.primary,
            speakers: notes.speakers,
            status: status,
            hasAudio: hasAudio || (audioURL != nil),
            isDemo: isDemo,
            oneLineSummary: notes.summary?.text,
            chapterCount: notes.chapters.count,
            turnCount: allTurns.count,
            takeawayCount: notes.takeaways.count,
            highlightCount: notes.highlights.count
        )
    }

    public func withUpdatedNotes(_ newNotes: EpisodeNotes, status newStatus: String? = nil) -> EpisodeDetail {
        EpisodeDetail(
            episodeID: episodeID,
            isDemo: isDemo,
            status: newStatus ?? status,
            hasAudio: hasAudio,
            audioURL: audioURL,
            metadata: metadata,
            notes: newNotes,
            availableExports: availableExports
        )
    }

    public var displayTitle: String {
        metadata.episode?.title ?? episodeID
    }

    public var podcastTitle: String {
        metadata.podcast?.title ?? "Podcast"
    }

    public var durationSeconds: Double {
        metadata.episode?.durationSeconds ?? metadata.audio?.measuredDurationSeconds ?? 0
    }

    public var durationFormatted: String {
        if let formatted = metadata.episode?.durationFormatted, !formatted.isEmpty {
            return formatted
        }
        return TimeFormatting.formatSeconds(durationSeconds)
    }

    public var allTurns: [TranscriptTurn] {
        notes.chapters.flatMap(\.turns)
    }
}

public struct EpisodeMetadata: Codable, Sendable {
    public let sourcePlatform: String?
    public let episodeID: String?
    public let canonicalURL: String?
    public let podcast: PodcastMeta?
    public let episode: EpisodeMeta?
    public let language: LanguageMeta?
    public let audio: AudioMeta?

    enum CodingKeys: String, CodingKey {
        case sourcePlatform = "source_platform"
        case episodeID = "episode_id"
        case canonicalURL = "canonical_url"
        case podcast
        case episode
        case language
        case audio
    }

    public init(
        sourcePlatform: String? = nil,
        episodeID: String? = nil,
        canonicalURL: String? = nil,
        podcast: PodcastMeta? = nil,
        episode: EpisodeMeta? = nil,
        language: LanguageMeta? = nil,
        audio: AudioMeta? = nil
    ) {
        self.sourcePlatform = sourcePlatform
        self.episodeID = episodeID
        self.canonicalURL = canonicalURL
        self.podcast = podcast
        self.episode = episode
        self.language = language
        self.audio = audio
    }
}

public struct PodcastMeta: Codable, Sendable {
    public let title: String?
    public let author: String?
    public let brief: String?
    public let description: String?
    public let coverURL: String?

    enum CodingKeys: String, CodingKey {
        case title, author, brief, description
        case coverURL = "cover_url"
    }

    public init(
        title: String? = nil,
        author: String? = nil,
        brief: String? = nil,
        description: String? = nil,
        coverURL: String? = nil
    ) {
        self.title = title
        self.author = author
        self.brief = brief
        self.description = description
        self.coverURL = coverURL
    }
}

public struct EpisodeMeta: Codable, Sendable {
    public let title: String?
    public let pubDateUTC: String?
    public let durationSeconds: Double?
    public let durationFormatted: String?
    public let coverURL: String?
    public let labels: [String]?

    enum CodingKeys: String, CodingKey {
        case title
        case pubDateUTC = "pub_date_utc"
        case durationSeconds = "duration_seconds"
        case durationFormatted = "duration_formatted"
        case coverURL = "cover_url"
        case labels
    }

    public init(
        title: String? = nil,
        pubDateUTC: String? = nil,
        durationSeconds: Double? = nil,
        durationFormatted: String? = nil,
        coverURL: String? = nil,
        labels: [String]? = nil
    ) {
        self.title = title
        self.pubDateUTC = pubDateUTC
        self.durationSeconds = durationSeconds
        self.durationFormatted = durationFormatted
        self.coverURL = coverURL
        self.labels = labels
    }
}

public struct LanguageMeta: Codable, Sendable {
    public let primary: String?
    public let isBilingual: Bool?

    enum CodingKeys: String, CodingKey {
        case primary
        case isBilingual = "is_bilingual"
    }

    public init(primary: String? = nil, isBilingual: Bool? = nil) {
        self.primary = primary
        self.isBilingual = isBilingual
    }
}

public struct AudioMeta: Codable, Sendable {
    public let url: String?
    public let mimeType: String?
    public let measuredDurationSeconds: Double?

    enum CodingKeys: String, CodingKey {
        case url
        case mimeType = "mime_type"
        case measuredDurationSeconds = "measured_duration_seconds"
    }

    public init(url: String? = nil, mimeType: String? = nil, measuredDurationSeconds: Double? = nil) {
        self.url = url
        self.mimeType = mimeType
        self.measuredDurationSeconds = measuredDurationSeconds
    }
}

// MARK: - 7 Podwise Sections

public struct EpisodeNotes: Codable, Sendable {
    public let isBilingual: Bool
    public let targetLanguage: String?
    public let speakers: [String]
    public let summary: BilingualText?
    public let takeaways: [BilingualText]
    public let qas: [EpisodeQA]
    public let keywords: [EpisodeKeyword]
    public let highlights: [EpisodeHighlight]
    public let mindmap: [MindmapPart]
    public let chapters: [EpisodeChapter]

    enum CodingKeys: String, CodingKey {
        case isBilingual = "is_bilingual"
        case targetLanguage = "target_language"
        case speakers, summary, takeaways, qas, keywords, highlights, mindmap, chapters
    }

    public init(
        isBilingual: Bool = false,
        targetLanguage: String? = nil,
        speakers: [String] = [],
        summary: BilingualText? = nil,
        takeaways: [BilingualText] = [],
        qas: [EpisodeQA] = [],
        keywords: [EpisodeKeyword] = [],
        highlights: [EpisodeHighlight] = [],
        mindmap: [MindmapPart] = [],
        chapters: [EpisodeChapter] = []
    ) {
        self.isBilingual = isBilingual
        self.targetLanguage = targetLanguage
        self.speakers = speakers
        self.summary = summary
        self.takeaways = takeaways
        self.qas = qas
        self.keywords = keywords
        self.highlights = highlights
        self.mindmap = mindmap
        self.chapters = chapters
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isBilingual = (try? c.decode(Bool.self, forKey: .isBilingual)) ?? false
        targetLanguage = try? c.decode(String.self, forKey: .targetLanguage)
        speakers = (try? c.decode([String].self, forKey: .speakers)) ?? []
        summary = try? c.decode(BilingualText.self, forKey: .summary)
        takeaways = (try? c.decode([BilingualText].self, forKey: .takeaways)) ?? []
        qas = (try? c.decode([EpisodeQA].self, forKey: .qas)) ?? []
        keywords = (try? c.decode([EpisodeKeyword].self, forKey: .keywords)) ?? []
        highlights = (try? c.decode([EpisodeHighlight].self, forKey: .highlights)) ?? []
        mindmap = (try? c.decode([MindmapPart].self, forKey: .mindmap)) ?? []
        chapters = (try? c.decode([EpisodeChapter].self, forKey: .chapters)) ?? []
    }

    public var hasAnyTranslation: Bool {
        if let t = summary?.translation, !t.isEmpty { return true }
        if takeaways.contains(where: { !($0.translation ?? "").isEmpty }) { return true }
        if chapters.contains(where: { $0.turns.contains(where: { !($0.translation ?? "").isEmpty }) }) { return true }
        return false
    }
}

public struct BilingualText: Codable, Identifiable, Sendable {
    public var id: String { text.prefix(64) + "|" + (translation?.prefix(32) ?? "") }
    public let text: String
    public let translation: String?

    public init(text: String, translation: String? = nil) {
        self.text = text
        self.translation = translation
    }
}

public struct EpisodeQA: Codable, Identifiable, Sendable {
    public var id: String { question }
    public let question: String
    public let questionZh: String?
    public let answer: String
    public let answerZh: String?
    public let timestamp: String?
    public let start: Double?

    enum CodingKeys: String, CodingKey {
        case question
        case questionZh = "question_zh"
        case answer
        case answerZh = "answer_zh"
        case timestamp, start
    }
}

public struct EpisodeKeyword: Codable, Identifiable, Sendable {
    public var id: String { term }
    public let term: String
    public let description: String
    public let termZh: String?
    public let descriptionZh: String?
    public let category: String?

    enum CodingKeys: String, CodingKey {
        case term, description
        case termZh = "term_zh"
        case descriptionZh = "description_zh"
        case category
    }
}

public struct EpisodeHighlight: Codable, Identifiable, Sendable {
    public var id: String { "\(time ?? "0")-\(text.prefix(40))" }
    public let time: String?
    public let start: Double?
    public let speaker: String?
    public let text: String
    public let translation: String?
    public let isUserClip: Bool?

    enum CodingKeys: String, CodingKey {
        case time, start, speaker, text, translation
        case isUserClip = "is_user_clip"
    }

    public init(
        time: String? = nil,
        start: Double? = nil,
        speaker: String? = nil,
        text: String,
        translation: String? = nil,
        isUserClip: Bool? = nil
    ) {
        self.time = time
        self.start = start
        self.speaker = speaker
        self.text = text
        self.translation = translation
        self.isUserClip = isUserClip
    }
}

public struct MindmapPart: Codable, Identifiable, Sendable {
    public var id: String { title }
    public let title: String
    public let titleZh: String?
    public let chapters: [MindmapChapter]

    enum CodingKeys: String, CodingKey {
        case title
        case titleZh = "title_zh"
        case chapters
    }

    public init(title: String, titleZh: String? = nil, chapters: [MindmapChapter] = []) {
        self.title = title
        self.titleZh = titleZh
        self.chapters = chapters
    }
}

public struct MindmapChapter: Codable, Identifiable, Sendable {
    public var id: String { title }
    public let title: String
    public let titleZh: String?
    public let bullets: [BilingualText]

    enum CodingKeys: String, CodingKey {
        case title
        case titleZh = "title_zh"
        case bullets
    }

    public init(title: String, titleZh: String? = nil, bullets: [BilingualText] = []) {
        self.title = title
        self.titleZh = titleZh
        self.bullets = bullets
    }
}

public struct EpisodeChapter: Codable, Identifiable, Sendable {
    public var id: String { "\(time ?? "0")-\(title)" }
    public let title: String
    public let titleZh: String?
    public let time: String?
    public let start: Double?
    public let summary: String?
    public let summaryZh: String?
    public let turns: [TranscriptTurn]

    enum CodingKeys: String, CodingKey {
        case title
        case titleZh = "title_zh"
        case time, start, summary
        case summaryZh = "summary_zh"
        case turns
    }

    public init(
        title: String,
        titleZh: String? = nil,
        time: String? = nil,
        start: Double? = nil,
        summary: String? = nil,
        summaryZh: String? = nil,
        turns: [TranscriptTurn] = []
    ) {
        self.title = title
        self.titleZh = titleZh
        self.time = time
        self.start = start
        self.summary = summary
        self.summaryZh = summaryZh
        self.turns = turns
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? c.decode(String.self, forKey: .title)) ?? "Chapter"
        titleZh = try? c.decode(String.self, forKey: .titleZh)
        time = try? c.decode(String.self, forKey: .time)
        start = try? c.decode(Double.self, forKey: .start)
        summary = try? c.decode(String.self, forKey: .summary)
        summaryZh = try? c.decode(String.self, forKey: .summaryZh)
        turns = (try? c.decode([TranscriptTurn].self, forKey: .turns)) ?? []
    }
}

public struct TranscriptTurn: Codable, Identifiable, Sendable {
    public var id: String { "\(index)-\(time)" }
    public let index: Int
    public let speaker: String
    public let time: String
    public let start: Double
    public let end: Double
    public let text: String
    public let translation: String?

    public init(
        index: Int,
        speaker: String,
        time: String,
        start: Double,
        end: Double,
        text: String,
        translation: String? = nil
    ) {
        self.index = index
        self.speaker = speaker
        self.time = time
        self.start = start
        self.end = end
        self.text = text
        self.translation = translation
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        index = (try? c.decode(Int.self, forKey: .index)) ?? 0
        speaker = (try? c.decode(String.self, forKey: .speaker)) ?? "Speaker"
        time = (try? c.decode(String.self, forKey: .time)) ?? "00:00"
        start = (try? c.decode(Double.self, forKey: .start)) ?? 0
        end = (try? c.decode(Double.self, forKey: .end)) ?? start
        text = (try? c.decode(String.self, forKey: .text)) ?? ""
        translation = try? c.decode(String.self, forKey: .translation)
    }
}

// MARK: - Server Health, Jobs, Feeds & Ask RAG

public struct ServerHealthResponse: Codable, Sendable {
    public let status: String
    public let demo: Bool?
    public let episodesDir: String?

    enum CodingKeys: String, CodingKey {
        case status, demo
        case episodesDir = "episodes_dir"
    }
}

public struct PipelineJob: Codable, Identifiable, Sendable {
    public let id: String
    public let url: String?
    public let status: String
    public let stage: String?
    public let percent: Double?
    public let message: String?
    public let episodeID: String?
    public let error: String?

    enum CodingKeys: String, CodingKey {
        case id, url, status, stage, percent, message, error
        case episodeID = "episode_id"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        url = try? c.decode(String.self, forKey: .url)
        status = (try? c.decode(String.self, forKey: .status)) ?? "queued"
        stage = try? c.decode(String.self, forKey: .stage)
        if let p = try? c.decode(Double.self, forKey: .percent) {
            percent = p
        } else if let pi = try? c.decode(Int.self, forKey: .percent) {
            percent = Double(pi)
        } else {
            percent = nil
        }
        message = try? c.decode(String.self, forKey: .message)
        episodeID = try? c.decode(String.self, forKey: .episodeID)
        error = try? c.decode(String.self, forKey: .error)
    }
}

public struct JobListResponse: Codable, Sendable {
    public let jobs: [PipelineJob]
}

public struct AskCitation: Codable, Identifiable, Hashable, Sendable {
    public var id: String { "\(episodeID ?? "ep")-\(time)-\(snippet.prefix(32))" }
    public let time: String
    public let start: Double
    public let speaker: String
    public let snippet: String
    public let episodeID: String?
    public let episodeTitle: String?

    enum CodingKeys: String, CodingKey {
        case time, start, speaker, snippet
        case episodeID = "episode_id"
        case episodeTitle = "episode_title"
    }

    public init(
        time: String,
        start: Double,
        speaker: String,
        snippet: String,
        episodeID: String? = nil,
        episodeTitle: String? = nil
    ) {
        self.time = time
        self.start = start
        self.speaker = speaker
        self.snippet = snippet
        self.episodeID = episodeID
        self.episodeTitle = episodeTitle
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        time = (try? c.decode(String.self, forKey: .time)) ?? "00:00"
        start = (try? c.decode(Double.self, forKey: .start)) ?? TimeFormatting.parseTimestamp(time)
        speaker = (try? c.decode(String.self, forKey: .speaker)) ?? "Speaker"
        snippet = (try? c.decode(String.self, forKey: .snippet)) ?? ""
        episodeID = try? c.decode(String.self, forKey: .episodeID)
        episodeTitle = try? c.decode(String.self, forKey: .episodeTitle)
    }
}

public struct AskResponse: Codable, Sendable {
    public let answer: String
    public let citations: [AskCitation]
    public let mode: String?
    public let provider: String?

    public init(answer: String, citations: [AskCitation], mode: String? = nil, provider: String? = nil) {
        self.answer = answer
        self.citations = citations
        self.mode = mode
        self.provider = provider
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        answer = (try? c.decode(String.self, forKey: .answer)) ?? ""
        citations = (try? c.decode([AskCitation].self, forKey: .citations)) ?? []
        mode = try? c.decode(String.self, forKey: .mode)
        provider = try? c.decode(String.self, forKey: .provider)
    }
}

public struct AskChatMessage: Identifiable, Sendable {
    public let id: UUID
    public let isUser: Bool
    public let text: String
    public let citations: [AskCitation]
    public let modeLabel: String?
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        isUser: Bool,
        text: String,
        citations: [AskCitation] = [],
        modeLabel: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.isUser = isUser
        self.text = text
        self.citations = citations
        self.modeLabel = modeLabel
        self.createdAt = createdAt
    }
}

// MARK: - Apple iTunes Discovery & RSS Models

public struct ITunesSearchResponse: Codable, Sendable {
    public let resultCount: Int
    public let results: [ITunesPodcast]
}

public struct ITunesPodcast: Codable, Identifiable, Hashable, Sendable {
    public var id: Int { collectionId }
    public let collectionId: Int
    public let collectionName: String
    public let artistName: String
    public let feedUrl: String?
    public let artworkUrl600: String?
    public let artworkUrl100: String?
    public let trackCount: Int?
    public let primaryGenreName: String?
    public let collectionViewUrl: String?

    public var bestArtworkURL: String? {
        artworkUrl600 ?? artworkUrl100
    }
}

public struct RSSEpisode: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let showTitle: String
    public let summary: String
    public let audioURL: String?
    public let linkURL: String?
    public let published: String?
    public let durationFormatted: String?
    public let durationSeconds: Double
    public let artworkURL: String?
}

public struct RSSFeedPreview: Sendable {
    public let feedURL: String
    public let title: String
    public let description: String
    public let artworkURL: String?
    public let episodes: [RSSEpisode]
}

// MARK: - Settings, BYO AI Presets & Share Extension Queue

public enum LanguageDisplayMode: String, CaseIterable, Identifiable, Sendable {
    case bilingual = "Bilingual"
    case original = "Original"
    case translated = "Translated"

    public var id: String { rawValue }
}

public struct TargetLanguageOption: Identifiable, Hashable, Sendable {
    public let code: String
    public let label: String
    public let nativeLabel: String

    public var id: String { code }

    public static let all: [TargetLanguageOption] = [
        .init(code: "zh", label: "Chinese", nativeLabel: "中文"),
        .init(code: "en", label: "English", nativeLabel: "English"),
        .init(code: "ja", label: "Japanese", nativeLabel: "日本語"),
        .init(code: "ko", label: "Korean", nativeLabel: "한국어"),
        .init(code: "es", label: "Spanish", nativeLabel: "Español"),
        .init(code: "fr", label: "French", nativeLabel: "Français"),
        .init(code: "de", label: "German", nativeLabel: "Deutsch"),
        .init(code: "pt", label: "Portuguese", nativeLabel: "Português"),
        .init(code: "none", label: "Original Only", nativeLabel: "No Translation")
    ]

    public static func label(for code: String?) -> String {
        guard let code else { return "Translation" }
        return all.first(where: { $0.code == code })?.nativeLabel ?? code.uppercased()
    }
}

public struct SubscribedPodcast: Codable, Identifiable, Hashable, Sendable {
    public var id: String { feedURL }
    public let collectionID: Int
    public let title: String
    public let author: String
    public let feedURL: String
    public let artworkURL: String?
    public let genre: String?
    public let subscribedAt: Date

    public init(
        collectionID: Int,
        title: String,
        author: String,
        feedURL: String,
        artworkURL: String? = nil,
        genre: String? = nil,
        subscribedAt: Date = Date()
    ) {
        self.collectionID = collectionID
        self.title = title
        self.author = author
        self.feedURL = feedURL
        self.artworkURL = artworkURL
        self.genre = genre
        self.subscribedAt = subscribedAt
    }

    public func toITunesPodcast() -> ITunesPodcast {
        ITunesPodcast(
            collectionId: collectionID,
            collectionName: title,
            artistName: author,
            feedUrl: feedURL,
            artworkUrl600: artworkURL,
            artworkUrl100: artworkURL,
            trackCount: nil,
            primaryGenreName: genre,
            collectionViewUrl: nil
        )
    }
}

public enum AIAPIStyle: String, Codable, Sendable {
    case openAICompatible
    case anthropic
}

public enum AIProviderCategory: String, CaseIterable, Identifiable, Sendable {
    case freeTier = "Free & Fast Tiers"
    case cloudFrontier = "Cloud Frontier"
    case localSelfHosted = "Local / Custom"

    public var id: String { rawValue }
}

public struct AIProviderPreset: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let badge: String
    public let category: AIProviderCategory
    public let tagline: String
    public let iconName: String
    public let apiStyle: AIAPIStyle
    public let defaultBaseURL: String
    public let defaultModel: String
    public let suggestedModels: [String]
    public let keyURL: String
    public let keyCTA: String
    public let requiresAPIKey: Bool
    public let supportsWhisper: Bool
    public let whisperModel: String?

    public static let all: [AIProviderPreset] = [
        .init(
            id: "gemini",
            name: "Google Gemini",
            badge: "Free Tier",
            category: .freeTier,
            tagline: "Best free all-rounder — huge context window for full podcasts",
            iconName: "sparkles",
            apiStyle: .openAICompatible,
            defaultBaseURL: "https://generativelanguage.googleapis.com/v1beta/openai",
            defaultModel: "gemini-2.5-flash",
            suggestedModels: ["gemini-2.5-flash", "gemini-2.5-pro", "gemini-2.0-flash"],
            keyURL: "https://aistudio.google.com/apikey",
            keyCTA: "Get Free Gemini API Key →",
            requiresAPIKey: true,
            supportsWhisper: false,
            whisperModel: nil
        ),
        .init(
            id: "groq",
            name: "Groq",
            badge: "Free + Whisper",
            category: .freeTier,
            tagline: "Ultra-fast free LLM + free Whisper v3 Turbo audio transcription",
            iconName: "bolt.fill",
            apiStyle: .openAICompatible,
            defaultBaseURL: "https://api.groq.com/openai/v1",
            defaultModel: "llama-3.3-70b-versatile",
            suggestedModels: ["llama-3.3-70b-versatile", "llama-3.1-8b-instant", "qwen/qwen3-32b"],
            keyURL: "https://console.groq.com/keys",
            keyCTA: "Get Free Groq API Key →",
            requiresAPIKey: true,
            supportsWhisper: true,
            whisperModel: "whisper-large-v3-turbo"
        ),
        .init(
            id: "openrouter",
            name: "OpenRouter",
            badge: "300+ Models",
            category: .freeTier,
            tagline: "One key for Gemini, Claude, GPT, DeepSeek & free open models",
            iconName: "network",
            apiStyle: .openAICompatible,
            defaultBaseURL: "https://openrouter.ai/api/v1",
            defaultModel: "google/gemini-2.5-flash",
            suggestedModels: ["google/gemini-2.5-flash", "anthropic/claude-sonnet-4", "deepseek/deepseek-chat-v3-0324"],
            keyURL: "https://openrouter.ai/keys",
            keyCTA: "Get OpenRouter Key →",
            requiresAPIKey: true,
            supportsWhisper: false,
            whisperModel: nil
        ),
        .init(
            id: "siliconflow",
            name: "SiliconFlow 硅基流动",
            badge: "CN / Free",
            category: .freeTier,
            tagline: "Fast China-friendly access to Qwen3 & DeepSeek open models",
            iconName: "cpu",
            apiStyle: .openAICompatible,
            defaultBaseURL: "https://api.siliconflow.cn/v1",
            defaultModel: "Qwen/Qwen3-8B",
            suggestedModels: ["Qwen/Qwen3-8B", "deepseek-ai/DeepSeek-V3", "Qwen/Qwen2.5-72B-Instruct"],
            keyURL: "https://cloud.siliconflow.cn/account/ak",
            keyCTA: "Get SiliconFlow Key →",
            requiresAPIKey: true,
            supportsWhisper: false,
            whisperModel: nil
        ),
        .init(
            id: "deepseek",
            name: "DeepSeek",
            badge: "Ultra Low Cost",
            category: .cloudFrontier,
            tagline: "Top bilingual EN/ZH podcast summaries at pennies per hour",
            iconName: "waveform.path.ecg",
            apiStyle: .openAICompatible,
            defaultBaseURL: "https://api.deepseek.com/v1",
            defaultModel: "deepseek-chat",
            suggestedModels: ["deepseek-chat", "deepseek-reasoner"],
            keyURL: "https://platform.deepseek.com/api_keys",
            keyCTA: "Get DeepSeek Key →",
            requiresAPIKey: true,
            supportsWhisper: false,
            whisperModel: nil
        ),
        .init(
            id: "openai",
            name: "OpenAI",
            badge: "GPT + Whisper",
            category: .cloudFrontier,
            tagline: "Reliable GPT-4o mini summaries + Whisper audio transcription",
            iconName: "brain.head.profile",
            apiStyle: .openAICompatible,
            defaultBaseURL: "https://api.openai.com/v1",
            defaultModel: "gpt-4o-mini",
            suggestedModels: ["gpt-4o-mini", "gpt-4.1-mini", "gpt-4o"],
            keyURL: "https://platform.openai.com/api-keys",
            keyCTA: "Get OpenAI Key →",
            requiresAPIKey: true,
            supportsWhisper: true,
            whisperModel: "whisper-1"
        ),
        .init(
            id: "anthropic",
            name: "Anthropic Claude",
            badge: "Best Writing",
            category: .cloudFrontier,
            tagline: "Sharpest structured takeaways, nuance & Q&A extraction",
            iconName: "text.quote",
            apiStyle: .anthropic,
            defaultBaseURL: "https://api.anthropic.com/v1",
            defaultModel: "claude-sonnet-4-20250514",
            suggestedModels: ["claude-sonnet-4-20250514", "claude-3-5-haiku-latest"],
            keyURL: "https://console.anthropic.com/settings/keys",
            keyCTA: "Get Anthropic Key →",
            requiresAPIKey: true,
            supportsWhisper: false,
            whisperModel: nil
        ),
        .init(
            id: "xai",
            name: "xAI Grok",
            badge: "Fast",
            category: .cloudFrontier,
            tagline: "Fast Grok-3 synthesis with direct OpenAI-compatible API",
            iconName: "sparkles.rectangle.stack",
            apiStyle: .openAICompatible,
            defaultBaseURL: "https://api.x.ai/v1",
            defaultModel: "grok-3-mini",
            suggestedModels: ["grok-3-mini", "grok-3"],
            keyURL: "https://console.x.ai/",
            keyCTA: "Get xAI Key →",
            requiresAPIKey: true,
            supportsWhisper: false,
            whisperModel: nil
        ),
        .init(
            id: "mistral",
            name: "Mistral AI",
            badge: "EU Privacy",
            category: .cloudFrontier,
            tagline: "Strong multilingual European models (EN/FR/DE/ES)",
            iconName: "wind",
            apiStyle: .openAICompatible,
            defaultBaseURL: "https://api.mistral.ai/v1",
            defaultModel: "mistral-small-latest",
            suggestedModels: ["mistral-small-latest", "mistral-large-latest"],
            keyURL: "https://console.mistral.ai/api-keys",
            keyCTA: "Get Mistral Key →",
            requiresAPIKey: true,
            supportsWhisper: false,
            whisperModel: nil
        ),
        .init(
            id: "ollama",
            name: "Ollama / Custom Endpoint",
            badge: "100% Local",
            category: .localSelfHosted,
            tagline: "Point to LAN/Tailscale Ollama, LM Studio, vLLM, or any OpenAI API",
            iconName: "server.rack",
            apiStyle: .openAICompatible,
            defaultBaseURL: "http://192.168.1.10:11434/v1",
            defaultModel: "qwen3:8b",
            suggestedModels: ["qwen3:8b", "llama3.2:3b", "gemma3:12b"],
            keyURL: "https://ollama.com/download",
            keyCTA: "Download Ollama (Free) →",
            requiresAPIKey: false,
            supportsWhisper: false,
            whisperModel: nil
        )
    ]

    public static func preset(for id: String) -> AIProviderPreset {
        all.first(where: { $0.id == id }) ?? all[0]
    }
}

public struct PendingSharedItem: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public let url: String
    public let title: String?
    public let createdAt: Date
    public let submittedToServer: Bool

    public init(
        id: UUID = UUID(),
        url: String,
        title: String? = nil,
        createdAt: Date = Date(),
        submittedToServer: Bool = false
    ) {
        self.id = id
        self.url = url
        self.title = title
        self.createdAt = createdAt
        self.submittedToServer = submittedToServer
    }
}

// MARK: - Formatting Helpers

public enum TimeFormatting {
    public static func formatSeconds(_ totalSeconds: Double) -> String {
        guard totalSeconds.isFinite && totalSeconds >= 0 else { return "00:00" }
        let sec = Int(totalSeconds.rounded())
        let h = sec / 3600
        let m = (sec % 3600) / 60
        let s = sec % 60
        if h > 0 {
            return String(format: "%02d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    public static func parseTimestamp(_ raw: String) -> Double {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ":")
            .compactMap { Double($0) }
        switch parts.count {
        case 3: return parts[0] * 3600 + parts[1] * 60 + parts[2]
        case 2: return parts[0] * 60 + parts[1]
        case 1: return parts[0]
        default: return 0
        }
    }
}
