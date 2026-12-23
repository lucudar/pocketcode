import SwiftUI

enum ProjectTemplate: String, CaseIterable, Identifiable {
    case empty, web, python, node

    var id: String { rawValue }

    var title: String {
        switch self {
        case .empty: return "Пустой"
        case .web: return "Веб-страница"
        case .python: return "Python"
        case .node: return "Node.js"
        }
    }

    var icon: String {
        switch self {
        case .empty: return "folder"
        case .web: return "globe"
        case .python: return "chevron.left.forwardslash.chevron.right"
        case .node: return "curlybraces"
        }
    }

    func files(name: String) -> [String: String] {
        switch self {
        case .empty:
            return ["README.md": "# \(name)\n"]
        case .web:
            return [
                "index.html": """
                <!doctype html>
                <html lang="ru">
                <head>
                  <meta charset="utf-8">
                  <meta name="viewport" content="width=device-width, initial-scale=1">
                  <title>\(name)</title>
                  <link rel="stylesheet" href="style.css">
                </head>
                <body>
                  <h1>\(name)</h1>
                  <script src="script.js"></script>
                </body>
                </html>
                """,
                "style.css": "body {\n  font-family: -apple-system, system-ui, sans-serif;\n  margin: 2rem;\n}\n",
                "script.js": "console.log('Привет из \(name)!');\n",
            ]
        case .python:
            return [
                "main.py": "def main():\n    print(\"Привет из \(name)!\")\n\n\nif __name__ == \"__main__\":\n    main()\n",
                "README.md": "# \(name)\n\nЗапуск: `python main.py`\n",
            ]
        case .node:
            return [
                "package.json": "{\n  \"name\": \"\(name.lowercased().replacingOccurrences(of: " ", with: "-"))\",\n  \"version\": \"1.0.0\",\n  \"main\": \"index.js\",\n  \"scripts\": { \"start\": \"node index.js\" }\n}\n",
                "index.js": "console.log('Привет из \(name)!');\n",
                "README.md": "# \(name)\n",
            ]
        }
    }
}

enum ProjectSort: String, CaseIterable, Identifiable {
    case recent, name, created, chats

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recent: return "По активности"
        case .name: return "По названию"
        case .created: return "По дате создания"
        case .chats: return "По числу чатов"
        }
    }

    var icon: String {
        switch self {
        case .recent: return "clock"
        case .name: return "textformat"
        case .created: return "calendar"
        case .chats: return "bubble.left.and.bubble.right"
        }
    }
}

