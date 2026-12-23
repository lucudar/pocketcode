import Foundation

enum ChatMessageSearch {
    static func snippet(in messages: [ChatMessage], query: String) -> String? {
        for message in messages {
            for part in message.parts {
                guard case .text(let text) = part.kind else { continue }
                if let result = snippet(inText: text, query: query) { return result }
            }
        }
        return nil
    }

    static func snippet(inText text: String, query: String) -> String? {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, let match = text.range(of: query, options: .caseInsensitive) else { return nil }
        let start = text.index(match.lowerBound, offsetBy: -40, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(match.upperBound, offsetBy: 80, limitedBy: text.endIndex) ?? text.endIndex
        return (start > text.startIndex ? "…" : "")
            + text[start..<end].replacingOccurrences(of: "\n", with: " ")
            + (end < text.endIndex ? "…" : "")
    }
}
