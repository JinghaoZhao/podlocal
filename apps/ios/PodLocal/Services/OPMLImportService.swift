import Foundation

/// Pure Foundation `XMLParser` for importing OPML 1.0/2.0 podcast subscription lists
/// exported from Apple Podcasts, Overcast, Pocket Casts, Snipd, or Castro.
enum OPMLImportService {
    enum OPMLError: LocalizedError {
        case invalidXML
        case noFeedsFound

        var errorDescription: String? {
            switch self {
            case .invalidXML:
                return "Could not read this OPML file. Make sure it is a valid .opml or .xml export."
            case .noFeedsFound:
                return "No podcast RSS feeds were found inside this OPML file."
            }
        }
    }

    static func parse(data: Data) throws -> [SubscribedPodcast] {
        let delegate = OPMLParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else {
            throw OPMLError.invalidXML
        }
        guard !delegate.shows.isEmpty else {
            throw OPMLError.noFeedsFound
        }
        return delegate.shows
    }

    static func parse(text: String) throws -> [SubscribedPodcast] {
        try parse(data: Data(text.utf8))
    }
}

private final class OPMLParserDelegate: NSObject, XMLParserDelegate {
    private(set) var shows: [SubscribedPodcast] = []
    private var seenFeedURLs = Set<String>()

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        guard elementName.lowercased() == "outline" else { return }

        // Attribute keys can vary in case (`xmlUrl`, `xmlurl`, `url`)
        var lowerAttrs: [String: String] = [:]
        for (k, v) in attributeDict {
            lowerAttrs[k.lowercased()] = v.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        guard let feedURL = lowerAttrs["xmlurl"] ?? lowerAttrs["url"],
              feedURL.lowercased().hasPrefix("http://") || feedURL.lowercased().hasPrefix("https://") else {
            return
        }

        let canonical = feedURL.lowercased()
        guard seenFeedURLs.insert(canonical).inserted else { return }

        let title = [lowerAttrs["title"], lowerAttrs["text"]]
            .compactMap { $0 }
            .first(where: { !$0.isEmpty })
            ?? (URL(string: feedURL)?.host ?? "Podcast")

        let author = lowerAttrs["description"] ?? lowerAttrs["author"] ?? "Imported via OPML"

        shows.append(
            SubscribedPodcast(
                collectionID: abs(feedURL.hashValue),
                title: title,
                author: author,
                feedURL: feedURL,
                artworkURL: nil,
                genre: "Podcast"
            )
        )
    }
}
