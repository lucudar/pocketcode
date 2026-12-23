import Foundation

/// A bounded, actor-isolated cache of visible message text, not complete histories/tool snapshots.
actor ChatSearchIndex {
    static let shared = ChatSearchIndex()
    struct Entry {
        let id: String
        let project: URL
        let sessionID: String
    }
    struct Result {
        var matches: [String: String] = [:]
        var unreadable = 0
    }
    private struct Cached {
        let stamp: Date
        let size: Int
        let texts: [String]
        let cost: Int
        var access: Int
    }
    private var cache: [URL: Cached] = [:]
    private var clock = 0
    private var cost = 0
    private let budget = 8_000_000
    private(set) var decodedSessions = 0

    func search(_ entries: [Entry], query: String) throws -> Result {
        var result = Result()
        for entry in entries {
            try Task.checkCancellation()
            let url = SessionStore.dir(entry.project).appendingPathComponent(entry.sessionID + ".json")
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            guard let stamp = values?.contentModificationDate, let size = values?.fileSize else {
                result.unreadable += 1
                continue
            }
            clock += 1
            let texts: [String]
            if var hit = cache[url], hit.stamp == stamp, hit.size == size {
                hit.access = clock
                cache[url] = hit
                texts = hit.texts
            } else {
                if let stale = cache.removeValue(forKey: url) { cost -= stale.cost }
                guard let session = SessionStore.load(entry.project, id: entry.sessionID) else {
                    result.unreadable += 1
                    continue
                }
                decodedSessions += 1
                try Task.checkCancellation()
                var visible: [String] = []
                for message in session.messages {
                    try Task.checkCancellation()
                    for part in message.parts {
                        if case .text(let text) = part.kind { visible.append(text) }
                    }
                }
                texts = visible
                let bytes = visible.reduce(0) { $0 + $1.utf8.count }
                if bytes <= budget {
                    while cost + bytes > budget || cache.count >= 64 {
                        guard let oldest = cache.min(by: { $0.value.access < $1.value.access }) else { break }
                        cost -= oldest.value.cost
                        cache.removeValue(forKey: oldest.key)
                    }
                    cache[url] = Cached(stamp: stamp, size: size, texts: visible, cost: bytes, access: clock)
                    cost += bytes
                }
            }
            try Task.checkCancellation()
            for text in texts {
                try Task.checkCancellation()
                if let snippet = ChatMessageSearch.snippet(inText: text, query: query) {
                    result.matches[entry.id] = snippet
                    break
                }
            }
        }
        return result
    }
}
