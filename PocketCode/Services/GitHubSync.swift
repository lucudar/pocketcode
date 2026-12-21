import Foundation
import CryptoKit

// Two-way sync between a local project and a GitHub branch over the REST API.
// There is no git on iOS, so the app keeps its own small record of what the files looked like at the
// last synced commit (`.pocketcode/github.json`) and works out local and remote changes from it.

/// Link between a local project and a GitHub branch.
struct GitHubLink: Codable, Equatable {
    struct Entry: Codable, Equatable {
        var sha: String
        var mode: String
    }

    var owner: String
    var repo: String
    var branch: String
    /// Commit the local files were last synced with.
    var commit: String
    /// Files as of `commit`, path → blob. Only files that also exist locally are tracked, so files
    /// skipped on import (binaries, very large files) are never deleted on GitHub by a push.
    var files: [String: Entry]
    var syncedAt: Date?

    var fullName: String { "\(owner)/\(repo)" }
    var webURL: URL? { URL(string: "https://github.com/\(owner)/\(repo)/tree/\(branch)") }
    var baseShas: [String: String] { files.mapValues(\.sha) }

    static func url(_ project: URL) -> URL {
        project.appendingPathComponent(".pocketcode/github.json")
    }

    static func load(_ project: URL) -> GitHubLink? {
        guard let data = try? Data(contentsOf: url(project)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(GitHubLink.self, from: data)
    }

    func save(_ project: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let target = Self.url(project)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(self).write(to: target, options: .atomic)
    }

    static func remove(_ project: URL) {
        try? FileManager.default.removeItem(at: url(project))
    }
}

/// Git object ids, computed exactly as git does, so local files can be compared with GitHub without downloading.
enum GitBlob {
    static func sha(_ data: Data) -> String {
        var hasher = Insecure.SHA1()
        hasher.update(data: Data("blob \(data.count)\0".utf8))
        hasher.update(data: data)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// `.gitignore` rules: globs with `*`, `**`, `?`, `[…]`, negation, directory-only and anchored patterns,
/// including `.gitignore` files in subfolders.
struct GitIgnore {
    private struct Rule {
        let base: String
        let regex: NSRegularExpression
        let negated: Bool
        let dirOnly: Bool
        let anchored: Bool
    }

    private var rules: [Rule] = []

    /// Never synced, whatever `.gitignore` says.
    static let alwaysIgnored: Set<String> = [".git", ".pocketcode", ".DS_Store"]

    /// Whether any part of `path` is one of the names that are never synced.
    static func isAlwaysIgnored(_ path: String) -> Bool {
        path.split(separator: "/").contains { alwaysIgnored.contains(String($0)) }
    }

    init() {}

    init(_ text: String, base: String = "") {
        add(text, base: base)
    }

    var isEmpty: Bool { rules.isEmpty }

    /// Adds the rules of a `.gitignore` found in `base` (a folder relative to the root, "" for the root).
    mutating func add(_ text: String, base: String = "") {
        for raw in text.components(separatedBy: .newlines) {
            var line = raw
            while line.hasSuffix(" ") && !line.hasSuffix("\\ ") { line.removeLast() }
            if line.isEmpty || line.hasPrefix("#") { continue }
            var negated = false
            if line.hasPrefix("!") {
                negated = true
                line.removeFirst()
            }
            if line.hasPrefix("\\") { line.removeFirst() }
            var dirOnly = false
            while line.hasSuffix("/") {
                dirOnly = true
                line.removeLast()
            }
            // A slash anywhere but at the end anchors the pattern to the .gitignore's folder.
            var anchored = line.contains("/")
            if line.hasPrefix("/") { line.removeFirst() }
            if line.hasPrefix("**/") {
                let rest = String(line.dropFirst(3))
                if !rest.contains("/") {
                    line = rest
                    anchored = false
                }
            }
            guard !line.isEmpty, let regex = Self.regex(line) else { continue }
            rules.append(Rule(base: base, regex: regex, negated: negated, dirOnly: dirOnly, anchored: anchored))
        }
    }

    /// Whether `path` (relative to the root, "/"-separated) is ignored. A file inside an ignored folder is ignored too.
    func isIgnored(_ path: String, isDirectory: Bool) -> Bool {
        let parts = path.split(separator: "/").map(String.init)
        if parts.contains(where: { Self.alwaysIgnored.contains($0) }) { return true }
        if rules.isEmpty { return false }
        for i in parts.indices.dropLast() {
            if matches(parts[0...i].joined(separator: "/"), isDirectory: true) { return true }
        }
        return matches(path, isDirectory: isDirectory)
    }

    private func matches(_ path: String, isDirectory: Bool) -> Bool {
        var ignored = false
        for rule in rules {
            if rule.dirOnly && !isDirectory { continue }
            var relative = path
            if !rule.base.isEmpty {
                guard path.hasPrefix(rule.base + "/") else { continue }
                relative = String(path.dropFirst(rule.base.count + 1))
            }
            let target = rule.anchored ? relative : (relative.split(separator: "/").last.map(String.init) ?? relative)
            let range = NSRange(target.startIndex..., in: target)
            if rule.regex.firstMatch(in: target, range: range) != nil {
                ignored = !rule.negated
            }
        }
        return ignored
    }

    static func regex(_ glob: String) -> NSRegularExpression? {
        var out = "^"
        let chars = Array(glob)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            switch c {
            case "*":
                if i + 1 < chars.count && chars[i + 1] == "*" {
                    let atStart = i == 0 || chars[i - 1] == "/"
                    let followedBySlash = i + 2 < chars.count && chars[i + 2] == "/"
                    if atStart && followedBySlash {
                        out += "(?:.*/)?"
                        i += 3
                        continue
                    }
                    out += ".*"
                    i += 2
                    continue
                }
                out += "[^/]*"
            case "?":
                out += "[^/]"
            case "[":
                if let close = chars[(i + 1)...].firstIndex(of: "]"), close > i + 1 {
                    var cls = String(chars[(i + 1)..<close])
                    if cls.hasPrefix("!") { cls = "^" + cls.dropFirst() }
                    out += "[" + cls.replacingOccurrences(of: "\\", with: "\\\\") + "]"
                    i = close + 1
                    continue
                }
                out += "\\["
            case "\\":
                if i + 1 < chars.count {
                    out += NSRegularExpression.escapedPattern(for: String(chars[i + 1]))
                    i += 2
                    continue
                }
            default:
                out += NSRegularExpression.escapedPattern(for: String(c))
            }
            i += 1
        }
        out += "$"
        return try? NSRegularExpression(pattern: out)
    }
}

/// Pure decisions about what changed where, kept apart from networking so they can be unit-tested.
enum SyncPlanner {
    enum Kind: String { case added, modified, deleted }

