import SwiftUI

struct NewProjectSheet: View {
    let onCreated: (Project) -> Void
    @EnvironmentObject private var projects: ProjectStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent

    @State private var name = ""
    @State private var template: ProjectTemplate = .empty
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            NavyForm {
                Section {
                    HStack(spacing: 14) {
                        LetterTile(name: name.isEmpty ? "?" : name, size: 52)
                            .animation(.snappy, value: name)
                        TextField("Название проекта", text: $name)
                            .font(.title3.weight(.semibold))
                            .focused($focused)
                            .submitLabel(.done)
                            .onSubmit(create)
                    }
                    .padding(.vertical, 6)
                }

                Section("Шаблон") {
                    ForEach(ProjectTemplate.allCases) { t in
                        Button {
                            template = t
                            Haptics.selection()
                        } label: {
                            HStack(spacing: 12) {
                                IconTile(symbol: t.icon, color: template == t ? accent : .gray, size: 32)
                                Text(t.title).foregroundStyle(.primary)
                                Spacer()
                                if template == t {
                                    Image(systemName: "checkmark").foregroundStyle(accent).fontWeight(.semibold)
                                }
                            }
                        }
                    }
                }

                if let error {
                    Section { Text(error).foregroundStyle(Color.statusDanger) }
                }
            }
            .navigationTitle("Новый проект")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Создать", action: create)
                        .fontWeight(.semibold)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { focused = true }
        }
    }

    private func create() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        do {
            let project = try projects.create(name: n, template: template)
            Haptics.success()
            dismiss()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { onCreated(project) }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct GitHubImportSheet: View {
    let onImported: (Project) -> Void
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent

    @State private var input = ""
    @State private var branch = ""
    @State private var isImporting = false
    @State private var done = 0
    @State private var total = 0
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @State private var importNotice: String?
    @State private var showImportNotice = false
    @State private var importedProject: Project?

    private var repo: GitHubImporter.Repo? { GitHubImporter.parse(input) }

    var body: some View {
        NavigationStack {
            NavyForm {
                Section {
                    HStack(spacing: 12) {
                        IconTile(symbol: "arrow.down.circle", color: .indigo, size: 40)
                        TextField("owner/repo или ссылка", text: $input)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .disabled(isImporting)
                    }
                    TextField("Ветка (необязательно)", text: $branch)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .disabled(isImporting)
                } footer: {
                    if let repo {
                        let selectedBranch = repo.branch ?? (branch.isEmpty ? nil : branch)
                        let suffix = selectedBranch.map { " (ветка \($0))" } ?? ""
                        Text(LocalizedStringKey("Будет импортирован **\(repo.owner)/\(repo.name)**\(suffix)"))
                    } else {
                        Text("Например: `vercel/next.js` или `https://github.com/user/project`. Для приватных репозиториев добавьте токен в Настройки → Подключения.")
                    }
                }

                if isImporting {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(total == 0 ? "Получаю список файлов…" : "Скачиваю файлы")
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                if total > 0 {
                                    Text("\(done) / \(total)")
                                        .font(.subheadline.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            if total > 0 {
                                ProgressView(value: Double(done), total: Double(max(total, 1)))
                            } else {
                                ProgressView().frame(maxWidth: .infinity)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Color.statusDanger)
                            .font(.footnote)
                    }
                }
            }
            .navigationTitle("Импорт с GitHub")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") {
                        task?.cancel()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Импорт", action: start)
                        .fontWeight(.semibold)
                        .disabled(repo == nil || isImporting || importedProject != nil)
                }
            }
            .interactiveDismissDisabled(isImporting || importedProject != nil)
            .alert("Проект импортирован не полностью", isPresented: $showImportNotice) {
                Button("Открыть проект") {
                    if let project = importedProject { finishImport(project) }
                }
            } message: {
                Text(importNotice ?? "")
            }
        }
    }

    private func start() {
        guard let parsed = repo else { return }
        let b = branch.trimmingCharacters(in: .whitespaces)
        let target = GitHubImporter.Repo(owner: parsed.owner, name: parsed.name, branch: parsed.branch ?? (b.isEmpty ? nil : b))
        let destination = projects.uniqueURL(for: parsed.name)
        let importer = GitHubImporter(token: settings.githubToken)
        error = nil
        isImporting = true
        done = 0
        total = 0

        task = Task {
            do {
                let report = try await importer.importRepo(target, into: destination) { d, t in
                    done = d
                    total = t
                }
                // Cancelled after the last download: clean up below instead of opening the project.
                try Task.checkCancellation()
                projects.reload()
                Haptics.success()
                let project = projects.project(named: destination.lastPathComponent)
                    ?? Project(name: destination.lastPathComponent, url: destination, sessionCount: 0, modified: Date())
                if let notice = report.notice {
                    // Keep the sheet alive until the notice is acknowledged; dismissing it here
                    // would also dismiss its alert before the user could read it.
                    importedProject = project
                    importNotice = notice
                    showImportNotice = true
                } else {
                    finishImport(project)
                }
            } catch {
                try? FileManager.default.removeItem(at: destination)
                if !Task.isCancelled {
                    self.error = (error as? LLMError)?.message ?? error.localizedDescription
                    Haptics.error()
                }
            }
            isImporting = false
        }
    }

    private func finishImport(_ project: Project) {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { onImported(project) }
    }

}
