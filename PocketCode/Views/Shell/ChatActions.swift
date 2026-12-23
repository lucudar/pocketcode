import SwiftUI

/// Chat actions shared by the sidebar, the project screen and the projects list. They keep the open
/// chat, chats that are still running and the sidebar's list consistent with what is on disk.
@MainActor
enum ChatActions {
    static func key(_ project: Project, _ id: String) -> String {
        ChatTarget.local(project, id).key
    }

    static func isCurrent(_ id: String, in project: Project, shell: Shell) -> Bool {
        if case .local(let p, let current) = shell.current {
            return current == id && p.url.standardizedFileURL.path == project.url.standardizedFileURL.path
        }
        return false
    }

    static func delete(_ id: String, in project: Project, shell: Shell) {
        let wasCurrent = isCurrent(id, in: project, shell: shell)
        // Stops a running agent and keeps the open chat from saving itself back when it closes.
        ChatControllerCache.shared.discard(key(project, id))
        SessionStore.delete(id, project: project.url)
        shell.recents.removeAll { $0.sessionID == id && $0.project.url.path == project.url.path }
        if wasCurrent { shell.replace(with: .local(project, UUID().uuidString)) }
        Haptics.selection()
    }

    static func rename(_ id: String, in project: Project, to title: String, shell: Shell) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // An open chat would write its old title back, so rename it through its controller.
        if let live = ChatControllerCache.shared.existing(key(project, id)) {
            live.rename(trimmed)
        } else {
            SessionStore.rename(id, project: project.url, to: trimmed)
        }
        if let index = shell.recents.firstIndex(where: { $0.sessionID == id && $0.project.url.path == project.url.path }) {
            let old = shell.recents[index]
            shell.recents[index] = RecentChat(id: old.id, sessionID: old.sessionID, title: trimmed, updatedAt: old.updatedAt, project: old.project)
        }
        Haptics.selection()
    }

    /// Moves a chat (and the attachments it uses) to another project.
    static func move(_ id: String, from source: Project, to target: Project, shell: Shell) throws {
        guard source.url.standardizedFileURL.path != target.url.standardizedFileURL.path else { return }
        let chatKey = key(source, id)
        if ChatControllerCache.shared.isRunning(chatKey) {
            throw LLMError(message: "Агент в этом чате ещё работает. Остановите его или дождитесь конца.")
        }
        let wasCurrent = isCurrent(id, in: source, shell: shell)
        ChatControllerCache.shared.existing(chatKey)?.saveNow()
        try SessionStore.move(id, from: source.url, to: target.url)
        // A failed move must leave the live controller attached to its source session.
        ChatControllerCache.shared.discard(chatKey)
        if wasCurrent { shell.replace(with: .local(target, id)) }
        Haptics.success()
    }

    /// Deletes every chat of a project; its files stay.
    static func clearChats(_ project: Project, projects: ProjectStore, shell: Shell) {
        ChatControllerCache.shared.discardAll(in: project)
        projects.clearChats(project)
        shell.recents.removeAll { $0.project.url.path == project.url.path }
        if shell.current.project?.url.path == project.url.path {
            shell.replace(with: .local(project, UUID().uuidString))
        }
        Haptics.success()
    }
}

/// Project actions that also have to fix up the open chat, running agents and the navigation stack.
@MainActor
enum ProjectActions {
    static func busyError(_ project: Project) -> LLMError? {
        ChatControllerCache.shared.isBusy(project)
            ? LLMError(message: "В проекте «\(project.name)» сейчас работает агент. Остановите его и попробуйте снова.")
            : nil
    }

    /// Deletes the project. With `navigate`, leaves its screens and shows the projects list.
    static func delete(_ project: Project, projects: ProjectStore, shell: Shell, router: Router, navigate: Bool = true) {
        let wasCurrent = shell.current.project?.url.path == project.url.path
        ChatControllerCache.shared.discardAll(in: project)
        projects.delete(project)
        shell.recents.removeAll { $0.project.url.path == project.url.path }
        if wasCurrent { shell.replace(with: .local(Workspace.general, UUID().uuidString)) }
        if navigate {
            router.popToRoot()
            DispatchQueue.main.async { router.push(.projects) }
        }
        Haptics.success()
    }

    /// Renames the folder and keeps the open chat pointing at it. With `reopen`, rebuilds the
    /// project's screens on the stack (their routes hold the old folder).
    @discardableResult
    static func rename(_ project: Project, to name: String, projects: ProjectStore, shell: Shell, router: Router,
                       reopen: [(Project) -> Route]? = nil) throws -> Project {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, ProjectStore.sanitize(trimmed) != project.name else { return project }
        if let error = busyError(project) { throw error }
        if case .local(let p, let id) = shell.current, p.url.path == project.url.path {
            ChatControllerCache.shared.existing(shell.current.key)?.saveNow()
            ChatControllerCache.shared.discard(shell.current.key)
            let renamed = try projects.rename(project, to: trimmed)
            shell.replace(with: .local(renamed, id))
            shell.reloadRecents(projects: projects.projects)
            finish(renamed, router: router, reopen: reopen)
            return renamed
        }
        let renamed = try projects.rename(project, to: trimmed)
        // The chat list still points at the old folder; chats opened from it would come up empty.
        shell.reloadRecents(projects: projects.projects)
        finish(renamed, router: router, reopen: reopen)
        return renamed
    }

    private static func finish(_ renamed: Project, router: Router, reopen: [(Project) -> Route]?) {
        guard let reopen else { return }
        router.popToRoot()
        DispatchQueue.main.async {
            router.push(.projects)
            for route in reopen { router.push(route(renamed)) }
        }
    }
}