    struct Change: Hashable, Identifiable {
        let path: String
        let kind: Kind
        var id: String { path }
    }

    /// Local changes since the last sync. `base` and `local` map paths to blob shas.
    static func localChanges(base: [String: String], local: [String: String]) -> [Change] {
        var out: [Change] = []
        for (path, sha) in local where base[path] != sha {
            out.append(Change(path: path, kind: base[path] == nil ? .added : .modified))
        }
        for path in base.keys where local[path] == nil {
            out.append(Change(path: path, kind: .deleted))
        }
        return out.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    struct PullPlan: Equatable {
        /// Remote files to write locally.
        var download: [String] = []
        /// Local files to remove because they were deleted on GitHub.
        var delete: [String] = []
        /// Changed on both sides; the local version is kept and will win on the next push.
        var conflicts: [String] = []
        /// The new record of synced files (path → sha), before downloads are written.
        var base: [String: String] = [:]
    }

    /// Three-way merge of file states. `skip` says which remote files are not downloaded (binaries, huge files)
    /// when the phone has never had them. `occupied` says that the phone has a file at that path which is
    /// not synced (ignored by `.gitignore`), so a new remote file must not replace it.
    static func pull(base: [String: String], local: [String: String], remote: [String: String],
                     skip: (String) -> Bool = { _ in false },
                     occupied: (String) -> Bool = { _ in false }) -> PullPlan {
        var plan = PullPlan()
        let paths = Set(base.keys).union(local.keys).union(remote.keys)
        for path in paths.sorted() {
            let b = base[path], l = local[path], r = remote[path]
            if l == r {
                if let r { plan.base[path] = r }
            } else if l == b {
                // Untouched on the phone: take GitHub's version.
                if let r {
                    if b == nil && (skip(path) || occupied(path)) { continue }
                    plan.download.append(path)
                    plan.base[path] = r
                } else {
                    plan.delete.append(path)
                }
            } else if r == b {
                // Changed only on the phone: keep it for the next push.
                if let b { plan.base[path] = b }
            } else if l == nil, let r {
                // Deleted on the phone but changed on GitHub: restore GitHub's version rather than lose it.
                plan.download.append(path)
                plan.base[path] = r
            } else if r == nil {
                // Deleted on GitHub but changed on the phone: keep it; the next push adds it back.
                continue
            } else if let r {
                plan.conflicts.append(path)
                plan.base[path] = r
            }
        }
        return plan
    }
}

/// Minimal GitHub REST client.
struct GitHubAPI {
    let token: String?

