import Foundation

/// Downloads a GitHub repository into a local project using the REST API (no git needed).
struct GitHubImporter {
    struct Repo {
        let owner: String
        let name: String
        let branch: String?
    }

    let token: String?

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
        let (data, response) = try await URLSession.shared.data(for: request(url))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300:
            return JSONValue.parse(data) ?? .null
        case 404:
            throw LLMError(message: "Репозиторий не найден. Если он приватный — добавьте GitHub-токен в настройках.")
        case 401:
            throw LLMError(message: "GitHub-токен недействителен.")
        case 403, 429:
            throw LLMError(message: "Превышен лимит GitHub API. Добавьте токен в настройках или попробуйте позже.")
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
    ) async throws -> Int {
        var branch = repo.branch
        if branch == nil {
            let info = try await getJSON("https://api.github.com/repos/\(repo.owner)/\(repo.name)")
            branch = info["default_branch"]?.string ?? "main"
        }
        let ref = branch ?? "main"
        let tree = try await getJSON("https://api.github.com/repos/\(repo.owner)/\(repo.name)/git/trees/\(Self.encodePath(ref))?recursive=1")

        let files: [String] = (tree["tree"]?.array ?? []).compactMap { entry -> String? in
            guard entry["type"]?.string == "blob", let path = entry["path"]?.string else { return nil }
            let size = entry["size"]?.int ?? 0
            let ext = (path as NSString).pathExtension.lowercased()
            guard size < 1_500_000, !Self.binaryExtensions.contains(ext) else { return nil }
            return path
        }
        guard !files.isEmpty else { throw LLMError(message: "В репозитории нет текстовых файлов для импорта.") }
        let limited = Array(files.prefix(2000))

        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        await progress(0, limited.count)

        let owner = repo.owner, name = repo.name
        let encodedRef = Self.encodePath(ref)
        var done = 0

        try await withThrowingTaskGroup(of: Void.self) { group in
            var next = 0
            let concurrency = 8

            func download(_ path: String) async throws {
                guard let url = URL(string: "https://raw.githubusercontent.com/\(owner)/\(name)/\(encodedRef)/\(Self.encodePath(path))") else { return }
                let (data, response) = try await URLSession.shared.data(for: request(url, raw: true))
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return }
                let file = destination.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: file, options: .atomic)
            }

            while next < min(concurrency, limited.count) {
                let path = limited[next]
                group.addTask { try await download(path) }
                next += 1
            }
            while try await group.next() != nil {
                done += 1
                await progress(done, limited.count)
                if next < limited.count {
                    let path = limited[next]
                    group.addTask { try await download(path) }
                    next += 1
                }
            }
        }
        return done
    }
}
