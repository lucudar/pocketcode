import SwiftUI
import UIKit

/// What the main screen is showing: a chat on the phone or a session on a computer.
enum ChatTarget: Hashable {
    case local(Project, String)
    case remote(ServerConfig, OCSession)

    var key: String {
        switch self {
        case .local(let project, let id): return "local:\(project.url.path):\(id)"
        case .remote(let server, let session): return "remote:\(server.id):\(session.id)"
        }
    }

    var project: Project? {
        if case .local(let project, _) = self { return project }
        return nil
    }
}

struct RecentChat: Identifiable, Hashable {
    let id: String
    let sessionID: String
    let title: String
    let updatedAt: Date
    let project: Project
}

@MainActor
final class Shell: ObservableObject {
    @Published var current: ChatTarget
    @Published var sidebarOpen = false
    @Published var recents: [RecentChat] = []
    /// Set to open Settings; AppShell pushes it onto the navigation stack and clears the flag.
    @Published var showSettings = false

    init() {
        current = .local(Workspace.general, UUID().uuidString)
    }

    /// Set by `replace(with:)` so changing the chat underneath does not pop the navigation stack.
    var keepNavigation = false

    func open(_ target: ChatTarget) {
        current = target
        setSidebar(false)
    }

    /// Swaps the open chat (after a rename or delete) without leaving the screen the user is on.
    func replace(with target: ChatTarget) {
        keepNavigation = true
        current = target
    }

    /// Starts an empty chat; by default in the same project as the current one.
    func newChat(in project: Project? = nil) {
        open(.local(project ?? current.project ?? Workspace.general, UUID().uuidString))
        Haptics.tap()
    }

    func setSidebar(_ open: Bool) {
        if open {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        withAnimation(.snappy(duration: 0.32)) { sidebarOpen = open }
    }

    func isCurrent(_ chat: RecentChat) -> Bool {
        if case .local(let project, let id) = current {
            return id == chat.sessionID && project.url.path == chat.project.url.path
        }
        return false
    }

    /// Bumped on every reload, so an older, slower reload cannot overwrite a newer one.
    private var recentsGeneration = 0
    @Published private(set) var recentsLoaded = false

    /// Rebuilds the chat list from disk. Uses the cached chat summaries, so it stays fast even
    /// with hundreds of long chats, and lists every chat (the list used to stop at 100).
    func reloadRecents(projects: [Project]) {
        let all = [Workspace.general] + projects
        recentsGeneration += 1
        let generation = recentsGeneration
        Task.detached(priority: .userInitiated) {
            var items: [RecentChat] = []
            for project in all {
                for summary in SessionStore.summaries(project.url) where summary.messageCount > 0 {
                    items.append(RecentChat(
                        id: "\(project.url.path)#\(summary.id)",
                        sessionID: summary.id,
                        title: summary.title,
                        updatedAt: summary.updatedAt,
                        project: project
                    ))
                }
            }
            items.sort { $0.updatedAt > $1.updatedAt }
            await MainActor.run {
                guard generation == self.recentsGeneration else { return }
                self.recents = items
                self.recentsLoaded = true
            }
        }
    }
}

// MARK: - Shell

/// Chat-first root: the conversation fills the screen, history lives in a side drawer.
struct AppShell: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var projects: ProjectStore
    @StateObject private var shell = Shell()
    @StateObject private var router = Router()
    @State private var dragX: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let width = min(geo.size.width * 0.84, 340)
            let base: CGFloat = shell.sidebarOpen ? width : 0
            let offset = min(max(base + dragX, 0), width)
            let progress = width > 0 ? offset / width : 0