@MainActor
final class ProjectStore: ObservableObject {
    @Published private(set) var projects: [Project] = []
    @Published var sort: ProjectSort {
        didSet {
            UserDefaults.standard.set(sort.rawValue, forKey: "pocketcode.projectSort")
            projects = Self.sorted(projects, by: sort)
        }
    }
    let root: URL

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        root = docs.appendingPathComponent("Projects", isDirectory: true)
        sort = ProjectSort(rawValue: UserDefaults.standard.string(forKey: "pocketcode.projectSort") ?? "") ?? .recent
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        reload()
    }

    func reload() {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey, .creationDateKey]
        let urls = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        let loaded = urls.compactMap { url -> Project? in
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.isDirectory == true else { return nil }
            let modified = SessionStore.lastActivity(in: url) ?? values?.contentModificationDate ?? Date.distantPast
            var meta = Self.loadMeta(url)
            if meta.createdAt == nil { meta.createdAt = values?.creationDate }
            return Project(name: url.lastPathComponent, url: url, sessionCount: SessionStore.count(in: url), modified: modified, meta: meta)
        }
        projects = Self.sorted(loaded, by: sort)
    }

    /// Pinned projects first, then by the chosen order.
    static func sorted(_ items: [Project], by sort: ProjectSort) -> [Project] {
        items.sorted { a, b in
            if a.meta.pinned != b.meta.pinned { return a.meta.pinned }
            switch sort {
            case .recent: return a.modified > b.modified
            case .name: return a.name.localizedStandardCompare(b.name) == .orderedAscending
            case .created: return (a.meta.createdAt ?? .distantPast) > (b.meta.createdAt ?? .distantPast)
            case .chats: return a.sessionCount > b.sessionCount
            }
        }
    }

    func project(named name: String) -> Project? {
        projects.first { $0.name == name }
    }

    /// The freshest copy of a project (after a rename, pin or meta change elsewhere).
    func current(_ project: Project) -> Project {
        projects.first { $0.url.standardizedFileURL.path == project.url.standardizedFileURL.path } ?? project
    }

    // MARK: Meta

    private static func metaURL(_ project: URL) -> URL {
        project.appendingPathComponent(".pocketcode/project.json")
    }

    static func loadMeta(_ project: URL) -> ProjectMeta {
        guard let data = try? Data(contentsOf: metaURL(project)),
              let meta = try? JSONDecoder().decode(ProjectMeta.self, from: data) else { return ProjectMeta() }
        return meta
    }

    @discardableResult
    func updateMeta(_ project: Project, _ change: (inout ProjectMeta) -> Void) -> Project {
        var meta = Self.loadMeta(project.url)
        if meta.createdAt == nil { meta.createdAt = project.meta.createdAt ?? Date() }
        change(&meta)
        let url = Self.metaURL(project.url)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(meta) { try? data.write(to: url, options: .atomic) }
        reload()
        return current(project)
    }

    func togglePin(_ project: Project) {
        updateMeta(project) { $0.pinned.toggle() }
        Haptics.selection()
    }

    // MARK: Files

    static func sanitize(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?*\"<>|")
        let cleaned = name.components(separatedBy: bad).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let noDot = cleaned.hasPrefix(".") ? String(cleaned.drop(while: { $0 == "." })) : cleaned
        return noDot.isEmpty ? "Проект" : noDot
    }

    func uniqueURL(for name: String) -> URL {
        let base = Self.sanitize(name)
        var candidate = root.appendingPathComponent(base, isDirectory: true)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = root.appendingPathComponent("\(base) \(n)", isDirectory: true)
            n += 1
        }
        return candidate
    }

    @discardableResult
    func create(name: String, template: ProjectTemplate) throws -> Project {
        let url = uniqueURL(for: name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for (path, content) in template.files(name: url.lastPathComponent) {
            let file = url.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: file, atomically: true, encoding: .utf8)
        }
        reload()
        let made = project(named: url.lastPathComponent) ?? Project(name: url.lastPathComponent, url: url, sessionCount: 0, modified: Date())
        return updateMeta(made) { $0.createdAt = Date() }
    }

    func delete(_ project: Project) {
        try? FileManager.default.removeItem(at: project.url)
        reload()
    }

    @discardableResult
    func rename(_ project: Project, to newName: String) throws -> Project {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, Self.sanitize(trimmed) != project.name else { return project }
        let dest = uniqueURL(for: trimmed)
        try FileManager.default.moveItem(at: project.url, to: dest)
        reload()
        return self.project(named: dest.lastPathComponent) ?? project
    }

    /// Copies the project's files and settings, without its chats.
    @discardableResult
    func duplicate(_ project: Project) throws -> Project {
        let dest = uniqueURL(for: "\(project.name) копия")
        try FileManager.default.copyItem(at: project.url, to: dest)
        try? FileManager.default.removeItem(at: SessionStore.dir(dest))
        reload()
        let copy = self.project(named: dest.lastPathComponent) ?? project
        return updateMeta(copy) {
            $0.createdAt = Date()
            $0.pinned = false
        }
    }

    /// Deletes every chat of the project; its files stay.
    func clearChats(_ project: Project) {
        try? FileManager.default.removeItem(at: SessionStore.dir(project.url))
        reload()
    }

    /// The agent reads these instructions on every request (see AgentPrompt).
    static func instructionsURL(_ project: URL) -> URL {
        project.appendingPathComponent("AGENTS.md")
    }

    @discardableResult
    func importFolder(_ source: URL) throws -> Project {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let dest = uniqueURL(for: source.lastPathComponent)
        var coordError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordError) { url in
            do { try FileManager.default.copyItem(at: url, to: dest) } catch { copyError = error }
        }
        if let coordError { throw coordError }
        if let copyError { throw copyError }
        reload()
        return project(named: dest.lastPathComponent) ?? Project(name: dest.lastPathComponent, url: dest, sessionCount: 0, modified: Date())
    }

    /// Zips a folder using the system's file coordinator (no third-party zip library needed).
    static func zip(_ dir: URL) throws -> URL {
        var coordError: NSError?
        var innerError: Error?
        var result: URL?
        NSFileCoordinator().coordinate(readingItemAt: dir, options: [.forUploading], error: &coordError) { zipURL in
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent(dir.lastPathComponent + ".zip")
            try? FileManager.default.removeItem(at: dest)
            do {
                try FileManager.default.copyItem(at: zipURL, to: dest)
                result = dest
            } catch {
                innerError = error
            }
        }
        if let coordError { throw coordError }
        if let innerError { throw innerError }
        guard let result else { throw LLMError(message: "Не удалось создать архив") }
        return result
    }
}

