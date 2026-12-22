import Foundation

struct ToolResult {
    var output: String
    var isError: Bool
    var title: String?
    var changes: [FileChange] = []
}

private struct ToolFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// File-system tools the local agent can call. Everything is sandboxed to the project root.
final class WorkspaceTools {
    let root: URL
    private let fm = FileManager.default
    /// Parallel sub-agents and chats can change the same file: each change reads, edits and writes
    /// as one step, so none overwrites another. Shared, because every chat has its own instance.
    private static let changeLock = NSLock()
    private let rootPath: String

    static let ignoredNames: Set<String> = [
        ".git", ".pocketcode", "node_modules", ".build", "build", "DerivedData", "Pods",
        ".DS_Store", "__pycache__", ".venv", "venv", "dist", ".next", ".gradle", ".idea", "target",
    ]

    static let mutatingTools: Set<String> = ["write", "edit", "delete", "move"]

    init(root: URL) {
        self.root = root.standardizedFileURL
        self.rootPath = root.standardizedFileURL.path
    }

    // MARK: - Specs

    static func specs(mode: AgentMode) -> [LLMToolSpec] {
        func obj(_ props: [String: [String: Any]], required: [String]) -> [String: Any] {
            ["type": "object", "properties": props, "required": required]
        }
        func str(_ d: String) -> [String: Any] { ["type": "string", "description": d] }
        func int(_ d: String) -> [String: Any] { ["type": "integer", "description": d] }

        var specs: [LLMToolSpec] = [
            LLMToolSpec(
                name: "list",
                description: "List files and directories as a tree. Use it first to understand the project layout.",
                parameters: obj(["path": str("Directory relative to the project root. Omit for the root.")], required: [])
            ),
            LLMToolSpec(
                name: "read",
                description: "Read a text file. Returns lines prefixed with line numbers. Use offset/limit for large files.",
                parameters: obj([
                    "filePath": str("File path relative to the project root"),
                    "offset": int("1-based line number to start from"),
                    "limit": int("Maximum number of lines to read (default 2000)"),
                ], required: ["filePath"])
            ),
            LLMToolSpec(
                name: "glob",
                description: "Find files by glob pattern, e.g. \"**/*.swift\" or \"src/*.ts\".",
                parameters: obj([
                    "pattern": str("Glob pattern"),
                    "path": str("Directory to search in (optional)"),
                ], required: ["pattern"])
            ),
            LLMToolSpec(
                name: "grep",
                description: "Search file contents with a regular expression. Returns matching lines as path:line: text.",
                parameters: obj([
                    "pattern": str("Regular expression"),
                    "include": str("Optional glob to filter files, e.g. \"*.py\""),
                    "path": str("Directory to search in (optional)"),
                ], required: ["pattern"])
            ),
            LLMToolSpec(
                name: "webfetch",
                description: "Fetch a URL and return its text content (HTML is converted to plain text).",
                parameters: obj(["url": str("Absolute http(s) URL")], required: ["url"])
            ),
        ]

        if mode == .build {
            specs += [
                LLMToolSpec(
                    name: "write",
                    description: "Create or overwrite a file with the full content. Prefer `edit` for changing existing files.",
                    parameters: obj([
                        "filePath": str("File path relative to the project root"),
                        "content": str("Full file content"),
                    ], required: ["filePath", "content"])
                ),
                LLMToolSpec(
                    name: "edit",
                    description: "Replace an exact string in a file. oldString must match exactly (including whitespace) and be unique unless replaceAll is true. Read the file first.",
                    parameters: obj([
                        "filePath": str("File path relative to the project root"),
                        "oldString": str("Exact text to replace"),
                        "newString": str("Replacement text"),
                        "replaceAll": ["type": "boolean", "description": "Replace every occurrence"],
                    ], required: ["filePath", "oldString", "newString"])
                ),
                LLMToolSpec(
                    name: "delete",
                    description: "Delete a file or directory.",
                    parameters: obj(["path": str("Path relative to the project root")], required: ["path"])
                ),
                LLMToolSpec(
                    name: "move",
                    description: "Move or rename a file or directory.",
                    parameters: obj([
                        "source": str("Existing path"),
                        "destination": str("New path"),
                    ], required: ["source", "destination"])
                ),
            ]
        }
        return specs
    }

