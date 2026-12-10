import Foundation

/// Creates a zero-lock-in portable local archive folder containing Obsidian Markdown,
/// canonical JSON notes, SRT subtitles, Anki flashcards, and local audio (when downloaded/imported).
enum PermanentArchiveService {
    struct ArchiveResult: Sendable {
        let folderURL: URL
        let includedFiles: [String]
    }

    static func buildArchive(
        for detail: EpisodeDetail,
        localAudioURL: URL? = nil
    ) throws -> ArchiveResult {
        let fm = FileManager.default
        let safeSlug = detail.displayTitle
            .replacingOccurrences(of: "[^A-Za-z0-9\\-_ ]", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "-")
        let folderName = "PodLocal-Archive-\(safeSlug.isEmpty ? detail.episodeID : String(safeSlug.prefix(40)))"
        let folderURL = fm.temporaryDirectory.appendingPathComponent(folderName, isDirectory: true)

        if fm.fileExists(atPath: folderURL.path) {
            try fm.removeItem(at: folderURL)
        }
        try fm.createDirectory(at: folderURL, withIntermediateDirectories: true)

        var included: [String] = []

        // 1. Obsidian Markdown (with Summary, Takeaways, Highlights, Glossary, Q&A, and [[Books/Tools]]!)
        let mdContent = EpisodeExporter.export(detail, format: .obsidian)
        let mdURL = folderURL.appendingPathComponent("episode_obsidian.md")
        try mdContent.write(to: mdURL, atomically: true, encoding: .utf8)
        included.append("episode_obsidian.md")

        // 2. Canonical Episode JSON
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let jsonData = try encoder.encode(detail)
        let jsonURL = folderURL.appendingPathComponent("episode_notes.json")
        try jsonData.write(to: jsonURL, options: .atomic)
        included.append("episode_notes.json")

        // 3. SRT Subtitles (when transcript turns exist)
        if EpisodeExporter.hasContent(for: detail, format: .srt) {
            let srtContent = EpisodeExporter.export(detail, format: .srt)
            let srtURL = folderURL.appendingPathComponent("transcript.srt")
            try srtContent.write(to: srtURL, atomically: true, encoding: .utf8)
            included.append("transcript.srt")
        }

        // 4. Anki Flashcards TSV (when glossary or Q&As exist)
        if EpisodeExporter.hasContent(for: detail, format: .ankiTSV) {
            let ankiContent = EpisodeExporter.export(detail, format: .ankiTSV)
            let ankiURL = folderURL.appendingPathComponent("anki_flashcards.tsv")
            try ankiContent.write(to: ankiURL, atomically: true, encoding: .utf8)
            included.append("anki_flashcards.tsv")
        }

        // 5. Local Audio File (if downloaded offline, imported locally, or bundled demo WAV)
        if let audioSource = localAudioURL, fm.fileExists(atPath: audioSource.path) {
            let ext = audioSource.pathExtension.isEmpty ? "mp3" : audioSource.pathExtension
            let destAudio = folderURL.appendingPathComponent("audio.\(ext)")
            try fm.copyItem(at: audioSource, to: destAudio)
            included.append("audio.\(ext)")
        }

        return ArchiveResult(folderURL: folderURL, includedFiles: included)
    }
}
