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
        return DiffLine.compute(old: try TextFile.decode(old).text, new: try TextFile.decode(new).text)
    }
}
