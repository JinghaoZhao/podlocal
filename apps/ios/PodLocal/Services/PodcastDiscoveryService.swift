import Foundation

private actor PodcastChartsCache {
    static let shared = PodcastChartsCache()
    private var entries: [String: (fetchedAt: Date, shows: [ITunesPodcast])] = [:]
    private let ttl: TimeInterval = 600 // 10 minutes

    func get(key: String) -> [ITunesPodcast]? {
        guard let hit = entries[key], Date().timeIntervalSince(hit.fetchedAt) < ttl else {
            return nil
        }
        return hit.shows
    }

    func set(key: String, shows: [ITunesPodcast]) {
        entries[key] = (Date(), shows)
    }
}

/// Live Apple Podcasts Top Charts + iTunes Podcast Search + pure Foundation `XMLParser` RSS 2.0/Atom episode & shownotes previewer.
enum PodcastDiscoveryService {
    enum DiscoveryError: LocalizedError {
        case invalidQuery
        case invalidFeedURL
        case httpStatus(Int)
        case parseFailed
        case emptyChart

        var errorDescription: String? {
            switch self {
            case .invalidQuery: return "Enter a podcast name, host, or topic to search."
            case .invalidFeedURL: return "Invalid RSS feed URL."
            case .httpStatus(let code): return "Couldn't reach Apple Podcasts right now (HTTP \(code)). Pull to refresh or try again."
            case .parseFailed: return "Could not parse podcast RSS feed."
            case .emptyChart: return "No chart entries returned for this region right now."
            }
        }
    }

    struct WebpageEpisodeMeta: Sendable {
        let title: String?
        let description: String?
        let audioURL: String?
        let imageURL: String?
        let siteName: String?
    }

