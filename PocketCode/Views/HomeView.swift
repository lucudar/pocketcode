import SwiftUI
import UniformTypeIdentifiers

enum HomeSheet: Identifiable {
    case settings
    case newProject
    case github
    case server(ServerConfig?)
    case modelPicker

    var id: String {
        switch self {
        case .settings: return "settings"
        case .newProject: return "newProject"
        case .github: return "github"
        case .server(let s): return "server-\(s?.id ?? "new")"
        case .modelPicker: return "modelPicker"
        }
    }
}

struct HomeView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var projects: ProjectStore
    @Environment(\.accent) private var accent
    @StateObject private var router = Router()

    @State private var sheet: HomeSheet?
    @State private var showImporter = false
    @State private var serverStatus: [String: Bool] = [:]
    @State private var projectToDelete: Project?
    @State private var projectToRename: Project?
    @State private var renameText = ""
    @State private var alertMessage: String?

    var body: some View {
        NavigationStack(path: $router.path) {
            List {
                if !settings.hasProvider {
                    Section {
                        OnboardingCard(
                            onProvider: { sheet = .settings },
                            onServer: { sheet = .server(nil) }
                        )
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                } else {
                    Section {
                        Button { sheet = .modelPicker } label: {
                            HStack(spacing: 12) {
                                IconTile(symbol: "cpu", color: accent, size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Модель по умолчанию")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text(settings.resolve(settings.defaultModel)?.modelID ?? "Не выбрана")
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Section {
                    if projects.projects.isEmpty {
                        EmptyRow(icon: "folder.badge.plus", title: "Пока нет проектов", subtitle: "Создайте новый или импортируйте с GitHub")
                    }
                    ForEach(projects.projects) { project in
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
                            .tint(.orange)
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
                } header: {
                    HStack {
                        Text("Проекты")
                        Spacer()
                        Menu {
                            newMenuItems
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.title3)
                                .symbolRenderingMode(.hierarchical)
                        }
                    }
                }

                Section {
                    ForEach(settings.servers) { server in
                        NavigationLink(value: Route.server(server)) {
                            ServerRow(server: server, online: serverStatus[server.id])
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { settings.deleteServer(server.id) } label: {
                                Label("Удалить", systemImage: "trash")
                            }
                            Button { sheet = .server(server) } label: {
                                Label("Изменить", systemImage: "slider.horizontal.3")
                            }
                            .tint(.gray)
                        }
                    }
                    Button { sheet = .server(nil) } label: {
                        Label("Подключить компьютер", systemImage: "desktopcomputer.and.arrow.down")
                    }
                } header: {
                    Text("opencode на компьютере")
                } footer: {
                    Text("Запустите `opencode serve --hostname 0.0.0.0 --port 4096` на компьютере в той же сети.")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("PocketCode")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { sheet = .settings } label: {
                        Image(systemName: "gearshape")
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
            .navigationDestination(for: Route.self) { route in
                RouteView(route: route)
            }
            .refreshable {
                projects.reload()
                await pingServers()
            }
            .task {
                await pingServers()
            }
            .onAppear { projects.reload() }
        }
        .environmentObject(router)
        .sheet(item: $sheet) { sheet in
            sheetView(sheet)
                .environmentObject(settings)
                .environmentObject(projects)
                .environmentObject(router)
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
            Button("Удалить проект и сессии", role: .destructive) {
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
            Label("Импорт из Файлов", systemImage: "folder")
        }
        Divider()
        Button { sheet = .server(nil) } label: {
            Label("Подключить компьютер", systemImage: "desktopcomputer")
        }
    }

    @ViewBuilder
    private func sheetView(_ sheet: HomeSheet) -> some View {
        switch sheet {
        case .settings:
            SettingsView()
        case .newProject:
            NewProjectSheet { project in router.push(.project(project)) }
        case .github:
            GitHubImportSheet { project in router.push(.project(project)) }
        case .server(let server):
            NavigationStack {
                ServerEditView(server: server ?? ServerConfig.new(), isNew: server == nil)
            }
        case .modelPicker:
            ModelPickerView(groups: settings.modelGroups(), selected: settings.defaultModel) { ref in
                if let ref { settings.defaultModel = ref }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func pingServers() async {
        for server in settings.servers {
            guard let api = settings.api(for: server) else {
                serverStatus[server.id] = false
                continue
            }
            serverStatus[server.id] = await api.ping()
        }
    }
}

// MARK: - Rows

struct ProjectRow: View {
    let project: Project

    var body: some View {
        HStack(spacing: 14) {
            LetterTile(name: project.name)
            VStack(alignment: .leading, spacing: 3) {
                Text(project.name)
                    .font(.headline)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }

    private var subtitle: String {
        let sessions = project.sessionCount == 0 ? "нет сессий" : Fmt.plural(project.sessionCount, "сессия", "сессии", "сессий")
        if project.modified == Date.distantPast { return sessions }
        return "\(sessions) · \(Fmt.relative(project.modified))"
    }
}

struct ServerRow: View {
    let server: ServerConfig
    let online: Bool?

    var body: some View {
        HStack(spacing: 14) {
            IconTile(symbol: "desktopcomputer", color: .indigo, size: 44)
                .overlay(alignment: .bottomTrailing) {
                    StatusDot(online: online)
                        .padding(2)
                        .background(Circle().fill(Color.cardBackground))
                        .offset(x: 4, y: 4)
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(server.name)
                    .font(.headline)
                Text(server.url)
                    .font(.subheadline.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }
}

struct OnboardingCard: View {
    let onProvider: () -> Void
    let onServer: () -> Void
    @Environment(\.accent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                IconTile(symbol: "sparkles", color: accent, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Добро пожаловать")
                        .font(.title3.bold())
                    Text("ИИ-агент для кода в кармане")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Text("Подключите модель по API-ключу (OpenRouter, Anthropic, OpenAI, DeepSeek…) или управляйте opencode на компьютере.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button(action: onProvider) {
                    Label("Добавить модель", systemImage: "key.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button(action: onServer) {
                    Label("Компьютер", systemImage: "desktopcomputer")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)
        }
        .padding(18)
        .background(
            LinearGradient(colors: [accent.opacity(0.16), accent.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(accent.opacity(0.2), lineWidth: 0.5)
        )
    }
}
