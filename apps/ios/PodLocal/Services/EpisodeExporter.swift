import Foundation

/// Multi-format on-device exporter (Obsidian, Notion Markdown, Readwise CSV, Anki TSV, SRT).
enum EpisodeExporter {
    enum Format: String, CaseIterable, Identifiable {
        case obsidian = "Obsidian Markdown"
        case notion = "Notion Markdown"
        case readwiseCSV = "Readwise CSV"
        case ankiTSV = "Anki Flashcards (.tsv)"
        case srt = "SRT Subtitles"

        var id: String { rawValue }

        var iconName: String {
            switch self {
            case .obsidian: return "doc.richtext"
            case .notion: return "square.stack.3d.up"
            case .readwiseCSV: return "highlighter"
            case .ankiTSV: return "rectangle.on.rectangle.angled"
            case .srt: return "captions.bubble"
            }
        }

        var fileExtension: String {
            switch self {
            case .obsidian, .notion: return "md"
            case .readwiseCSV: return "csv"
            case .ankiTSV: return "tsv"
            case .srt: return "srt"
            }
        }
    }

    static func hasContent(for detail: EpisodeDetail, format: Format) -> Bool {
        switch format {
        case .obsidian, .notion:
            return (detail.notes.summary?.text.isEmpty == false)
                || !detail.notes.takeaways.isEmpty
                || !detail.notes.highlights.isEmpty
                || !detail.notes.qas.isEmpty
                || !detail.notes.keywords.isEmpty
        case .readwiseCSV:
            return !detail.notes.highlights.isEmpty || !detail.notes.takeaways.isEmpty
        case .ankiTSV:
            return !detail.notes.keywords.isEmpty || !detail.notes.qas.isEmpty
        case .srt:
            return !detail.allTurns.isEmpty
        }
    }

    static func exportToTemporaryFile(_ detail: EpisodeDetail, format: Format) -> URL? {
        guard hasContent(for: detail, format: format) else { return nil }
        let content = export(detail, format: format)
        let safeBase = detail.displayTitle
            .replacingOccurrences(of: "[^A-Za-z0-9\\-_ ]", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "-")
        let filenamePrefix = safeBase.isEmpty ? "podlocal-episode" : String(safeBase.prefix(48))
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(filenamePrefix).\(format.fileExtension)")
        do {
            try content.write(to: fileURL, atomically: true, encoding: .utf8)
            return fileURL
        } catch {
            return nil
        }
    }

    static func export(_ detail: EpisodeDetail, format: Format) -> String {
        switch format {
        case .obsidian:
            return renderObsidian(detail)
        case .notion:
            return renderNotion(detail)
        case .readwiseCSV:
            return renderReadwiseCSV(detail)
        case .ankiTSV:
            return renderAnkiTSV(detail)
        case .srt:
            return renderSRT(detail)
        }
    }

