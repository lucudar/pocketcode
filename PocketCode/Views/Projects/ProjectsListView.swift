import SwiftUI
import UniformTypeIdentifiers

private enum ProjectsSheet: String, Identifiable {
    case newProject, github
    var id: String { rawValue }
}

struct ProjectsListView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var shell: Shell

    @State private var sheet: ProjectsSheet?
    @State private var showImporter = false
    @State private var query = ""
    @State private var projectToDelete: Project?
    @State private var projectToRename: Project?
    @State private var renameText = ""
    @State private var alertMessage: String?
    @State private var headerVisible = true

    private var filtered: [Project] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return projects.projects }
        return projects.projects.filter { $0.name.lowercased().contains(q) || $0.meta.summary.lowercased().contains(q) }
    }

    private var pinned: [Project] { filtered.filter(\.meta.pinned) }
    private var others: [Project] { filtered.filter { !$0.meta.pinned } }

    var body: some View {
        NavyList {
            if projects.projects.isEmpty {
                Section {
                    VStack(spacing: 14) {
                        Image(systemName: "folder")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(.secondary)
                        Text("Проекты")
                            .displayTitle(34)
                        Text("Проект — это папка с кодом, с которой работает агент. Создайте новую, скачайте репозиторий с GitHub или откройте папку из Файлов.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Menu {
                            newMenuItems
                        } label: {
                            Label("Создать проект", systemImage: "plus")
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, 18)
                                .padding(.vertical, 10)
                                .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.control))
                                .overlay(RoundedRectangle(cornerRadius: Radius.control).stroke(Color.hairline, lineWidth: 1))
                        }
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                }
                .listRowBackground(Color.clear)
            } else {
                Section {
                    Text("Проекты")
                        .displayTitle(40)
                        .foregroundStyle(Color.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onAppear { headerVisible = true }
                        .onDisappear { headerVisible = false }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                if !pinned.isEmpty {
                    Section("Закреплённые") {
                        ForEach(pinned) { project in row(project) }
                    }
                }
                Section {
                    ForEach(others) { project in row(project) }
                } header: {
                    if !pinned.isEmpty { Text("Все проекты") }
                } footer: {
                    if !query.isEmpty && filtered.isEmpty {
                        Text("Ничего не найдено")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        // Убираем пустой отступ первой секции, чтобы заголовок стоял сразу под кнопками бара.
        .contentMargins(.top, projects.projects.isEmpty ? nil : 0, for: .scrollContent)
        .warmBackground()
        // Пустой экран сам показывает крупный заголовок, поэтому в баре его не дублируем.
        .headerTitle("Проекты", headerVisible: projects.projects.isEmpty || headerVisible)
        .navBarBackground()
        .searchable(text: $query, prompt: "Поиск проектов")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Сортировка", selection: $projects.sort) {
                        ForEach(ProjectSort.allCases) { sort in
                            Label(sort.title, systemImage: sort.icon).tag(sort)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    newMenuItems
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .refreshable { projects.reload() }
        .onAppear { projects.reload() }
        .sheet(item: $sheet) { sheet in
            Group {
                switch sheet {
                case .newProject:
                    NewProjectSheet { project in router.push(.project(project)) }
                case .github:
                    GitHubImportSheet { project in router.push(.project(project)) }
                }
            }
            .environmentObject(settings)
            .environmentObject(projects)
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                do {
                    let project = try projects.importFolder(url)
                    Haptics.success()
                    router.push(.project(project))
                } catch {
                    alertMessage = "Не удалось импортировать: \(error.localizedDescription)"
                }
            case .failure(let error):
                alertMessage = error.localizedDescription
            }
        }
        .confirmationDialog(
            "Удалить проект «\(projectToDelete?.name ?? "")»?",
            isPresented: Binding(get: { projectToDelete != nil }, set: { if !$0 { projectToDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Удалить проект и чаты", role: .destructive) {
                if let p = projectToDelete {
                    ProjectActions.delete(p, projects: projects, shell: shell, router: router, navigate: false)
                }
                projectToDelete = nil
            }
        } message: {
            Text("Файлы проекта будут удалены с устройства. Это нельзя отменить.")
        }
        .alert("Переименовать проект", isPresented: Binding(get: { projectToRename != nil }, set: { if !$0 { projectToRename = nil } })) {
            TextField("Название", text: $renameText)
            Button("Сохранить") {
                if let p = projectToRename {
                    do {
                        try ProjectActions.rename(p, to: renameText, projects: projects, shell: shell, router: router)
                    } catch {
                        alertMessage = error.localizedDescription
                    }
                }
                projectToRename = nil
            }
            Button("Отмена", role: .cancel) { projectToRename = nil }
        }
        .alert("Ошибка", isPresented: Binding(get: { alertMessage != nil }, set: { if !$0 { alertMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
    }

    private func row(_ project: Project) -> some View {
        NavigationLink(value: Route.project(project)) {
            ProjectRow(project: project)
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { projectToDelete = project } label: {
                Label("Удалить", systemImage: "trash")
            }
            Button {
                renameText = project.name
                projectToRename = project
            } label: {
                Label("Переименовать", systemImage: "pencil")
            }
            .tint(.gray)
        }
        .swipeActions(edge: .leading) {
            Button { projects.togglePin(project) } label: {
                Label(project.meta.pinned ? "Открепить" : "Закрепить", systemImage: project.meta.pinned ? "pin.slash" : "pin")
            }
            .tint(.orange)
        }
        .contextMenu {
            Button { shell.newChat(in: project) } label: { Label("Новый чат", systemImage: "square.and.pencil") }
            Button { projects.togglePin(project) } label: {
                Label(project.meta.pinned ? "Открепить" : "Закрепить", systemImage: project.meta.pinned ? "pin.slash" : "pin")
            }
            Button { router.push(.projectSettings(project)) } label: { Label("Настройки", systemImage: "slider.horizontal.3") }
            Button {
                renameText = project.name
                projectToRename = project
            } label: { Label("Переименовать", systemImage: "pencil") }
            Button {
                do {
                    let copy = try projects.duplicate(project)
                    router.push(.project(copy))
                } catch {
                    alertMessage = error.localizedDescription
                }
            } label: { Label("Дублировать", systemImage: "plus.square.on.square") }
            Button(role: .destructive) { projectToDelete = project } label: {
                Label("Удалить", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private var newMenuItems: some View {
        Button { sheet = .newProject } label: {
            Label("Новый проект", systemImage: "folder.badge.plus")
        }
        Button { sheet = .github } label: {
            Label("Импорт с GitHub", systemImage: "arrow.down.circle")
        }
        Button { showImporter = true } label: {
            Label("Открыть из Файлов", systemImage: "folder")
        }
    }
}

struct ProjectRow: View {
    let project: Project

    var body: some View {
        HStack(spacing: 12) {
            ProjectTile(project: project, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(project.name)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color.ink)
                        .lineLimit(1)
                    if project.meta.pinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(Color.inkTertiary)
                    }
                }
                if !project.meta.summary.isEmpty {
                    Text(project.meta.summary)
                        .font(.footnote)
                        .foregroundStyle(Color.inkSecondary)
                        .lineLimit(1)
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(Color.inkTertiary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }

    private var subtitle: String {
        let chats = project.sessionCount == 0 ? "нет чатов" : Fmt.plural(project.sessionCount, "чат", "чата", "чатов")
        if project.modified == Date.distantPast { return chats }
        return "\(chats) · \(Fmt.relative(project.modified))"
    }
}
