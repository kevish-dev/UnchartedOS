import Foundation
import Yams

nonisolated enum LyricsfileParser {
    private struct Document: Decodable {
        let lines: [Segment]?
    }

    private struct Segment: Decodable {
        let text: String
        let start_ms: Int?
        let end_ms: Int?
        var words: [Word]?
    }

    private struct Word: Decodable {
        let text: String
        let start_ms: Int?
        let end_ms: Int?
    }

    static func parse(_ yaml: String) -> [LyricLine] {
        guard yaml.utf8.count <= 512_000,
              let document = try? YAMLDecoder().decode(Document.self, from: yaml) else { return [] }

        return (document.lines ?? []).compactMap { segment -> LyricLine? in
            guard let start = segment.start_ms, start >= 0 else { return nil }
            var line = LyricLine(timestamp: Double(start) / 1000, text: segment.text)
            if let end = segment.end_ms, end >= start {
                line.end = Double(end) / 1000
            }
            let words = (segment.words ?? []).compactMap { word -> TimedLyricWord? in
                guard let wordStart = word.start_ms, wordStart >= start else { return nil }
                let end = word.end_ms.flatMap { $0 >= wordStart ? Double($0) / 1000 : nil }
                return TimedLyricWord(text: word.text, start: Double(wordStart) / 1000, end: end)
            }
            if words.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
                == segment.text.trimmingCharacters(in: .whitespacesAndNewlines) {
                line.words = words
            }
            return line
        }
        .sorted { $0.timestamp < $1.timestamp }
    }
}
