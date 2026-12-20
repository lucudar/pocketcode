import SwiftUI

// MARK: - Local

struct LocalChatScreen: View {
    let project: Project
    let sessionID: String
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        LocalChatHost(key: ChatTarget.local(project, sessionID).key) {
            if let saved = SessionStore.load(project.url, id: sessionID) {
                return LocalChatModel(project: project, session: saved, settings: settings)
            }
            // The file is there but cannot be read: keep a copy instead of overwriting it with an empty chat.
            let kept = SessionStore.exists(project.url, id: sessionID) ? SessionStore.quarantine(project.url, id: sessionID) : nil
            let model = LocalChatModel(project: project, session: newSession(), settings: settings)
            if let kept {
                model.errorBanner = "Не удалось прочитать этот чат. Файл сохранён как \(kept) в папке .pocketcode/sessions."
            }
            return model
        }
    }

    /// A new chat starts with the project's own model and prompt, when it has them.
    private func newSession() -> ChatSession {
        let meta = ProjectStore.loadMeta(project.url)
        var session = ChatSession.new(id: sessionID, model: meta.model ?? settings.defaultModel)
        session.promptID = meta.promptID
        return session
    }
}

private struct LocalChatHost: View {
    @StateObject private var controller: LocalChatModel

    init(key: String, make: @escaping () -> LocalChatModel) {
        _controller = StateObject(wrappedValue: ChatControllerCache.shared.controller(for: key, make: make))
    }

    var body: some View {
        ChatView(controller: controller)
    }
}

/// Keeps local chats that are still working alive after the user opens another chat, and hands
/// the same controller back when they return. Without it, reopening a running chat loaded a
/// stale copy from disk while the old run kept going and later overwrote the file.
@MainActor
final class ChatControllerCache {
    static let shared = ChatControllerCache()
    private var items: [String: LocalChatModel] = [:]

    func controller(for key: String, make: () -> LocalChatModel) -> LocalChatModel {
        didOpen(key)
        // Only running chats and the one being opened stay cached.
        items = items.filter { $0.key == key || $0.value.isRunning }
        if let existing = items[key] { return existing }
        let made = make()
        items[key] = made
        return made
    }

    /// Whether an agent is working in this project right now (renaming or deleting it would break the run).
    func isBusy(_ project: Project) -> Bool {
        items.values.contains { $0.isRunning && $0.project.url.standardizedFileURL.path == project.url.standardizedFileURL.path }
    }

    /// Another chat came on screen: a chat left waiting for permission would hang, since nobody
    /// is there to answer, so its request is declined.
    func didOpen(_ key: String) {
        for (other, item) in items where other != key && item.permission != nil {
            item.respondPermission("reject")
        }
    }

    func existing(_ key: String) -> LocalChatModel? {
        items[key]
    }

    func isRunning(_ key: String) -> Bool {
        items[key]?.isRunning ?? false
    }

    /// Stops and forgets a chat (before it is deleted or moved).
    func discard(_ key: String) {
        items[key]?.detach()
        items[key] = nil
    }

    /// Stops and forgets every chat of a project (before the project is deleted).
    func discardAll(in project: Project) {
        let path = project.url.standardizedFileURL.path
        for (key, item) in items where item.project.url.standardizedFileURL.path == path {
            item.detach()
            items[key] = nil
        }
    }
}

// MARK: - Remote

struct RemoteChatScreen: View {
    let server: ServerConfig
    let session: OCSession
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        if let api = settings.api(for: server) {
            RemoteChatHost(api: api, server: server, session: session, settings: settings)
        } else {
            ContentUnavailableView("Некорректный адрес сервера", systemImage: "exclamationmark.triangle")
        }
    }
}

private struct RemoteChatHost: View {
    @StateObject private var controller: RemoteChatModel

    init(api: OpenCodeAPI, server: ServerConfig, session: OCSession, settings: SettingsStore) {
        _controller = StateObject(wrappedValue: RemoteChatModel(api: api, server: server, session: session, settings: settings))
    }

    var body: some View {
        ChatView(controller: controller)
    }
}
