import Foundation

/// Live Apple iTunes Podcast Search + pure Foundation `XMLParser` RSS 2.0/Atom episode previewer.
enum PodcastDiscoveryService {
    enum DiscoveryError: LocalizedError {
        case invalidQuery
        case invalidFeedURL
        case httpStatus(Int)
        case parseFailed

        var errorDescription: String? {
            switch self {
            case .invalidQuery: return "Enter a podcast name, host, or topic to search."
            case .invalidFeedURL: return "Invalid RSS feed URL."
            case .httpStatus(let code): return "Feed request failed with HTTP \(code)."
            case .parseFailed: return "Could not parse podcast RSS feed."
            }
        }
    }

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
        req.setValue("PodLocal-iOS/1.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw DiscoveryError.httpStatus(http.statusCode)
        }
        let decoded = try JSONDecoder().decode(ITunesSearchResponse.self, from: data)
        return decoded.results.filter { $0.feedUrl != nil }
    }

    static func fetchFeedEpisodes(feedURL: String, fallbackShowTitle: String = "", fallbackArtwork: String? = nil, limit: Int = 25) async throws -> RSSFeedPreview {
        guard let url = URL(string: feedURL),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw DiscoveryError.invalidFeedURL
        }

        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("PodLocal-iOS/1.0 (+https://github.com/JinghaoZhao/podlocal)", forHTTPHeaderField: "User-Agent")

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
    private var itemSummary = ""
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
            itemSummary = ""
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
            case "description", "itunes:summary", "summary", "content:encoded":
                if itemSummary.isEmpty && !text.isEmpty {
                    itemSummary = Self.stripHTML(text)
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
                    episodes.append(
                        RSSEpisode(
                            id: epID,
                            title: itemTitle,
                            showTitle: showName.isEmpty ? "Podcast" : showName,
                            summary: String(itemSummary.prefix(360)),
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
                    channelDescription = Self.stripHTML(text)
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

    private static func stripHTML(_ raw: String) -> String {
        let stripped = raw.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        return stripped
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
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
        return String(raw.prefix(16))
    }
}