    // MARK: - Dispatch

    func run(name: String, arguments: String) async -> ToolResult {
        let args = JSONValue.parse(arguments) ?? .object([:])
        do {
            var result: ToolResult
            switch name {
            case "list": result = try list(args["path"]?.string)
            case "read": result = try read(args)
            case "write": result = try Self.changeLock.withLock { try write(args) }
            case "edit": result = try Self.changeLock.withLock { try edit(args) }
            case "glob": result = try glob(args)
            case "grep": result = try grep(args)
            case "delete": result = try Self.changeLock.withLock { try delete(args) }
            case "move": result = try Self.changeLock.withLock { try move(args) }
            case "webfetch": result = try await webfetch(args)
            default: throw ToolFailure("Неизвестный инструмент: \(name)")
            }
            if result.output.count > 40_000 {
                result.output = String(result.output.prefix(40_000)) + "\n… (вывод обрезан)"
            }
            return result
        } catch let failure as ToolFailure {
            return ToolResult(output: "Error: \(failure.message)", isError: true, title: nil)
        } catch {
            return ToolResult(output: "Error: \(error.localizedDescription)", isError: true, title: nil)
        }
    }

    // MARK: - Paths

    func resolve(_ raw: String?) throws -> URL {
        var p = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // An absolute path inside the project is accepted; "/root-other/…" must not be cut to "-other/…".
        if p == rootPath || p.hasPrefix(rootPath + "/") { p = String(p.dropFirst(rootPath.count)) }
        while p.hasPrefix("/") { p.removeFirst() }
        if p.hasPrefix("./") { p.removeFirst(2) }
        let url = (p.isEmpty || p == ".") ? root : root.appendingPathComponent(p)
        let std = url.standardizedFileURL
        guard std.path == rootPath || std.path.hasPrefix(rootPath + "/") else {
            throw ToolFailure("Путь вне проекта: \(raw ?? "")")
        }
        guard isInsideRootPhysically(std) else {
            throw ToolFailure("Путь ведёт за пределы проекта через символическую ссылку: \(raw ?? "")")
        }
        return std
    }

    /// Resolves symlinks of the nearest existing ancestor and checks the real location
    /// is still inside the project, so links cannot point the agent outside the sandbox.
    private func isInsideRootPhysically(_ url: URL) -> Bool {
        let realRoot = root.resolvingSymlinksInPath().standardizedFileURL.path
        var existing = url
        var tail: [String] = []
        while !fm.fileExists(atPath: existing.path) {
            // A dangling symlink: refuse, writing through it could land anywhere.
            if (try? fm.destinationOfSymbolicLink(atPath: existing.path)) != nil { return false }
            let parent = existing.deletingLastPathComponent()
            if parent.path == existing.path { return false }
            tail.insert(existing.lastPathComponent, at: 0)
            existing = parent
        }
        var real = existing.resolvingSymlinksInPath().standardizedFileURL
        for part in tail { real.appendPathComponent(part) }
        let path = real.standardizedFileURL.path
        return path == realRoot || path.hasPrefix(realRoot + "/")
    }

