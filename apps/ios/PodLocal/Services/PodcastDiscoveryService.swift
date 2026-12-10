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
        let shownotes: String?
        let audioURL: String?
        let imageURL: String?
        let siteName: String?
        let durationSeconds: Double?
        let rssFeedURL: String?
        let transcriptURL: String?
        let transcriptType: String?
    }

    struct ApplePodcastLookupResult: Sendable {
        let show: ITunesPodcast?
        let matchedEpisode: RSSEpisode?
    }

    /// Deep HTML/JSON extractor for podcast episode pages:
    /// - Xiaoyuzhou (`__NEXT_DATA__` episode JSON)
    /// - JSON-LD (`PodcastEpisode` / `AudioObject`: Pocket Casts, Substack, Castbox, Buzzsprout, Transistor, Snipd)
    /// - HTML5 `<audio>` / `<source>` + OpenGraph (`og:audio`) + RSS `<link rel="alternate" type="application/rss+xml">`
    static func fetchWebpageMetadata(urlString: String) async -> WebpageEpisodeMeta? {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let html = String(data: data.prefix(650_000), encoding: .utf8)
                ?? String(data: data.prefix(650_000), encoding: .isoLatin1) else {
            return nil
        }

        let baseURL = resp.url ?? url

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

        func resolveHref(_ raw: String?) -> String? {
            guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
            let unescaped = decodeBasicHTMLEntities(raw)
            if let resolved = URL(string: unescaped, relativeTo: baseURL)?.absoluteString,
               (resolved.lowercased().hasPrefix("http://") || resolved.lowercased().hasPrefix("https://")) {
                return resolved
            }
            return nil
        }

        // 1. OpenGraph & <title>
        var title = metaContent(for: ["og:title", "twitter:title"])
        if title == nil,
           let titleRegex = try? NSRegularExpression(pattern: #"<title[^>]*>([^<]+)</title>"#, options: [.caseInsensitive]),
           let match = titleRegex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
           let range = Range(match.range(at: 1), in: html) {
            let candidate = decodeBasicHTMLEntities(String(html[range])).trimmingCharacters(in: .whitespacesAndNewlines)
            if !candidate.isEmpty { title = candidate }
        }
        var desc = metaContent(for: ["og:description", "description", "twitter:description"])
        var shownotes: String? = nil
        var audio = resolveHref(metaContent(for: ["og:audio:secure_url", "og:audio:url", "og:audio", "twitter:player:stream"]))
        var image = resolveHref(metaContent(for: ["og:image", "twitter:image"]))
        var site = metaContent(for: ["og:site_name"])
        var durationSeconds: Double? = nil
        var rssFeedURL: String? = nil
        var transcriptURL: String? = nil
        var transcriptType: String? = nil

        // 2. RSS autodiscovery <link rel="alternate" type="application/rss+xml" href="...">
        let rssPatterns = [
            #"<link[^>]+type\s*=\s*["']application/(?:rss|atom)\+xml["'][^>]+href\s*=\s*["']([^"']+)["']"#,
            #"<link[^>]+href\s*=\s*["']([^"']+)["'][^>]+type\s*=\s*["']application/(?:rss|atom)\+xml["']"#
        ]
        for pattern in rssPatterns where rssFeedURL == nil {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
               let range = Range(match.range(at: 1), in: html) {
                rssFeedURL = resolveHref(String(html[range]))
            }
        }

        // 3. Xiaoyuzhou & Next.js __NEXT_DATA__ deep JSON extraction
        if let nextData = extractNextDataEpisode(from: html) {
            if let t = nextData.title, !t.isEmpty { title = t }
            if let s = nextData.shownotes, !s.isEmpty { shownotes = s }
            if let d = nextData.description, !d.isEmpty { desc = d }
            if let a = resolveHref(nextData.audioURL) { audio = a }
            if let img = resolveHref(nextData.imageURL) { image = img }
            if let p = nextData.podcastTitle, !p.isEmpty { site = p }
            if let dur = nextData.durationSeconds, dur > 0 { durationSeconds = dur }
            if let feed = resolveHref(nextData.rssFeedURL), rssFeedURL == nil { rssFeedURL = feed }
        }

        // 4. JSON-LD PodcastEpisode / AudioObject extraction (Pocket Casts, Substack, Castbox, Transistor, etc.)
        if let ld = extractJSONLDEpisode(from: html) {
            if title == nil || (title?.count ?? 0) < 3, let t = ld.title { title = t }
            if desc == nil, let d = ld.description { desc = d }
            if shownotes == nil, let d = ld.description, d.count > (desc?.count ?? 0) { shownotes = d }
            if audio == nil, let a = resolveHref(ld.audioURL) { audio = a }
            if image == nil, let img = resolveHref(ld.imageURL) { image = img }
            if let p = ld.podcastTitle, !p.isEmpty, (site == nil || site?.lowercased() == "spotify") { site = p }
            if durationSeconds == nil, let dur = ld.durationSeconds, dur > 0 { durationSeconds = dur }
            if transcriptURL == nil, let tr = resolveHref(ld.transcriptURL) {
                transcriptURL = tr
                transcriptType = ld.transcriptType
            }
        }

        // 5. HTML5 <audio src="..."> / <source src="..."> fallback (Overcast, web players)
        if audio == nil {
            let audioPatterns = [
                #"<audio[^>]+src\s*=\s*["']([^"']+)["']"#,
                #"<source[^>]+src\s*=\s*["']([^"']+\.(?:mp3|m4a|aac|wav|ogg|opus)[^"']*)["']"#,
                #"<source[^>]+type\s*=\s*["']audio/[^"']+["'][^>]+src\s*=\s*["']([^"']+)["']"#,
                #"<source[^>]+src\s*=\s*["']([^"']+)["'][^>]+type\s*=\s*["']audio/[^"']+["']"#,
                #"["'](https?://[^"'\s]+\.(?:mp3|m4a)(?:\?[^"'\s]*)?)["']"#
            ]
            for pattern in audioPatterns where audio == nil {
                if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                   let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                   let range = Range(match.range(at: 1), in: html) {
                    let rawFound = String(html[range]).replacingOccurrences(of: "\\/", with: "/")
                    audio = resolveHref(rawFound)
                }
            }
        }

        if title == nil && desc == nil && shownotes == nil && audio == nil && image == nil && rssFeedURL == nil {
            return nil
        }
        return WebpageEpisodeMeta(
            title: title,
            description: desc,
            shownotes: shownotes,
            audioURL: audio,
            imageURL: image,
            siteName: site,
            durationSeconds: durationSeconds,
            rssFeedURL: rssFeedURL,
            transcriptURL: transcriptURL,
            transcriptType: transcriptType
        )
    }

    private struct ExtractedEmbeddedEpisode {
        var title: String?
        var description: String?
        var shownotes: String?
        var audioURL: String?
        var imageURL: String?
        var podcastTitle: String?
        var durationSeconds: Double?
        var rssFeedURL: String?
        var transcriptURL: String?
        var transcriptType: String?
    }

    private static func extractNextDataEpisode(from html: String) -> ExtractedEmbeddedEpisode? {
        let pattern = #"<script[^>]+id\s*=\s*["']__NEXT_DATA__["'][^>]*>(.*?)</script>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range(at: 1), in: html) else {
            return nil
        }
        let rawJSON = String(html[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let jsonData = rawJSON.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            return nil
        }

        // Traverse common Next.js paths (Xiaoyuzhou: props.pageProps.episode)
        func findEpisodeDict(in node: Any, depth: Int = 0) -> [String: Any]? {
            guard depth < 6 else { return nil }
            if let dict = node as? [String: Any] {
                if let ep = dict["episode"] as? [String: Any],
                   ep["title"] is String || ep["enclosure"] != nil || ep["media"] != nil {
                    return ep
                }
                if dict["enclosure"] is [String: Any] && dict["title"] is String {
                    return dict
                }
                for key in ["props", "pageProps", "initialState", "data"] {
                    if let child = dict[key], let found = findEpisodeDict(in: child, depth: depth + 1) {
                        return found
                    }
                }
            }
            return nil
        }

        guard let ep = findEpisodeDict(in: root) else { return nil }
        var out = ExtractedEmbeddedEpisode()
        out.title = (ep["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        if let enc = ep["enclosure"] as? [String: Any], let u = enc["url"] as? String, !u.isEmpty {
            out.audioURL = u
        } else if let media = ep["media"] as? [String: Any],
                  let src = media["source"] as? [String: Any],
                  let u = src["url"] as? String, !u.isEmpty {
            out.audioURL = u
        } else if let u = (ep["audioUrl"] as? String) ?? (ep["audio_url"] as? String), !u.isEmpty {
            out.audioURL = u
        }

        if let rawShownotes = ep["shownotes"] as? String, !rawShownotes.isEmpty {
            out.shownotes = stripHTMLPreservingParagraphs(rawShownotes)
        }
        if let rawDesc = ep["description"] as? String, !rawDesc.isEmpty {
            out.description = stripHTMLPreservingParagraphs(rawDesc)
        }
        if let dur = ep["duration"] as? Double, dur > 0 {
            out.durationSeconds = dur
        } else if let durInt = ep["duration"] as? Int, durInt > 0 {
            out.durationSeconds = Double(durInt)
        }

        if let img = ep["image"] as? [String: Any] {
            out.imageURL = (img["picUrl"] as? String) ?? (img["largePicUrl"] as? String) ?? (img["url"] as? String)
        } else if let imgStr = ep["image"] as? String {
            out.imageURL = imgStr
        }

        if let pod = ep["podcast"] as? [String: Any] {
            out.podcastTitle = (pod["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if out.imageURL == nil, let pImg = pod["image"] as? [String: Any] {
                out.imageURL = (pImg["picUrl"] as? String) ?? (pImg["largePicUrl"] as? String)
            }
            if let feed = (pod["rssUrl"] as? String) ?? (pod["feedUrl"] as? String), !feed.isEmpty {
                out.rssFeedURL = feed
            }
        }
        return out
    }

    private static func extractJSONLDEpisode(from html: String) -> ExtractedEmbeddedEpisode? {
        let pattern = #"<script[^>]+type\s*=\s*["']application/ld\+json["'][^>]*>(.*?)</script>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }
        let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))
        var result = ExtractedEmbeddedEpisode()
        var foundAny = false

        func inspect(_ obj: Any) {
            if let arr = obj as? [Any] {
                for item in arr { inspect(item) }
                return
            }
            guard let dict = obj as? [String: Any] else { return }
            if let graph = dict["@graph"] { inspect(graph) }

            let typeVal = ((dict["@type"] as? String) ?? "").lowercased()
            let isAudioNode = typeVal.contains("podcastepisode") || typeVal.contains("audioobject") || typeVal.contains("episode")

            if isAudioNode {
                foundAny = true
                if result.title == nil, let name = dict["name"] as? String, !name.isEmpty {
                    result.title = decodeBasicHTMLEntities(name)
                }
                if result.description == nil, let desc = dict["description"] as? String, !desc.isEmpty {
                    result.description = stripHTMLPreservingParagraphs(desc)
                }
                if result.audioURL == nil, let url = dict["contentUrl"] as? String, !url.isEmpty {
                    result.audioURL = url
                }
                if result.audioURL == nil, let media = dict["associatedMedia"] as? [String: Any] {
                    result.audioURL = (media["contentUrl"] as? String) ?? (media["url"] as? String)
                }
                if result.audioURL == nil, let audioObj = dict["audio"] as? [String: Any] {
                    result.audioURL = (audioObj["contentUrl"] as? String) ?? (audioObj["url"] as? String)
                }
                if result.podcastTitle == nil, let series = dict["partOfSeries"] as? [String: Any], let sName = series["name"] as? String {
                    result.podcastTitle = decodeBasicHTMLEntities(sName)
                }
                if result.imageURL == nil {
                    if let imgStr = dict["image"] as? String {
                        result.imageURL = imgStr
                    } else if let imgDict = dict["image"] as? [String: Any] {
                        result.imageURL = imgDict["url"] as? String
                    }
                }
                if result.durationSeconds == nil, let durRaw = dict["duration"] as? String {
                    result.durationSeconds = parseISO8601Duration(durRaw)
                }
                if result.transcriptURL == nil, let tr = dict["transcript"] as? String, tr.lowercased().hasPrefix("http") {
                    result.transcriptURL = tr
                }
            }
        }

        for m in matches {
            guard let range = Range(m.range(at: 1), in: html) else { continue }
            let raw = String(html[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let data = raw.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) {
                inspect(obj)
            }
        }

        return foundAny ? result : nil
    }

    private static func parseISO8601Duration(_ raw: String) -> Double? {
        let s = raw.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.hasPrefix("PT") else { return Double(s) }
        var total: Double = 0
        let regex = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)([HMS])"#)
        let ns = s as NSString
        for m in regex?.matches(in: s, range: NSRange(location: 0, length: ns.length)) ?? [] {
            guard m.numberOfRanges >= 3, let val = Double(ns.substring(with: m.range(at: 1))) else { continue }
            switch ns.substring(with: m.range(at: 2)) {
            case "H": total += val * 3600
            case "M": total += val * 60
            case "S": total += val
            default: break
            }
        }
        return total > 0 ? total : nil
    }

    private static func stripHTMLPreservingParagraphs(_ raw: String) -> String {
        var text = raw
        text = text.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "</p\\s*>", with: "\n\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "</li\\s*>", with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return decodeBasicHTMLEntities(text)
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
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

    /// Resolves an Apple Podcasts show OR exact episode URL (e.g. `.../id1434243584?i=100067890`).
    /// When `?i=<trackId>` is present, fetches the exact episode via iTunes Lookup and cross-matches RSS for full shownotes + `<podcast:transcript>`.
    static func lookupApplePodcastOrEpisode(fromURL rawURL: String) async throws -> ApplePodcastLookupResult? {
        let show = try? await lookupApplePodcast(fromURL: rawURL)
        let episodeTrackID = URLComponents(string: rawURL)?
            .queryItems?
            .first(where: { $0.name.lowercased() == "i" })?
            .value?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Exact episode resolution via ?i=<episodeTrackID>
        if let episodeTrackID, !episodeTrackID.isEmpty, episodeTrackID.allSatisfy(\.isNumber) {
            var targetTitle: String?
            var targetAudioURL: String?
            var targetGUID: String?
            var targetDesc: String?
            var targetArtwork: String?
            var targetDurationSec: Double = 0
            var targetShowName: String? = show?.collectionName
            var targetFeedURL: String? = show?.feedUrl
            var targetPublished: String?

            // 1. Query iTunes Episode Lookup directly by episode trackId
            if var comps = URLComponents(string: "https://itunes.apple.com/lookup") {
                comps.queryItems = [
                    URLQueryItem(name: "id", value: episodeTrackID),
                    URLQueryItem(name: "entity", value: "podcastEpisode")
                ]
                if let url = comps.url {
                    var req = URLRequest(url: url, timeoutInterval: 15)
                    req.setValue("PodLocal-iOS/1.4", forHTTPHeaderField: "User-Agent")
                    if let (data, resp) = try? await URLSession.shared.data(for: req),
                       let http = resp as? HTTPURLResponse,
                       (200..<300).contains(http.statusCode),
                       let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let results = obj["results"] as? [[String: Any]],
                       let epRow = results.first(where: { (($0["wrapperType"] as? String) == "podcastEpisode") || ($0["episodeUrl"] != nil) }) ?? results.first {
                        targetTitle = epRow["trackName"] as? String
                        targetAudioURL = epRow["episodeUrl"] as? String
                        targetGUID = epRow["episodeGuid"] as? String
                        targetDesc = epRow["description"] as? String
                        targetArtwork = (epRow["artworkUrl600"] as? String) ?? (epRow["artworkUrl160"] as? String)
                        if let millis = epRow["trackTimeMillis"] as? Double, millis > 0 {
                            targetDurationSec = millis / 1000.0
                        }
                        if targetShowName == nil { targetShowName = epRow["collectionName"] as? String }
                        if targetFeedURL == nil { targetFeedURL = epRow["feedUrl"] as? String }
                        targetPublished = (epRow["releaseDate"] as? String).map { String($0.prefix(10)) }
                    }
                }
            }

            // 2. Fallback: look up episode inside the show's iTunes episode list when direct lookup omitted it
            if targetTitle == nil, let show {
                if var comps = URLComponents(string: "https://itunes.apple.com/lookup") {
                    comps.queryItems = [
                        URLQueryItem(name: "id", value: String(show.collectionId)),
                        URLQueryItem(name: "entity", value: "podcastEpisode"),
                        URLQueryItem(name: "limit", value: "100")
                    ]
                    if let url = comps.url {
                        var req = URLRequest(url: url, timeoutInterval: 15)
                        req.setValue("PodLocal-iOS/1.4", forHTTPHeaderField: "User-Agent")
                        if let (data, _) = try? await URLSession.shared.data(for: req),
                           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                           let results = obj["results"] as? [[String: Any]],
                           let epRow = results.first(where: { row in
                               if let tid = row["trackId"] as? Int { return String(tid) == episodeTrackID }
                               return false
                           }) {
                            targetTitle = epRow["trackName"] as? String
                            targetAudioURL = epRow["episodeUrl"] as? String
                            targetGUID = epRow["episodeGuid"] as? String
                            targetDesc = epRow["description"] as? String
                            targetArtwork = (epRow["artworkUrl600"] as? String) ?? show.bestArtworkURL
                            if let millis = epRow["trackTimeMillis"] as? Double, millis > 0 {
                                targetDurationSec = millis / 1000.0
                            }
                            targetPublished = (epRow["releaseDate"] as? String).map { String($0.prefix(10)) }
                        }
                    }
                }
            }

            // 3. Cross-match against the show's RSS feed to recover full rich shownotes + <podcast:transcript>
            if let feedURL = targetFeedURL,
               let preview = try? await fetchFeedEpisodes(
                   feedURL: feedURL,
                   fallbackShowTitle: targetShowName ?? "",
                   fallbackArtwork: show?.bestArtworkURL ?? targetArtwork,
                   limit: 80
               ) {
                if let rssMatch = matchEpisode(
                    in: preview.episodes,
                    guid: targetGUID,
                    audioURL: targetAudioURL,
                    title: targetTitle
                ) {
                    return ApplePodcastLookupResult(show: show, matchedEpisode: rssMatch)
                }
            }

            // 4. Construct RSSEpisode directly from iTunes episode payload (already has direct MP3 episodeUrl!)
            if let title = targetTitle, !title.isEmpty {
                let durFmt = targetDurationSec > 0 ? TimeFormatting.formatSeconds(targetDurationSec) : nil
                let ep = RSSEpisode(
                    id: targetGUID ?? targetAudioURL ?? "apple-\(episodeTrackID)",
                    title: title,
                    showTitle: targetShowName ?? "Podcast",
                    summary: String((targetDesc ?? "").prefix(360)),
                    shownotes: targetDesc,
                    audioURL: targetAudioURL,
                    linkURL: rawURL,
                    published: targetPublished,
                    durationFormatted: durFmt,
                    durationSeconds: targetDurationSec,
                    artworkURL: targetArtwork ?? show?.bestArtworkURL
                )
                return ApplePodcastLookupResult(show: show, matchedEpisode: ep)
            }
        }

        // Show-only link fallback: fetch latest episode
        if let show,
           let feedURL = show.feedUrl,
           let preview = try? await fetchFeedEpisodes(
               feedURL: feedURL,
               fallbackShowTitle: show.collectionName,
               fallbackArtwork: show.bestArtworkURL,
               limit: 1
           ) {
            return ApplePodcastLookupResult(show: show, matchedEpisode: preview.episodes.first)
        }

        return show.map { ApplePodcastLookupResult(show: $0, matchedEpisode: nil) }
    }

    /// Cross-platform public RSS resolver (for Spotify, web players, or any link without a direct MP3 URL):
    /// searches Apple iTunes for the show's public RSS feed and fuzzy-matches the exact episode.
    static func resolvePublicRSSMatch(
        episodeTitle: String,
        podcastTitle: String?,
        discoveredRSSURL: String? = nil
    ) async -> (show: ITunesPodcast?, episode: RSSEpisode)? {
        let cleaned = cleanCrossPlatformTitle(rawTitle: episodeTitle, rawSite: podcastTitle)
        guard !cleaned.episode.isEmpty else { return nil }

        // 1. If the webpage advertised its own <link rel="alternate" type="application/rss+xml">, check it first!
        if let discoveredRSSURL,
           let preview = try? await fetchFeedEpisodes(
               feedURL: discoveredRSSURL,
               fallbackShowTitle: cleaned.podcast ?? "",
               limit: 50
           ),
           let hit = matchEpisode(in: preview.episodes, guid: nil, audioURL: nil, title: cleaned.episode) {
            return (nil, hit)
        }

        // 2. Search Apple iTunes Directory by podcast title (or episode title) to locate the public RSS feed
        var candidateShows: [ITunesPodcast] = []
        var seenFeed = Set<String>()
        let queries = [cleaned.podcast, cleaned.episode].compactMap { $0 }.filter { $0.count >= 2 }

        for q in queries {
            if let results = try? await searchPodcasts(query: q, country: "us", limit: 6) {
                for show in results {
                    if let f = show.feedUrl, seenFeed.insert(f).inserted {
                        candidateShows.append(show)
                    }
                }
            }
            if candidateShows.count < 3,
               let cnResults = try? await searchPodcasts(query: q, country: "cn", limit: 5) {
                for show in cnResults {
                    if let f = show.feedUrl, seenFeed.insert(f).inserted {
                        candidateShows.append(show)
                    }
                }
            }
            if !candidateShows.isEmpty { break }
        }

        // 3. Check top 4 candidate RSS feeds for an exact / high-similarity episode title match
        for show in candidateShows.prefix(4) {
            guard let feedURL = show.feedUrl,
                  let preview = try? await fetchFeedEpisodes(
                      feedURL: feedURL,
                      fallbackShowTitle: show.collectionName,
                      fallbackArtwork: show.bestArtworkURL,
                      limit: 50
                  ) else {
                continue
            }
            if let hit = matchEpisode(in: preview.episodes, guid: nil, audioURL: nil, title: cleaned.episode) {
                return (show, hit)
            }
        }
        return nil
    }

    private static func cleanCrossPlatformTitle(rawTitle: String, rawSite: String?) -> (episode: String, podcast: String?) {
        var ep = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        var pod = rawSite?.trimmingCharacters(in: .whitespacesAndNewlines)

        let genericSites: Set<String> = [
            "spotify", "open spotify", "apple podcasts", "overcast",
            "pocket casts", "castro", "snipd", "substack", "podbean", "castbox"
        ]
        if let p = pod, genericSites.contains(p.lowercased()) {
            pod = nil
        }

        // Strip common platform suffixes like " - Podcast on Spotify", " | Podcast on Spotify", " — Overcast"
        let suffixes = [
            " | Podcast on Spotify",
            " - Podcast on Spotify",
            " - Spotify",
            " | Spotify",
            " — Overcast",
            " - Overcast",
            " - Pocket Casts",
            " | Pocket Casts",
            " on Apple Podcasts",
            " - Apple Podcasts"
        ]
        for suffix in suffixes {
            if let range = ep.range(of: suffix, options: [.caseInsensitive, .backwards]),
               range.upperBound == ep.endIndex {
                ep = String(ep[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // Spotify & Pocket Casts titles often format as "<Episode Title> - <Show Name>"
        if pod == nil {
            for sep in [" - ", " — ", " | "] {
                let parts = ep.components(separatedBy: sep)
                if parts.count >= 2,
                   let last = parts.last?.trimmingCharacters(in: .whitespacesAndNewlines),
                   last.count >= 2 && last.count <= 60 {
                    pod = last
                    ep = parts.dropLast().joined(separator: sep).trimmingCharacters(in: .whitespacesAndNewlines)
                    break
                }
            }
        }

        return (ep, pod)
    }

    private static func matchEpisode(
        in episodes: [RSSEpisode],
        guid: String?,
        audioURL: String?,
        title: String?
    ) -> RSSEpisode? {
        if let guid, !guid.isEmpty,
           let exact = episodes.first(where: { $0.id == guid }) {
            return exact
        }
        if let audioURL, !audioURL.isEmpty {
            let normAudio = audioURL.components(separatedBy: "?").first ?? audioURL
            if let exact = episodes.first(where: { ($0.audioURL?.components(separatedBy: "?").first ?? "") == normAudio }) {
                return exact
            }
        }
        guard let title, !title.isEmpty else { return nil }
        let targetNorm = normalizeForMatch(title)
        guard !targetNorm.isEmpty else { return nil }

        // Exact normalized match
        if let exact = episodes.first(where: { normalizeForMatch($0.title) == targetNorm }) {
            return exact
        }

        // Token overlap + substring similarity
        let targetTokens = Set(targetNorm.split(separator: " ").map(String.init))
        var best: (ep: RSSEpisode, score: Double)?
        for ep in episodes {
            let candNorm = normalizeForMatch(ep.title)
            guard !candNorm.isEmpty else { continue }
            var score = 0.0
            if candNorm.contains(targetNorm) || targetNorm.contains(candNorm) {
                let ratio = Double(min(candNorm.count, targetNorm.count)) / Double(max(candNorm.count, targetNorm.count))
                score = max(score, 0.72 + 0.28 * ratio)
            }
            let candTokens = Set(candNorm.split(separator: " ").map(String.init))
            if !targetTokens.isEmpty && !candTokens.isEmpty {
                let inter = targetTokens.intersection(candTokens).count
                let union = targetTokens.union(candTokens).count
                let jaccard = Double(inter) / Double(max(union, 1))
                score = max(score, jaccard)
            }
            if score >= 0.55, score > (best?.score ?? 0) {
                best = (ep, score)
            }
        }
        return best?.ep
    }

    private static func normalizeForMatch(_ s: String) -> String {
        let lowered = s.lowercased()
        let allowed = lowered.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) || (0x4E00...0x9FFF).contains(scalar.value) {
                return Character(scalar)
            }
            return " "
        }
        return String(allowed)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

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
    private var itemTranscriptCandidates: [(url: String, type: String, rank: Int)] = []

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
            itemTranscriptCandidates = []
        } else if tag == "enclosure", inItem {
            if let href = attributeDict["url"], !href.isEmpty {
                itemAudioURL = href
            }
        } else if tag == "podcast:transcript", inItem {
            if let rawURL = attributeDict["url"]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawURL.isEmpty,
               (rawURL.lowercased().hasPrefix("http://") || rawURL.lowercased().hasPrefix("https://")) {
                let mime = (attributeDict["type"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let rank = Self.transcriptRank(url: rawURL, mimeType: mime)
                itemTranscriptCandidates.append((url: rawURL, type: mime, rank: rank))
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

                    let bestTranscript = itemTranscriptCandidates.max(by: { $0.rank < $1.rank })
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
                            artworkURL: itemArtwork ?? channelArtwork ?? fallbackArtwork,
                            transcriptURL: bestTranscript?.url,
                            transcriptType: bestTranscript?.type.isEmpty == false ? bestTranscript?.type : nil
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

    private static func transcriptRank(url: String, mimeType: String) -> Int {
        let lowerURL = url.lowercased()
        let lowerMime = mimeType.lowercased()
        if lowerMime.contains("json") || lowerURL.hasSuffix(".json") { return 4 }
        if lowerMime.contains("vtt") || lowerURL.hasSuffix(".vtt") { return 3 }
        if lowerMime.contains("srt") || lowerMime.contains("subrip") || lowerURL.hasSuffix(".srt") { return 3 }
        if lowerMime.contains("text/plain") || lowerURL.hasSuffix(".txt") { return 1 }
        if lowerMime.contains("html") { return 0 }
        return 2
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
