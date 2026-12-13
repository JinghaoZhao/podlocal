import Foundation

@main
enum TranscriptTests {
    static func main() async throws {
        try await testSynthesisFailure()
        func line(_ i: Int, _ text: String = "Hello") -> TranscriptTurn {
            let t = Double(i * 3)
            return TranscriptTurn(index: i, speaker: "Alice", time: TimeFormatting.formatSeconds(t),
                                  start: t, end: t + 2, text: text, translation: "第\(i)行")
        }
        let turns = (0..<1200).map { line($0, "Start \($0) " + String(repeating: "中英🥑", count: 44) + " End \($0)") }
        let headings = [EpisodeChapter(title: "Second", time: "00:06"), EpisodeChapter(title: "First", start: 0)]
        let chapters = Transcript.chapters(headings, with: turns)
        precondition(chapters[0].turns.count == 2 && chapters[1].turns.first?.index == 2)
        precondition(Transcript.chapters([], with: []).isEmpty)
        precondition(Transcript.chapters([EpisodeChapter(title: "Fake", turns: [line(0)])], with: [])[0].turns.isEmpty)
        let d = EpisodeDetail(episodeID: "test", notes: EpisodeNotes(chapters: chapters))
        let data = try JSONEncoder().encode(d)
        precondition(!String(decoding: data, as: UTF8.self).contains("allTurns"))
        let decoded = try JSONDecoder().decode(EpisodeDetail.self, from: data)
        precondition(decoded.allTurns.map(\.text) == turns.map(\.text))
        let unordered = EpisodeDetail(episodeID: "u", notes: EpisodeNotes(chapters: [EpisodeChapter(title: "out of order", turns: [line(3), line(1)])]))
        precondition(unordered.allTurns.map(\.index) == [1, 3])
        let legacy = #"{"episode_id":"legacy","notes":{"chapters":[{"title":"Episode Shownotes","turns":[{"speaker":"Shownotes","start":0,"end":0,"text":"description"}]}]}}"#
        let migrated = try JSONDecoder().decode(EpisodeDetail.self, from: Data(legacy.utf8))
        precondition(migrated.allTurns.isEmpty)
        print("PASS chapter boundaries, persistence, legacy migration")
        precondition(Transcript.isAudioLink("https://example.org/file.MP3?token=xyz#t=05"))
        precondition(!Transcript.isAudioLink("https://example.org/episode?title=example.mp3"))
        precondition(Transcript.filtered(chapters, query: "第1199行").first?.turns.first?.index == 1199)
        precondition(Transcript.filtered(chapters, query: "aLiCe").count == 2)
        precondition(Transcript.filtered(chapters, query: "00:06").first?.turns.first?.index == 2)
        precondition(Transcript.filtered(chapters, query: "0418").first?.turns.first?.time == "04:18")
        precondition(Transcript.filtered(chapters, query: "absent").isEmpty)
        print("PASS signed audio links, bilingual search, speaker and timestamp search")
        let full = Transcript.material([line(0)])
        precondition(!full.sampled && full.text == "[00:00] Alice: Hello")
        let sampled = Transcript.material(turns)
        precondition(sampled.sampled && sampled.text.count <= 48_000)
        precondition(sampled.text.contains("Start 0 ") && sampled.text.hasSuffix(" End 1199"))
        precondition(sampled.text.contains("omitted"))
        print("PASS long-episode coverage (\(sampled.text.count) characters)")
        let timeline = (0..<10_000).map { line($0) }
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for i in 0..<100_000 {
                let index = i % timeline.count
                precondition(Transcript.activeTurn(in: timeline, at: Double(index * 3))?.index == index)
            }
        }
        precondition(Transcript.activeTurn(in: [], at: 0) == nil)
        precondition(Transcript.activeTurn(in: [line(0), line(50)], at: 10) == nil)
        precondition(Transcript.activeTurn(in: [line(5)], at: 1) == nil)
        print("PASS 100,000 playback lookups across 10,000 turns in \(elapsed)")
        let exported = turns + [line(1200, String(repeating: "🎙️hi👨‍👧中文", count: 1200))]
        let toggles = NotionBlocks.transcript(exported, bilingual: true)
        let batches = try NotionBlocks.batches(toggles)
        precondition(batches.count > 1)
        var restored = ""
        for batch in batches {
            let payload = try JSONSerialization.data(withJSONObject: ["children": batch])
            precondition(payload.count < 450_000 && batch.count <= 95)
            var count = batch.count
            for block in batch {
                let toggle = block["toggle"] as! [String: Any]
                let children = toggle["children"] as! [[String: Any]]
                precondition(children.count <= 100)
                count += children.count
                for child in children {
                    let para = child["paragraph"] as! [String: Any]
                    let rich = para["rich_text"] as! [[String: Any]]
                    let text = rich[0]["text"] as! [String: String]
                    let content = text["content"]!
                    precondition(content.utf16.count <= 1800)
                    restored += content
                }
            }
            precondition(count <= 900)
        }
        let expected = exported.map { "[\($0.time)] \($0.speaker): \($0.text)\n\($0.translation!)" }.joined()
        precondition(restored == expected)
        print("PASS lossless Notion payloads (\(exported.count) bilingual turns, \(batches.count) requests)")
    }
}