            ZStack(alignment: .leading) {
                SidebarView()
                    .frame(width: width)
                    .offset(x: (progress - 1) * width * 0.25)
                    .allowsHitTesting(progress > 0.99)

                mainStack
                    .frame(width: geo.size.width)
                    .overlay {
                        if progress > 0 {
                            Color.black
                                .opacity(0.32 * progress)
                                .ignoresSafeArea()
                                .onTapGesture { shell.setSidebar(false) }
                                .gesture(closeDrag(width: width))
                        }
                    }
                    .shadow(color: .black.opacity(0.14 * progress), radius: 18, x: -6)
                    .offset(x: offset)
                    .simultaneousGesture(openDrag(width: width), including: router.path.isEmpty ? .all : .subviews)
            }
        }
        .background(Color.sidebarBackground.ignoresSafeArea())
        .environmentObject(shell)
        .environmentObject(router)
        .task {
            shell.reloadRecents(projects: projects.projects)
            DebugLaunch.run(shell: shell, router: router, projects: projects, settings: settings)
        }
        .onChange(of: shell.showSettings) { _, show in
            guard show else { return }
            shell.showSettings = false
            openSettings()
        }
        .onChange(of: shell.current) { _, target in
            ChatControllerCache.shared.didOpen(target.key)
            if shell.keepNavigation {
                shell.keepNavigation = false
            } else {
                router.popToRoot()
            }
        }
        .onChange(of: shell.sidebarOpen) { _, open in
            if open {
                projects.reload()
                shell.reloadRecents(projects: projects.projects)
            }
        }
    }

    /// Settings open as a screen in the main stack, like Projects. A sheet presented from the drawer
    /// while it was animating closed often did not appear until the next layout pass.
    private func openSettings() {
        if shell.sidebarOpen { shell.setSidebar(false) }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        router.popToRoot()
        router.push(.settings)
    }

    private var mainStack: some View {
        NavigationStack(path: $router.path) {
            CurrentChatView(target: shell.current)
                .id(shell.current.key)
                .navigationDestination(for: Route.self) { route in
                    RouteView(route: route)
                }
        }
    }

    /// Swipe from the left edge opens the drawer (only on the chat screen).
    private func openDrag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 14, coordinateSpace: .global)
            .onChanged { value in
                guard !shell.sidebarOpen, value.startLocation.x < 60,
                      abs(value.translation.width) > abs(value.translation.height) else { return }
                dragX = max(0, value.translation.width)
            }
            .onEnded { value in
                guard !shell.sidebarOpen, value.startLocation.x < 60, dragX > 0 else {
                    dragX = 0
                    return
                }
                let open = value.predictedEndTranslation.width > width * 0.4
                if open {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    Haptics.selection()
                }
                withAnimation(.snappy(duration: 0.3)) {
                    dragX = 0
                    shell.sidebarOpen = open
                }
            }
    }

    private func closeDrag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                dragX = min(0, value.translation.width)
            }
            .onEnded { value in
                let close = value.predictedEndTranslation.width < -width * 0.3
                withAnimation(.snappy(duration: 0.3)) {
                    dragX = 0
                    shell.sidebarOpen = !close
                }
            }
    }
}

struct CurrentChatView: View {
    let target: ChatTarget

    var body: some View {
        switch target {
        case .local(let project, let id):
            LocalChatScreen(project: project, sessionID: id)
        case .remote(let server, let session):
            RemoteChatScreen(server: server, session: session)
        }
    }
}

// MARK: - Sidebar

private enum SidebarAlert: Identifiable {
    case renameChat(RecentChat)
    case renameProject(Project)

    var id: String {
        switch self {
        case .renameChat(let chat): return "chat:" + chat.id
        case .renameProject(let project): return "project:" + project.url.path
        }
    }
}

