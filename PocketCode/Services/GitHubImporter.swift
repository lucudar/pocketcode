import Foundation

/// Downloads a GitHub repository into a local project using the REST API (no git needed).
struct GitHubImporter {
    struct Repo {
        let owner: String
        let name: String
        let branch: String?
    }

    struct Report {
        let downloaded: Int
        let overLimit: Int
        let failedDownloads: Int
        let truncated: Bool
        /// The record that push and pull need could not be saved.
        var syncRecordFailed = false

        var missing: Int { overLimit + failedDownloads }

        var notice: String? {
            guard missing > 0 || truncated || syncRecordFailed else { return nil }
            var lines = ["Скачано файлов: \(downloaded)."]
            if missing > 0 {
                lines.append("Не хватает файлов: \(truncated ? "не менее " : "")\(missing).")
            }
            if overLimit > 0 {
                lines.append("Сверх лимита 2000 файлов: \(overLimit).")
            }
            if failedDownloads > 0 {
                lines.append("Не удалось скачать (ошибка сети или ответ GitHub): \(failedDownloads).")
            }
            if truncated {
                lines.append("GitHub вернул неполный список. Точное число остальных файлов неизвестно.")
            }
            if syncRecordFailed {
                lines.append("Не удалось сохранить связь с GitHub: отправка и получение изменений не будут работать.")
            }
            return lines.joined(separator: "\n")
        }
    }

    let token: String?
    var session: URLSession = .shared

