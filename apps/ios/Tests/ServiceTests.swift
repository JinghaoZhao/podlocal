import Foundation

// Isolated app preferences. Never access real accounts, network services or library data.
final class SharedConfigStore: @unchecked Sendable {
    static let shared = SharedConfigStore()
    let transcriptionMode = "on_device", aiProviderID = "ollama", targetLanguage = "none"
    let notionParentID = "fixture", notionToken = "fixture", notionParentTitle = "Test", notionParentType = "page"
    var obsidianVaultBookmarkData: Data?
    var obsidianVaultName = ""
    let obsidianSubfolder = "", readwiseToken = "", serverURL = "", serverToken = ""
    let exportIncludeBilingual = true, exportIncludeTranscript = true, autoExportAfterSynthesis = false
    let hasObsidianVaultFolder = false, hasNotionConfigured = false, hasReadwiseConfigured = false
    static func normalizeServerURL(_ raw: String) -> String { raw }
    func customBaseURL(for id: String) -> String { "" }
    func customModel(for id: String) -> String { "" }
    func aiAPIKey(for id: String) -> String { "" }
}

private final class NotionFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        precondition(url.host == "api.notion.com")
        let append = request.httpMethod == "PATCH"
        if append { precondition(url.path == "/v1/blocks/fixture-page/children") }
        let response = HTTPURLResponse(url: url, statusCode: append ? 403 : 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"id":"fixture-page"}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main
enum ServiceTests {
    static func main() async throws {
        func parse(_ text: String, _ type: String) -> [TranscriptTurn]? {
            AudioTranscriptionService.parsePublisherTranscript(Data(text.utf8),
                url: URL(string: "https://example.invalid/captions")!, contentType: type)
        }
        let body = (0..<1200).map { "speaker line \($0) " + String(repeating: "中英", count: 60) }
        let lines = parse(body.joined(separator: "\n"), "text/plain")!
        precondition(lines.count == body.count && lines.last?.text == body.last)
        precondition(parse(#"{"error":"not found"}"#, "application/json") == nil)
        precondition(parse("<html>blocked</html>", "text/plain") == nil)
        precondition(parse("WEBVTT\n\ninvalid", "text/vtt") == nil)
        precondition(parse("WEBVTT\n\n00:01:02.000 --> 00:01:04.000\n<v Mia>Hello</v>", "text/vtt")?.first?.speaker == "Mia")
        precondition(parse("1\r\n00:02:01,000 --> 00:02:02,000\r\nhello", "application/x-subrip")?.first?.start == 121)
        print("PASS 1,200-line publisher text, SRT, VTT, malformed captions and HTML/JSON errors")

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = LocalLibraryStore(storageDirectory: url)
        let notes = EpisodeNotes(summary: BilingualText(text: "Original"), chapters: Transcript.chapters([], with: lines))
        let detail = EpisodeDetail(episodeID: "test", status: "synthesized", notes: notes)
        store.saveEpisode(detail)
        let existing = LocalLibraryStore(storageDirectory: url).loadAllSavedEpisodes().first!
        precondition(Transcript.reuseImport(existing, audio: "audio", transcript: "new", notes: "replacement"))
        precondition(existing.notes.summary?.text == "Original" && existing.allTurns.last?.text == body.last)
        precondition(!Transcript.reuseImport(EpisodeDetail(episodeID: "new", status: "saved"), audio: "new", transcript: nil, notes: ""))
        print("PASS restart and duplicate import protection, new source enrichment")

        let result = await AskAIService.ask(question: "speaker line 1199", scope: .episode(existing))
        precondition(result.citations.first?.snippet == body.last)
        let miss = await AskAIService.ask(question: "What is supercalifragilistic?", scope: .episode(existing))
        precondition(miss.citations.isEmpty)
        let chinese = await AskAIService.ask(question: "中文", scope: .episode(existing))
        precondition(chinese.citations.isEmpty, "One common character must not match an unrelated phrase")
        let bilingual = await AskAIService.ask(question: "中英", scope: .episode(existing))
        precondition(!bilingual.citations.isEmpty)
        print("PASS offline answer from final line, no invented matches on empty search")

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [NotionFixture.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        do {
            _ = try await ExportIntegrationsService.exportToNotion(detail, session: session)
            preconditionFailure("Incomplete export reported as successful")
        } catch {
            precondition(error.localizedDescription.contains("incomplete"))
        }
        print("PASS Notion page created, append rejected with HTTP 403, partial export surfaced")
    }
}