/// Local chat sessions are stored inside the project: `<project>/.pocketcode/sessions/<id>.json`.
enum SessionStore {
    static func dir(_ project: URL) -> URL {
        project.appendingPathComponent(".pocketcode/sessions", isDirectory: true)
    }

    private static func file(_ project: URL, _ id: String) -> URL {
        dir(project).appendingPathComponent("\(id).json")
    }

    static func list(_ project: URL) -> [ChatSession] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir(project), includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        return urls.filter { $0.pathExtension == "json" }
            .compactMap { url -> ChatSession? in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return try? decoder.decode(ChatSession.self, from: data)
            }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    // MARK: Summaries

    private static func indexURL(_ project: URL) -> URL {
        project.appendingPathComponent(".pocketcode/sessions-index.json")
    }

    /// Light descriptions of every chat in the project, newest first. Full chats can be megabytes
    /// (tool output, file snapshots for undo), so their summaries are cached next to them and
    /// a chat is decoded again only after its file changed. Safe to call off the main thread.
    static func summaries(_ project: URL) -> [SessionSummary] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let urls = ((try? fm.contentsOfDirectory(at: dir(project), includingPropertiesForKeys: keys)) ?? [])
            .filter { $0.pathExtension == "json" }
        let indexFile = indexURL(project)
        var index: [String: SessionSummary] = [:]
        if let data = try? Data(contentsOf: indexFile),
           let decoded = try? JSONDecoder().decode([String: SessionSummary].self, from: data) {
            index = decoded
        }
        var result: [SessionSummary] = []
        var changed = false
        let decoder = JSONDecoder()
        for url in urls {
            let id = url.deletingPathExtension().lastPathComponent
            let values = try? url.resourceValues(forKeys: Set(keys))
            let stamp = values?.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0
            let size = values?.fileSize ?? 0
            if let cached = index[id], cached.fileStamp == stamp, cached.fileSize == size {
                result.append(cached)
                continue
            }
            guard let data = try? Data(contentsOf: url) else { continue }
            var summary: SessionSummary
            if let session = try? decoder.decode(ChatSession.self, from: data) {
                summary = SessionSummary(session)
            } else {
                // Unreadable chat: still list it, so it can be opened (and repaired) or deleted.
                summary = SessionSummary(id: id, title: "Чат не читается", preview: "Файл чата повреждён", updatedAt: values?.contentModificationDate ?? Date(),
                                         model: nil, mode: .build, messageCount: 1, broken: true)
            }
            summary.fileStamp = stamp
            summary.fileSize = size
            index[id] = summary
            changed = true
            result.append(summary)
        }
        let present = Set(result.map(\.id))
        if index.keys.contains(where: { !present.contains($0) }) {
            index = index.filter { present.contains($0.key) }
            changed = true
        }
        if changed, let data = try? JSONEncoder().encode(index) {
            try? data.write(to: indexFile, options: .atomic)
        }
        return result.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Whether a chat file exists on disk (it may still fail to decode).
    static func exists(_ project: URL, id: String) -> Bool {
        FileManager.default.fileExists(atPath: file(project, id).path)
    }