    /// Lightweight OpenGraph / HTML audio fallback for direct podcast episode pages (e.g., Xiaoyuzhou, web players).
    static func fetchWebpageMetadata(urlString: String) async -> WebpageEpisodeMeta? {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let html = String(data: data.prefix(180_000), encoding: .utf8)
                ?? String(data: data.prefix(180_000), encoding: .isoLatin1) else {
            return nil
        }

        func metaContent(for names: [String]) -> String? {
            for name in names {
                let escaped = NSRegularExpression.escapedPattern(for: name)
                let patterns = [
                    #"<meta[^>]+(?:property|name)\s*=\s*["']"# + escaped + #"["'][^>]+content\s*=\s*["']([^"']+)["']"#,
                    #"<meta[^>]+content\s*=\s*["']([^"']+)["'][^>]+(?:property|name)\s*=\s*["']"# + escaped + #"["']"#
                ]
                for pattern in patterns {
                    if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                       let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                       let range = Range(match.range(at: 1), in: html) {
                        let raw = String(html[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !raw.isEmpty {
                            return decodeBasicHTMLEntities(raw)
                        }
                    }
                }
            }
            return nil
        }

        var title = metaContent(for: ["og:title", "twitter:title"])
        if title == nil,
           let titleRegex = try? NSRegularExpression(pattern: #"<title[^>]*>([^<]+)</title>"#, options: [.caseInsensitive]),
           let match = titleRegex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
           let range = Range(match.range(at: 1), in: html) {
            let candidate = decodeBasicHTMLEntities(String(html[range])).trimmingCharacters(in: .whitespacesAndNewlines)
            if !candidate.isEmpty { title = candidate }
        }
        let desc = metaContent(for: ["og:description", "description", "twitter:description"])
        let audio = metaContent(for: ["og:audio", "og:audio:secure_url", "og:audio:url"])
        let image = metaContent(for: ["og:image", "twitter:image"])
        let site = metaContent(for: ["og:site_name"])

        if title == nil && desc == nil && audio == nil && image == nil {
            return nil
        }
        return WebpageEpisodeMeta(title: title, description: desc, audioURL: audio, imageURL: image, siteName: site)
    }

    private static func decodeBasicHTMLEntities(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }

    // MARK: - 1. Real-Time Apple Podcasts Top Charts per Country & Genre

    static func fetchTopCharts(
        country: String,
        genreID: Int? = nil,
        limit: Int = 25,
        forceRefresh: Bool = false
    ) async throws -> [ITunesPodcast] {
        let code = country.lowercased()
        let cacheKey = "\(code)-\(genreID ?? 0)-\(limit)"
        if !forceRefresh, let cached = await PodcastChartsCache.shared.get(key: cacheKey) {
            return cached
        }

        let clampedLimit = min(max(limit, 5), 50)
        let chartURLString: String
        if let genreID {
            chartURLString = "https://itunes.apple.com/\(code)/rss/toppodcasts/limit=\(clampedLimit)/genre=\(genreID)/json"
        } else {
            chartURLString = "https://itunes.apple.com/\(code)/rss/toppodcasts/limit=\(clampedLimit)/json"
        }

        guard let chartURL = URL(string: chartURLString) else {
            throw DiscoveryError.invalidFeedURL
        }

        var chartReq = URLRequest(url: chartURL, timeoutInterval: 15)
        chartReq.setValue("PodLocal-iOS/1.2", forHTTPHeaderField: "User-Agent")

        let (chartData, chartResp) = try await URLSession.shared.data(for: chartReq)
        if let http = chartResp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw DiscoveryError.httpStatus(http.statusCode)
        }

        let orderedIDs = extractChartIDs(from: chartData)
        guard !orderedIDs.isEmpty else {
            throw DiscoveryError.emptyChart
        }

        // Batch-resolve full ITunesPodcast metadata in ONE single Apple Lookup request
        let idList = orderedIDs.joined(separator: ",")
        var lookupComps = URLComponents(string: "https://itunes.apple.com/lookup")!
        lookupComps.queryItems = [
            URLQueryItem(name: "id", value: idList),
            URLQueryItem(name: "country", value: code),
            URLQueryItem(name: "entity", value: "podcast")
        ]
        guard let lookupURL = lookupComps.url else {
            throw DiscoveryError.invalidFeedURL
        }

        var lookupReq = URLRequest(url: lookupURL, timeoutInterval: 15)
        lookupReq.setValue("PodLocal-iOS/1.2", forHTTPHeaderField: "User-Agent")

        let (lookupData, lookupResp) = try await URLSession.shared.data(for: lookupReq)
        if let http = lookupResp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw DiscoveryError.httpStatus(http.statusCode)
        }

        let decoded = try JSONDecoder().decode(ITunesSearchResponse.self, from: lookupData)
        var byID: [String: ITunesPodcast] = [:]
        for show in decoded.results where show.feedUrl != nil {
            byID[String(show.collectionId)] = show
        }

        let ranked: [ITunesPodcast] = orderedIDs.compactMap { byID[$0] }
        let finalList = ranked.isEmpty ? decoded.results.filter { $0.feedUrl != nil } : ranked
        await PodcastChartsCache.shared.set(key: cacheKey, shows: finalList)
        return finalList
    }

    private static func extractChartIDs(from data: Data) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let feed = root["feed"] as? [String: Any] else {
            return []
        }
        let entries: [[String: Any]]
        if let arr = feed["entry"] as? [[String: Any]] {
            entries = arr
        } else if let single = feed["entry"] as? [String: Any] {
            entries = [single]
        } else {
            return []
        }

        var ids: [String] = []
        var seen = Set<String>()
        for entry in entries {
            if let idObj = entry["id"] as? [String: Any],
               let attrs = idObj["attributes"] as? [String: Any],
               let rawID = attrs["im:id"] as? String,
               !rawID.isEmpty,
               seen.insert(rawID).inserted {
                ids.append(rawID)
            }
        }
        return ids
    }

    // MARK: - 2. Global Podcast Search

