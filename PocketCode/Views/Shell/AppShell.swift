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

    func delete(_ chat: RecentChat, projects: [Project]) {
        SessionStore.delete(chat.sessionID, project: chat.project.url)
        recents.removeAll { $0.id == chat.id }
        if isCurrent(chat) { open(.local(chat.project, UUID().uuidString)) }
    }

    func reloadRecents(projects: [Project]) {
        let all = [Workspace.general] + projects
        Task.detached(priority: .userInitiated) {
            var items: [RecentChat] = []
            for project in all {
                for session in SessionStore.list(project.url) where !session.messages.isEmpty {
                    items.append(RecentChat(
                        id: "\(project.url.path)#\(session.id)",
                        sessionID: session.id,
                        title: session.title,
                        updatedAt: session.updatedAt,
                        project: project
                    ))
                }
            }
            items.sort { $0.updatedAt > $1.updatedAt }
            let top = Array(items.prefix(100))
            await MainActor.run { self.recents = top }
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
        .onChange(of: shell.showSettings) { _, show in
            guard show else { return }
            shell.showSettings = false
            openSettings()
        }
        .onChange(of: shell.current) { _, _ in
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

private struct RecentGroup: Identifiable {
    let id: String
    let project: Project
    var chats: [RecentChat]
}

struct SidebarView: View {
    @EnvironmentObject private var shell: Shell
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var projects: ProjectStore
    @Environment(\.accent) private var accent
    @Environment(\.ui) private var ui
    @State private var query = ""

    private var filtered: [RecentChat] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return shell.recents }
        return shell.recents.filter { $0.title.lowercased().contains(q) || $0.project.name.lowercased().contains(q) }
    }

    /// Chats nested under their project, the most recently active project first.
    private var groups: [RecentGroup] {
        var result: [RecentGroup] = []
        var index: [String: Int] = [:]
        for chat in filtered {
            let key = chat.project.url.path
            if let i = index[key] {
                result[i].chats.append(chat)
            } else {
                index[key] = result.count
                result.append(RecentGroup(id: key, project: chat.project, chats: [chat]))
            }
        }
        return result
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
                TextField("Поиск по чатам", text: $query)
                    .submitLabel(.search)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Color.inkTertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .font(.subheadline)
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(Color.subtleFill, in: RoundedRectangle(cornerRadius: Radius.control))
            .overlay(RoundedRectangle(cornerRadius: Radius.control).stroke(Color.hairline, lineWidth: 1))
            .padding(.horizontal, 14)

            VStack(spacing: 0) {
                SidebarRow(icon: "square.and.pencil", title: "Новый чат") {
                    shell.newChat(in: Workspace.general)
                }
                SidebarRow(icon: "folder", title: "Проекты") { navigate(.projects) }
                SidebarRow(icon: "desktopcomputer", title: "Компьютеры") { navigate(.servers) }
            }
            .padding(.horizontal, 8)
            .padding(.top, 10)

            SectionCaption("Чаты")
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 4)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if filtered.isEmpty {
                        Text(query.isEmpty ? "Здесь появятся ваши чаты" : "Ничего не найдено")
                            .font(.subheadline)
                            .foregroundStyle(Color.inkTertiary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                    }
                    if ui.groupSidebar {
                        ForEach(groups) { group in
                            ProjectHeaderRow(project: group.project, count: ui.sidebarCounts ? group.chats.count : nil) {
                                shell.newChat(in: group.project)
                            }
                            .contextMenu { projectMenu(group.project) }
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(group.chats) { chat in chatRow(chat, nested: true) }
                            }
                            // The 1px indentation guide of nested chats.
                            .overlay(alignment: .leading) {
                                Rectangle()
                                    .fill(Color.ink.opacity(0.2))
                                    .frame(width: 1)
                                    .padding(.leading, 21)
                                    .padding(.vertical, 2)
                            }
                            .padding(.bottom, 6)
                        }
                    } else {
                        ForEach(filtered) { chat in chatRow(chat, nested: false) }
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
                }
                .foregroundStyle(Color.ink)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .background(Color.sidebarBackground.ignoresSafeArea())
    }

    private func navigate(_ route: Route) {
        router.popToRoot()
        router.push(route)
        shell.setSidebar(false)
    }

    private func chatRow(_ chat: RecentChat, nested: Bool) -> some View {
        RecentRow(chat: chat, selected: shell.isCurrent(chat), nested: nested) {
            shell.open(.local(chat.project, chat.sessionID))
        }
        .contextMenu {
            if !chat.project.isGeneral {
                Button { navigate(.project(chat.project)) } label: {
                    Label("Открыть проект", systemImage: "folder")
                }
            }
            Button(role: .destructive) {
                shell.delete(chat, projects: projects.projects)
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
            Button { navigate(.projectSettings(project)) } label: { Label("Настройки проекта", systemImage: "slider.horizontal.3") }
            Button {
                projects.togglePin(projects.current(project))
                shell.reloadRecents(projects: projects.projects)
            } label: {
                Label(project.meta.pinned ? "Открепить" : "Закрепить", systemImage: project.meta.pinned ? "pin.slash" : "pin")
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

/// A project ("agent") row: a 20px colored tile and the name; tapping it starts a chat there.
private struct ProjectHeaderRow: View {
    let project: Project
    let count: Int?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ProjectTile(project: project, size: 20)
                Text(project.isGeneral ? "Без проекта" : project.name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                if project.meta.pinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(Color.inkTertiary)
                }
                Spacer(minLength: 6)
                if let count {
                    Text("\(count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.inkTertiary)
                }
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.inkTertiary)
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(SidebarButtonStyle())
        .accessibilityHint("Новый чат в проекте")
    }
}

/// A nested chat row: 31px, selection brightens only the name.
private struct RecentRow: View {
    let chat: RecentChat
    let selected: Bool
    var nested: Bool = true
    let action: () -> Void
    @Environment(\.accent) private var accent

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
                if selected {
                    Rectangle()
                        .fill(accent)
                        .frame(width: 5, height: 5)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, nested ? 32 : 12)
            .padding(.trailing, 12)
            .frame(minHeight: 32)
            .padding(.vertical, nested ? 0 : 3)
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
