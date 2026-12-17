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

    func open(_ target: ChatTarget) {
        current = target
        setSidebar(false)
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
                                .opacity(0.16 * progress)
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
            router.popToRoot()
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

struct SidebarView: View {
    @EnvironmentObject private var shell: Shell
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var projects: ProjectStore
    @Environment(\.accent) private var accent
    @State private var query = ""

    private var filtered: [RecentChat] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return shell.recents }
        return shell.recents.filter { $0.title.lowercased().contains(q) || $0.project.name.lowercased().contains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("PocketCode")
                .font(.system(size: 24, weight: .semibold, design: .serif))
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 14)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Поиск по чатам", text: $query)
                    .submitLabel(.search)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .font(.subheadline)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color.subtleFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 14)

            VStack(spacing: 2) {
                SidebarRow(icon: "square.and.pencil", title: "Новый чат") {
                    shell.newChat(in: Workspace.general)
                }
                SidebarRow(icon: "folder", title: "Проекты") { navigate(.projects) }
                SidebarRow(icon: "desktopcomputer", title: "Компьютеры") { navigate(.servers) }
            }
            .padding(.horizontal, 8)
            .padding(.top, 10)

            Text("Недавние")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 6)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if filtered.isEmpty {
                        Text(query.isEmpty ? "Здесь появятся ваши чаты" : "Ничего не найдено")
                            .font(.subheadline)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                    }
                    ForEach(filtered) { chat in
                        RecentRow(chat: chat, selected: shell.isCurrent(chat)) {
                            shell.open(.local(chat.project, chat.sessionID))
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                shell.delete(chat, projects: projects.projects)
                            } label: {
                                Label("Удалить чат", systemImage: "trash")
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.immediately)

            Rectangle()
                .fill(Color.hairline)
                .frame(height: 0.5)

            Button {
                navigate(.settings)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 34, height: 34)
                        .background(Color.subtleFill, in: Circle())
                    Text("Настройки")
                    Spacer()
                }
                .foregroundStyle(.primary)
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
}

private struct SidebarRow: View {
    let icon: String
    let title: String
    var tint: Color = .primary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(tint)
                    .frame(width: 26)
                Text(title)
                    .foregroundStyle(.primary)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(SidebarButtonStyle())
    }
}

private struct RecentRow: View {
    let chat: RecentChat
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(chat.title)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if !chat.project.isGeneral {
                    Text(chat.project.name)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                selected ? Color.subtleFill : Color.clear,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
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
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
    }
}