    static func searchPodcasts(query: String, country: String = "us", limit: Int = 20) async throws -> [ITunesPodcast] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DiscoveryError.invalidQuery }

        var comps = URLComponents(string: "https://itunes.apple.com/search")!
        comps.queryItems = [
            URLQueryItem(name: "media", value: "podcast"),
            URLQueryItem(name: "entity", value: "podcast"),
            URLQueryItem(name: "country", value: country.lowercased()),
            URLQueryItem(name: "limit", value: String(min(max(limit, 1), 50))),
            URLQueryItem(name: "term", value: trimmed)
        ]

        guard let url = comps.url else { throw DiscoveryError.invalidQuery }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("PodLocal-iOS/1.2", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw DiscoveryError.httpStatus(http.statusCode)
        }
        let decoded = try JSONDecoder().decode(ITunesSearchResponse.self, from: data)
        return decoded.results.filter { $0.feedUrl != nil }
    }

    // MARK: - 2b. Apple Podcasts URL Lookup & Subscriptions Inbox

    /// Resolves an Apple Podcasts show URL (e.g. `https://podcasts.apple.com/.../id1434243584`) into an `ITunesPodcast`.
    static func lookupApplePodcast(fromURL rawURL: String) async throws -> ITunesPodcast? {
        guard let regex = try? NSRegularExpression(pattern: "/id(\\d+)", options: [.caseInsensitive]) else {
            return nil
        }
        let ns = rawURL as NSString
        guard let match = regex.firstMatch(in: rawURL, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges >= 2 else {
            return nil
        }
        let collectionID = ns.substring(with: match.range(at: 1))
        var comps = URLComponents(string: "https://itunes.apple.com/lookup")!
        comps.queryItems = [
            URLQueryItem(name: "id", value: collectionID),
            URLQueryItem(name: "entity", value: "podcast")
        ]
        guard let url = comps.url else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("PodLocal-iOS/1.2", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw DiscoveryError.httpStatus(http.statusCode)
        }
        let decoded = try JSONDecoder().decode(ITunesSearchResponse.self, from: data)
        return decoded.results.first { $0.feedUrl != nil }
    }

    /// Concurrently fetches the latest episodes across up to 10 subscribed shows and returns them newest-first.
    static func fetchSubscriptionsInbox(
        subscriptions: [SubscribedPodcast],
        perShowLimit: Int = 3
    ) async -> [RSSEpisode] {
        let targets = Array(subscriptions.prefix(10))
        guard !targets.isEmpty else { return [] }

        let collected: [(date: Date, episode: RSSEpisode)] = await withTaskGroup(
            of: [(Date, RSSEpisode)].self
        ) { group in
            for sub in targets {
                group.addTask {
                    guard let preview = try? await fetchFeedEpisodes(
                        feedURL: sub.feedURL,
                        fallbackShowTitle: sub.title,
                        fallbackArtwork: sub.artworkURL,
                        limit: perShowLimit
                    ) else {
                        return []
                    }
                    return preview.episodes.map { ep in
                        (parseDisplayOrRawDate(ep.published) ?? .distantPast, ep)
                    }
                }
            }
            var merged: [(Date, RSSEpisode)] = []
            for await batch in group {
                merged.append(contentsOf: batch)
            }
            return merged
        }

        return collected
            .sorted { $0.date > $1.date }
            .map(\.episode)
    }

    private static func parseDisplayOrRawDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        for fmt in ["MMM d, yyyy", "yyyy-MM-dd"] {
            df.dateFormat = fmt
            if let d = df.date(from: raw) { return d }
        }
        return nil
    }

    // MARK: - 3. RSS 2.0 / Atom Episode & Rich Shownotes Parser

    static func fetchFeedEpisodes(
        feedURL: String,
        fallbackShowTitle: String = "",
        fallbackArtwork: String? = nil,
        limit: Int = 25,
        auth: PrivateFeedAuth? = nil
    ) async throws -> RSSFeedPreview {
        guard let url = URL(string: feedURL),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw DiscoveryError.invalidFeedURL
        }

        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("PodLocal-iOS/1.3 (+https://github.com/JinghaoZhao/podlocal)", forHTTPHeaderField: "User-Agent")
        let effectiveAuth = auth ?? SharedConfigStore.shared.privateFeedAuth(for: feedURL)
        if let authHeader = effectiveAuth?.basicAuthHeaderValue {
            req.setValue(authHeader, forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw DiscoveryError.httpStatus(http.statusCode)
        }

        let parserDelegate = RSSFeedParserDelegate(
            feedURL: feedURL,
            fallbackTitle: fallbackShowTitle,
            fallbackArtwork: fallbackArtwork,
            limit: limit
        )
        let parser = XMLParser(data: data)
        parser.delegate = parserDelegate
        guard parser.parse() else {
            throw DiscoveryError.parseFailed
        }
        return parserDelegate.buildPreview()
    }
}

private final class RSSFeedParserDelegate: NSObject, XMLParserDelegate {
    private let feedURL: String
    private let fallbackTitle: String
    private let fallbackArtwork: String?
    private let limit: Int

    private var channelTitle = ""
    private var channelDescription = ""
    private var channelArtwork: String?

    private var inItem = false
    private var currentElement = ""
    private var buffer = ""

    private var itemTitle = ""
    private var itemContentEncoded = ""
    private var itemDescription = ""
    private var itemItunesSummary = ""
    private var itemAudioURL: String?
    private var itemLink: String?
    private var itemPubDate: String?
    private var itemDurationRaw = ""
    private var itemGUID: String?
    private var itemArtwork: String?

    private var episodes: [RSSEpisode] = []