    func json(_ method: String = "GET", _ path: String, body: [String: Any]? = nil) async throws -> JSONValue {
        guard let url = URL(string: "https://api.github.com" + path) else {
            throw LLMError(message: "Некорректный адрес GitHub API")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 60
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        req.setValue("PocketCode", forHTTPHeaderField: "User-Agent")
        if let token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw LLMError(message: Self.describe(status: status, data: data, writing: method != "GET"))
        }
        return JSONValue.parse(data) ?? .null
    }

    static func describe(status: Int, data: Data, writing: Bool) -> String {
        let message = JSONValue.parse(data)?["message"]?.string ?? String(data: data, encoding: .utf8) ?? ""
        switch status {
        case 401:
            return "GitHub-токен недействителен или истёк."
        case 403 where message.lowercased().contains("rate limit"):
            return "Превышен лимит GitHub API. Попробуйте позже."
        case 403:
            return writing
                ? "Нет прав на запись. Токену нужен доступ Contents: Read and write к этому репозиторию."
                : "Доступ запрещён: \(message)"
        case 404:
            return writing
                ? "Репозиторий или ветка не найдены, либо у токена нет доступа на запись."
                : "Не найдено. Если репозиторий приватный, проверьте токен."
        case 409:
            return "Репозиторий пуст. Создайте первый коммит на GitHub или создайте репозиторий из приложения."
        case 422:
            return "GitHub отклонил запрос: \(message)"
        default:
            return "GitHub API, HTTP \(status): \(String(message.prefix(300)))"
        }
    }

    static func encodePath(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: false)
            .map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
    }
}

/// The operations behind the GitHub screen of a project.
struct GitHubSync {
    let api: GitHubAPI
    let root: URL

    /// Same limits as the importer: binaries and files over 1.5 MB are not downloaded unless the phone already has them.
    static let maxDownloadSize = 1_500_000

    struct Remote {
        let commit: String
        let tree: String
        let files: [String: GitHubLink.Entry]
        let sizes: [String: Int]
    }

    struct Status {
        var changes: [SyncPlanner.Change]
        /// Local blob shas of every synced file.
        var local: [String: String]
    }

    struct PullResult {
        var downloaded = 0
        var deleted = 0
        var conflicts: [String] = []
        var upToDate: Bool { downloaded == 0 && deleted == 0 && conflicts.isEmpty }
    }

    struct PushResult {
        let commit: String
        let branch: String
        let count: Int
        let url: URL?
    }

    // MARK: Remote state

