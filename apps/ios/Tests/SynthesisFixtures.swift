import Foundation

// The standalone test executable links these fixtures instead of the keychain and speech frameworks.
struct SharedConfigStore {
    static let shared = Self()
    let aiProviderID = "ollama"
    let targetLanguage = "none"
    func customBaseURL(for id: String) -> String { "https://[" } // fail before any network call
    func customModel(for id: String) -> String { "fixture" }
    func aiAPIKey(for id: String) -> String { "" }
}

enum AudioTranscriptionService {
    struct Result: Sendable {
        let turns: [TranscriptTurn]
        let source: String
    }

    static func transcribe(episode: EpisodeDetail, localAudioFileURL: URL?,
                           progressHandler: @escaping @Sendable (String) -> Void) async -> Result? {
        guard episode.hasAudio else { return nil }
        let turn = TranscriptTurn(index: 0, speaker: "Host", time: "00:00", start: 0, end: 2, text: "Recovered")
        return Result(turns: [turn], source: "rss_transcript")
    }
}

@MainActor
func testSynthesisFailure() async throws {
    var saved: [TranscriptTurn] = []
    let episode = EpisodeDetail(episodeID: "retry")
    do {
        _ = try await AISynthesisService.synthesizePodwiseNotes(
            for: episode, shownotesText: nil, onTranscript: { saved = $0.turns }, progressHandler: { _ in })
        preconditionFailure("Expected an invalid provider endpoint")
    } catch AISynthesisService.SynthesisError.invalidEndpoint {
        precondition(saved.first?.text == "Recovered")
    }
    let retry = episode.withUpdatedNotes(EpisodeNotes(chapters: Transcript.chapters([], with: saved)))
    do {
        _ = try await AISynthesisService.synthesizePodwiseNotes(
            for: retry, shownotesText: nil, onTranscript: { _ in preconditionFailure("Duplicate transcription") },
            progressHandler: { _ in })
        preconditionFailure("Expected an invalid provider endpoint")
    } catch AISynthesisService.SynthesisError.invalidEndpoint {}
    do {
        _ = try await AISynthesisService.synthesizePodwiseNotes(
            for: EpisodeDetail(episodeID: "empty", hasAudio: false), shownotesText: nil,
            onTranscript: { _ in preconditionFailure("Missing audio") }, progressHandler: { _ in })
        preconditionFailure("Should reject title-only AI notes")
    } catch AISynthesisService.SynthesisError.missingConfiguration {}
    print("PASS transcript checkpoint before AI failure, retry reuse, title-only rejection")
}