    static func parse(_ input: String) -> Repo? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://", "http://", "www.", "github.com/", "git@github.com:"] where s.lowercased().hasPrefix(prefix) {
            s = String(s.dropFirst(prefix.count))
        }
        if s.lowercased().hasPrefix("github.com/") { s = String(s.dropFirst("github.com/".count)) }
        if s.hasSuffix(".git") { s = String(s.dropLast(4)) }
        let comps = s.split(separator: "/").map(String.init)
        guard comps.count >= 2, !comps[0].isEmpty, !comps[1].isEmpty else { return nil }
        var branch: String?
        if comps.count >= 4 && comps[2] == "tree" {
            branch = comps[3...].joined(separator: "/")
        }
        return Repo(owner: comps[0], name: comps[1], branch: branch)
    }

    static let binaryExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "ico", "icns", "bmp", "tiff", "heic", "psd",
        "pdf", "zip", "gz", "tgz", "rar", "7z", "jar", "war", "aar", "apk", "ipa", "dmg",
        "so", "dylib", "dll", "exe", "bin", "o", "a", "class", "pyc",
        "mp3", "mp4", "mov", "wav", "ogg", "m4a", "avi", "webm",
        "woff", "woff2", "ttf", "otf", "eot", "sqlite", "db", "keystore", "jks",
    ]

    private func request(_ url: URL, raw: Bool = false) -> URLRequest {
        var req = URLRequest(url: url)
        req.timeoutInterval = 60
        req.setValue(raw ? "*/*" : "application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("PocketCode", forHTTPHeaderField: "User-Agent")
        if let token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return req
    }

    private func getJSON(_ urlString: String) async throws -> JSONValue {
        guard let url = URL(string: urlString) else { throw LLMError(message: "Некорректный адрес") }
        let (data, response) = try await session.data(for: request(url))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300:
            return JSONValue.parse(data) ?? .null
        case 404:
            throw LLMError(message: "Репозиторий не найден. Если он приватный — добавьте токен GitHub в Настройки → Подключения.")
        case 401:
            throw LLMError(message: "GitHub-токен недействителен.")
        case 403, 429:
            throw LLMError(message: "Превышен лимит GitHub API. Добавьте токен в Настройки → Подключения или попробуйте позже.")
        default:
            throw LLMError(message: HTTP.errorMessage(data: data, status: status))
        }
    }

    private static func encodePath(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: false)
            .map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
    }

    func importRepo(
        _ repo: Repo,
        into destination: URL,
        progress: @escaping @MainActor (Int, Int) -> Void
    ) async throws -> Report {
        var branch = repo.branch
        if branch == nil {
            let info = try await getJSON("https://api.github.com/repos/\(repo.owner)/\(repo.name)")
            branch = info["default_branch"]?.string ?? "main"
        }
        let ref = branch ?? "main"
        // Pin the import to one commit, so the files match the record used later for sync.
        let head = try await getJSON("https://api.github.com/repos/\(repo.owner)/\(repo.name)/branches/\(Self.encodePath(ref))")
        let commitSHA = head["commit"]?["sha"]?.string
        let treeRef = head["commit"]?["commit"]?["tree"]?["sha"]?.string ?? Self.encodePath(ref)
        let tree = try await getJSON("https://api.github.com/repos/\(repo.owner)/\(repo.name)/git/trees/\(treeRef)?recursive=1")

        var entries: [String: GitHubLink.Entry] = [:]
        let files: [String] = (tree["tree"]?.array ?? []).compactMap { entry -> String? in
            guard entry["type"]?.string == "blob", let path = entry["path"]?.string else { return nil }
            let size = entry["size"]?.int ?? 0
            let ext = (path as NSString).pathExtension.lowercased()
            let mode = entry["mode"]?.string ?? "100644"
            guard size < 1_500_000, !Self.binaryExtensions.contains(ext), mode != "120000" else { return nil }
            // .git and .pocketcode belong to the app: they are never taken from a repository, so project
            // settings, chats and the default prompt can't arrive with someone else's code.
            guard !GitIgnore.isAlwaysIgnored(path) else { return nil }
            if let sha = entry["sha"]?.string { entries[path] = GitHubLink.Entry(sha: sha, mode: mode) }
            return path
        }
        let truncated = tree["truncated"]?.bool == true
        guard !files.isEmpty || truncated else { throw LLMError(message: "В репозитории нет текстовых файлов для импорта.") }
        let limited = Array(files.prefix(2000))

        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        await progress(0, limited.count)

        let owner = repo.owner, name = repo.name
        let encodedRef = commitSHA ?? Self.encodePath(ref)
        let expected = entries
        var done = 0
        var downloaded: Set<String> = []

        try await withThrowingTaskGroup(of: String?.self) { group in
            var next = 0
            let concurrency = 8

            /// Returns the path when the file was written.
            func download(_ path: String) async throws -> String? {
                guard let url = URL(string: "https://raw.githubusercontent.com/\(owner)/\(name)/\(encodedRef)/\(Self.encodePath(path))") else { return nil }
                try Task.checkCancellation()
                let data: Data
                let response: URLResponse
                do {
                    (data, response) = try await session.data(for: request(url, raw: true))
                } catch {
                    try Task.checkCancellation()
                    if error is CancellationError || (error as? URLError)?.code == .cancelled { throw error }
                    return nil
                }
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
                // A damaged body must not look like the file from GitHub.
                if let sha = expected[path]?.sha, GitBlob.sha(data) != sha { return nil }
                let file = destination.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: file, options: .atomic)
                return path
            }

            while next < min(concurrency, limited.count) {
                let path = limited[next]
                group.addTask { try await download(path) }
                next += 1
            }
            while let result = try await group.next() {
                if let path = result { downloaded.insert(path) }
                done += 1
                await progress(done, limited.count)
                if next < limited.count {
                    let path = limited[next]
                    group.addTask { try await download(path) }
                    next += 1
                }
            }
        }
        var syncRecordFailed = false
        // Remember what was imported, so the project can later push to and pull from this branch.
        if let commitSHA {
            var synced: [String: GitHubLink.Entry] = [:]
            for path in downloaded {
                guard let entry = entries[path],
                      let data = try? Data(contentsOf: destination.appendingPathComponent(path)),
                      GitBlob.sha(data) == entry.sha else { continue }
                synced[path] = entry
            }
            let link = GitHubLink(owner: owner, repo: name, branch: ref, commit: commitSHA, files: synced, syncedAt: Date())
            do { try link.save(destination) } catch { syncRecordFailed = true }
        }
        return Report(downloaded: downloaded.count, overLimit: files.count - limited.count,
                      failedDownloads: limited.count - downloaded.count, truncated: truncated, syncRecordFailed: syncRecordFailed)
    }
}
