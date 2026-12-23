import Foundation

enum GitHubDiffContent {
    static let previewLimit = 200_000

    static func localData(root: URL, path: String) throws -> Data {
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
        let before = try TextFile.decode(old).text
        let after = try TextFile.decode(new).text
        return DiffLine.compute(old: before, new: after).filter {
            // DiffLine splits an empty String into one empty line; absent files have zero lines.
            !(old.isEmpty && $0.kind == .removed) && !(new.isEmpty && $0.kind == .added)
        }
    }

    /// Keep changes visible even when they occur beyond the first 600 lines of the file.
    static func compact(_ lines: [DiffLine], context: Int = 3) -> [DiffLine] {
        var kept = Set<Int>()
        for index in lines.indices where lines[index].kind != .context {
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
