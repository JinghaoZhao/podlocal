import Foundation
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

/// Direct one-tap integrations for PodLocal iOS (zero external backend required):
/// - Obsidian: Silent iCloud/local Vault folder write (Security-Scoped Bookmark) + `obsidian://new` URI fallback
/// - Notion: Direct Notion REST API (`POST /v1/pages`) with auto-detected Database schema, cover art, callouts & toggles
/// - Readwise: Direct Readwise Highlights API (`POST /api/v2/highlights/`)
/// - Apple Notes / Craft: Styled RTF + HTML rich-text clipboard copy (no raw Markdown syntax!)
/// - Bear & AnkiMobile: Direct `x-callback-url` handoff
enum ExportIntegrationsService {
    struct ExportOutcome: Sendable {
        let message: String
        let openURL: URL?

        init(message: String, openURL: URL? = nil) {
            self.message = message
            self.openURL = openURL
        }
    }

    struct NotionTarget: Identifiable, Hashable, Sendable {
        let id: String
        let title: String
        let type: String // "database" or "page"
        let icon: String?
    }

    enum IntegrationError: LocalizedError {
        case notConfigured(String)
        case emptyContent(String)
        case httpFailure(Int, String)
        case fileAccessFailed(String)
        case appUnavailable(String)

        var errorDescription: String? {
            switch self {
            case .notConfigured(let msg): return msg
            case .emptyContent(let msg): return msg
            case .httpFailure(_, let msg): return msg
            case .fileAccessFailed(let msg): return msg
            case .appUnavailable(let msg): return msg
            }
        }
    }

    // MARK: - 1. Obsidian (Direct Vault Folder Write + obsidian:// URI)

    static func saveObsidianVaultFolder(url: URL) throws -> String {
        let granted = url.startAccessingSecurityScopedResource()
        defer {
            if granted { url.stopAccessingSecurityScopedResource() }
        }
        let bookmark = try url.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        let folderName = url.lastPathComponent.isEmpty ? "Obsidian Vault" : url.lastPathComponent
        SharedConfigStore.shared.obsidianVaultBookmarkData = bookmark
        SharedConfigStore.shared.obsidianVaultName = folderName
        return folderName
    }

    static func clearObsidianVaultFolder() {
        SharedConfigStore.shared.obsidianVaultBookmarkData = nil
    }

    static func exportToObsidian(_ detail: EpisodeDetail) async throws -> ExportOutcome {
        let markdown = renderRichObsidianMarkdown(detail)
        guard !markdown.isEmpty else {
            throw IntegrationError.emptyContent("Generate AI notes or a transcript first before exporting to Obsidian.")
        }

        let cfg = SharedConfigStore.shared
        // Path A: Direct silent write to user's bookmarked iCloud/local Obsidian Vault folder
        if let bookmarkData = cfg.obsidianVaultBookmarkData {
            var isStale = false
            let vaultURL: URL
            do {
                vaultURL = try URL(
                    resolvingBookmarkData: bookmarkData,
                    options: [],
                    relativeTo: nil,
                    bookmarkDataIsStale: &isStale
                )
            } catch {
                throw IntegrationError.fileAccessFailed("Could not access Obsidian Vault folder. Re-select it in Settings → Export Integrations.")
            }

            let granted = vaultURL.startAccessingSecurityScopedResource()
            defer {
                if granted { vaultURL.stopAccessingSecurityScopedResource() }
            }

            if isStale, let refreshed = try? vaultURL.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
                cfg.obsidianVaultBookmarkData = refreshed
            }

            let subfolder = cfg.obsidianSubfolder
            let targetDir = subfolder.isEmpty
                ? vaultURL
                : vaultURL.appendingPathComponent(subfolder, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
                let filename = "\(safeFileName(detail.displayTitle)).md"
                let fileURL = targetDir.appendingPathComponent(filename)
                try markdown.write(to: fileURL, atomically: true, encoding: .utf8)

                let vaultLabel = cfg.obsidianVaultName.isEmpty ? vaultURL.lastPathComponent : cfg.obsidianVaultName
                let location = subfolder.isEmpty ? vaultLabel : "\(vaultLabel)/\(subfolder)"
                return ExportOutcome(message: "Saved directly to Obsidian (\(location))")
            } catch {
                throw IntegrationError.fileAccessFailed("Failed writing to Obsidian Vault: \(error.localizedDescription)")
            }
        }

