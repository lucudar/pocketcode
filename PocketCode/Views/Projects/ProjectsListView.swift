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

    @State private var sheet: ProjectsSheet?
    @State private var showImporter = false
    @State private var query = ""
    @State private var projectToDelete: Project?
    @State private var projectToRename: Project?
    @State private var renameText = ""
    @State private var alertMessage: String?

    private var filtered: [Project] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return projects.projects }
        return projects.projects.filter { $0.name.lowercased().contains(q) }
    }

    var body: some View {
        NavyList {
            if projects.projects.isEmpty {
                Section {
                    VStack(spacing: 14) {
                        Image(systemName: "folder")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(.secondary)
                        Text("Проекты")
                            .font(Typo.screenTitle)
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
                    ForEach(filtered) { project in
                        NavigationLink(value: Route.project(project)) {
                            ProjectRow(project: project)
                        }
                        .listRowBackground(Color.cardBackground)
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
                        .contextMenu {
                            Button {
                                renameText = project.name
                                projectToRename = project
                            } label: { Label("Переименовать", systemImage: "pencil") }
                            Button(role: .destructive) { projectToDelete = project } label: {
                                Label("Удалить", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .warmBackground()
        .navigationTitle("Проекты")
        .navigationBarTitleDisplayMode(.large)
        .toolbarBackground(Color.appBackground, for: .navigationBar)
        .searchable(text: $query, prompt: "Поиск проектов")
        .toolbar {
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
                if let p = projectToDelete { projects.delete(p) }
                projectToDelete = nil
            }
        } message: {
            Text("Файлы проекта будут удалены с устройства. Это нельзя отменить.")
        }
        .alert("Переименовать проект", isPresented: Binding(get: { projectToRename != nil }, set: { if !$0 { projectToRename = nil } })) {
            TextField("Название", text: $renameText)
            Button("Сохранить") {
                if let p = projectToRename {
                    do { _ = try projects.rename(p, to: renameText) } catch { alertMessage = error.localizedDescription }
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
        HStack(spacing: 14) {
            Image(systemName: "folder")
                .font(.system(size: 17))
                .foregroundStyle(.secondary)
                .frame(width: 38, height: 38)
                .background(Color.subtleFill, in: RoundedRectangle(cornerRadius: Radius.surface))
            VStack(alignment: .leading, spacing: 2) {
                Text(project.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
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