struct SidebarView: View {
    @EnvironmentObject private var shell: Shell
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.accent) private var accent
    @Environment(\.ui) private var ui
    @State private var query = ""
    @State private var messageMatches: [String: String] = [:]
    @State private var searchingMessages = false
    @State private var unreadableSearchChats = 0
    @State private var completedMessageQuery = ""

    private var messageSearchKey: String {
        query + shell.recents.map { "\($0.id):\($0.updatedAt.timeIntervalSince1970)" }.joined(separator: "|")
    }

    /// Folder names of collapsed projects ("" is the chats without a project), one per line.
    @AppStorage("pocketcode.sidebar.collapsed") private var collapsedRaw = ""
    /// Projects showing all their chats instead of the first few.
    @State private var showAll: Set<String> = []
    @State private var alert: SidebarAlert?
    @State private var renameText = ""
    @State private var projectToDelete: Project?
    @State private var errorText: String?
    @State private var showNewProject = false

    private static let previewCount = 5

    private var collapsed: Set<String> {
        Set(collapsedRaw.split(separator: "\n").map(String.init))
    }

    private func groupKey(_ project: Project) -> String {
        project.isGeneral ? "" : project.name
    }

    private func isCollapsed(_ project: Project) -> Bool {
        collapsed.contains(groupKey(project))
    }

    private func toggle(_ project: Project) {
        var set = collapsed
        let key = groupKey(project)
        if set.contains(key) { set.remove(key) } else { set.insert(key) }
        withAnimation(.snappy(duration: 0.25)) {
            collapsedRaw = set.sorted().joined(separator: "\n")
        }
        Haptics.selection()
    }

    private var allCollapsed: Bool {
        !projects.projects.isEmpty && projects.projects.allSatisfy { isCollapsed($0) }
    }

    private func setAllCollapsed(_ value: Bool) {
        var set = collapsed
        for project in projects.projects {
            if value { set.insert(groupKey(project)) } else { set.remove(groupKey(project)) }
        }
        withAnimation(.snappy(duration: 0.25)) {
            collapsedRaw = set.sorted().joined(separator: "\n")
        }
        Haptics.selection()
    }

    private var searching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var filtered: [RecentChat] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return shell.recents }
        return shell.recents.filter {
            $0.title.lowercased().contains(q) || $0.project.name.lowercased().contains(q)
                || (completedMessageQuery == q && messageMatches[$0.id] != nil)
        }
    }

    private var matchedProjects: [Project] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return projects.projects.filter { $0.name.lowercased().contains(q) || $0.meta.summary.lowercased().contains(q) }
    }

    private func chats(in project: Project) -> [RecentChat] {
        shell.recents.filter { $0.project.url.path == project.url.path }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("PocketCode")
                    .displayTitle(30)
                    .foregroundStyle(Color.ink)
                BrandPixel(size: 6, pulsing: false)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 14)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Color.inkTertiary)
                TextField("Чаты, сообщения и проекты", text: $query)
                    .submitLabel(.search)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Color.inkTertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .font(.subheadline)
            .padding(.horizontal, 12)
            .frame(height: 38)
            .glassSurface(RoundedRectangle(cornerRadius: ui.glassActive ? 19 : Radius.control), fallback: .subtleFill)
            .padding(.horizontal, 14)

            VStack(spacing: 0) {
                SidebarRow(icon: "square.and.pencil", title: "Новый чат") {
                    shell.newChat(in: Workspace.general)
                }
                SidebarRow(icon: "folder", title: "Все проекты") { navigate(.projects) }
                SidebarRow(icon: "desktopcomputer", title: "Компьютеры") { navigate(.servers) }
            }
            .padding(.horizontal, 8)
            .padding(.top, 10)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if searching {
                        searchResults
                    } else if ui.groupSidebar {
                        groupedContent
                    } else {
                        sectionHeader("Чаты")
                        if shell.recents.isEmpty { emptyHint("Здесь появятся ваши чаты") }
                        ForEach(shell.recents) { chat in chatRow(chat, nested: false) }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.immediately)

            Rectangle()
                .fill(Color.hairline)
                .frame(height: 1)

            Button {
                navigate(.settings)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 28, height: 28)
                        .background(Color.subtleFill, in: RoundedRectangle(cornerRadius: Radius.card))
                        .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(Color.hairline, lineWidth: 0.5))
                    Text("Настройки")
                        .font(.subheadline)
                    Spacer()
                    Text(settings.resolve(settings.defaultModel)?.ref.short ?? "")
                        .font(.caption.monospaced())
                        .foregroundStyle(Color.inkTertiary)
                        .lineLimit(1)
                }
                .foregroundStyle(Color.ink)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .background(Color.sidebarBackground.ignoresSafeArea())
        .task(id: messageSearchKey) { await searchMessages() }
        .onAppear {
            #if DEBUG
            if ProcessInfo.processInfo.environment["PC_SCREEN"] == "search" { query = "open-meteo" }
            #endif
        }
        .alert(alertTitle, isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) {
            TextField("Название", text: $renameText)
            Button("Сохранить") { applyRename() }
            Button("Отмена", role: .cancel) { alert = nil }
        }
        .confirmationDialog(
            "Удалить проект «\(projectToDelete?.name ?? "")»?",
            isPresented: Binding(get: { projectToDelete != nil }, set: { if !$0 { projectToDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Удалить проект и чаты", role: .destructive) {
                if let project = projectToDelete {
                    ProjectActions.delete(project, projects: projects, shell: shell, router: router, navigate: false)
                    router.popToRoot()
                    shell.reloadRecents(projects: projects.projects)
                }
                projectToDelete = nil
            }
        } message: {
            Text("Файлы проекта будут удалены с устройства. Это нельзя отменить.")
        }
        .alert("Ошибка", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
        .sheet(isPresented: $showNewProject) {
            NewProjectSheet { project in
                shell.reloadRecents(projects: projects.projects)
                navigate(.project(project))
            }
            .environmentObject(settings)
            .environmentObject(projects)
        }
    }

    // MARK: Sections

    @ViewBuilder
    private var groupedContent: some View {
        HStack(spacing: 2) {
            SectionCaption("Проекты")
            Spacer()
            if !projects.projects.isEmpty {
                headerButton(allCollapsed ? "chevron.up.chevron.down" : "chevron.down.chevron.up",
                             label: allCollapsed ? "Развернуть все" : "Свернуть все") {
                    setAllCollapsed(!allCollapsed)
                }
            }
            headerButton("plus", label: "Новый проект") { showNewProject = true }
        }
        .padding(.leading, 12)
        .padding(.trailing, 2)
        .padding(.top, 16)
        .padding(.bottom, 2)

        if projects.projects.isEmpty {
            Button { showNewProject = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "folder.badge.plus")
                        .frame(width: 20)
                    Text("Создать проект")
                    Spacer()
                }
                .font(.subheadline)
                .foregroundStyle(Color.inkTertiary)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(SidebarButtonStyle())
        }

        ForEach(projects.projects) { project in
            projectGroup(project)
        }

        let general = chats(in: Workspace.general)
        HStack(spacing: 2) {
            Button { toggle(Workspace.general) } label: {
                HStack(spacing: 6) {
                    SectionCaption("Чаты")
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Color.inkTertiary)
                        .rotationEffect(.degrees(isCollapsed(Workspace.general) ? 0 : 90))
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            headerButton("square.and.pencil", label: "Новый чат") { shell.newChat(in: Workspace.general) }
        }
        .padding(.leading, 12)
        .padding(.trailing, 2)
        .padding(.top, 18)
        .padding(.bottom, 2)

        if !isCollapsed(Workspace.general) {
            if general.isEmpty { emptyHint("Чаты без проекта появятся здесь") }
            ForEach(general) { chat in chatRow(chat, nested: false) }
        }
    }

    @ViewBuilder
    private func projectGroup(_ project: Project) -> some View {
        let all = chats(in: project)
        let key = groupKey(project)
        let expanded = !isCollapsed(project)
        let shown = showAll.contains(key) ? all : Array(all.prefix(Self.previewCount))

        ProjectFolderRow(
            project: project,
            expanded: expanded,
            count: ui.sidebarCounts ? all.count : nil,
            running: ChatControllerCache.shared.isBusy(project),
            active: shell.current.project?.url.path == project.url.path,
            onToggle: { toggle(project) },
            onOpen: { navigate(.project(project)) },
            onNewChat: { shell.newChat(in: project) },
            menu: { projectMenu(project) }
        )
        .contextMenu { projectMenu(project) }

        if expanded {
            VStack(alignment: .leading, spacing: 0) {
                if all.isEmpty {
                    Button { shell.newChat(in: project) } label: {
                        Text("Нет чатов · начать")
                            .font(.footnote)
                            .foregroundStyle(Color.inkTertiary)
                            .padding(.leading, 58)
                            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(SidebarButtonStyle())
                }
                ForEach(shown) { chat in chatRow(chat, nested: true) }
                if all.count > Self.previewCount {
                    moreButton(showAll.contains(key) ? "Свернуть" : "Ещё \(all.count - Self.previewCount)") {
                        withAnimation(.snappy(duration: 0.25)) {
                            if showAll.contains(key) { showAll.remove(key) } else { showAll.insert(key) }
                        }
                    }
                }
            }
            // The 1px indentation guide of nested chats.
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(Color.ink.opacity(0.16))
                    .frame(width: 1)
                    .padding(.leading, 39)
                    .padding(.vertical, 2)
            }
            .padding(.bottom, 4)
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    @ViewBuilder
    private var searchResults: some View {
        let found = matchedProjects
        if !found.isEmpty {
            sectionHeader("Проекты")
            ForEach(found) { project in
                Button { navigate(.project(project)) } label: {
                    HStack(spacing: 10) {
                        ProjectTile(project: project, size: 20)
                        Text(project.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.ink)
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.inkTertiary)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(SidebarButtonStyle())
                .contextMenu { projectMenu(project) }
            }
        }
        sectionHeader("Чаты")
        if searchingMessages { ProgressView("Поиск в сообщениях…").font(.caption).padding(12) }
        if unreadableSearchChats > 0 {
            Label("Не удалось прочитать чаты: \(unreadableSearchChats). Поиск может быть неполным.",
                  systemImage: "exclamationmark.triangle")
                .font(.caption).foregroundStyle(Color.inkSecondary).padding(12)
        }
        if filtered.isEmpty && !searchingMessages { emptyHint("Ничего не найдено") }
        ForEach(filtered) { chat in
            VStack(alignment: .leading, spacing: 0) {
                chatRow(chat, nested: false)
                if completedMessageQuery == query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                   let snippet = messageMatches[chat.id] {
                    Button { shell.open(.local(chat.project, chat.sessionID)) } label: {
                        Text(snippet).font(.caption).foregroundStyle(Color.inkSecondary)
                            .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 36).padding(.trailing, 12).padding(.bottom, 8)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func searchMessages() async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        messageMatches = [:]
        unreadableSearchChats = 0
        completedMessageQuery = ""
        guard !q.isEmpty else { searchingMessages = false; return }
        searchingMessages = true
        do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        let entries = shell.recents.map {
            ChatSearchIndex.Entry(id: $0.id, project: $0.project.url, sessionID: $0.sessionID)
        }
        let worker = Task.detached(priority: .userInitiated) {
            try await ChatSearchIndex.shared.search(entries, query: q)
        }
        do {
            let result = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            messageMatches = result.matches
            unreadableSearchChats = result.unreadable
            completedMessageQuery = q
        } catch { guard !Task.isCancelled else { return } }
        searchingMessages = false
    }

    private func sectionHeader(_ title: String) -> some View {
        SectionCaption(title)
            .padding(.horizontal, 12)
            .padding(.top, 18)
            .padding(.bottom, 6)
    }

    private func emptyHint(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Color.inkTertiary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
    }

    private func headerButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.inkTertiary)
                .frame(width: 30, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(SidebarButtonStyle())
        .accessibilityLabel(label)
    }

    private func moreButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(Color.inkTertiary)
                .padding(.leading, 58)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(SidebarButtonStyle())
    }

    // MARK: Actions

    private func navigate(_ route: Route) {
        router.popToRoot()
        router.push(route)
        shell.setSidebar(false)
    }

    private var alertTitle: String {
        switch alert {
        case .renameProject: return "Переименовать проект"
        default: return "Переименовать чат"
        }
    }

    private func applyRename() {
        defer { alert = nil }
        switch alert {
        case .renameChat(let chat):
            ChatActions.rename(chat.sessionID, in: chat.project, to: renameText, shell: shell)
        case .renameProject(let project):
            do {
                let wasCollapsed = isCollapsed(project)
                let renamed = try ProjectActions.rename(project, to: renameText, projects: projects, shell: shell, router: router)
                if renamed.url != project.url {
                    // Routes on the stack still point at the old folder.
                    router.popToRoot()
                    if wasCollapsed { toggle(project); toggle(renamed) }
                    shell.reloadRecents(projects: projects.projects)
                }
            } catch {
                errorText = error.localizedDescription
            }
        case nil:
            break
        }
    }

    private func move(_ chat: RecentChat, to target: Project) {
        do {
            try ChatActions.move(chat.sessionID, from: chat.project, to: target, shell: shell)
            projects.reload()
            shell.reloadRecents(projects: projects.projects)
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func chatRow(_ chat: RecentChat, nested: Bool) -> some View {
        RecentRow(
            chat: chat,
            selected: shell.isCurrent(chat),
            running: ChatControllerCache.shared.isRunning(ChatActions.key(chat.project, chat.sessionID)),
            nested: nested
        ) {
            shell.open(.local(chat.project, chat.sessionID))
        }
        .contextMenu {
            Button {
                renameText = chat.title
                alert = .renameChat(chat)
            } label: {
                Label("Переименовать", systemImage: "pencil")
            }
            Menu {
                if !chat.project.isGeneral {
                    Button { move(chat, to: Workspace.general) } label: {
                        Label("Без проекта", systemImage: "bubble.left")
                    }
                }
                ForEach(projects.projects.filter { $0.url.path != chat.project.url.path }) { project in
                    Button { move(chat, to: project) } label: {
                        Label(project.name, systemImage: project.meta.icon ?? "folder")
                    }
                }
            } label: {
                Label("Переместить в проект", systemImage: "folder.badge.gearshape")
            }
            if !chat.project.isGeneral {
                Button { navigate(.project(chat.project)) } label: {
                    Label("Открыть проект", systemImage: "folder")
                }
            }
            Divider()
            Button(role: .destructive) {
                ChatActions.delete(chat.sessionID, in: chat.project, shell: shell)
            } label: {
                Label("Удалить чат", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func projectMenu(_ project: Project) -> some View {
        Button { shell.newChat(in: project) } label: { Label("Новый чат", systemImage: "square.and.pencil") }
        if !project.isGeneral {
            Button { navigate(.project(project)) } label: { Label("Открыть проект", systemImage: "folder") }
            Button { navigate(.files(project, project.url)) } label: { Label("Файлы", systemImage: "doc.text") }
            Button { navigate(.projectInstructions(project)) } label: { Label("Инструкции агенту", systemImage: "text.badge.star") }
            Button { navigate(.projectSettings(project)) } label: { Label("Настройки проекта", systemImage: "slider.horizontal.3") }
            Divider()
            Button {
                renameText = project.name
                alert = .renameProject(project)
            } label: {
                Label("Переименовать", systemImage: "pencil")
            }
            Button {
                projects.togglePin(projects.current(project))
                shell.reloadRecents(projects: projects.projects)
            } label: {
                Label(project.meta.pinned ? "Открепить" : "Закрепить", systemImage: project.meta.pinned ? "pin.slash" : "pin")
            }
            Button { toggle(project) } label: {
                Label(isCollapsed(project) ? "Развернуть" : "Свернуть",
                      systemImage: isCollapsed(project) ? "chevron.down" : "chevron.up")
            }
            Divider()
            Button(role: .destructive) { projectToDelete = project } label: {
                Label("Удалить проект", systemImage: "trash")
            }
        }
    }
}

private struct SidebarRow: View {
    let icon: String
    let title: String
    var tint: Color = Color.inkSecondary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(tint)
                    .frame(width: 26)
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(Color.ink)
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: 38)
            .contentShape(Rectangle())
        }
        .buttonStyle(SidebarButtonStyle())
    }
}

/// A project folder in the sidebar: the chevron folds it, the name opens the project,
/// "…" manages it and "+" starts a chat there.
private struct ProjectFolderRow<MenuContent: View>: View {
    let project: Project
    let expanded: Bool
    let count: Int?
    var running: Bool = false
    /// The open chat belongs to this project.
    var active: Bool = false
    let onToggle: () -> Void
    let onOpen: () -> Void
    let onNewChat: () -> Void
    @ViewBuilder let menu: () -> MenuContent

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onToggle) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.inkTertiary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: 28, height: 42)
                    .contentShape(Rectangle())
            }
            .buttonStyle(SidebarButtonStyle())
            .accessibilityLabel(expanded ? "Свернуть \(project.name)" : "Развернуть \(project.name)")

            Button(action: onOpen) {
                HStack(spacing: 8) {
                    ProjectTile(project: project, size: 22)
                    Text(project.name)
                        .font(.subheadline.weight(active ? .semibold : .medium))
                        .foregroundStyle(Color.ink)
                        .lineLimit(1)
                    if project.meta.pinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(Color.inkTertiary)
                    }
                    if running {
                        BrailleSpinner(size: 11)
                    }
                    Spacer(minLength: 4)
                    if let count, count > 0 {
                        Text("\(count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Color.inkTertiary)
                    }
                }
                .padding(.trailing, 4)
                .frame(height: 42)
                .contentShape(Rectangle())
            }
            .buttonStyle(SidebarButtonStyle())
            .accessibilityLabel(project.name)
            .accessibilityHint("Открыть проект")

            Menu {
                menu()
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.inkTertiary)
                    .frame(width: 30, height: 42)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .accessibilityLabel("Действия с проектом")

            Button(action: onNewChat) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.inkSecondary)
                    .frame(width: 30, height: 42)
                    .contentShape(Rectangle())
            }
            .buttonStyle(SidebarButtonStyle())
            .accessibilityLabel("Новый чат в проекте")
        }
    }
}

/// A chat row: selection brightens the name and shows the brand pixel; a running chat spins.
private struct RecentRow: View {
    let chat: RecentChat
    let selected: Bool
    var running: Bool = false
    var nested: Bool = true
    let action: () -> Void
    @Environment(\.accentInk) private var accentInk

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if !nested {
                    ProjectTile(project: chat.project, size: 16)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(chat.title)
                        .font(.subheadline.weight(selected ? .medium : .regular))
                        .foregroundStyle(selected ? Color.ink : Color.inkSecondary)
                        .lineLimit(1)
                    if !nested && !chat.project.isGeneral {
                        Text(chat.project.name)
                            .font(.caption2)
                            .foregroundStyle(Color.inkTertiary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                if running {
                    BrailleSpinner(size: 11)
                } else if selected {
                    Rectangle()
                        .fill(accentInk)
                        .frame(width: 5, height: 5)
                } else {
                    Text(Fmt.short(chat.updatedAt))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Color.inkTertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .frame(minHeight: nested ? 34 : 32)
            .padding(.vertical, nested ? 0 : 3)
            .background(
                selected ? Color.subtleFill : Color.clear,
                in: RoundedRectangle(cornerRadius: Radius.surface)
            )
            // Nested chats line up with the project name, right of the indentation guide.
            .padding(.leading, nested ? 46 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(SidebarButtonStyle())
    }
}

private struct SidebarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                configuration.isPressed ? Color.subtleFill : Color.clear,
                in: RoundedRectangle(cornerRadius: Radius.card)
            )
    }
}
