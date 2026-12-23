import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum GitHubDiffContent {
    static let previewLimit = 200_000

    static func localData(root: URL, path: String) throws -> Data {
        try validatePath(path)
        let base = root.standardizedFileURL.resolvingSymlinksInPath()
        let url = base.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
        guard !path.hasPrefix("/"), url.path.hasPrefix(base.path + "/"),
              !path.split(separator: "/").contains("..") else {
            throw TextFile.Failure("Путь файла вне проекта.")
        }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= previewLimit else { throw TextFile.Failure("Файл больше 200 КБ: сравнение недоступно.") }
        return try Data(contentsOf: url)
    }

    static func lines(old: Data, new: Data) throws -> [DiffLine] {
        guard old.count <= previewLimit, new.count <= previewLimit else {
            throw TextFile.Failure("Файл больше 200 КБ: сравнение недоступно.")
        }
        for data in [old, new] {
            // Inspect the complete bounded preview, including NUL/control bytes after 8 KB.
            if data.contains(where: { $0 == 0 || ($0 < 32 && ![9, 10, 12, 13].contains($0)) || $0 == 127 }) {
                throw TextFile.Failure("Это бинарный файл, сравнение недоступно.")
            }
        }
        let before = try TextFile.decode(old).text
        let after = try TextFile.decode(new).text
        func content(_ text: String) -> String {
            if text.hasSuffix("\r\n") { return String(text.dropLast()) }
            return text.hasSuffix("\n") ? String(text.dropLast()) : text
        }
        let resultLines: [DiffLine]
        if old.isEmpty {
            resultLines = new.isEmpty ? [] : content(after).components(separatedBy: "\n").map { DiffLine(kind: .added, text: $0) }
        } else if new.isEmpty {
            resultLines = content(before).components(separatedBy: "\n").map { DiffLine(kind: .removed, text: $0) }
        } else {
            resultLines = DiffLine.compute(old: content(before), new: content(after))
        }
        var result = resultLines
        if !old.isEmpty && !new.isEmpty && (before.utf8.last == 10) != (after.utf8.last == 10) {
            result.append(DiffLine(kind: .context, text: (after.utf8.last == 10)
                                  ? "↵ Добавлен перевод строки в конце файла"
                                  : "↵ Удалён перевод строки в конце файла"))
        }
        return result
    }

    static func validatePath(_ path: String) throws {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        guard !GitHubImporter.binaryExtensions.contains(ext) else {
            throw TextFile.Failure("Бинарный формат .\(ext): сравнение недоступно.")
        }
    }

    /// Stream raw bytes rather than constructing an unbounded JSON/base64 response.
    static func remoteData(link: GitHubLink, sha: String, token: String,
                           session: URLSession = .shared) async throws -> Data {
        let path = "/repos/\(link.owner)/\(link.repo)/git/blobs/\(sha)"
        guard let url = URL(string: "https://api.github.com" + path) else {
            throw TextFile.Failure("Некорректный адрес GitHub.")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("application/vnd.github.raw+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("PocketCode", forHTTPHeaderField: "User-Agent")
        if !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (bytes, response) = try await session.bytes(for: request)
        #if canImport(Darwin)
        defer { bytes.task.cancel() }
        #endif
        guard let http = response as? HTTPURLResponse else { throw TextFile.Failure("GitHub не вернул ответ.") }
        guard http.statusCode == 200 else {
            throw TextFile.Failure(GitHubAPI.describe(status: http.statusCode, data: Data(), writing: false))
        }
        guard response.expectedContentLength <= Int64(previewLimit) else {
            throw TextFile.Failure("Файл больше 200 КБ: сравнение недоступно.")
        }
        var data = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < previewLimit else {
                throw TextFile.Failure("Файл больше 200 КБ: сравнение недоступно.")
            }
            data.append(byte)
        }
        return data
    }

    /// Keep changes visible even when they occur beyond the first 600 lines of the file.
    static func compact(_ lines: [DiffLine], context: Int = 3) -> [DiffLine] {
        var kept = Set<Int>()
        for index in lines.indices where lines[index].kind != .context || lines[index].text.hasPrefix("↵ ") {
            let lower = max(lines.startIndex, index - context)
            let upper = min(lines.endIndex - 1, index + context)
            kept.formUnion(lower...upper)
        }
        guard !kept.isEmpty else { return Array(lines.prefix(20)) }
        var result: [DiffLine] = []
        var skipped = 0
        for index in lines.indices {
            if kept.contains(index) {
                if skipped > 0 {
                    result.append(DiffLine(kind: .context, text: "⋯ \(skipped) строк без изменений"))
                    skipped = 0
                }
                result.append(lines[index])
            } else { skipped += 1 }
        }
        if skipped > 0 { result.append(DiffLine(kind: .context, text: "⋯ \(skipped) строк без изменений")) }
        return result
    }
}