    /// Moves an unreadable chat file aside so a fresh chat with the same id does not overwrite it.
    /// Returns the name of the kept copy.
    @discardableResult
    static func quarantine(_ project: URL, id: String) -> String? {
        let source = file(project, id)
        guard FileManager.default.fileExists(atPath: source.path) else { return nil }
        let stamp = Int(Date().timeIntervalSince1970)
        let dest = dir(project).appendingPathComponent("\(id).\(stamp).broken")
        do {
            try FileManager.default.moveItem(at: source, to: dest)
            return dest.lastPathComponent
        } catch {
            return nil
        }
    }

    static func load(_ project: URL, id: String) -> ChatSession? {
        guard let data = try? Data(contentsOf: file(project, id)) else { return nil }
        return try? JSONDecoder().decode(ChatSession.self, from: data)
    }

    static func save(_ session: ChatSession, project: URL) {
        do {
            try FileManager.default.createDirectory(at: dir(project), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(session)
            try data.write(to: file(project, session.id), options: .atomic)
        } catch {
            print("Session save failed: \(error)")
        }
    }

    static func delete(_ id: String, project: URL) {
        try? FileManager.default.removeItem(at: file(project, id))
    }

    static func count(in project: URL) -> Int {
        let urls = (try? FileManager.default.contentsOfDirectory(atPath: dir(project).path)) ?? []
        return urls.filter { $0.hasSuffix(".json") }.count
    }

    /// Renames a chat in place.
    static func rename(_ id: String, project: URL, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var session = load(project, id: id) else { return }
        session.title = trimmed
        save(session, project: project)
    }

    /// Moves a chat to another project, copying the attachments its messages point at.
    /// Missing source files are skipped; a failed copy of an existing file keeps the chat in place.
    static func move(_ id: String, from source: URL, to target: URL) throws {
        guard let session = load(source, id: id) else {
            throw LLMError(message: "Чат не найден")
        }
        let fm = FileManager.default
        guard !fm.fileExists(atPath: file(target, id).path) else {
            throw LLMError(message: "В проекте уже есть чат с таким идентификатором. Исходный чат не перемещён.")
        }
        func copyAttachments(in messages: [ChatMessage]) throws {
            for message in messages {
                for part in message.parts {
                    guard case .attachment(let attachment) = part.kind else { continue }
                    let from = AttachmentStore.url(attachment, root: source)
                    let to = AttachmentStore.url(attachment, root: target)
                    // An already missing file cannot be recovered by keeping the chat here.
                    // Skip it before comparing with a destination file that happens to share its path.
                    guard fm.fileExists(atPath: from.path) else { continue }
                    if fm.fileExists(atPath: to.path) {
                        guard fm.contentsEqual(atPath: from.path, andPath: to.path) else {
                            throw LLMError(message: "В проекте уже есть другое вложение по пути \(attachment.path). Исходный чат не перемещён.")
                        }
                    } else {
                        try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                        // Read/copy errors for existing attachments must still abort the move.
                        try fm.copyItem(at: from, to: to)
                    }
                }
                // Earlier message versions are part of the saved chat too.
                for branch in message.branches ?? [] {
                    try copyAttachments(in: branch)
                }
            }
        }
        try copyAttachments(in: session.messages)
        try fm.createDirectory(at: dir(target), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(session)
        try data.write(to: file(target, id), options: .atomic)
        delete(id, project: source)
    }

    static func lastActivity(in project: URL) -> Date? {
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir(project), includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return urls.compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max()
    }
}

/// What lists need to know about a chat, without its messages.
struct SessionSummary: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var preview: String
    var updatedAt: Date
    var model: ModelRef?
    var mode: AgentMode
    var messageCount: Int
    var broken: Bool = false
    /// Modification time and size of the chat file this summary was made from.
    var fileStamp: Double = 0
    var fileSize: Int = 0

    init(id: String, title: String, preview: String, updatedAt: Date, model: ModelRef?, mode: AgentMode,
         messageCount: Int, broken: Bool = false) {
        self.id = id
        self.title = title
        self.preview = preview
        self.updatedAt = updatedAt
        self.model = model
        self.mode = mode
        self.messageCount = messageCount
        self.broken = broken
    }

    init(_ session: ChatSession) {
        self.init(id: session.id, title: session.title, preview: String(session.preview.prefix(240)),
                  updatedAt: session.updatedAt, model: session.model, mode: session.mode,
                  messageCount: session.messages.count)
    }
}
