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
        self.allTurns = Self.timeline(notes)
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
        allTurns = Self.timeline(notes)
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

    // Immutable derived index, omitted from CodingKeys. Reuse the chapter's storage when possible.
    public let allTurns: [TranscriptTurn]

    private static func timeline(_ notes: EpisodeNotes) -> [TranscriptTurn] {
        let turns = notes.chapters.count == 1 ? notes.chapters[0].turns : notes.chapters.flatMap(\.turns)
        for i in turns.indices.dropFirst() where turns[i].start < turns[i - 1].start {
            return turns.sorted { $0.start < $1.start }
        }
        return turns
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
    public let shownotes: String?
    public let transcriptURL: String?
    public let transcriptType: String?

    enum CodingKeys: String, CodingKey {
        case title
        case pubDateUTC = "pub_date_utc"
        case durationSeconds = "duration_seconds"
        case durationFormatted = "duration_formatted"
        case coverURL = "cover_url"
        case labels
        case shownotes
        case transcriptURL = "transcript_url"
        case transcriptType = "transcript_type"
    }

    public init(
        title: String? = nil,
        pubDateUTC: String? = nil,
        durationSeconds: Double? = nil,
        durationFormatted: String? = nil,
        coverURL: String? = nil,
        labels: [String]? = nil,
        shownotes: String? = nil,
        transcriptURL: String? = nil,
        transcriptType: String? = nil
    ) {
        self.title = title
        self.pubDateUTC = pubDateUTC
        self.durationSeconds = durationSeconds
        self.durationFormatted = durationFormatted
        self.coverURL = coverURL
        self.labels = labels
        self.shownotes = shownotes
        self.transcriptURL = transcriptURL
        self.transcriptType = transcriptType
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
    public let sponsorSegments: [SponsorSegment]
    public let resources: [MentionedResource]
    public let synthesisSource: String?

    enum CodingKeys: String, CodingKey {
        case isBilingual = "is_bilingual"
        case targetLanguage = "target_language"
        case speakers, summary, takeaways, qas, keywords, highlights, mindmap, chapters
        case sponsorSegments = "sponsor_segments"
        case resources
        case synthesisSource = "synthesis_source"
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
        chapters: [EpisodeChapter] = [],
        sponsorSegments: [SponsorSegment] = [],
        resources: [MentionedResource] = [],
        synthesisSource: String? = nil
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
        self.sponsorSegments = sponsorSegments
        self.resources = resources
        self.synthesisSource = synthesisSource
        self.hasAnyTranslation = Self.containsTranslation(summary, takeaways, chapters)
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
        let decodedChapters = (try? c.decode([EpisodeChapter].self, forKey: .chapters)) ?? []
        // Older builds inserted a synthetic Shownotes line, blocking real transcription on retry.
        if decodedChapters.count == 1, let ch = decodedChapters.first, ch.title == "Episode Shownotes",
           ch.turns.count == 1, let turn = ch.turns.first, turn.speaker == "Shownotes", turn.start == 0, turn.end == 0 {
            chapters = []
        } else {
            chapters = decodedChapters
        }
        sponsorSegments = (try? c.decode([SponsorSegment].self, forKey: .sponsorSegments)) ?? []
        resources = (try? c.decode([MentionedResource].self, forKey: .resources)) ?? []
        synthesisSource = try? c.decode(String.self, forKey: .synthesisSource)
        hasAnyTranslation = Self.containsTranslation(summary, takeaways, chapters)
    }

    // The reader and player check this on every progress update.
    public let hasAnyTranslation: Bool

    private static func containsTranslation(_ summary: BilingualText?, _ takeaways: [BilingualText], _ chapters: [EpisodeChapter]) -> Bool {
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
        if let art600 = artworkUrl600, !art600.isEmpty {
            return art600
        }
        guard let art100 = artworkUrl100, !art100.isEmpty else { return nil }
        return art100
            .replacingOccurrences(of: "100x100bb", with: "600x600bb")
            .replacingOccurrences(of: "170x170bb", with: "600x600bb")
    }
}

public struct RSSEpisode: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let showTitle: String
    public let summary: String
    public let shownotes: String
    public let audioURL: String?
    public let linkURL: String?
    public let published: String?
    public let durationFormatted: String?
    public let durationSeconds: Double
    public let artworkURL: String?
    public let transcriptURL: String?
    public let transcriptType: String?

    public init(
        id: String,
        title: String,
        showTitle: String,
        summary: String,
        shownotes: String? = nil,
        audioURL: String? = nil,
        linkURL: String? = nil,
        published: String? = nil,
        durationFormatted: String? = nil,
        durationSeconds: Double = 0,
        artworkURL: String? = nil,
        transcriptURL: String? = nil,
        transcriptType: String? = nil
    ) {
        self.id = id
        self.title = title
        self.showTitle = showTitle
        self.summary = summary
        let cleanFull = (shownotes ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.shownotes = cleanFull.isEmpty ? summary : cleanFull
        self.audioURL = audioURL
        self.linkURL = linkURL
        self.published = published
        self.durationFormatted = durationFormatted
        self.durationSeconds = durationSeconds
        self.artworkURL = artworkURL
        self.transcriptURL = transcriptURL
        self.transcriptType = transcriptType
    }
}

public struct PodcastGenre: Identifiable, Hashable, Sendable {
    public let id: Int?
    public let name: String
    public let iconName: String

    public static let all: [PodcastGenre] = [
        .init(id: nil, name: "Top All", iconName: "flame.fill"),
        .init(id: 1318, name: "Tech", iconName: "cpu"),
        .init(id: 1321, name: "Business", iconName: "chart.line.uptrend.xyaxis"),
        .init(id: 1489, name: "News", iconName: "newspaper"),
        .init(id: 1304, name: "Education", iconName: "graduationcap"),
        .init(id: 1324, name: "Society", iconName: "person.3"),
        .init(id: 1303, name: "Comedy", iconName: "face.smiling")
    ]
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

public struct AIModelOption: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let detail: String
    public let badge: String?
    public let isRecommended: Bool

    public init(
        id: String,
        name: String,
        detail: String,
        badge: String? = nil,
        isRecommended: Bool = false
    ) {
        self.id = id
        self.name = name
        self.detail = detail
        self.badge = badge
        self.isRecommended = isRecommended
    }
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
    public let models: [AIModelOption]
    public let keyURL: String
    public let keyCTA: String
    public let requiresAPIKey: Bool
    public let supportsWhisper: Bool
    public let whisperModel: String?

    public var supportsNativeAudio: Bool {
        id == "gemini"
    }

    public var supportsAnyCloudAudio: Bool {
        supportsWhisper || supportsNativeAudio
    }

    public var suggestedModels: [String] {
        models.map(\.id)
    }

    public func displayName(for modelID: String) -> String {
        models.first(where: { $0.id == modelID })?.name ?? modelID
    }

    public static let all: [AIProviderPreset] = [
        .init(
            id: "gemini",
            name: "Google Gemini",
            badge: "Free + Audio",
            category: .freeTier,
            tagline: "Best free all-rounder — native audio transcription + 1M context",
            iconName: "sparkles",
            apiStyle: .openAICompatible,
            defaultBaseURL: "https://generativelanguage.googleapis.com/v1beta/openai",
            defaultModel: "gemini-3.8-flash",
            models: [
                .init(id: "gemini-3.8-flash", name: "Gemini 3.8 Flash", detail: "Best balance of speed, quality & free 1M context", badge: "Recommended", isRecommended: true),
                .init(id: "gemini-3.5-flash-lite", name: "Gemini 3.5 Flash-Lite", detail: "Ultra-fast high-quota free tier for long queues", badge: "Fastest"),
                .init(id: "gemini-4-neon", name: "Gemini 4 Neon", detail: "Next-gen speed & structured podcast synthesis", badge: "New"),
                .init(id: "gemini-4-hydrogen", name: "Gemini 4 Hydrogen", detail: "Balanced flagship for dense technical shows", badge: "Flagship"),
                .init(id: "gemini-4-carbon", name: "Gemini 4 Carbon", detail: "Deepest reasoning for complex research episodes", badge: "Reasoning")
            ],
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
            tagline: "Ultra-fast free LLM + Whisper v3 Turbo audio transcription",
            iconName: "bolt.fill",
            apiStyle: .openAICompatible,
            defaultBaseURL: "https://api.groq.com/openai/v1",
            defaultModel: "openai/gpt-oss-120b",
            models: [
                .init(id: "openai/gpt-oss-120b", name: "GPT-OSS 120B", detail: "Flagship open-weight reasoning at Groq speed", badge: "Recommended", isRecommended: true),
                .init(id: "openai/gpt-oss-20b", name: "GPT-OSS 20B", detail: "Ultra-fast low-latency daily podcast summaries", badge: "Fastest"),
                .init(id: "llama-3.3-70b-versatile", name: "Llama 3.3 70B Versatile", detail: "Reliable multilingual Podwise summaries", badge: "Balanced"),
                .init(id: "llama-3.1-8b-instant", name: "Llama 3.1 8B Instant", detail: "Sub-second latency & highest free rate limit", badge: "Instant")
            ],
            keyURL: "https://console.groq.com/keys",
            keyCTA: "Get Free Groq API Key →",
            requiresAPIKey: true,
            supportsWhisper: true,
            whisperModel: "whisper-large-v3-turbo"
        ),
        .init(
            id: "openrouter",
            name: "OpenRouter",
            badge: "475+ Models",
            category: .freeTier,
            tagline: "One key for Gemini 3.8, Claude 5.5, GPT-6.2, DeepSeek V4 & free models",
            iconName: "network",
            apiStyle: .openAICompatible,
            defaultBaseURL: "https://openrouter.ai/api/v1",
            defaultModel: "google/gemini-3.8-flash",
            models: [
                .init(id: "google/gemini-3.8-flash", name: "Gemini 3.8 Flash", detail: "Fast & low-cost 1M-context podcast engine", badge: "Recommended", isRecommended: true),
                .init(id: "google/gemma-4-31b-it:free", name: "Gemma 4 31B (Free)", detail: "Zero-cost open-weight synthesis via OpenRouter", badge: "Free"),
                .init(id: "deepseek/deepseek-v4.1-flash", name: "DeepSeek V4.1 Flash", detail: "Ultra-affordable bilingual EN/ZH synthesis", badge: "Low Cost"),
                .init(id: "qwen/qwen3.8-flash", name: "Qwen 3.8 Flash", detail: "Strong multilingual EN/ZH/JA/KO notes", badge: "Multilingual"),
                .init(id: "anthropic/claude-sonnet-5.5", name: "Claude Sonnet 5.5", detail: "Editorial-grade takeaways & Q&A writing", badge: "Best Writing"),
                .init(id: "openai/gpt-6.2-sol", name: "GPT-6.2 Sol", detail: "Crisp structured JSON extraction & summaries", badge: "Flagship")
            ],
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
            tagline: "Fast China-friendly access to DeepSeek V4 & Qwen 3.8 models",
            iconName: "cpu",
            apiStyle: .openAICompatible,
            defaultBaseURL: "https://api.siliconflow.cn/v1",
            defaultModel: "deepseek-ai/DeepSeek-V4.1-Flash",
            models: [
                .init(id: "deepseek-ai/DeepSeek-V4.1-Flash", name: "DeepSeek V4.1 Flash", detail: "Fastest high-accuracy bilingual EN/ZH notes", badge: "Recommended", isRecommended: true),
                .init(id: "deepseek-ai/DeepSeek-V4-Pro", name: "DeepSeek V4 Pro", detail: "Deep flagship synthesis for technical podcasts", badge: "Flagship"),
                .init(id: "Qwen/Qwen3.8-27B", name: "Qwen 3.8 27B", detail: "Next-gen multilingual glossary & mindmap model", badge: "Multilingual"),
                .init(id: "Qwen/Qwen3-32B", name: "Qwen3 32B", detail: "Strong structured synthesis & reasoning", badge: "Balanced"),
                .init(id: "Qwen/Qwen3-8B", name: "Qwen3 8B (Free)", detail: "Zero-cost fast Chinese/English summaries", badge: "Free")
            ],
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
            defaultModel: "deepseek-flash",
            models: [
                .init(id: "deepseek-flash", name: "DeepSeek Flash", detail: "Fastest & best value for bilingual podcast notes", badge: "Recommended", isRecommended: true),
                .init(id: "deepseek-v4-pro", name: "DeepSeek V4 Pro", detail: "Flagship DeepSeek V4 for long deep-dive shows", badge: "Flagship"),
                .init(id: "deepseek-chat", name: "DeepSeek Chat", detail: "Stable general-purpose bilingual synthesis", badge: "Stable"),
                .init(id: "deepseek-reasoner", name: "DeepSeek Reasoner", detail: "Multi-step reasoning for research interviews", badge: "Reasoning")
            ],
            keyURL: "https://platform.deepseek.com/api_keys",
            keyCTA: "Get DeepSeek Key →",
            requiresAPIKey: true,
            supportsWhisper: false,
            whisperModel: nil
        ),
        .init(
            id: "openai",
            name: "OpenAI",
            badge: "GPT-6.2 + ASR",
            category: .cloudFrontier,
            tagline: "GPT-6.2 structured summaries + gpt-transcribe audio transcription",
            iconName: "brain.head.profile",
            apiStyle: .openAICompatible,
            defaultBaseURL: "https://api.openai.com/v1",
            defaultModel: "gpt-6.2-sol",
            models: [
                .init(id: "gpt-6.2-sol", name: "GPT-6.2 Sol", detail: "Fast, affordable & rock-solid structured notes", badge: "Recommended", isRecommended: true),
                .init(id: "gpt-6.2-astra", name: "GPT-6.2 Astra", detail: "Balanced flagship for multi-hour interviews", badge: "Flagship"),
                .init(id: "gpt-6.2-astra-pro", name: "GPT-6.2 Astra Pro", detail: "Maximum reasoning depth & technical fidelity", badge: "Reasoning"),
                .init(id: "gpt-6.1-terra", name: "GPT-6.1 Terra", detail: "Reliable long-context workhorse model", badge: "Long Context"),
                .init(id: "gpt-6-luna", name: "GPT-6 Luna", detail: "Ultra-fast low-cost daily episode digests", badge: "Fast")
            ],
            keyURL: "https://platform.openai.com/api-keys",
            keyCTA: "Get OpenAI Key →",
            requiresAPIKey: true,
            supportsWhisper: true,
            whisperModel: "gpt-transcribe"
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
            defaultModel: "claude-sonnet-5-5",
            models: [
                .init(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5", detail: "Best editorial prose, mindmaps & nuance", badge: "Recommended", isRecommended: true),
                .init(id: "claude-haiku-5-5", name: "Claude Haiku 5.5", detail: "Ultra-fast low-cost podcast notes & Ask AI", badge: "Fast"),
                .init(id: "claude-opus-5-5", name: "Claude Opus 5.5", detail: "Maximum depth for complex technical interviews", badge: "Flagship"),
                .init(id: "claude-sonnet-4-6", name: "Claude Sonnet 4.6", detail: "Proven reliable structured synthesis", badge: "Stable"),
                .init(id: "claude-opus-4-6", name: "Claude Opus 4.6", detail: "Deep analysis for long-form research shows", badge: "Reasoning")
            ],
            keyURL: "https://console.anthropic.com/settings/keys",
            keyCTA: "Get Anthropic Key →",
            requiresAPIKey: true,
            supportsWhisper: false,
            whisperModel: nil
        ),
        .init(
            id: "xai",
            name: "xAI Grok",
            badge: "Grok 4.7",
            category: .cloudFrontier,
            tagline: "Fast Grok 4.7 synthesis with direct OpenAI-compatible API",
            iconName: "sparkles.rectangle.stack",
            apiStyle: .openAICompatible,
            defaultBaseURL: "https://api.x.ai/v1",
            defaultModel: "grok-4.7",
            models: [
                .init(id: "grok-4.7", name: "Grok 4.7", detail: "Latest flagship Grok for crisp episode notes", badge: "Recommended", isRecommended: true),
                .init(id: "grok-4.6", name: "Grok 4.6", detail: "Balanced high-throughput podcast synthesis", badge: "Balanced"),
                .init(id: "grok-4.1-fast", name: "Grok 4.1 Fast", detail: "Low-latency fast digests & Ask AI Q&A", badge: "Fast"),
                .init(id: "grok-4.20-reasoning", name: "Grok 4.20 Reasoning", detail: "Deep multi-step reasoning for dense shows", badge: "Reasoning")
            ],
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
            defaultModel: "mistral-large-latest",
            models: [
                .init(id: "mistral-large-latest", name: "Mistral Large 4", detail: "Flagship reasoning across EN/FR/DE/ES/PT", badge: "Recommended", isRecommended: true),
                .init(id: "mistral-medium-latest", name: "Mistral Medium 3.5", detail: "Balanced accuracy for multi-language notes", badge: "Balanced"),
                .init(id: "mistral-small-latest", name: "Mistral Small 4", detail: "Fast & affordable European multilingual model", badge: "Fast"),
                .init(id: "mistral-small-2603", name: "Mistral Small 2603", detail: "Pinned lightweight multilingual snapshot", badge: "Pinned")
            ],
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
            models: [
                .init(id: "qwen3:8b", name: "Qwen3 8B (Local)", detail: "Best all-round 8B bilingual local model", badge: "Recommended", isRecommended: true),
                .init(id: "gemma4:12b", name: "Gemma 4 12B (Local)", detail: "Crisp English & multilingual summaries", badge: "Balanced"),
                .init(id: "gemma4:26b", name: "Gemma 4 26B (Local)", detail: "High-precision synthesis on 24GB+ Apple Silicon", badge: "Quality"),
                .init(id: "qwen3:32b", name: "Qwen3 32B (Local)", detail: "Flagship bilingual local synthesis & glossary", badge: "Flagship"),
                .init(id: "deepseek-r1:8b", name: "DeepSeek R1 8B (Local)", detail: "Local reasoning model for analytical episodes", badge: "Reasoning"),
                .init(id: "llama4:scout", name: "Llama 4 Scout (Local)", detail: "Long-context local model for multi-hour shows", badge: "Long Context")
            ],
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

// MARK: - Daily-Driver Queue, Progress & Offline Download Models

public struct QueueItem: Codable, Identifiable, Hashable, Sendable {
    public var id: String { episodeID }
    public let episodeID: String
    public let title: String
    public let podcastTitle: String
    public let artworkURL: String?
    public let audioURL: String
    public let durationSeconds: Double
    public let addedAt: Date

    public init(
        episodeID: String,
        title: String,
        podcastTitle: String,
        artworkURL: String? = nil,
        audioURL: String,
        durationSeconds: Double = 0,
        addedAt: Date = Date()
    ) {
        self.episodeID = episodeID
        self.title = title
        self.podcastTitle = podcastTitle
        self.artworkURL = artworkURL
        self.audioURL = audioURL
        self.durationSeconds = durationSeconds
        self.addedAt = addedAt
    }
}

public struct EpisodeProgress: Codable, Hashable, Sendable {
    public var positionSeconds: Double
    public var durationSeconds: Double
    public var isPlayed: Bool
    public var lastPlayedAt: Date

    public init(
        positionSeconds: Double = 0,
        durationSeconds: Double = 0,
        isPlayed: Bool = false,
        lastPlayedAt: Date = Date()
    ) {
        self.positionSeconds = positionSeconds
        self.durationSeconds = durationSeconds
        self.isPlayed = isPlayed
        self.lastPlayedAt = lastPlayedAt
    }

    public var fraction: Double {
        guard durationSeconds > 0 else { return isPlayed ? 1.0 : 0 }
        if isPlayed { return 1.0 }
        return min(max(positionSeconds / durationSeconds, 0), 1)
    }

    public var remainingSeconds: Double {
        guard durationSeconds > 0 else { return 0 }
        if isPlayed { return 0 }
        return max(durationSeconds - positionSeconds, 0)
    }

    public var remainingLabel: String? {
        if isPlayed { return "Played" }
        guard durationSeconds > 0, positionSeconds > 5 else { return nil }
        let remMin = max(1, Int((remainingSeconds / 60.0).rounded()))
        if remMin >= 60 {
            return "\(remMin / 60)h \(remMin % 60)m left"
        }
        return "\(remMin)m left"
    }
}

public enum DownloadState: Equatable, Sendable {
    case notDownloaded
    case downloading(progress: Double)
    case downloaded(fileSizeBytes: Int64)
    case failed(String)
}

// MARK: - v1.3 Blue-Ocean Feature Models (Sponsors, Resources Vault, Study Cards, Briefing, Private RSS, ABS)

public struct SponsorSegment: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let start: Double
    public let end: Double
    public let label: String

    public init(id: String? = nil, start: Double, end: Double, label: String = "Sponsor") {
        let resolvedID = (id?.isEmpty == false) ? id! : "sponsor-\(Int(start))-\(Int(end))"
        self.id = resolvedID
        self.start = start
        self.end = end
        self.label = label.isEmpty ? "Sponsor" : label
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let s = (try? c.decode(Double.self, forKey: .start)) ?? 0
        let e = (try? c.decode(Double.self, forKey: .end)) ?? s
        let lbl = (try? c.decode(String.self, forKey: .label)) ?? "Sponsor"
        let rawID = try? c.decode(String.self, forKey: .id)
        self.init(id: rawID, start: s, end: e, label: lbl)
    }

    public var durationSeconds: Double {
        max(0, end - start)
    }

    public var durationFormatted: String {
        TimeFormatting.formatSeconds(durationSeconds)
    }
}

public struct MentionedResource: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let category: String // "book", "paper", "tool", "person", "link"
    public let context: String
    public let time: String?
    public let start: Double?
    public let url: String?

    public init(
        id: String? = nil,
        title: String,
        category: String = "tool",
        context: String = "",
        time: String? = nil,
        start: Double? = nil,
        url: String? = nil
    ) {
        self.id = (id?.isEmpty == false) ? id! : "\(category.lowercased())-\(title.lowercased())"
        self.title = title
        self.category = category.lowercased()
        self.context = context
        self.time = time
        self.start = start
        self.url = url
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let t = (try? c.decode(String.self, forKey: .title)) ?? "Resource"
        let cat = (try? c.decode(String.self, forKey: .category)) ?? "tool"
        let ctx = (try? c.decode(String.self, forKey: .context)) ?? ""
        let tm = try? c.decode(String.self, forKey: .time)
        let st = try? c.decode(Double.self, forKey: .start)
        let link = try? c.decode(String.self, forKey: .url)
        let rawID = try? c.decode(String.self, forKey: .id)
        self.init(id: rawID, title: t, category: cat, context: ctx, time: tm, start: st, url: link)
    }

    public var iconName: String {
        switch category.lowercased() {
        case "book": return "book.closed.fill"
        case "paper": return "doc.text.magnifyingglass"
        case "tool": return "wrench.and.screwdriver.fill"
        case "person": return "person.fill"
        default: return "link"
        }
    }

    public var displayCategory: String {
        switch category.lowercased() {
        case "book": return "Book"
        case "paper": return "Paper"
        case "tool": return "Tool"
        case "person": return "Person"
        default: return "Link"
        }
    }
}

public struct SavedStudyCard: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public let episodeID: String
    public let episodeTitle: String
    public let front: String
    public let back: String
    public let speaker: String
    public let time: String
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        episodeID: String,
        episodeTitle: String,
        front: String,
        back: String,
        speaker: String,
        time: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.episodeID = episodeID
        self.episodeTitle = episodeTitle
        self.front = front
        self.back = back
        self.speaker = speaker
        self.time = time
        self.createdAt = createdAt
    }
}

public struct BriefingPick: Codable, Identifiable, Hashable, Sendable {
    public var id: String { "\(episodeID)-\(title.prefix(32))" }
    public let episodeID: String
    public let title: String
    public let podcastTitle: String
    public let reason: String
    public let durationFormatted: String?
    public let isRSSInbox: Bool
    public let audioURL: String?

    public init(
        episodeID: String,
        title: String,
        podcastTitle: String,
        reason: String,
        durationFormatted: String? = nil,
        isRSSInbox: Bool = false,
        audioURL: String? = nil
    ) {
        self.episodeID = episodeID
        self.title = title
        self.podcastTitle = podcastTitle
        self.reason = reason
        self.durationFormatted = durationFormatted
        self.isRSSInbox = isRSSInbox
        self.audioURL = audioURL
    }
}

public struct MorningBriefingDigest: Codable, Sendable {
    public let generatedAt: Date
    public let headline: String
    public let mustListen: [BriefingPick]
    public let crossShowThemes: [String]
    public let skipOrSkim: [BriefingPick]

    public init(
        generatedAt: Date = Date(),
        headline: String,
        mustListen: [BriefingPick],
        crossShowThemes: [String],
        skipOrSkim: [BriefingPick]
    ) {
        self.generatedAt = generatedAt
        self.headline = headline
        self.mustListen = mustListen
        self.crossShowThemes = crossShowThemes
        self.skipOrSkim = skipOrSkim
    }
}

public struct PrivateFeedAuth: Codable, Hashable, Sendable {
    public let username: String
    public let password: String

    public init(username: String, password: String) {
        self.username = username
        self.password = password
    }

    public var basicAuthHeaderValue: String? {
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUser.isEmpty || !password.isEmpty else { return nil }
        let raw = "\(trimmedUser):\(password)"
        return "Basic \(Data(raw.utf8).base64EncodedString())"
    }
}

public struct ABSConnectionConfig: Codable, Hashable, Sendable {
    public let serverURL: String
    public let isConnected: Bool
    public let username: String?

    public init(serverURL: String, isConnected: Bool = false, username: String? = nil) {
        self.serverURL = serverURL
        self.isConnected = isConnected
        self.username = username
    }
}

// MARK: - Formatting Helpers

public enum TimeFormatting {
    public static func formatSeconds(_ totalSeconds: Double) -> String {
        guard totalSeconds.isFinite && totalSeconds >= 0 && totalSeconds < Double(Int.max) else { return "00:00" }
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