    private static func renderObsidian(_ d: EpisodeDetail) -> String {
        var lines: [String] = [
            "---",
            "title: \"\(d.displayTitle.replacingOccurrences(of: "\"", with: "\\\""))\"",
            "podcast: \"\(d.podcastTitle.replacingOccurrences(of: "\"", with: "\\\""))\"",
            "duration: \"\(d.durationFormatted)\"",
            "tags: [podcast, podlocal]",
            "exported_by: \"PodLocal (https://podlocal.madvincent.app)\"",
            "---",
            "",
            "# \(d.displayTitle)",
            ""
        ]
        if let sum = d.notes.summary {
            lines.append("> [!summary] Summary")
            lines.append("> \(sum.text)")
            if let tr = sum.translation, !tr.isEmpty {
                lines.append(">")
                lines.append("> \(tr)")
            }
            lines.append("")
        }
        if !d.notes.takeaways.isEmpty {
            lines.append("## Key Takeaways")
            for t in d.notes.takeaways {
                lines.append("- \(t.text)")
                if let tr = t.translation, !tr.isEmpty {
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
                if let tr = h.translation, !tr.isEmpty {
                    lines.append("> \(tr)")
                }
                lines.append("")
            }
        }
        if !d.notes.keywords.isEmpty {
            lines.append("## Glossary")
            for k in d.notes.keywords {
                lines.append("- **[[\(k.term)]]**: \(k.description)")
            }
            lines.append("")
        }
        if !d.notes.qas.isEmpty {
            lines.append("## Q&A")
            for qa in d.notes.qas {
                lines.append("### \(qa.question)")
                lines.append(qa.answer)
                lines.append("")
            }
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
        return lines.joined(separator: "\n")
    }

    static func exportStudyCardsToAnkiTSV(_ cards: [SavedStudyCard]) -> String {
        var lines = [
            "#separator:tab",
            "#html:false",
            "#deck:PodLocal::Shadowing"
        ]
        func clean(_ s: String) -> String {
            s.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
        }
        for card in cards {
            let meta = "\(card.episodeTitle) [\(card.time)]"
            let back = card.back.isEmpty ? meta : "\(card.back) — \(meta)"
            lines.append("\(clean(card.front))\t\(clean(back))\tpodlocal shadowing")
        }
        return lines.joined(separator: "\n")
    }

    static func exportResourcesVaultToObsidian(
        _ items: [(episodeTitle: String, podcastTitle: String, resource: MentionedResource)]
    ) -> String {
        var lines = [
            "---",
            "title: \"PodLocal Books, Papers & Tools Vault\"",
            "tags: [podcast, resources, podlocal]",
            "---",
            "",
            "# Mentioned Books, Papers & Tools",
            ""
        ]
        for entry in items {
            let r = entry.resource
            let ts = r.time.map { " @ \($0)" } ?? ""
            let urlPart = r.url.map { " — \($0)" } ?? ""
            let ctx = r.context.isEmpty ? "" : " — \(r.context)"
            lines.append("- **[\(r.displayCategory)] [[\(r.title)]]**\(ctx) (*\(entry.podcastTitle)* · \(entry.episodeTitle)\(ts))\(urlPart)")
        }
        return lines.joined(separator: "\n")
    }

    private static func renderNotion(_ d: EpisodeDetail) -> String {
        var lines: [String] = [
            "# \(d.displayTitle)",
            "**Podcast:** \(d.podcastTitle) · **Duration:** \(d.durationFormatted)",
            ""
        ]
        if let sum = d.notes.summary {
            lines.append("## Summary")
            lines.append(sum.text)
            if let tr = sum.translation, !tr.isEmpty {
                lines.append("\n> \(tr)")
            }
            lines.append("")
        }
        if !d.notes.takeaways.isEmpty {
            lines.append("## Takeaways")
            for (i, t) in d.notes.takeaways.enumerated() {
                lines.append("\(i + 1). \(t.text)")
                if let tr = t.translation, !tr.isEmpty {
                    lines.append("   \(tr)")
                }
            }
            lines.append("")
        }
        if !d.notes.highlights.isEmpty {
            lines.append("## Highlights")
            for h in d.notes.highlights {
                lines.append("> [\(h.time ?? "00:00")] \"\(h.text)\"")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    private static func renderReadwiseCSV(_ d: EpisodeDetail) -> String {
        var rows = ["Highlight,Title,Author,URL,Note,Location Type,Location"]
        func csv(_ s: String) -> String {
            "\"\(s.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        let sourceURL = d.metadata.canonicalURL ?? ""
        for h in d.notes.highlights {
            let loc = Int(h.start ?? TimeFormatting.parseTimestamp(h.time ?? "0"))
            let note = h.translation ?? ""
            rows.append("\(csv(h.text)),\(csv(d.displayTitle)),\(csv(d.podcastTitle)),\(csv(sourceURL)),\(csv(note)),time_offset,\(loc)")
        }
        for t in d.notes.takeaways {
            rows.append("\(csv(t.text)),\(csv(d.displayTitle)),\(csv(d.podcastTitle)),\(csv(sourceURL)),\(csv(t.translation ?? "")),order,0")
        }
        return rows.joined(separator: "\n")
    }

    private static func renderAnkiTSV(_ d: EpisodeDetail) -> String {
        var lines = [
            "#separator:tab",
            "#html:false",
            "#deck:PodLocal::\(d.podcastTitle.replacingOccurrences(of: "\t", with: " "))"
        ]
        func clean(_ s: String) -> String {
            s.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
        }
        for kw in d.notes.keywords {
            let back = [kw.termZh, kw.description, kw.descriptionZh].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " — ")
            lines.append("\(clean(kw.term))\t\(clean(back))\tpodlocal glossary")
        }
        for qa in d.notes.qas {
            lines.append("\(clean(qa.question))\t\(clean(qa.answer))\tpodlocal qa")
        }
        return lines.joined(separator: "\n")
    }

    private static func renderSRT(_ d: EpisodeDetail) -> String {
        func srtTime(_ seconds: Double) -> String {
            let totalMs = max(0, Int((seconds * 1000).rounded()))
            let h = totalMs / 3_600_000
            let m = (totalMs % 3_600_000) / 60_000
            let s = (totalMs % 60_000) / 1000
            let ms = totalMs % 1000
            return String(format: "%02d:%02d:%02d,%03d", h, m, s, ms)
        }
        var blocks: [String] = []
        for (idx, turn) in d.allTurns.enumerated() {
            let end = turn.end > turn.start ? turn.end : turn.start + 5
            var block = "\(idx + 1)\n\(srtTime(turn.start)) --> \(srtTime(end))\n[\(turn.speaker)] \(turn.text)"
            if let tr = turn.translation, !tr.isEmpty {
                block += "\n\(tr)"
            }
            blocks.append(block)
        }
        return blocks.joined(separator: "\n\n")
    }
}