        // Path B: Zero-setup obsidian://new URI handoff
        let noteName = safeFileName(detail.displayTitle)
        let subfolder = cfg.obsidianSubfolder
        let relativeFile = subfolder.isEmpty ? noteName : "\(subfolder)/\(noteName)"
        // Keep URI payload well within iOS URL scheme limits
        let trimmedBody = String(markdown.prefix(18_000))

        var comps = URLComponents()
        comps.scheme = "obsidian"
        comps.host = "new"
        var items: [URLQueryItem] = [
            URLQueryItem(name: "file", value: relativeFile),
            URLQueryItem(name: "content", value: trimmedBody)
        ]
        if !cfg.obsidianVaultName.isEmpty {
            items.insert(URLQueryItem(name: "vault", value: cfg.obsidianVaultName), at: 0)
        }
        comps.queryItems = items

        guard let uri = comps.url else {
            throw IntegrationError.appUnavailable("Could not build obsidian:// link.")
        }

        let opened = await openExternalURL(uri)
        if opened {
            return ExportOutcome(message: "Opened note in Obsidian")
        }
        throw IntegrationError.appUnavailable("Obsidian isn't installed on this device. Install Obsidian or pick an iCloud Vault folder in Settings → Export Integrations.")
    }

    // MARK: - 2. Notion Direct API (Auto Schema Detection + Rich Native Blocks)

    static func fetchNotionTargets(token: String) async throws -> [NotionTarget] {
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty else {
            throw IntegrationError.notConfigured("Paste your Notion Integration Token first.")
        }

        guard let url = URL(string: "https://api.notion.com/v1/search") else {
            throw IntegrationError.httpFailure(0, "Invalid Notion API URL.")
        }

        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("Bearer \(cleanToken)", forHTTPHeaderField: "Authorization")
        req.setValue("2022-06-28", forHTTPHeaderField: "Notion-Version")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["page_size": 30])

        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw IntegrationError.httpFailure(http.statusCode, parseNotionError(data: data, status: http.statusCode))
        }

        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else {
            return []
        }

        var databases: [NotionTarget] = []
        var pages: [NotionTarget] = []

        for row in results {
            guard let id = row["id"] as? String,
                  let objType = row["object"] as? String,
                  (objType == "database" || objType == "page") else {
                continue
            }
            if (row["archived"] as? Bool) == true || (row["in_trash"] as? Bool) == true {
                continue
            }

            let emoji: String? = (row["icon"] as? [String: Any])?["emoji"] as? String
            let title = extractNotionTitle(from: row, objectType: objType)
            let target = NotionTarget(
                id: id,
                title: title.isEmpty ? (objType == "database" ? "Untitled Database" : "Untitled Page") : title,
                type: objType,
                icon: emoji
            )
            if objType == "database" {
                databases.append(target)
            } else {
                pages.append(target)
            }
        }

        return databases + pages
    }

    static func exportToNotion(_ detail: EpisodeDetail) async throws -> ExportOutcome {
        try await exportToNotion(detail, session: .shared)
    }

    static func exportToNotion(_ detail: EpisodeDetail, session: URLSession) async throws -> ExportOutcome {
        let cfg = SharedConfigStore.shared
        let token = cfg.notionToken
        let parentID = cfg.notionParentID
        guard !token.isEmpty && !parentID.isEmpty else {
            throw IntegrationError.notConfigured("Connect Notion and choose a Database or Page in Settings → Export Integrations.")
        }

        let parentType = cfg.notionParentType
        let properties: [String: Any]
        let parentDict: [String: Any]

        if parentType == "database" {
            parentDict = ["database_id": parentID]
            properties = await buildNotionDatabaseProperties(
                session: session, databaseID: parentID,
                token: token,
                detail: detail
            )
        } else {
            parentDict = ["page_id": parentID]
            properties = [
                "title": [
                    "title": [["text": ["content": String(detail.displayTitle.prefix(200))]]]
                ]
            ]
        }

        let batches = try NotionBlocks.batches(buildNotionBlocks(for: detail))
        let firstBatch = batches.first ?? []
        let overflowBatches = batches.dropFirst()

        var payload: [String: Any] = [
            "parent": parentDict,
            "icon": ["type": "emoji", "emoji": "🎙️"],
            "properties": properties,
            "children": firstBatch
        ]

        if let coverStr = detail.metadata.episode?.coverURL ?? detail.metadata.podcast?.coverURL,
           coverStr.lowercased().hasPrefix("https://") {
            payload["cover"] = ["type": "external", "external": ["url": coverStr]]
        }

        guard let createURL = URL(string: "https://api.notion.com/v1/pages") else {
            throw IntegrationError.httpFailure(0, "Invalid Notion API URL.")
        }
        var req = URLRequest(url: createURL, timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("2022-06-28", forHTTPHeaderField: "Notion-Version")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw IntegrationError.httpFailure(http.statusCode, parseNotionError(data: data, status: http.statusCode))
        }

        let createdObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let pageID = createdObj?["id"] as? String
        let pageURL = (createdObj?["url"] as? String).flatMap { URL(string: $0) }

        // Append overflow blocks (>95 blocks) in subsequent PATCH calls
        if !overflowBatches.isEmpty {
            guard let pageID, !pageID.isEmpty,
                  let appendURL = URL(string: "https://api.notion.com/v1/blocks/\(pageID)/children") else {
                throw IntegrationError.httpFailure(0, "Incomplete Notion export. No page ID returned.")
            }
            for batch in overflowBatches {
                try await Task.sleep(for: .milliseconds(350))
                var patchReq = URLRequest(url: appendURL, timeoutInterval: 25)
                patchReq.httpMethod = "PATCH"
                patchReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                patchReq.setValue("2022-06-28", forHTTPHeaderField: "Notion-Version")
                patchReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
                patchReq.httpBody = try JSONSerialization.data(withJSONObject: ["children": batch])
                do {
                    let (responseData, response) = try await session.data(for: patchReq)
                    let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard (200..<300).contains(code) else {
                        throw IntegrationError.httpFailure(code, parseNotionError(data: responseData, status: code))
                    }
                } catch {
                    throw IntegrationError.httpFailure(0, "Notion page created, but export is incomplete. " + error.localizedDescription)
                }
            }
        }

        let targetLabel = cfg.notionParentTitle.isEmpty ? "Notion" : cfg.notionParentTitle
        return ExportOutcome(message: "Synced to Notion (\(targetLabel))", openURL: pageURL)
    }

    private static func buildNotionDatabaseProperties(
        session: URLSession, databaseID: String,
        token: String,
        detail: EpisodeDetail
    ) async -> [String: Any] {
        var titlePropKey = "Name"
        var optionalProps: [String: Any] = [:]

        if let dbURL = URL(string: "https://api.notion.com/v1/databases/\(databaseID)") {
            var req = URLRequest(url: dbURL, timeoutInterval: 12)
            req.httpMethod = "GET"
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("2022-06-28", forHTTPHeaderField: "Notion-Version")

            if let (data, resp) = try? await session.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200..<300).contains(http.statusCode),
               let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let props = root["properties"] as? [String: [String: Any]] {
                for (name, schema) in props {
                    let type = (schema["type"] as? String) ?? ""
                    let lower = name.lowercased()
                    if type == "title" {
                        titlePropKey = name
                    } else if type == "url",
                              let canonical = detail.metadata.canonicalURL,
                              canonical.lowercased().hasPrefix("http"),
                              (lower.contains("url") || lower.contains("link") || lower.contains("source")) {
                        optionalProps[name] = ["url": canonical]
                    } else if type == "rich_text" {
                        if lower.contains("podcast") || lower.contains("show") || lower.contains("author") || lower.contains("播客") {
                            optionalProps[name] = ["rich_text": [["text": ["content": String(detail.podcastTitle.prefix(200))]]]]
                        } else if lower.contains("duration") || lower.contains("时长") {
                            optionalProps[name] = ["rich_text": [["text": ["content": detail.durationFormatted]]]]
                        }
                    } else if type == "select" && (lower.contains("podcast") || lower.contains("show") || lower.contains("source")) {
                        let safeSelect = detail.podcastTitle.replacingOccurrences(of: ",", with: " ").prefix(90)
                        optionalProps[name] = ["select": ["name": String(safeSelect)]]
                    } else if type == "multi_select" && (lower.contains("tag") || lower.contains("标签") || lower.contains("topic")) {
                        optionalProps[name] = ["multi_select": [["name": "Podcast"], ["name": "PodLocal"]]]
                    }
                }
            }
        }

        optionalProps[titlePropKey] = [
            "title": [["text": ["content": String(detail.displayTitle.prefix(200))]]]
        ]
        return optionalProps
    }

    private static func buildNotionBlocks(for d: EpisodeDetail) -> [[String: Any]] {
        let includeBilingual = SharedConfigStore.shared.exportIncludeBilingual
        let includeTranscript = SharedConfigStore.shared.exportIncludeTranscript
        var blocks: [[String: Any]] = []

        func richText(_ text: String, bold: Bool = false, url: String? = nil) -> [[String: Any]] {
            let safe = String(text.prefix(1900))
            var textObj: [String: Any] = ["content": safe]
            if let url, url.lowercased().hasPrefix("http") {
                textObj["link"] = ["url": url]
            }
            var item: [String: Any] = ["type": "text", "text": textObj]
            if bold {
                item["annotations"] = ["bold": true]
            }
            return [item]
        }

        func heading2(_ title: String) -> [String: Any] {
            ["object": "block", "type": "heading_2", "heading_2": ["rich_text": richText(title)]]
        }

        func bullet(_ text: String) -> [String: Any] {
            ["object": "block", "type": "bulleted_list_item", "bulleted_list_item": ["rich_text": richText(text)]]
        }

        func quote(_ text: String) -> [String: Any] {
            ["object": "block", "type": "quote", "quote": ["rich_text": richText(text)]]
        }

        // Metadata line
        var metaParts = ["Podcast: \(d.podcastTitle)", "Duration: \(d.durationFormatted)"]
        if let pub = d.metadata.episode?.pubDateUTC, !pub.isEmpty {
            metaParts.append("Date: \(pub)")
        }
        blocks.append([
            "object": "block",
            "type": "paragraph",
            "paragraph": ["rich_text": richText(metaParts.joined(separator: "  ·  "))]
        ])
        if let link = d.metadata.canonicalURL, link.lowercased().hasPrefix("http") {
            blocks.append([
                "object": "block",
                "type": "bookmark",
                "bookmark": ["url": link]
            ])
        }

        // Summary Callout
        if let sum = d.notes.summary, !sum.text.isEmpty {
            var sumText = sum.text
            if includeBilingual, let tr = sum.translation, !tr.isEmpty {
                sumText += "\n\n\(tr)"
            }
            blocks.append([
                "object": "block",
                "type": "callout",
                "callout": [
                    "icon": ["type": "emoji", "emoji": "✨"],
                    "rich_text": richText(sumText)
                ]
            ])
        }

        // Takeaways
        if !d.notes.takeaways.isEmpty {
            blocks.append(heading2("Key Takeaways"))
            for t in d.notes.takeaways {
                var line = t.text
                if includeBilingual, let tr = t.translation, !tr.isEmpty {
                    line += "\n\(tr)"
                }
                blocks.append(bullet(line))
            }
        }

        // Highlights
        if !d.notes.highlights.isEmpty {
            blocks.append(heading2("Highlights & Clips"))
            for h in d.notes.highlights {
                let ts = h.time.map { "[\($0)] " } ?? ""
                let sp = h.speaker.map { "\($0): " } ?? ""
                var line = "\(ts)\(sp)\(h.text)"
                if includeBilingual, let tr = h.translation, !tr.isEmpty {
                    line += "\n\(tr)"
                }
                blocks.append(quote(line))
            }
        }

        // Q&A Toggles
        if !d.notes.qas.isEmpty {
            blocks.append(heading2("Q&A"))
            for qa in d.notes.qas {
                var qTitle = qa.question
                if includeBilingual, let qz = qa.questionZh, !qz.isEmpty {
                    qTitle += " / \(qz)"
                }
                var answerText = qa.answer
                if includeBilingual, let az = qa.answerZh, !az.isEmpty {
                    answerText += "\n\n\(az)"
                }
                blocks.append([
                    "object": "block",
                    "type": "toggle",
                    "toggle": [
                        "rich_text": richText(qTitle, bold: true),
                        "children": [
                            [
                                "object": "block",
                                "type": "paragraph",
                                "paragraph": ["rich_text": richText(answerText)]
                            ]
                        ]
                    ]
                ])
            }
        }

        // Glossary
        if !d.notes.keywords.isEmpty {
            blocks.append(heading2("Glossary"))
            for kw in d.notes.keywords {
                let zhPart = (includeBilingual && kw.termZh?.isEmpty == false) ? " (\(kw.termZh!))" : ""
                var desc = kw.description
                if includeBilingual, let dz = kw.descriptionZh, !dz.isEmpty {
                    desc += " — \(dz)"
                }
                blocks.append(bullet("\(kw.term)\(zhPart): \(desc)"))
            }
        }

        // Mentioned Resources
        if !d.notes.resources.isEmpty {
            blocks.append(heading2("Mentioned Books, Papers & Tools"))
            for res in d.notes.resources {
                let ts = res.time.map { " [\($0)]" } ?? ""
                let ctx = res.context.isEmpty ? "" : " — \(res.context)"
                let label = "[\(res.displayCategory)] \(res.title)\(ts)\(ctx)"
                blocks.append([
                    "object": "block",
                    "type": "bulleted_list_item",
                    "bulleted_list_item": ["rich_text": richText(label, url: res.url)]
                ])
            }
        }

        if includeTranscript && !d.allTurns.isEmpty {
            blocks.append(heading2("Full Transcript (\(d.allTurns.count) lines)"))
            blocks += NotionBlocks.transcript(d.allTurns, bilingual: includeBilingual)
        }

        return blocks
    }

    private static func extractNotionTitle(from row: [String: Any], objectType: String) -> String {
        if objectType == "database", let titleArr = row["title"] as? [[String: Any]] {
            return titleArr.compactMap { $0["plain_text"] as? String }.joined()
        }
        if let props = row["properties"] as? [String: [String: Any]] {
            for (_, val) in props {
                if (val["type"] as? String) == "title",
                   let titleArr = val["title"] as? [[String: Any]] {
                    let joined = titleArr.compactMap { $0["plain_text"] as? String }.joined()
                    if !joined.isEmpty { return joined }
                }
            }
        }
        return ""
    }

    private static func parseNotionError(data: Data, status: Int) -> String {
        if status == 401 {
            return "Invalid Notion token. Check your integration secret in Settings → Export Integrations."
        }
        if status == 403 || status == 404 {
            return "Notion cannot access this page/database. Open it in Notion → ··· → Connections and connect your integration."
        }
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let msg = obj["message"] as? String, !msg.isEmpty {
            return msg
        }
        return "Notion API error (HTTP \(status))."
    }

    // MARK: - 3. Readwise Direct API (`POST /api/v2/highlights/`)

    static func testReadwiseToken(_ token: String) async -> (ok: Bool, message: String) {
        let clean = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return (false, "Paste your Readwise Access Token first.") }
        guard let url = URL(string: "https://readwise.io/api/v2/auth/") else {
            return (false, "Invalid Readwise URL.")
        }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "GET"
        req.setValue("Token \(clean)", forHTTPHeaderField: "Authorization")
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, http.statusCode == 204 || (200..<300).contains(http.statusCode) {
                return (true, "Readwise connected!")
            }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            return (false, "Invalid Readwise token (HTTP \(code)).")
        } catch {
            return (false, "Network error: \(error.localizedDescription)")
        }
    }

    static func exportToReadwise(_ detail: EpisodeDetail) async throws -> ExportOutcome {
        let token = SharedConfigStore.shared.readwiseToken
        guard !token.isEmpty else {
            throw IntegrationError.notConfigured("Add your Readwise Access Token in Settings → Export Integrations.")
        }

        let includeBilingual = SharedConfigStore.shared.exportIncludeBilingual
        var highlightsPayload: [[String: Any]] = []
        let sourceURL = detail.metadata.canonicalURL
        let coverURL = detail.metadata.episode?.coverURL ?? detail.metadata.podcast?.coverURL
        let isoNow = ISO8601DateFormatter().string(from: Date())

        func makeItem(text: String, note: String?, location: Int?, locType: String) -> [String: Any] {
            var row: [String: Any] = [
                "text": String(text.prefix(8000)),
                "title": String(detail.displayTitle.prefix(500)),
                "author": String(detail.podcastTitle.prefix(250)),
                "category": "podcasts",
                "source_type": "podlocal",
                "highlighted_at": isoNow
            ]
            if let sourceURL, sourceURL.lowercased().hasPrefix("http") {
                row["source_url"] = sourceURL
            }
            if let coverURL, coverURL.lowercased().hasPrefix("http") {
                row["image_url"] = coverURL
            }
            if let note, !note.isEmpty {
                row["note"] = String(note.prefix(4000))
            }
            if let location, location > 0 {
                row["location"] = location
                row["location_type"] = locType
            }
            return row
        }

        for h in detail.notes.highlights where !h.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let sec = Int(h.start ?? TimeFormatting.parseTimestamp(h.time ?? "0"))
            var noteParts: [String] = []
            if let ts = h.time, !ts.isEmpty { noteParts.append("[\(ts)]") }
            if let sp = h.speaker, !sp.isEmpty { noteParts.append(sp) }
            if includeBilingual, let tr = h.translation, !tr.isEmpty { noteParts.append(tr) }
            highlightsPayload.append(
                makeItem(
                    text: h.text,
                    note: noteParts.isEmpty ? nil : noteParts.joined(separator: " · "),
                    location: sec,
                    locType: "time_offset"
                )
            )
        }

        for (idx, t) in detail.notes.takeaways.enumerated() where !t.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let note = (includeBilingual ? t.translation : nil)
            highlightsPayload.append(
                makeItem(
                    text: t.text,
                    note: note,
                    location: idx + 1,
                    locType: "order"
                )
            )
        }

        if highlightsPayload.isEmpty, let sum = detail.notes.summary, !sum.text.isEmpty {
            highlightsPayload.append(
                makeItem(
                    text: sum.text,
                    note: includeBilingual ? sum.translation : nil,
                    location: 1,
                    locType: "order"
                )
            )
        }

        guard !highlightsPayload.isEmpty else {
            throw IntegrationError.emptyContent("Generate AI notes or clip a highlight first before syncing to Readwise.")
        }

        guard let url = URL(string: "https://readwise.io/api/v2/highlights/") else {
            throw IntegrationError.httpFailure(0, "Invalid Readwise URL.")
        }
        var req = URLRequest(url: url, timeoutInterval: 25)
        req.httpMethod = "POST"
        req.setValue("Token \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["highlights": highlightsPayload])

        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            if http.statusCode == 401 {
                throw IntegrationError.httpFailure(401, "Invalid Readwise token. Update it in Settings → Export Integrations.")
            }
            let detailMsg = String(data: data.prefix(200), encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw IntegrationError.httpFailure(http.statusCode, "Readwise sync failed: \(detailMsg)")
        }

        return ExportOutcome(
            message: "Synced \(highlightsPayload.count) highlight\(highlightsPayload.count == 1 ? "" : "s") to Readwise",
            openURL: URL(string: "https://readwise.io/bookshelf")
        )
    }

    // MARK: - 4. Apple Notes / Craft Rich Text Clipboard (RTF + HTML)

    @MainActor
    static func copyRichTextForAppleNotes(_ detail: EpisodeDetail) -> ExportOutcome {
        let html = renderStyledHTML(detail)
        let plainFallback = EpisodeExporter.export(detail, format: .notion)

        #if canImport(UIKit)
        var pasteItem: [String: Any] = [
            UTType.utf8PlainText.identifier: plainFallback
        ]
        if let htmlData = html.data(using: .utf8) {
            pasteItem[UTType.html.identifier] = htmlData
            if let attr = try? NSAttributedString(
                data: htmlData,
                options: [
                    .documentType: NSAttributedString.DocumentType.html,
                    .characterEncoding: String.Encoding.utf8.rawValue
                ],
                documentAttributes: nil
            ),
               let rtfData = try? attr.data(
                   from: NSRange(location: 0, length: attr.length),
                   documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
               ) {
                pasteItem[UTType.rtf.identifier] = rtfData
            }
        }
        UIPasteboard.general.setItems([pasteItem], options: [:])
        #endif

        return ExportOutcome(message: "Copied formatted Rich Text — paste straight into Apple Notes or Craft")
    }

    // MARK: - 5. Bear & AnkiMobile Direct URL Schemes

    static func openInBear(_ detail: EpisodeDetail) async throws -> ExportOutcome {
        let body = renderRichObsidianMarkdown(detail, includeFrontmatter: false)
        guard !body.isEmpty else {
            throw IntegrationError.emptyContent("Generate AI notes first before opening in Bear.")
        }

        var comps = URLComponents()
        comps.scheme = "bear"
        comps.host = "x-callback-url"
        comps.path = "/create"
        comps.queryItems = [
            URLQueryItem(name: "title", value: detail.displayTitle),
            URLQueryItem(name: "text", value: String(body.prefix(16_000))),
            URLQueryItem(name: "tags", value: "podcast,podlocal")
        ]
        guard let uri = comps.url else {
            throw IntegrationError.appUnavailable("Could not build Bear link.")
        }
        let opened = await openExternalURL(uri)
        if opened {
            return ExportOutcome(message: "Opened note in Bear")
        }
        throw IntegrationError.appUnavailable("Bear isn't installed on this device.")
    }

    static func openInAnkiMobile(_ detail: EpisodeDetail) async throws -> ExportOutcome {
        let front: String
        let back: String
        if let kw = detail.notes.keywords.first {
            front = kw.term
            back = [kw.termZh, kw.description, kw.descriptionZh]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
                .joined(separator: " — ")
        } else if let qa = detail.notes.qas.first {
            front = qa.question
            back = qa.answer
        } else {
            throw IntegrationError.emptyContent("Generate AI notes (Glossary / Q&A) first to add flashcards to AnkiMobile.")
        }

        var comps = URLComponents()
        comps.scheme = "anki"
        comps.host = "x-callback-url"
        comps.path = "/addnote"
        comps.queryItems = [
            URLQueryItem(name: "profile", value: "User 1"),
            URLQueryItem(name: "type", value: "Basic"),
            URLQueryItem(name: "deck", value: "PodLocal"),
            URLQueryItem(name: "fldFront", value: front),
            URLQueryItem(name: "fldBack", value: back),
            URLQueryItem(name: "tags", value: "podlocal")
        ]
        guard let uri = comps.url else {
            throw IntegrationError.appUnavailable("Could not build AnkiMobile link.")
        }
        let opened = await openExternalURL(uri)
        if opened {
            return ExportOutcome(message: "Sent flashcard to AnkiMobile (use .tsv for bulk import)")
        }
        throw IntegrationError.appUnavailable("AnkiMobile isn't installed. Use Anki Flashcards (.tsv) below for bulk import.")
    }

    // MARK: - 6. Auto-Export After AI Synthesis

    static func autoExportIfEnabled(_ detail: EpisodeDetail) async -> (synced: [String], failed: [String]) {
        let cfg = SharedConfigStore.shared
        guard cfg.autoExportAfterSynthesis else { return ([], []) }
        var synced: [String] = []
        var failed: [String] = []
        let targets: [(Bool, String, (EpisodeDetail) async throws -> ExportOutcome)] = [
            (cfg.hasObsidianVaultFolder, "Obsidian", exportToObsidian),
            (cfg.hasNotionConfigured, "Notion", exportToNotion),
            (cfg.hasReadwiseConfigured, "Readwise", exportToReadwise)
        ]
        for (enabled, name, send) in targets where enabled {
            do {
                _ = try await send(detail)
                synced.append(name)
            } catch {
                failed.append(name)
            }
        }
        return (synced, failed)
    }

    // MARK: - Rendering & URL Helpers

    private static func renderRichObsidianMarkdown(_ d: EpisodeDetail, includeFrontmatter: Bool = true) -> String {
        let includeBilingual = SharedConfigStore.shared.exportIncludeBilingual
        let includeTranscript = SharedConfigStore.shared.exportIncludeTranscript
        var lines: [String] = []

        if includeFrontmatter {
            lines.append("---")
            lines.append("title: \"\(d.displayTitle.replacingOccurrences(of: "\"", with: "\\\""))\"")
            lines.append("podcast: \"\(d.podcastTitle.replacingOccurrences(of: "\"", with: "\\\""))\"")
            lines.append("duration: \"\(d.durationFormatted)\"")
            if let pub = d.metadata.episode?.pubDateUTC, !pub.isEmpty {
                lines.append("published: \"\(pub)\"")
            }
            if let canonical = d.metadata.canonicalURL, !canonical.isEmpty {
                lines.append("source: \"\(canonical)\"")
            }
            lines.append("tags: [podcast, podlocal]")
            lines.append("---")
            lines.append("")
            lines.append("# \(d.displayTitle)")
            lines.append("")
        }

        if let sum = d.notes.summary, !sum.text.isEmpty {
            lines.append("> [!summary] Summary")
            lines.append("> \(sum.text)")
            if includeBilingual, let tr = sum.translation, !tr.isEmpty {
                lines.append(">")
                lines.append("> \(tr)")
            }
            lines.append("")
        }
        if !d.notes.takeaways.isEmpty {
            lines.append("## Key Takeaways")
            for t in d.notes.takeaways {
                lines.append("- \(t.text)")
                if includeBilingual, let tr = t.translation, !tr.isEmpty {
                    lines.append("  - \(tr)")
                }
            }
            lines.append("")
        }
        if !d.notes.highlights.isEmpty {
            lines.append("## Highlights & Clips")
            for h in d.notes.highlights {
                let ts = h.time.map { "[\($0)] " } ?? ""
                let sp = h.speaker.map { "**\($0)**: " } ?? ""
                lines.append("> [!quote] \(ts)\(sp)\(h.text)")
                if includeBilingual, let tr = h.translation, !tr.isEmpty {
                    lines.append("> \(tr)")
                }
                lines.append("")
            }
        }
        if !d.notes.qas.isEmpty {
            lines.append("## Q&A")
            for qa in d.notes.qas {
                lines.append("### \(qa.question)")
                if includeBilingual, let qz = qa.questionZh, !qz.isEmpty {
                    lines.append("*\(qz)*")
                }
                lines.append(qa.answer)
                if includeBilingual, let az = qa.answerZh, !az.isEmpty {
                    lines.append("")
                    lines.append(az)
                }
                lines.append("")
            }
        }
        if !d.notes.keywords.isEmpty {
            lines.append("## Glossary")
            for k in d.notes.keywords {
                let zh = (includeBilingual && k.termZh?.isEmpty == false) ? " (\(k.termZh!))" : ""
                var desc = k.description
                if includeBilingual, let dz = k.descriptionZh, !dz.isEmpty {
                    desc += " — \(dz)"
                }
                lines.append("- **[[\(k.term)]]**\(zh): \(desc)")
            }
            lines.append("")
        }
        if !d.notes.resources.isEmpty {
            lines.append("## Mentioned Books, Papers & Tools")
            for res in d.notes.resources {
                let ts = res.time.map { " [\($0)]" } ?? ""
                let link = res.url.map { " (\($0))" } ?? ""
                let ctx = res.context.isEmpty ? "" : " — \(res.context)"
                lines.append("- **[\(res.displayCategory)] [[\(res.title)]]**\(ts)\(ctx)\(link)")
            }
            lines.append("")
        }
        if includeTranscript && !d.allTurns.isEmpty {
            lines.append("## Transcript")
            for turn in d.allTurns {
                lines.append("- **[\(turn.time)] \(turn.speaker)**: \(turn.text)")
                if includeBilingual, let tr = turn.translation, !tr.isEmpty {
                    lines.append("  - \(tr)")
                }
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    private static func renderStyledHTML(_ d: EpisodeDetail) -> String {
        let includeBilingual = SharedConfigStore.shared.exportIncludeBilingual
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }

        var parts: [String] = [
            "<!doctype html><html><head><meta charset=\"utf-8\"><style>",
            "body{font-family:-apple-system,BlinkMacSystemFont,sans-serif;font-size:15px;line-height:1.55;color:#111;}",
            "h1{font-size:21px;margin-bottom:4px;} h2{font-size:17px;margin-top:18px;margin-bottom:6px;}",
            ".meta{color:#666;font-size:13px;margin-bottom:14px;}",
            "blockquote{border-left:3px solid #7C3AED;padding-left:10px;margin:8px 0;color:#222;}",
            ".zh{color:#555;margin-top:4px;}",
            "</style></head><body>",
            "<h1>\(esc(d.displayTitle))</h1>",
            "<div class=\"meta\"><strong>\(esc(d.podcastTitle))</strong> · \(esc(d.durationFormatted))</div>"
        ]

        if let sum = d.notes.summary, !sum.text.isEmpty {
            parts.append("<h2>Summary</h2><p>\(esc(sum.text))</p>")
            if includeBilingual, let tr = sum.translation, !tr.isEmpty {
                parts.append("<p class=\"zh\">\(esc(tr))</p>")
            }
        }
        if !d.notes.takeaways.isEmpty {
            parts.append("<h2>Key Takeaways</h2><ul>")
            for t in d.notes.takeaways {
                var li = "<li>\(esc(t.text))"
                if includeBilingual, let tr = t.translation, !tr.isEmpty {
                    li += "<div class=\"zh\">\(esc(tr))</div>"
                }
                li += "</li>"
                parts.append(li)
            }
            parts.append("</ul>")
        }
        if !d.notes.highlights.isEmpty {
            parts.append("<h2>Highlights</h2>")
            for h in d.notes.highlights {
                let ts = h.time.map { "<strong>[\(esc($0))]</strong> " } ?? ""
                var q = "<blockquote>\(ts)\(esc(h.text))"
                if includeBilingual, let tr = h.translation, !tr.isEmpty {
                    q += "<div class=\"zh\">\(esc(tr))</div>"
                }
                q += "</blockquote>"
                parts.append(q)
            }
        }
        if !d.notes.qas.isEmpty {
            parts.append("<h2>Q&amp;A</h2>")
            for qa in d.notes.qas {
                parts.append("<p><strong>Q: \(esc(qa.question))</strong><br/>\(esc(qa.answer))</p>")
            }
        }
        if !d.notes.keywords.isEmpty {
            parts.append("<h2>Glossary</h2><ul>")
            for kw in d.notes.keywords {
                parts.append("<li><strong>\(esc(kw.term))</strong>: \(esc(kw.description))</li>")
            }
            parts.append("</ul>")
        }
        parts.append("</body></html>")
        return parts.joined()
    }

    private static func safeFileName(_ raw: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:?*\"<>|")
        let cleaned = raw
            .components(separatedBy: forbidden)
            .joined(separator: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "PodLocal Episode" : String(cleaned.prefix(80))
    }

    @MainActor
    private static func openExternalURL(_ url: URL) async -> Bool {
        #if canImport(UIKit)
        return await withCheckedContinuation { continuation in
            UIApplication.shared.open(url, options: [:]) { success in
                continuation.resume(returning: success)
            }
        }
        #else
        return false
        #endif
    }
}
