import Foundation

/// Keep transcript order and bound both the child count and serialized request size.
enum NotionBlocks {
    typealias Block = [String: Any]

    static func transcript(_ turns: [TranscriptTurn], bilingual: Bool) -> [Block] {
        var groups: [Block] = []
        var children: [Block] = []
        var first = 0
        func flush(through last: Int) {
            guard !children.isEmpty else { return }
            let title = "Transcript · \(turns[first].time) – \(turns[last].time)"
            groups.append([
                "object": "block", "type": "toggle",
                "toggle": [
                    "rich_text": [["type": "text", "text": ["content": title]]],
                    "children": children
                ]
            ])
            children.removeAll(keepingCapacity: true)
        }
        for (i, turn) in turns.enumerated() {
            var line = "[\(turn.time)] \(turn.speaker): \(turn.text)"
            if bilingual, let tr = turn.translation, !tr.isEmpty { line += "\n" + tr }
            var remaining = line[...]
            while !remaining.isEmpty {
                if children.isEmpty { first = i }
                // Split by Unicode scalar, keeping each text object within 1,800 UTF-16 units.
                let scalars = remaining.unicodeScalars
                var end = scalars.startIndex
                var length = 0
                while end < scalars.endIndex {
                    length += scalars[end].utf16.count
                    if length > 1800 { break }
                    scalars.formIndex(after: &end)
                }
                let text = String(scalars[..<end])
                children.append([
                    "object": "block", "type": "paragraph",
                    "paragraph": ["rich_text": [["type": "text", "text": ["content": text]]]]
                ])
                remaining = remaining[end...]
                if children.count == 36 { flush(through: i) }
            }
        }
        flush(through: turns.count - 1)
        return groups
    }

    static func batches(_ blocks: [Block]) throws -> [[Block]] {
        var batches: [[Block]] = []
        var batch: [Block] = []
        var bytes = 0, count = 0
        for block in blocks {
            let size = try JSONSerialization.data(withJSONObject: block).count + 1
            let toggle = block["toggle"] as? Block
            let weight = 1 + ((toggle?["children"] as? [Block])?.count ?? 0)
            if !batch.isEmpty && (batch.count >= 95 || bytes + size > 430_000 || count + weight > 900) {
                batches.append(batch)
                batch = []
                bytes = 0
                count = 0
            }
            batch.append(block)
            bytes += size
            count += weight
        }
        if !batch.isEmpty { batches.append(batch) }
        return batches
    }
}
