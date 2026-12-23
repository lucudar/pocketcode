import SwiftUI

/// A read-only snapshot: the old side is the exact blob from the last synced commit,
/// never the branch's changing HEAD. Opening a preview cannot push, pull or modify a file.
struct GitHubDiffView: View {
    let project: Project
    let link: GitHubLink
    let change: SyncPlanner.Change
    let token: String
    @Environment(\.dismiss) private var dismiss
    @State private var lines: [DiffLine]?
    @State private var problem: String?
    @State private var retry = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(change.path).font(.body.monospaced()).textSelection(.enabled)
                Label("Коммит \(link.commit.prefix(7)) → на телефоне", systemImage: "arrow.left.arrow.right")
                    .font(.caption).foregroundStyle(Color.inkSecondary)
                if let lines {
                    let stats = DiffLine.stats(lines)
                    HStack {
                        Text("+\(stats.added)").foregroundStyle(Color.statusLive)
                        Text("−\(stats.removed)").foregroundStyle(Color.statusDanger)
                    }
                    .font(.subheadline.monospaced().weight(.semibold))
                    if stats.added == 0 && stats.removed == 0 && !lines.contains(where: { $0.text.hasPrefix("↵ ") }) {
                        Text("Текст совпадает. Изменение байтов может быть связано с кодировкой или концами строк.")
                            .font(.footnote).foregroundStyle(Color.inkSecondary)
                    }
                    DiffView(lines: GitHubDiffContent.compact(lines), maxLines: 600)
                    Text("Снимок на момент открытия. Перед отправкой обновите список, если файл менялся.")
                        .font(.footnote).foregroundStyle(Color.inkTertiary)
                } else if let problem {
                    Label(problem, systemImage: "doc.questionmark")
                        .font(.subheadline).foregroundStyle(Color.inkSecondary)
                    Button("Повторить") { retry += 1 }
                } else {
                    ProgressView("Загружаю сравнение…").frame(maxWidth: .infinity).padding(.top, 24)
                }
            }
            .padding(16)
        }
        .background(Color.codeBackground)
        .navigationTitle("Изменения файла")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Готово") { dismiss() } } }
        .task(id: retry) { await load() }
    }

    private func load() async {
        lines = nil
        problem = nil
        do {
            #if DEBUG
            if ProcessInfo.processInfo.environment["PC_SCREEN"] == "github-diff" {
                lines = DiffLine.compute(old: "<h1>Weather App</h1>\n",
                                         new: "<header class=\"top\">\n  <h1>Погода</h1>\n  <p id=\"city\">Москва</p>\n</header>\n")
                return
            }
            #endif
            let root = project.url
            let path = change.path
            try GitHubDiffContent.validatePath(path)
            // Re-read presence at open time: a stale row must not decide which side exists.
            let exists = FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path)
            let deleted = !exists
            let local = try await Task.detached(priority: .userInitiated) {
                if deleted { return Data() }
                return try GitHubDiffContent.localData(root: root, path: path)
            }.value
            var old = Data()
            if link.files[path] != nil {
                guard let sha = link.files[path]?.sha else {
                    throw TextFile.Failure("Нет исходного файла в последнем синхронизированном коммите.")
                }
                old = try await GitHubDiffContent.remoteData(link: link, sha: sha, token: token)
            }
            let before = old
            let result = try await Task.detached(priority: .userInitiated) {
                try GitHubDiffContent.lines(old: before, new: local)
            }.value
            guard !Task.isCancelled else { return }
            lines = result
        } catch {
            guard !Task.isCancelled else { return }
            problem = error.localizedDescription
        }
    }
}