    func remote(owner: String, repo: String, branch: String) async throws -> Remote {
        let info = try await api.json("GET", "/repos/\(owner)/\(repo)/branches/\(GitHubAPI.encodePath(branch))")
        guard let commit = info["commit"]?["sha"]?.string,
              let tree = info["commit"]?["commit"]?["tree"]?["sha"]?.string else {
            throw LLMError(message: "Не удалось прочитать ветку \(branch)")
        }
        let listing = try await api.json("GET", "/repos/\(owner)/\(repo)/git/trees/\(tree)?recursive=1")
        if listing["truncated"]?.bool == true {
            throw LLMError(message: "Репозиторий слишком большой для синхронизации с телефона.")
        }
        var files: [String: GitHubLink.Entry] = [:]
        var sizes: [String: Int] = [:]
        for entry in listing["tree"]?.array ?? [] {
            // Symlinks (120000) and submodules aren't represented on the phone.
            guard entry["type"]?.string == "blob", let path = entry["path"]?.string, let sha = entry["sha"]?.string else { continue }
            let mode = entry["mode"]?.string ?? "100644"
            guard mode != "120000" else { continue }
            // .git and .pocketcode belong to the phone: a copy committed to the repository is never
            // downloaded over them, tracked or deleted by a push.
            guard !GitIgnore.isAlwaysIgnored(path) else { continue }
            files[path] = GitHubLink.Entry(sha: sha, mode: mode)
            sizes[path] = entry["size"]?.int ?? 0
        }
        return Remote(commit: commit, tree: tree, files: files, sizes: sizes)
    }

    func skipsDownload(_ path: String, size: Int) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        return size >= Self.maxDownloadSize || GitHubImporter.binaryExtensions.contains(ext)
    }

    // MARK: Local state

