import Foundation

enum ChatMessageSearch {
    static func snippet(in messages: [ChatMessage], query: String) -> String? {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        for message in messages {
            for part in message.parts {
                // Search what people said, not hidden reasoning, tool snapshots or old branches.
                guard case .text(let text) = part.kind,
                      let match = text.range(of: query, options: .caseInsensitive) else { continue }
                let start = text.index(match.lowerBound, offsetBy: -40, limitedBy: text.startIndex) ?? text.startIndex
                let end = text.index(match.upperBound, offsetBy: 80, limitedBy: text.endIndex) ?? text.endIndex
                return (start > text.startIndex ? "…" : "")
                    + text[start..<end].replacingOccurrences(of: "\n", with: " ")
                    + (end < text.endIndex ? "…" : "")
            }
        }
        return nil
    }
}
