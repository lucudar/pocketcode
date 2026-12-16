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

@MainActor
final class ProjectStore: ObservableObject {
    @Published private(set) var projects: [Project] = []
    let root: URL

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        root = docs.appendingPathComponent("Projects", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        reload()
    }

    func reload() {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey]
        let urls = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        projects = urls.compactMap { url -> Project? in
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.isDirectory == true else { return nil }
            let modified = SessionStore.lastActivity(in: url) ?? values?.contentModificationDate ?? Date.distantPast
            return Project(name: url.lastPathComponent, url: url, sessionCount: SessionStore.count(in: url), modified: modified)
        }
        .sorted { $0.modified > $1.modified }
    }

    func project(named name: String) -> Project? {
        projects.first { $0.name == name }
    }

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
        return project(named: url.lastPathComponent) ?? Project(name: url.lastPathComponent, url: url, sessionCount: 0, modified: Date())
    }

    func delete(_ project: Project) {
        try? FileManager.default.removeItem(at: project.url)
        reload()
    }

    @discardableResult
    func rename(_ project: Project, to newName: String) throws -> Project {
        let dest = uniqueURL(for: newName)
        try FileManager.default.moveItem(at: project.url, to: dest)
        reload()
        return self.project(named: dest.lastPathComponent) ?? project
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

    static func lastActivity(in project: URL) -> Date? {
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir(project), includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return urls.compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max()
    }
}
