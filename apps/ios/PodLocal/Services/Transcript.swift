import Foundation

enum Transcript {
    static func reuseImport(_ previous: EpisodeDetail, audio: String?, transcript: String?, notes: String) -> Bool {
        if previous.status != "saved" || !previous.allTurns.isEmpty { return true }
        let hasNewSource = (previous.audioURL == nil && audio != nil)
            || (previous.metadata.episode?.transcriptURL == nil && transcript != nil)
            || (previous.metadata.episode?.shownotes == nil && !notes.isEmpty)
        return !hasNewSource
    }

    static func isAudioLink(_ raw: String) -> Bool {
        guard let url = URL(string: raw) else { return false }
        return ["mp3", "m4a", "wav", "aac", "flac", "ogg", "opus", "m4b"].contains(url.pathExtension.lowercased())
    }

    // Assign each real turn once. Generated chapters are headings, never a source of speech.
    static func chapters(_ headings: [EpisodeChapter], with turns: [TranscriptTurn]) -> [EpisodeChapter] {
        guard !headings.isEmpty else {
            return turns.isEmpty ? [] : [EpisodeChapter(title: "Full Transcript", time: "00:00", start: 0, turns: turns)]
        }
        func start(_ chapter: EpisodeChapter) -> Double {
            chapter.start ?? chapter.time.map(TimeFormatting.parseTimestamp) ?? 0
        }
        let sorted = headings.sorted { start($0) < start($1) }
        let starts = sorted.map(start)
        var buckets = Array(repeating: [TranscriptTurn](), count: sorted.count)
        for turn in turns {
            let index = upperBound(starts, at: turn.start) { $0 }
            buckets[max(0, index - 1)].append(turn)
        }
        return sorted.enumerated().map { i, ch in
            EpisodeChapter(title: ch.title, titleZh: ch.titleZh,
                           time: ch.time ?? TimeFormatting.formatSeconds(starts[i]), start: starts[i],
                           summary: ch.summary, summaryZh: ch.summaryZh, turns: buckets[i])
        }
    }

    private static func upperBound<T>(_ items: [T], at time: Double, start: (T) -> Double) -> Int {
        var lo = 0, hi = items.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if start(items[mid]) <= time { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    static func activeTurn(in turns: [TranscriptTurn], at time: Double) -> TranscriptTurn? {
        let next = upperBound(turns, at: time + 0.12) { $0.start }
        guard next > 0 else { return nil }
        let turn = turns[next - 1]
        let end = max(turn.end, turn.start + 1)
        if time <= end + 1.5 { return turn }
        if next < turns.count, turns[next].start - end <= 8 { return turn }
        return nil
    }

    // Keep the original prompt budget, sampling across the whole episode on overflow.
    static func material(_ turns: [TranscriptTurn], budget: Int = 48_000) -> (text: String, sampled: Bool) {
        let text = turns.map { "[\($0.time)] \($0.speaker): \($0.text)" }.joined(separator: "\n")
        guard text.count > budget else { return (text, false) }
        let separator = "\n[… omitted …]\n"
        let count = 12
        let width = (budget - (count - 1) * separator.count) / count
        guard width > 0 else { return (String(text.prefix(max(0, budget))), true) }
        let length = text.count
        var excerpts: [String] = []
        var cursor = text.startIndex
        var offset = 0
        for i in 0..<count {
            let start = i * (length - width) / (count - 1)
            cursor = text.index(cursor, offsetBy: start - offset)
            let end = text.index(cursor, offsetBy: width)
            var slice = text[cursor..<end]
            if i > 0, let newline = slice.firstIndex(of: "\n"), newline < slice.index(slice.startIndex, offsetBy: width / 3) {
                slice = slice[slice.index(after: newline)...]
            }
            if i < count - 1, let newline = slice.lastIndex(of: "\n"), newline > slice.index(slice.startIndex, offsetBy: slice.count * 2 / 3) {
                slice = slice[..<newline]
            }
            excerpts.append(String(slice))
            offset = start
        }
        return (excerpts.joined(separator: separator), true)
    }
}

extension Transcript {
    static func filtered(_ chapters: [EpisodeChapter], query: String) -> [EpisodeChapter] {
        guard !query.isEmpty else { return chapters }
        let compactTime = [4, 6].contains(query.count) && query.allSatisfy(\.isNumber)
        return chapters.compactMap { chapter in
            let turns = chapter.turns.filter {
                $0.text.localizedCaseInsensitiveContains(query) ||
                $0.translation?.localizedCaseInsensitiveContains(query) == true ||
                $0.speaker.localizedCaseInsensitiveContains(query) ||
                $0.time.contains(query) ||
                (compactTime && $0.time.filter(\.isNumber).hasSuffix(query))
            }
            guard !turns.isEmpty else { return nil }
            return EpisodeChapter(title: chapter.title, titleZh: chapter.titleZh, time: chapter.time,
                                  start: chapter.start, turns: turns)
        }
    }
}