    private func isSymlink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false
    }

    func relative(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        if path == rootPath { return "." }
        if path.hasPrefix(rootPath + "/") { return String(path.dropFirst(rootPath.count + 1)) }
        return path
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    private func required(_ args: JSONValue, _ key: String) throws -> String {
        guard let v = args[key]?.string else { throw ToolFailure("Не указан параметр \(key)") }
        return v
    }

    // MARK: - list

    private func list(_ path: String?) throws -> ToolResult {
        let dir = try resolve(path)
        guard isDirectory(dir) else { throw ToolFailure("Не папка: \(relative(dir))") }
        var lines: [String] = []
        var count = 0
        let limit = 500

        func walk(_ url: URL, depth: Int) {
            guard count < limit else { return }
            let items = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
            let sorted = items.sorted { a, b in
                let ad = isDirectory(a), bd = isDirectory(b)
                if ad != bd { return ad }
                return a.lastPathComponent.lowercased() < b.lastPathComponent.lowercased()
            }
            for item in sorted {
                let name = item.lastPathComponent
                if Self.ignoredNames.contains(name) || isSymlink(item) { continue }
                let dir = isDirectory(item)
                lines.append(String(repeating: "  ", count: depth) + name + (dir ? "/" : ""))
                count += 1
                if count >= limit {
                    lines.append("… (список обрезан)")
                    return
                }
                if dir && depth < 8 { walk(item, depth: depth + 1) }
            }
        }

        walk(dir, depth: 0)
        let header = relative(dir) == "." ? "./" : relative(dir) + "/"
        let body = lines.isEmpty ? "(пусто)" : lines.joined(separator: "\n")
        return ToolResult(output: header + "\n" + body, isError: false, title: relative(dir))
    }

    /// Shallow overview used in the system prompt.
    func overview(maxEntries: Int = 80) -> String {
        (try? list(nil).output).map { out -> String in
            let lines = out.components(separatedBy: "\n")
            if lines.count > maxEntries { return lines.prefix(maxEntries).joined(separator: "\n") + "\n…" }
            return out
        } ?? ""
    }

    // MARK: - read

    private struct TextFile {
        let text: String
        let encoding: String.Encoding
    }

    private func encodeText(_ text: String, encoding: String.Encoding) throws -> Data {
        guard let data = text.data(using: encoding, allowLossyConversion: false),
              let decoded = String(data: data, encoding: encoding),
              // Foundation strips a UTF-8 BOM; compare using Swift's byte-preserving decoder.
              (encoding == .utf8 ? String(decoding: data, as: UTF8.self) : decoded)
                .unicodeScalars.elementsEqual(text.unicodeScalars) else {
            throw ToolFailure("Текст нельзя сохранить без потерь в исходной кодировке. Файл не изменён.")
        }
        return data
    }

    private func readText(_ url: URL) throws -> TextFile {
        guard fm.fileExists(atPath: url.path) else { throw ToolFailure("Файл не найден: \(relative(url))") }
        guard !isDirectory(url) else { throw ToolFailure("Это папка, используйте list: \(relative(url))") }
        let data = try Data(contentsOf: url)
        if data.count > 8_000_000 { throw ToolFailure("Файл слишком большой (\(data.count / 1024) КБ)") }
        if data.prefix(8000).contains(0) { throw ToolFailure("Бинарный файл: \(relative(url))") }
        let file: TextFile
        if String(data: data, encoding: .utf8) != nil {
            // Unlike Foundation's initializer, this retains a BOM for edits and undo.
            file = TextFile(text: String(decoding: data, as: UTF8.self), encoding: .utf8)
        } else {
            // 0x98 is undefined in CP1251. Never silently reinterpret damaged Cyrillic
            // as Latin-1 or accept a decoder's replacement character.
            guard !data.contains(0x98) else {
                throw ToolFailure("Не удалось определить кодировку: недопустимый байт 0x98. Файл не изменён.")
            }
            // These single-byte encodings overlap. Require a whole Cyrillic word,
            // not a lone accented character (e.g. Latin-1 café would become cafй).
            let cp1251 = String(data: data, encoding: .windowsCP1251)
            let word = #"(?<![A-Za-zА-Яа-яЁё])[А-Яа-яЁё]{2,}(?![A-Za-zА-Яа-яЁё])"#
            let encoding: String.Encoding = cp1251?.range(of: word, options: .regularExpression) != nil
                ? .windowsCP1251 : .isoLatin1
            guard let text = String(data: data, encoding: encoding) else {
                throw ToolFailure("Не удалось прочитать файл без потерь в исходной кодировке.")
            }
            file = TextFile(text: text, encoding: encoding)
        }
        guard try encodeText(file.text, encoding: file.encoding) == data else {
            throw ToolFailure("Декодирование в исходной кодировке изменяет байты. Файл не изменён.")
        }
        return file
    }

    private func read(_ args: JSONValue) throws -> ToolResult {
        let url = try resolve(try required(args, "filePath"))
        var text = try readText(url).text
        // Keep read's existing UTF-8 display (without the byte-order mark).
        if text.first == "\u{FEFF}" { text.removeFirst() }
        let lines = text.components(separatedBy: "\n")
        let start = max(0, (args["offset"]?.int ?? 1) - 1)
        let limit = max(1, args["limit"]?.int ?? 2000)
        guard start < max(lines.count, 1) else {
            throw ToolFailure("offset за пределами файла (всего строк: \(lines.count))")
        }
        let end = min(lines.count, start + limit)
        var out: [String] = []
        out.reserveCapacity(end - start)
        for i in start..<end {
            let n = String(i + 1)
            var line = lines[i]
            if line.count > 2000 { line = String(line.prefix(2000)) + "…" }
            out.append(String(repeating: " ", count: max(0, 6 - n.count)) + n + "\t" + line)
        }
        var result = out.joined(separator: "\n")
        if end < lines.count {
            result += "\n\n(показаны строки \(start + 1)–\(end) из \(lines.count); используйте offset, чтобы читать дальше)"
        }
        if text.isEmpty { result = "(пустой файл)" }
        return ToolResult(output: result, isError: false, title: relative(url))
    }

    // MARK: - write / edit

    private func write(_ args: JSONValue) throws -> ToolResult {
        let url = try resolve(try required(args, "filePath"))
        let content = try required(args, "content")
        let existed = fm.fileExists(atPath: url.path)
        guard !isDirectory(url) else { throw ToolFailure("Это папка: \(relative(url))") }
        let snap = try snapshot(url)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: url, atomically: true, encoding: .utf8)
        let lines = content.components(separatedBy: "\n").count
        let verb = existed ? "Перезаписан" : "Создан"
        let change = FileChange.make(path: relative(url), before: snap.text, after: content,
                                     existedBefore: existed, existsAfter: true, backupPath: snap.backup)
        return ToolResult(output: "\(verb) файл \(relative(url)) (\(lines) строк)", isError: false, title: relative(url), changes: [change])
    }

    // MARK: - Undo support

    private var trashDir: URL { root.appendingPathComponent(".pocketcode/trash", isDirectory: true) }

    /// Captures a file's current state before it is changed: its text when it is a reasonably
    /// small text file, otherwise a copy in .pocketcode/trash so undo can bring it back.
    private func snapshot(_ url: URL) throws -> (text: String?, backup: String?) {
        guard fm.fileExists(atPath: url.path) else { return (nil, nil) }
        if !isDirectory(url), let data = try? Data(contentsOf: url), data.count <= 1_000_000,
           !data.prefix(8000).contains(0), String(data: data, encoding: .utf8) != nil {
            return (String(decoding: data, as: UTF8.self), nil)
        }
        let dest = trashDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        let copy = dest.appendingPathComponent(url.lastPathComponent)
        try fm.copyItem(at: url, to: copy)
        return (nil, relative(copy))
    }

    /// Puts a file back the way it was before `change`.
    func revert(_ change: FileChange) throws {
        let url = try resolve(change.path)
        if let from = change.movedFrom {
            let src = try resolve(from)
            guard fm.fileExists(atPath: url.path), !fm.fileExists(atPath: src.path) else { return }
            try fm.createDirectory(at: src.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: url, to: src)
            return
        }
        if let backup = change.backupPath {
            let copy = try resolve(backup)
            guard fm.fileExists(atPath: copy.path) else { throw ToolFailure("Резервная копия не найдена") }
            if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: copy, to: url)
            return
        }
        if change.existedBefore {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoding = change.textEncoding.map { String.Encoding(rawValue: $0) } ?? .utf8
            try encodeText(change.before ?? "", encoding: encoding).write(to: url, options: .atomic)
        } else if fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
    }

    /// Applies a change again after it was reverted (switching back to another version of a chat).
    /// Changes that kept only a backup of the old file can't be redone, since the new content wasn't saved.
    func reapply(_ change: FileChange) throws {
        let url = try resolve(change.path)
        if let from = change.movedFrom {
            let src = try resolve(from)
            guard fm.fileExists(atPath: src.path), !fm.fileExists(atPath: url.path) else { return }
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: src, to: url)
            return
        }
        if !change.existsAfter {
            if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
            return
        }
        guard change.backupPath == nil || change.after != nil, let after = change.after else {
            throw ToolFailure("Нельзя повторить изменение \(change.path)")
        }
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoding = change.textEncoding.map { String.Encoding(rawValue: $0) } ?? .utf8
        try encodeText(after, encoding: encoding).write(to: url, options: .atomic)
    }

    private func edit(_ args: JSONValue) throws -> ToolResult {
        let url = try resolve(try required(args, "filePath"))
        let oldString = try required(args, "oldString")
        let newString = try required(args, "newString")
        let replaceAll = args["replaceAll"]?.bool ?? false

        if oldString.isEmpty {
            if fm.fileExists(atPath: url.path) {
                throw ToolFailure("oldString пустой, а файл уже существует. Используйте write для перезаписи.")
            }
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try newString.write(to: url, atomically: true, encoding: .utf8)
            let change = FileChange.make(path: relative(url), before: nil, after: newString, existedBefore: false, existsAfter: true)
            return ToolResult(output: "Создан файл \(relative(url))", isError: false, title: relative(url), changes: [change])
        }

        let source = try readText(url)
        var text = source.text
        let original = text
        var old = oldString
        var new = newString
        var count = text.components(separatedBy: old).count - 1

        if count == 0 && text.contains("\r\n") {
            old = oldString.replacingOccurrences(of: "\n", with: "\r\n")
            new = newString.replacingOccurrences(of: "\n", with: "\r\n")
            count = text.components(separatedBy: old).count - 1
        }
        guard count > 0 else {
            throw ToolFailure("oldString не найден в \(relative(url)). Прочитайте файл и скопируйте фрагмент точно, с отступами.")
        }
        if count > 1 && !replaceAll {
            throw ToolFailure("oldString найден \(count) раз. Добавьте больше контекста или используйте replaceAll.")
        }
        if replaceAll {
            text = text.replacingOccurrences(of: old, with: new)
        } else if let range = text.range(of: old) {
            text.replaceSubrange(range, with: new)
        }
        let data = try encodeText(text, encoding: source.encoding)
        try data.write(to: url, options: .atomic)
        let suffix = replaceAll && count > 1 ? " (\(count) замен)" : ""
        var change = FileChange.make(path: relative(url), before: original, after: text, existedBefore: true, existsAfter: true)
        change.textEncoding = source.encoding == .utf8 ? nil : source.encoding.rawValue
        return ToolResult(output: "Файл \(relative(url)) изменён\(suffix)", isError: false, title: relative(url), changes: [change])
    }

    // MARK: - glob / grep

    private func allFiles(under dir: URL) -> [URL] {
        var out: [URL] = []
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let enumerator = fm.enumerator(at: dir, includingPropertiesForKeys: keys) else { return [] }
        while let next = enumerator.nextObject() {
            guard let url = next as? URL else { continue }
            if isSymlink(url) { continue }
            let name = url.lastPathComponent
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if Self.ignoredNames.contains(name) {
                if isDir { enumerator.skipDescendants() }
                continue
            }
            if !isDir { out.append(url) }
            if out.count >= 20_000 { break }
        }
        return out
    }

    static func globRegex(_ pattern: String) -> NSRegularExpression? {
        var p = pattern.trimmingCharacters(in: .whitespaces)
        if p.hasPrefix("./") { p.removeFirst(2) }
        while p.hasPrefix("/") { p.removeFirst() }
        let chars = Array(p)
        var r = p.contains("/") ? "^" : "^(?:.*/)?"
        var i = 0
        var braceDepth = 0
        while i < chars.count {
            let c = chars[i]
            switch c {
            case "*":
                if i + 1 < chars.count && chars[i + 1] == "*" {
                    if i + 2 < chars.count && chars[i + 2] == "/" {
                        r += "(?:.*/)?"
                        i += 3
                    } else {
                        r += ".*"
                        i += 2
                    }
                    continue
                }
                r += "[^/]*"
            case "?":
                r += "[^/]"
            case "{":
                braceDepth += 1
                r += "(?:"
            case "}":
                if braceDepth > 0 { braceDepth -= 1; r += ")" } else { r += "\\}" }
            case ",":
                r += braceDepth > 0 ? "|" : ","
            case ".", "+", "(", ")", "^", "$", "|", "[", "]", "\\":
                r += "\\" + String(c)
            default:
                r.append(c)
            }
            i += 1
        }
        r += "$"
        return try? NSRegularExpression(pattern: r, options: [.caseInsensitive])
    }

    private static func matches(_ regex: NSRegularExpression, _ s: String) -> Bool {
        regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    private func glob(_ args: JSONValue) throws -> ToolResult {
        let pattern = try required(args, "pattern")
        let dir = try resolve(args["path"]?.string)
        guard let regex = Self.globRegex(pattern) else { throw ToolFailure("Некорректный шаблон") }
        let base = dir.standardizedFileURL.path
        let found = allFiles(under: dir)
            .map { url -> String in
                let p = url.standardizedFileURL.path
                return p.hasPrefix(base + "/") ? String(p.dropFirst(base.count + 1)) : url.lastPathComponent
            }
            .filter { Self.matches(regex, $0) }
            .sorted()
        let prefix = relative(dir) == "." ? "" : relative(dir) + "/"
        let shown = found.prefix(300).map { prefix + $0 }
        var out = shown.isEmpty ? "Ничего не найдено" : shown.joined(separator: "\n")
        if found.count > 300 { out += "\n… и ещё \(found.count - 300)" }
        return ToolResult(output: out, isError: false, title: pattern)
    }

    private func grep(_ args: JSONValue) throws -> ToolResult {
        let pattern = try required(args, "pattern")
        let dir = try resolve(args["path"]?.string)
        let regex: NSRegularExpression
        do {
            regex = try NSRegularExpression(pattern: pattern)
        } catch {
            regex = try NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: pattern))
        }
        let include = args["include"]?.string.flatMap { Self.globRegex($0) }
        var results: [String] = []
        var total = 0
        let maxResults = 200

        for url in allFiles(under: dir) {
            let rel = relative(url)
            if let include, !Self.matches(include, rel) { continue }
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 2_000_000 else { continue }
            guard let data = try? Data(contentsOf: url), !data.prefix(4000).contains(0),
                  let text = String(data: data, encoding: .utf8) else { continue }
            for (i, line) in text.components(separatedBy: "\n").enumerated() {
                if Self.matches(regex, line) {
                    total += 1
                    if results.count < maxResults {
                        let trimmed = line.trimmingCharacters(in: .whitespaces)
                        results.append("\(rel):\(i + 1): \(trimmed.prefix(240))")
                    }
                }
            }
        }
        var out = results.isEmpty ? "Совпадений нет" : results.joined(separator: "\n")
        if total > maxResults { out += "\n… всего совпадений: \(total)" }
        return ToolResult(output: out, isError: false, title: pattern)
    }

    // MARK: - delete / move

    private func delete(_ args: JSONValue) throws -> ToolResult {
        let url = try resolve(try required(args, "path"))
        guard url.path != rootPath else { throw ToolFailure("Нельзя удалить корень проекта") }
        guard fm.fileExists(atPath: url.path) else { throw ToolFailure("Не найдено: \(relative(url))") }
        let snap = try snapshot(url)
        try fm.removeItem(at: url)
        let change = FileChange.make(path: relative(url), before: snap.text, after: nil,
                                     existedBefore: true, existsAfter: false, backupPath: snap.backup)
        return ToolResult(output: "Удалено: \(relative(url))", isError: false, title: relative(url), changes: [change])
    }

    private func move(_ args: JSONValue) throws -> ToolResult {
        let src = try resolve(try required(args, "source"))
        let dst = try resolve(try required(args, "destination"))
        guard fm.fileExists(atPath: src.path) else { throw ToolFailure("Не найдено: \(relative(src))") }
        guard !fm.fileExists(atPath: dst.path) else { throw ToolFailure("Уже существует: \(relative(dst))") }
        try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: src, to: dst)
        let change = FileChange(path: relative(dst), before: nil, after: nil, existedBefore: false, existsAfter: true,
                                added: 0, removed: 0, movedFrom: relative(src))
        return ToolResult(output: "\(relative(src)) → \(relative(dst))", isError: false, title: relative(dst), changes: [change])
    }

    // MARK: - webfetch

    /// Parses and validates a webfetch target: http(s) only, public hosts only.
    static func webTarget(_ rawURL: String?) throws -> URL {
        let raw = (rawURL ?? "").trimmingCharacters(in: .whitespaces)
        guard !raw.isEmpty, let url = URL(string: raw), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty else {
            throw ToolFailure("Некорректный URL")
        }
        guard !isPrivateHost(host) else {
            throw ToolFailure("Доступ к локальным и внутренним адресам запрещён: \(host)")
        }
        return url
    }

    /// Loopback, private, link-local and local-network names are off limits for the agent.
    static func isPrivateHost(_ rawHost: String) -> Bool {
        var host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]."))
        if let zone = host.firstIndex(of: "%") { host = String(host[..<zone]) }
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local")
            || host.hasSuffix(".internal") || host.hasSuffix(".lan") || host.hasSuffix(".home.arpa") || !host.contains(".") && !host.contains(":") {
            return true
        }
        let parts = host.split(separator: ".")
        // The resolver also reads "127.1", "0x7f.0.0.1" and "0177.0.0.1" as IP addresses. Anything that looks
        // like one but isn't four plain decimal numbers is refused rather than guessed at.
        let looksNumeric = !parts.isEmpty && parts.allSatisfy { part in
            (part.first?.isNumber ?? false) && part.allSatisfy { $0.isHexDigit || $0 == "x" }
        }
        if looksNumeric {
            let plain = parts.count == 4 && parts.allSatisfy { UInt8($0) != nil && ($0.count == 1 || !$0.hasPrefix("0")) }
            if !plain { return true }
        }
        let o = parts.compactMap { UInt8($0) }
        if parts.count == 4 && o.count == 4 {
            switch (o[0], o[1]) {
            case (0, _), (10, _), (127, _), (169, 254), (192, 168): return true
            case (172, 16...31), (100, 64...127): return true
            default: return false
            }
        }
        if host.contains(":") {
            // IPv6 literal: loopback, unspecified, unique-local (fc00::/7), link-local (fe80::/10), mapped IPv4.
            if host == "::1" || host == "::" { return true }
            if host.hasPrefix("fc") || host.hasPrefix("fd") || host.hasPrefix("fe8") || host.hasPrefix("fe9")
                || host.hasPrefix("fea") || host.hasPrefix("feb") || host.hasPrefix("::ffff:") {
                return true
            }
        }
        return false
    }

    /// Only the first 40 000 characters of a page reach the model, so no more than this is downloaded.
    private static let webfetchByteLimit = 2_000_000

    private func webfetch(_ args: JSONValue) async throws -> ToolResult {
        let raw = args["url"]?.string ?? ""
        let url = try Self.webTarget(raw)
        var req = URLRequest(url: url)
        req.timeoutInterval = 30
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) PocketCode", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await URLSession.shared.bytes(for: req, delegate: RedirectGuard())
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<400).contains(status) else { throw ToolFailure("HTTP \(status)") }
        var data = Data()
        var truncated = false
        for try await byte in bytes {
            if data.count >= Self.webfetchByteLimit {
                truncated = true
                break
            }
            data.append(byte)
        }
        var decoded = String(data: data, encoding: .utf8)
        if decoded == nil && truncated {
            // The cut may have landed in the middle of a multi-byte character.
            for drop in 1...3 where decoded == nil {
                decoded = String(data: data.dropLast(drop), encoding: .utf8)
            }
        }
        var text = decoded ?? String(data: data, encoding: .isoLatin1) ?? ""
        let contentType = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? ""
        if contentType.contains("html") || text.lowercased().contains("<html") {
            text = Self.htmlToText(text)
        }
        return ToolResult(output: String(text.prefix(40_000)), isError: false, title: url.host ?? raw)
    }

    static func htmlToText(_ html: String) -> String {
        var s = html
        let patterns: [(String, String)] = [
            ("(?is)<(script|style|noscript|svg|head)[^>]*>.*?</\\1>", " "),
            ("(?i)<br\\s*/?>", "\n"),
            ("(?i)</(p|div|h[1-6]|li|tr|section|article|pre)>", "\n"),
            ("(?s)<[^>]+>", ""),
            ("[ \\t]+", " "),
            ("\\n\\s*\\n+", "\n\n"),
        ]
        for (pattern, replacement) in patterns {
            s = s.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        let entities = ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'"]
        for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v) }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Re-checks every redirect so a public URL cannot bounce the agent into the local network.
private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let url = request.url, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !WorkspaceTools.isPrivateHost(host) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}
