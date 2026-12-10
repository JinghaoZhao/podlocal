import Foundation

struct ABSLibrary: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let mediaType: String
}

struct ABSEpisodeItem: Identifiable, Hashable, Sendable {
    var id: String { "\(libraryItemID)-\(episodeID)" }
    let libraryItemID: String
    let episodeID: String
    let title: String
    let podcastTitle: String
    let author: String
    let description: String
    let durationSeconds: Double
    let publishedAt: String?
    let streamPath: String
    let coverURL: String?
}

/// Optional self-hosted Audiobookshelf companion connector (`/api/me`, `/api/libraries`, `/api/libraries/{id}/items`).
enum AudiobookshelfClient {
    enum ABSError: LocalizedError {
        case invalidURL
        case missingToken
        case httpStatus(Int, String)

        var errorDescription: String? {
            switch self {
            case .invalidURL:
                return "Enter a valid Audiobookshelf URL (e.g. http://192.168.1.10:13378)."
            case .missingToken:
                return "Paste your Audiobookshelf API token first."
            case .httpStatus(let code, let detail):
                if code == 401 || code == 403 {
                    return "Audiobookshelf rejected this API token (HTTP \(code)). Check your token in Audiobookshelf → Settings → Users."
                }
                return "Audiobookshelf returned HTTP \(code): \(detail)"
            }
        }
    }

    static func testConnection(baseURL: String, token: String) async throws -> ABSConnectionConfig {
        let cleanBase = SharedConfigStore.normalizeServerURL(baseURL)
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanBase.isEmpty, let url = URL(string: "\(cleanBase)/api/me") else {
            throw ABSError.invalidURL
        }
        guard !cleanToken.isEmpty else {
            throw ABSError.missingToken
        }

        var req = URLRequest(url: url, timeoutInterval: 12)
        req.setValue("Bearer \(cleanToken)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let msg = String(data: data, encoding: .utf8)?.prefix(160) ?? ""
            throw ABSError.httpStatus(http.statusCode, String(msg))
        }
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let username = (obj?["username"] as? String) ?? "Connected"
        return ABSConnectionConfig(serverURL: cleanBase, isConnected: true, username: username)
    }

    static func fetchPodcastLibraries(baseURL: String, token: String) async throws -> [ABSLibrary] {
        let cleanBase = SharedConfigStore.normalizeServerURL(baseURL)
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanBase.isEmpty, let url = URL(string: "\(cleanBase)/api/libraries") else {
            throw ABSError.invalidURL
        }
        guard !cleanToken.isEmpty else { throw ABSError.missingToken }

        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Bearer \(cleanToken)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ABSError.httpStatus(http.statusCode, "Could not load libraries")
        }

        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let libs = root["libraries"] as? [[String: Any]] else {
            return []
        }

        return libs.compactMap { entry in
            guard let id = entry["id"] as? String,
                  let name = entry["name"] as? String else { return nil }
            let mediaType = (entry["mediaType"] as? String) ?? "podcast"
            guard mediaType.lowercased() == "podcast" else { return nil }
            return ABSLibrary(id: id, name: name, mediaType: mediaType)
        }
    }

    static func fetchLibraryEpisodes(
        baseURL: String,
        token: String,
        libraryID: String,
        limit: Int = 30
    ) async throws -> [ABSEpisodeItem] {
        let cleanBase = SharedConfigStore.normalizeServerURL(baseURL)
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanBase.isEmpty,
              let url = URL(string: "\(cleanBase)/api/libraries/\(libraryID)/items?expanded=1&limit=\(limit)") else {
            throw ABSError.invalidURL
        }
        guard !cleanToken.isEmpty else { throw ABSError.missingToken }

        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("Bearer \(cleanToken)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ABSError.httpStatus(http.statusCode, "Could not load podcast items")
        }

        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else {
            return []
        }

        var episodes: [ABSEpisodeItem] = []
        for item in results {
            guard let itemID = item["id"] as? String,
                  let media = item["media"] as? [String: Any] else { continue }
            let meta = media["metadata"] as? [String: Any]
            let showTitle = (meta?["title"] as? String) ?? "Audiobookshelf Podcast"
            let author = (meta?["author"] as? String) ?? ""
            let coverURL = "\(cleanBase)/api/items/\(itemID)/cover?token=\(cleanToken)"

            if let rawEps = media["episodes"] as? [[String: Any]] {
                for ep in rawEps.prefix(5) {
                    let epID = (ep["id"] as? String) ?? UUID().uuidString
                    let title = (ep["title"] as? String) ?? showTitle
                    let desc = (ep["description"] as? String) ?? ""
                    let dur = (ep["duration"] as? Double)
                        ?? ((ep["audioFile"] as? [String: Any])?["duration"] as? Double)
                        ?? 0
                    let pub = ep["pubDate"] as? String
                    let audioFile = ep["audioFile"] as? [String: Any]
                    let ino = (audioFile?["ino"] as? String) ?? ""
                    let streamURL = ino.isEmpty
                        ? "\(cleanBase)/api/items/\(itemID)/play"
                        : "\(cleanBase)/api/items/\(itemID)/file/\(ino)"
                    episodes.append(
                        ABSEpisodeItem(
                            libraryItemID: itemID,
                            episodeID: epID,
                            title: title,
                            podcastTitle: showTitle,
                            author: author,
                            description: desc,
                            durationSeconds: dur,
                            publishedAt: pub,
                            streamPath: streamURL,
                            coverURL: coverURL
                        )
                    )
                }
            }
        }
        return episodes
    }
}