    init(feedURL: String, fallbackTitle: String, fallbackArtwork: String?, limit: Int) {
        self.feedURL = feedURL
        self.fallbackTitle = fallbackTitle
        self.fallbackArtwork = fallbackArtwork
        self.limit = limit
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let tag = elementName.lowercased()
        currentElement = tag
        buffer = ""

        if tag == "item" || tag == "entry" {
            inItem = true
            itemTitle = ""
            itemContentEncoded = ""
            itemDescription = ""
            itemItunesSummary = ""
            itemAudioURL = nil
            itemLink = nil
            itemPubDate = nil
            itemDurationRaw = ""
            itemGUID = nil
            itemArtwork = nil
        } else if tag == "enclosure", inItem {
            if let href = attributeDict["url"], !href.isEmpty {
                itemAudioURL = href
            }
        } else if tag == "itunes:image" || tag == "image" {
            if let href = attributeDict["href"], !href.isEmpty {
                if inItem {
                    itemArtwork = href
                } else if channelArtwork == nil {
                    channelArtwork = href
                }
            }
        } else if tag == "link", inItem {
            if let href = attributeDict["href"], !href.isEmpty {
                let rel = attributeDict["rel"]?.lowercased() ?? ""
                if rel == "enclosure" {
                    itemAudioURL = href
                } else if itemLink == nil {
                    itemLink = href
                }
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        buffer += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let tag = elementName.lowercased()
        let text = buffer.trimmingCharacters(in: .whitespacesAndNewlines)

        if inItem {
            switch tag {
            case "title":
                if itemTitle.isEmpty { itemTitle = text }
            case "content:encoded", "content":
                if text.count > itemContentEncoded.count {
                    itemContentEncoded = text
                }
            case "description":
                if text.count > itemDescription.count {
                    itemDescription = text
                }
            case "itunes:summary", "summary":
                if text.count > itemItunesSummary.count {
                    itemItunesSummary = text
                }
            case "link":
                if itemLink == nil && !text.isEmpty { itemLink = text }
            case "pubdate", "published", "updated":
                if itemPubDate == nil && !text.isEmpty { itemPubDate = text }
            case "itunes:duration", "duration":
                if itemDurationRaw.isEmpty { itemDurationRaw = text }
            case "guid", "id":
                if itemGUID == nil && !text.isEmpty { itemGUID = text }
            case "item", "entry":
                inItem = false
                if episodes.count < limit, !itemTitle.isEmpty {
                    let showName = channelTitle.isEmpty ? fallbackTitle : channelTitle
                    let (durSec, durFmt) = Self.parseDuration(itemDurationRaw)
                    let epID = itemGUID ?? itemAudioURL ?? "\(feedURL)-\(episodes.count)"

                    // Prefer rich <content:encoded>, fall back to <description>, then <itunes:summary>
                    let richestHTML = [itemContentEncoded, itemDescription, itemItunesSummary]
                        .first(where: { !$0.isEmpty }) ?? ""
                    let formattedShownotes = Self.formatHTMLToShownotes(richestHTML)
                    let compactSummary = Self.stripHTMLToSingleLine(
                        !itemItunesSummary.isEmpty ? itemItunesSummary : richestHTML
                    )

                    episodes.append(
                        RSSEpisode(
                            id: epID,
                            title: itemTitle,
                            showTitle: showName.isEmpty ? "Podcast" : showName,
                            summary: String(compactSummary.prefix(360)),
                            shownotes: String(formattedShownotes.prefix(16000)),
                            audioURL: itemAudioURL,
                            linkURL: itemLink,
                            published: Self.cleanDate(itemPubDate),
                            durationFormatted: durFmt,
                            durationSeconds: durSec,
                            artworkURL: itemArtwork ?? channelArtwork ?? fallbackArtwork
                        )
                    )
                }
            default:
                break
            }
        } else {
            switch tag {
            case "title":
                if channelTitle.isEmpty { channelTitle = text }
            case "description", "itunes:summary", "subtitle":
                if channelDescription.isEmpty && !text.isEmpty {
                    channelDescription = Self.stripHTMLToSingleLine(text)
                }
            default:
                break
            }
        }
        buffer = ""
    }

    func buildPreview() -> RSSFeedPreview {
        RSSFeedPreview(
            feedURL: feedURL,
            title: channelTitle.isEmpty ? fallbackTitle : channelTitle,
            description: String(channelDescription.prefix(400)),
            artworkURL: channelArtwork ?? fallbackArtwork,
            episodes: episodes
        )
    }

    private static func decodeEntities(_ raw: String) -> String {
        var text = raw
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&mdash;", with: "—")
            .replacingOccurrences(of: "&ndash;", with: "–")
            .replacingOccurrences(of: "&hellip;", with: "…")
            .replacingOccurrences(of: "&rsquo;", with: "’")
            .replacingOccurrences(of: "&lsquo;", with: "‘")
            .replacingOccurrences(of: "&rdquo;", with: "”")
            .replacingOccurrences(of: "&ldquo;", with: "“")

        // Decode numeric HTML entities like &#8217; or &#x2019;
        if let regex = try? NSRegularExpression(pattern: "&#(x?[0-9A-Fa-f]+);", options: []) {
            let ns = text as NSString
            let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            for m in matches.reversed() where m.numberOfRanges >= 2 {
                let codeStr = ns.substring(with: m.range(at: 1))
                let value: UInt32?
                if codeStr.lowercased().hasPrefix("x") {
                    value = UInt32(codeStr.dropFirst(), radix: 16)
                } else {
                    value = UInt32(codeStr, radix: 10)
                }
                if let value, let scalar = UnicodeScalar(value) {
                    text = (text as NSString).replacingCharacters(in: m.range, with: String(scalar))
                }
            }
        }
        return text
    }

    /// Converts HTML shownotes into clean multi-paragraph text while preserving links & timestamps.
    private static func formatHTMLToShownotes(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        var text = raw

        // Convert <a href="URL">Label</a> -> "Label (URL)" when label != URL
        if let linkRegex = try? NSRegularExpression(
            pattern: "<a\\s+[^>]*href=[\"']([^\"']+)[\"'][^>]*>(.*?)</a>",
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) {
            let ns = text as NSString
            let matches = linkRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            for m in matches.reversed() {
                guard m.numberOfRanges >= 3 else { continue }
                let href = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                let label = ns.substring(with: m.range(at: 2))
                    .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let replacement: String
                if label.isEmpty || label == href {
                    replacement = href
                } else if href.hasPrefix("http://") || href.hasPrefix("https://") {
                    replacement = "\(label) (\(href))"
                } else {
                    replacement = label
                }
                text = (text as NSString).replacingCharacters(in: m.range, with: replacement)
            }
        }

        // Preserve structural line breaks & bullets
        text = text.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "</p\\s*>", with: "\n\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "</div\\s*>", with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "</h[1-6]\\s*>", with: "\n\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<li[^>]*>", with: "• ", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "</li\\s*>", with: "\n", options: [.regularExpression, .caseInsensitive])

        // Strip remaining tags & decode HTML entities
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        text = decodeEntities(text)

        // Normalize whitespace within lines while keeping paragraph breaks
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }

        var collapsed: [String] = []
        var previousBlank = false
        for line in lines {
            if line.isEmpty {
                if !previousBlank && !collapsed.isEmpty {
                    collapsed.append("")
                }
                previousBlank = true
            } else {
                collapsed.append(line)
                previousBlank = false
            }
        }
        return collapsed.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripHTMLToSingleLine(_ raw: String) -> String {
        let stripped = raw.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        return decodeEntities(stripped)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseDuration(_ raw: String) -> (Double, String?) {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return (0, nil) }
        if cleaned.contains(":") {
            let sec = TimeFormatting.parseTimestamp(cleaned)
            return (sec, cleaned)
        }
        if let sec = Double(cleaned), sec > 0 {
            return (sec, TimeFormatting.formatSeconds(sec))
        }
        return (0, nil)
    }

    private static func cleanDate(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        let outFmt = DateFormatter()
        outFmt.locale = Locale(identifier: "en_US_POSIX")
        outFmt.dateFormat = "MMM d, yyyy"

        // Try RFC 2822 / RSS pubDate formats
        let inFmt = DateFormatter()
        inFmt.locale = Locale(identifier: "en_US_POSIX")
        for pattern in [
            "EEE, dd MMM yyyy HH:mm:ss Z",
            "EEE, d MMM yyyy HH:mm:ss Z",
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "dd MMM yyyy HH:mm:ss Z",
            "yyyy-MM-dd'T'HH:mm:ssZ",
            "yyyy-MM-dd'T'HH:mm:ss.SSSZ",
            "yyyy-MM-dd"
        ] {
            inFmt.dateFormat = pattern
            if let date = inFmt.date(from: trimmed) {
                return outFmt.string(from: date)
            }
        }

        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: trimmed) {
            return outFmt.string(from: date)
        }
        return String(trimmed.prefix(16))
    }
}
