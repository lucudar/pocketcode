import SwiftUI

/// A project's link to GitHub: see what changed, push a commit, pull new commits,
/// or connect the project to a repository (existing or new).
struct GitHubSyncView: View {
    let project: Project
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var projects: ProjectStore
    @Environment(\.accent) private var accent
    @Environment(\.openURL) private var openURL

    @State private var link: GitHubLink?
    @State private var changes: [SyncPlanner.Change] = []
    @State private var scanning = false
    @State private var scanGeneration = 0
    @State private var busy: String?
    @State private var errorText: String?
    @State private var notice: String?
    @State private var lastCommitURL: URL?

    @State private var message = ""
    @State private var toNewBranch = false
    @State private var newBranch = ""

    @State private var repoInput = ""
    @State private var branchInput = ""
    @State private var newRepoName = ""
    @State private var newRepoPrivate = true
    @State private var confirmUnlink = false
    @State private var loaded = false
    @State private var previewChange: SyncPlanner.Change?

    private var live: Project { projects.current(project) }
    private var hasToken: Bool { !settings.githubToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var sync: GitHubSync { GitHubSync(api: GitHubAPI(token: settings.githubToken), root: live.url) }

    var body: some View {
        NavyForm {
            if !hasToken {
                tokenSection
            }
            if let link {
                linkedSections(link)
            } else {
                linkSections
            }
            if let busy {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(busy).font(.subheadline).foregroundStyle(Color.inkSecondary)
                    }
                }
            }
            if let notice {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(notice, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Color.statusLive)
                            .font(.footnote)
                        if let lastCommitURL {
                            Button("Открыть коммит на GitHub") { openURL(lastCommitURL) }
                                .font(.footnote.weight(.semibold))
                        }
                    }
                }
            }
            if let errorText {
                Section {
                    Label(errorText, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.statusDanger)
                        .font(.footnote)
                }
            }
        }
        .navigationTitle("GitHub")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy != nil)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            #if DEBUG
            if ProcessInfo.processInfo.environment["PC_SCREEN"] == "github-diff" {
                link = GitHubLink(owner: "demo", repo: "weather", branch: "main", commit: "abc1234", files: [:])
                previewChange = SyncPlanner.Change(path: "index.html", kind: .modified)
                return
            }
            #endif
            newRepoName = ProjectStore.sanitize(live.name).replacingOccurrences(of: " ", with: "-")
            reload()
        }
        .refreshable { reload() }
        .sheet(item: $previewChange) { change in
            if let link {
                NavigationStack {
                    GitHubDiffView(project: live, link: link, change: change, token: settings.githubToken)
                }
            }
        }
        .confirmationDialog("Отвязать проект от GitHub?", isPresented: $confirmUnlink, titleVisibility: .visible) {
            Button("Отвязать", role: .destructive) {
                scanGeneration += 1
                scanning = false
                GitHubLink.remove(live.url)
                link = nil
                changes = []
                notice = nil
            }
        } message: {
            Text("Файлы на телефоне и на GitHub останутся как есть. Привязать проект можно снова в любой момент.")
        }
    }

    // MARK: Sections

    private var tokenSection: some View {
        Section {
            SecureField("github_pat_… или ghp_…", text: $settings.githubToken)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.body.monospaced())
        } header: {
            Text("Токен GitHub")
        } footer: {
            Text("Нужен для отправки изменений. Создайте fine-grained токен на github.com → Settings → Developer settings с доступом **Contents: Read and write** к нужным репозиториям (для создания репозиториев — **Administration: Read and write**). Токен хранится в связке ключей.")
        }
    }

    @ViewBuilder
    private func linkedSections(_ link: GitHubLink) -> some View {
        Section {
            HStack(spacing: 12) {
                IconTile(symbol: "arrow.triangle.branch", size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(link.fullName)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("ветка \(link.branch) · \(String(link.commit.prefix(7)))")
                        .font(.footnote.monospaced())
                        .foregroundStyle(Color.inkTertiary)
                }
                Spacer()
                if let url = link.webURL {
                    Button { openURL(url) } label: {
                        Image(systemName: "arrow.up.right.square")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(accent)
                    .accessibilityLabel("Открыть на GitHub")
                }
            }
            .padding(.vertical, 2)
        } footer: {
            if let synced = link.syncedAt {
                Text("Синхронизировано \(Fmt.relative(synced))")
            }
        }

        Section {
            if scanning && changes.isEmpty {
                HStack {
                    ProgressView()
                    Text("Ищу изменения…").foregroundStyle(Color.inkTertiary)
                }
            } else if changes.isEmpty {
                Text("Изменений нет: файлы совпадают с последним коммитом.")
                    .font(.subheadline)
                    .foregroundStyle(Color.inkTertiary)
            } else {
                ForEach(changes.prefix(200)) { change in
                    Button { previewChange = change } label: { changeRow(change) }
                        .buttonStyle(.plain)
                        .accessibilityHint("Открыть сравнение с последним синхронизированным коммитом")
                }
                if changes.count > 200 {
                    Text("и ещё \(changes.count - 200)")
                        .font(.footnote)
                        .foregroundStyle(Color.inkTertiary)
                }
            }
        } header: {
            HStack {
                Text("Изменения на телефоне · нажмите для diff")
                Spacer()
                if !changes.isEmpty {
                    Text("\(changes.count)").monospacedDigit()
                }
            }
        }

        if !changes.isEmpty {
            Section {
                TextField("Описание коммита", text: $message, axis: .vertical)
                    .lineLimit(1...4)
                Toggle("В новую ветку", isOn: $toNewBranch.animation(.snappy))
                if toNewBranch {
                    TextField("Название ветки", text: $newBranch)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                }
                Button(action: push) {
                    Label("Отправить \(Fmt.plural(changes.count, "изменение", "изменения", "изменений"))", systemImage: "arrow.up.circle.fill")
                        .font(.body.weight(.semibold))
                }
                .disabled(!hasToken || (toNewBranch && newBranch.trimmingCharacters(in: .whitespaces).isEmpty))
            } header: {
                Text("Коммит")
            } footer: {
                Text(toNewBranch
                     ? "Будет создана ветка от \(link.branch); после отправки проект продолжит работать с новой веткой."
                     : "Коммит попадёт в ветку \(link.branch).")
            }
        }

        Section {
            Button(action: pull) {
                Label("Получить изменения с GitHub", systemImage: "arrow.down.circle")
            }
            Button(role: .destructive) { confirmUnlink = true } label: {
                Label("Отвязать от GitHub", systemImage: "xmark.circle")
            }
        } footer: {
            Text("При получении ваши правки на телефоне сохраняются. Если файл изменён и здесь, и на GitHub, останется версия с телефона, и следующая отправка её запишет.")
        }
    }

    @ViewBuilder
    private var linkSections: some View {
        Section {
            TextField("owner/repo или ссылка", text: $repoInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            TextField("Ветка (по умолчанию основная)", text: $branchInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button(action: linkExisting) {
                Label("Привязать", systemImage: "link")
                    .font(.body.weight(.semibold))
            }
            .disabled(GitHubImporter.parse(repoInput) == nil)
        } header: {
            Text("Существующий репозиторий")
        } footer: {
            Text("Недостающие файлы скачаются с GitHub. Файлы, которые отличаются, останутся в версии с телефона и попадут в следующий коммит.")
        }

        Section {
            TextField("Название репозитория", text: $newRepoName)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Toggle("Приватный", isOn: $newRepoPrivate)
            Button(action: createRepo) {
                Label("Создать на GitHub", systemImage: "plus.circle")
                    .font(.body.weight(.semibold))
            }
            .disabled(!hasToken || newRepoName.trimmingCharacters(in: .whitespaces).isEmpty)
        } header: {
            Text("Новый репозиторий")
        } footer: {
            Text("Репозиторий создаётся в вашем аккаунте с первым коммитом (README), после чего проект можно отправить.")
        }
    }

    private func changeRow(_ change: SyncPlanner.Change) -> some View {
        let style: (icon: String, color: Color, label: String) = {
            switch change.kind {
            case .added: return ("plus.square.fill", .statusLive, "новый")
            case .modified: return ("pencil.line", .statusPending, "изменён")
            case .deleted: return ("minus.square.fill", .statusDanger, "удалён")
            }
        }()
        return HStack(spacing: 10) {
            Image(systemName: style.icon)
                .foregroundStyle(style.color)
                .frame(width: 18)
            Text(change.path)
                .font(.footnote.monospaced())
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 6)
            Text(style.label)
                .font(.caption2)
                .foregroundStyle(Color.inkTertiary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Actions

    private func reload() {
        scanGeneration += 1
        let generation = scanGeneration
        link = GitHubLink.load(live.url)
        guard let current = link else { return }
        scanning = true
        let sync = self.sync
        Task.detached(priority: .userInitiated) {
            let status = sync.status(current)
            await MainActor.run {
                guard generation == scanGeneration else { return }
                changes = status.changes
                scanning = false
            }
        }
    }

    private func run(_ title: String, _ work: @escaping () async throws -> String) {
        errorText = nil
        notice = nil
        lastCommitURL = nil
        busy = title
        Task {
            do {
                let text = try await work()
                notice = text
                Haptics.success()
            } catch {
                errorText = (error as? LLMError)?.message ?? error.localizedDescription
                Haptics.error()
            }
            busy = nil
            reload()
        }
    }

    private func progress(_ text: String) {
        busy = text
    }

    private func push() {
        guard let link else { return }
        let sync = self.sync
        let text = message
        let branch = toNewBranch ? newBranch.trimmingCharacters(in: .whitespaces) : nil
        run("Отправляю…") {
            let (updated, result) = try await sync.push(link, message: text, newBranch: branch) { progress($0) }
            self.link = updated
            message = ""
            toNewBranch = false
            newBranch = ""
            lastCommitURL = result.url
            return "Отправлено \(Fmt.plural(result.count, "изменение", "изменения", "изменений")) в \(result.branch) (\(String(result.commit.prefix(7))))."
        }
    }

    private func pull() {
        guard let link else { return }
        let sync = self.sync
        run("Получаю…") {
            let (updated, result) = try await sync.pull(link) { progress($0) }
            self.link = updated
            return Self.describe(result)
        }
    }

    private func linkExisting() {
        guard let repo = GitHubImporter.parse(repoInput) else { return }
        let sync = self.sync
        let branch = repo.branch ?? branchInput.trimmingCharacters(in: .whitespaces)
        run("Подключаюсь…") {
            let (updated, result) = try await sync.link(owner: repo.owner, repo: repo.name, branch: branch) { progress($0) }
            self.link = updated
            return "Проект привязан к \(updated.fullName). " + Self.describe(result)
        }
    }

    private func createRepo() {
        let name = newRepoName.trimmingCharacters(in: .whitespaces)
        let sync = self.sync
        let isPrivate = newRepoPrivate
        let summary = live.meta.summary
        run("Создаю репозиторий…") {
            let (updated, _) = try await sync.createRepository(name: name, isPrivate: isPrivate, description: summary) { progress($0) }
            self.link = updated
            return "Создан \(updated.fullName). Теперь отправьте файлы проекта первым коммитом."
        }
    }

    private static func describe(_ result: GitHubSync.PullResult) -> String {
        if result.upToDate { return "Всё актуально." }
        var parts: [String] = []
        if result.downloaded > 0 { parts.append("получено \(Fmt.plural(result.downloaded, "файл", "файла", "файлов"))") }
        if result.deleted > 0 { parts.append("удалено \(Fmt.plural(result.deleted, "файл", "файла", "файлов"))") }
        var text = parts.isEmpty ? "" : parts.joined(separator: ", ").capitalizedFirst + "."
        if !result.conflicts.isEmpty {
            let names = result.conflicts.prefix(3).joined(separator: ", ")
            let more = result.conflicts.count > 3 ? " и ещё \(result.conflicts.count - 3)" : ""
            text += (text.isEmpty ? "" : " ") + "Изменены и здесь, и на GitHub (оставлена версия с телефона): \(names)\(more)."
        }
        return text
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