    /// Blob shas of the files that take part in sync: everything not ignored, plus anything already tracked.
    static func localFiles(root: URL, tracked: Set<String>) -> [String: String] {
        let fm = FileManager.default
        var out: [String: String] = [:]
        var ignore = GitIgnore()

        func walk(_ dir: URL, relative: String) {
            let gitignore = dir.appendingPathComponent(".gitignore")
            if let text = try? String(contentsOf: gitignore, encoding: .utf8) {
                ignore.add(text, base: relative)
            }
            let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])) ?? []
            for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let name = item.lastPathComponent
                let path = relative.isEmpty ? name : relative + "/" + name
                let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if values?.isSymbolicLink == true { continue }
                let isDir = values?.isDirectory == true
                if GitIgnore.alwaysIgnored.contains(name) { continue }
                if isDir {
                    if ignore.isIgnored(path, isDirectory: true) && !tracked.contains(where: { $0.hasPrefix(path + "/") }) { continue }
                    walk(item, relative: path)
                } else {
                    if ignore.isIgnored(path, isDirectory: false) && !tracked.contains(path) { continue }
                    if let data = try? Data(contentsOf: item) { out[path] = GitBlob.sha(data) }
                }
            }
        }
        walk(root.standardizedFileURL, relative: "")
        return out
    }

    func status(_ link: GitHubLink) -> Status {
        let local = Self.localFiles(root: root, tracked: Set(link.files.keys))
        return Status(changes: SyncPlanner.localChanges(base: link.baseShas, local: local), local: local)
    }

    /// Resolves a repository path inside the project, refusing anything that would land outside it.
    private func fileURL(_ path: String) throws -> URL {
        let parts = path.split(separator: "/")
        guard !path.hasPrefix("/"), !parts.isEmpty, !parts.contains(where: { $0 == ".." || $0 == "." }) else {
            throw LLMError(message: "Недопустимый путь в репозитории: \(path)")
        }
        return root.appendingPathComponent(path)
    }

    // MARK: Pull

    /// Brings GitHub's changes to the phone. Local edits are kept; files changed on both sides are reported.
    func pull(_ link: GitHubLink, progress: @escaping @MainActor (String) -> Void = { _ in }) async throws -> (GitHubLink, PullResult) {
        await progress("Проверяю GitHub…")
        let remote = try await self.remote(owner: link.owner, repo: link.repo, branch: link.branch)
        let local = Self.localFiles(root: root, tracked: Set(link.files.keys))
        let fm = FileManager.default
        let plan = SyncPlanner.pull(
            base: link.baseShas,
            local: local,
            remote: remote.files.mapValues(\.sha),
            skip: { skipsDownload($0, size: remote.sizes[$0] ?? 0) },
            occupied: { path in
                guard let url = try? fileURL(path) else { return false }
                return fm.fileExists(atPath: url.path)
            }
        )

        // Deletions go first, so a file that became a folder on GitHub (or the reverse) can be written.
        for path in plan.delete {
            let url = try fileURL(path)
            try? fm.removeItem(at: url)
            pruneEmptyFolders(from: url.deletingLastPathComponent())
        }

        let downloads: [(path: String, sha: String)] = plan.download.compactMap { path in
            remote.files[path].map { (path, $0.sha) }
        }
        var done = 0
        try await withThrowingTaskGroup(of: Void.self) { group in
            var next = 0
            while next < min(6, downloads.count) {
                let item = downloads[next]
                group.addTask { try await self.download(link, path: item.path, sha: item.sha) }
                next += 1
            }
            while try await group.next() != nil {
                done += 1
                await progress("Скачиваю файлы: \(done) из \(downloads.count)")
                if next < downloads.count {
                    let item = downloads[next]
                    group.addTask { try await self.download(link, path: item.path, sha: item.sha) }
                    next += 1
                }
            }
        }

        var updated = link
        updated.commit = remote.commit
        updated.files = plan.base.reduce(into: [String: GitHubLink.Entry]()) { out, item in
            out[item.key] = GitHubLink.Entry(sha: item.value, mode: remote.files[item.key]?.mode ?? link.files[item.key]?.mode ?? "100644")
        }
        updated.syncedAt = Date()
        try updated.save(root)
        return (updated, PullResult(downloaded: plan.download.count, deleted: plan.delete.count, conflicts: plan.conflicts))
    }

    private func download(_ link: GitHubLink, path: String, sha: String) async throws {
        let blob = try await api.json("GET", "/repos/\(link.owner)/\(link.repo)/git/blobs/\(sha)")
        guard let encoded = blob["content"]?.string,
              let data = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters) else {
            throw LLMError(message: "Не удалось скачать \(path)")
        }
        let url = try fileURL(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    private func pruneEmptyFolders(from dir: URL) {
        let fm = FileManager.default
        var current = dir.standardizedFileURL
        let rootPath = root.standardizedFileURL.path
        while current.path.count > rootPath.count, current.path.hasPrefix(rootPath + "/") {
            guard let items = try? fm.contentsOfDirectory(atPath: current.path), items.isEmpty else { return }
            try? fm.removeItem(at: current)
            current = current.deletingLastPathComponent().standardizedFileURL
        }
    }

    // MARK: Push

    /// Commits the local changes on top of the synced commit and moves the branch (or creates `newBranch`).
    func push(_ link: GitHubLink, message: String, newBranch: String? = nil,
              progress: @escaping @MainActor (String) -> Void = { _ in }) async throws -> (GitHubLink, PushResult) {
        await progress("Проверяю GitHub…")
        let remote = try await self.remote(owner: link.owner, repo: link.repo, branch: link.branch)
        if remote.commit != link.commit {
            throw LLMError(message: "На GitHub в ветке \(link.branch) есть новые коммиты. Сначала получите изменения, потом отправляйте.")
        }
        let state = status(link)
        guard !state.changes.isEmpty else { throw LLMError(message: "Нет изменений для отправки.") }

        let uploads = state.changes.filter { $0.kind != .deleted }.map(\.path)
        var blobs: [String: String] = [:]
        var done = 0
        try await withThrowingTaskGroup(of: (String, String).self) { group in
            var next = 0
            while next < min(6, uploads.count) {
                let path = uploads[next]
                group.addTask { (path, try await self.upload(link, path: path)) }
                next += 1
            }
            while let result = try await group.next() {
                blobs[result.0] = result.1
                done += 1
                await progress("Загружаю файлы: \(done) из \(uploads.count)")
                if next < uploads.count {
                    let path = uploads[next]
                    group.addTask { (path, try await self.upload(link, path: path)) }
                    next += 1
                }
            }
        }

        await progress("Создаю коммит…")
        var entries: [[String: Any]] = []
        for change in state.changes {
            let mode = link.files[change.path]?.mode ?? "100644"
            if change.kind == .deleted {
                entries.append(["path": change.path, "mode": mode, "type": "blob", "sha": NSNull()])
            } else if let sha = blobs[change.path] {
                entries.append(["path": change.path, "mode": mode, "type": "blob", "sha": sha])
            }
        }
        let tree = try await api.json("POST", "/repos/\(link.owner)/\(link.repo)/git/trees",
                                      body: ["base_tree": remote.tree, "tree": entries])
        guard let treeSHA = tree["sha"]?.string else { throw LLMError(message: "GitHub не вернул дерево файлов") }

        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let commit = try await api.json("POST", "/repos/\(link.owner)/\(link.repo)/git/commits", body: [
            "message": text.isEmpty ? "Изменения из PocketCode" : text,
            "tree": treeSHA,
            "parents": [remote.commit],
        ])
        guard let commitSHA = commit["sha"]?.string else { throw LLMError(message: "GitHub не вернул коммит") }

        let target = newBranch?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? link.branch
        if target == link.branch {
            _ = try await api.json("PATCH", "/repos/\(link.owner)/\(link.repo)/git/refs/heads/\(GitHubAPI.encodePath(target))",
                                   body: ["sha": commitSHA, "force": false])
        } else {
            _ = try await api.json("POST", "/repos/\(link.owner)/\(link.repo)/git/refs",
                                   body: ["ref": "refs/heads/\(target)", "sha": commitSHA])
        }

        var updated = link
        updated.branch = target
        updated.commit = commitSHA
        for change in state.changes {
            switch change.kind {
            case .deleted:
                updated.files[change.path] = nil
            case .added, .modified:
                if let sha = blobs[change.path] {
                    updated.files[change.path] = GitHubLink.Entry(sha: sha, mode: link.files[change.path]?.mode ?? "100644")
                }
            }
        }
        updated.syncedAt = Date()
        try updated.save(root)
        let url = URL(string: "https://github.com/\(link.owner)/\(link.repo)/commit/\(commitSHA)")
        return (updated, PushResult(commit: commitSHA, branch: target, count: state.changes.count, url: url))
    }

    private func upload(_ link: GitHubLink, path: String) async throws -> String {
        let data = try Data(contentsOf: try fileURL(path))
        let blob = try await api.json("POST", "/repos/\(link.owner)/\(link.repo)/git/blobs",
                                      body: ["content": data.base64EncodedString(), "encoding": "base64"])
        guard let sha = blob["sha"]?.string else { throw LLMError(message: "Не удалось загрузить \(path)") }
        return sha
    }

    // MARK: Linking

    /// Connects the project to an existing repository and pulls whatever the phone doesn't have yet.
    /// Files that differ on both sides keep the phone's version, which the next push sends.
    func link(owner: String, repo: String, branch: String?,
              progress: @escaping @MainActor (String) -> Void = { _ in }) async throws -> (GitHubLink, PullResult) {
        await progress("Подключаюсь к \(owner)/\(repo)…")
        let info = try await api.json("GET", "/repos/\(owner)/\(repo)")
        let realOwner = info["owner"]?["login"]?.string ?? owner
        let realName = info["name"]?.string ?? repo
        let chosen = branch?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? info["default_branch"]?.string ?? "main"
        let remote = try await self.remote(owner: realOwner, repo: realName, branch: chosen)
        let fresh = GitHubLink(owner: realOwner, repo: realName, branch: chosen, commit: remote.commit, files: [:], syncedAt: nil)
        return try await pull(fresh, progress: progress)
    }

    /// Creates a new repository for the project (with an initial commit, so it can be pushed to right away) and links it.
    func createRepository(name: String, isPrivate: Bool, description: String,
                          progress: @escaping @MainActor (String) -> Void = { _ in }) async throws -> (GitHubLink, PullResult) {
        await progress("Создаю репозиторий…")
        var body: [String: Any] = ["name": name, "private": isPrivate, "auto_init": true]
        if !description.isEmpty { body["description"] = description }
        let created = try await api.json("POST", "/user/repos", body: body)
        guard let owner = created["owner"]?["login"]?.string, let repo = created["name"]?.string else {
            throw LLMError(message: "GitHub не вернул созданный репозиторий")
        }
        let branch = created["default_branch"]?.string ?? "main"
        // The initial commit can take a moment to appear.
        var lastError: Error?
        for attempt in 0..<5 {
            do {
                return try await link(owner: owner, repo: repo, branch: branch, progress: progress)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
                // No point in waiting after the last attempt.
                if attempt < 4 {
                    try await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_000_000_000)
                }
            }
        }
        throw lastError ?? LLMError(message: "Не удалось подключить созданный репозиторий")
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
