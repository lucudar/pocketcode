import Foundation

enum TextSearch {
    static let matchLimit = 10_000
    /// Literal, case-insensitive, non-overlapping UTF-16 ranges, ready for UITextView.
    static func ranges(in text: String, query: String) -> [NSRange] {
        guard !query.isEmpty else { return [] }
        let source = text as NSString
        var result: [NSRange] = []
        var start = 0
        while start < source.length && result.count < matchLimit {
            let range = source.range(of: query, options: [.caseInsensitive],
                                     range: NSRange(location: start, length: source.length - start))
            guard range.location != NSNotFound, range.length > 0 else { break }
            result.append(range)
            start = NSMaxRange(range)
        }
        return result
    }

    static func nextIndex(_ current: Int, count: Int, backwards: Bool = false) -> Int {
        guard count > 0 else { return 0 }
        return (current + (backwards ? count - 1 : 1)) % count
    }
}
