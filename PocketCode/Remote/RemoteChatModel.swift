import SwiftUI

/// Chat backed by an `opencode serve` session on a computer.
@MainActor
final class RemoteChatModel: ChatController {
    let api: OpenCodeAPI
    let server: ServerConfig
    let sessionID: String
    private var eventTask: Task<Void, Never>?
    private var sendTask: Task<Void, Never>?
    private var defaults: [String: String] = [:]

    init(api: OpenCodeAPI, server: ServerConfig, session: OCSession) {
        self.api = api
        self.server = server
        self.sessionID = session.id
        super.init()
        title = session.title
    }

    override var isRemote: Bool { true }
    override var contextLabel: String { server.name }
    override var contextServer: ServerConfig? { server }

    override var modelLabel: String {
        if let model { return model.short }
        if let first = defaults.first { return first.value.split(separator: "/").last.map(String.init) ?? first.value }
        return "По умолчанию"
    }

    override func onAppear() {
        Task { await reload() }
        Task { await loadModels() }
        startEvents()
    }

    override func onDisappear() {
        eventTask?.cancel()
        eventTask = nil
    }

    override func send(_ text: String, attachments: [PendingAttachment]) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty, !isRunning else { return }
        errorBanner = nil
        var localParts: [ChatPart] = attachments.map { ChatPart(kind: .file($0.name)) }
        if !trimmed.isEmpty { localParts.append(ChatPart(kind: .text(trimmed))) }
        messages.append(ChatMessage(id: "local-\(UUID().uuidString)", role: .user, parts: localParts))
        let files = attachments.map { OpenCodeAPI.FilePart(name: $0.name, mime: $0.mime, data: $0.data) }
        isRunning = true
        let model = self.model
        let agent = mode.rawValue
        sendTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.api.prompt(self.sessionID, text: trimmed, files: files, model: model, agent: agent)
            } catch {
                if !Task.isCancelled {
                    self.errorBanner = (error as? LLMError)?.message ?? error.localizedDescription
                    Haptics.error()
                }
            }
            await self.reload()
            self.isRunning = false
        }
    }

    override func stop() {
        Task { try? await api.abort(sessionID) }
    }

    override func rename(_ title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        self.title = t
        Task {
            do { try await api.renameSession(sessionID, title: t) } catch { errorBanner = error.localizedDescription }
        }
    }

    override func respondPermission(_ response: String) {
        guard let p = permission else { return }
        permission = nil
        Task {
            do {
                try await api.respondPermission(sessionID: sessionID, permissionID: p.id, response: response)
            } catch {
                errorBanner = error.localizedDescription
            }
        }
    }

    // MARK: Loading

    func reload() async {
        do {
            let loaded = try await api.messages(sessionID)
            messages = loaded
            if let last = loaded.last, last.role == .assistant, last.streaming {
                isRunning = true
            }
        } catch {
            if messages.isEmpty { errorBanner = (error as? LLMError)?.message ?? error.localizedDescription }
        }
    }

    private func loadModels() async {
        do {
            let result = try await api.modelGroups()
            modelGroups = result.groups
            defaults = result.defaults
        } catch {
            modelGroups = []
        }
    }

    private func startEvents() {
        eventTask?.cancel()
        eventTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let api = self?.api else { return }
                do {
                    for try await event in api.events() {
                        if Task.isCancelled { return }
                        self?.handle(event)
                    }
                } catch {}
                if Task.isCancelled { return }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                await self?.reload()
            }
        }
    }

    // MARK: Events

    private func belongs(_ value: JSONValue?) -> Bool {
        value?.string == sessionID
    }

    private func handle(_ event: JSONValue) {
        guard let type = event["type"]?.string else { return }
        let props = event["properties"]

        switch type {
        case "message.updated":
            guard let info = props?["info"], belongs(info["sessionID"]), let id = info["id"]?.string else { return }
            if info["role"]?.string == "user" {
                messages.removeAll { $0.id.hasPrefix("local-") }
            }
            if let i = messages.firstIndex(where: { $0.id == id }) {
                var m = messages[i]
                OCMapper.apply(info: info, to: &m)
                messages[i] = m
            } else {
                var m = ChatMessage(id: id, role: .assistant)
                OCMapper.apply(info: info, to: &m)
                messages.append(m)
            }
            if info["role"]?.string == "assistant" && info["time"]?["completed"] == nil {
                isRunning = true
            }

        case "message.part.updated":
            guard let raw = props?["part"], belongs(raw["sessionID"]),
                  let messageID = raw["messageID"]?.string,
                  let part = OCMapper.part(raw) else { return }
            upsert(part: part, messageID: messageID)

        case "message.part.delta":
            guard belongs(props?["sessionID"]),
                  let messageID = props?["messageID"]?.string,
                  let partID = props?["partID"]?.string,
                  let delta = props?["delta"]?.string else { return }
            applyDelta(delta, partID: partID, messageID: messageID)

        case "message.removed":
            guard belongs(props?["sessionID"]), let id = props?["messageID"]?.string else { return }
            messages.removeAll { $0.id == id }

        case "message.part.removed":
            guard belongs(props?["sessionID"]),
                  let mid = props?["messageID"]?.string,
                  let pid = props?["partID"]?.string,
                  let i = messages.firstIndex(where: { $0.id == mid }) else { return }
            messages[i].parts.removeAll { $0.id == pid }

        case "session.idle":
            guard belongs(props?["sessionID"]) else { return }
            finishRun()

        case "session.status":
            guard belongs(props?["sessionID"]) else { return }
            let status = props?["status"]?["type"]?.string ?? props?["status"]?.string
            if status == "idle" { finishRun() } else if status == "busy" { isRunning = true }

        case "session.updated":
            guard let info = props?["info"], info["id"]?.string == sessionID else { return }
            if let t = info["title"]?.string, !t.isEmpty { title = t }

        case "session.error":
            if let sid = props?["sessionID"]?.string, sid != sessionID { return }
            let err = props?["error"]
            if err?["name"]?.string == "MessageAbortedError" { return }
            errorBanner = err?["data"]?["message"]?.string ?? err?["name"]?.string ?? "Ошибка сессии"

        case "permission.updated", "permission.asked":
            guard belongs(props?["sessionID"]), let id = props?["id"]?.string else { return }
            let title = props?["title"]?.string
                ?? props?["permission"]?.string
                ?? props?["type"]?.string
                ?? "Агент запрашивает разрешение"
            let detail = props?["metadata"]?["command"]?.string ?? props?["pattern"]?.string
            permission = PermissionRequest(id: id, title: title, detail: detail)
            Haptics.selection()

        case "permission.replied":
            guard belongs(props?["sessionID"]) else { return }
            permission = nil

        default:
            break
        }
    }

    private func finishRun() {
        guard isRunning else { return }
        isRunning = false
        for i in messages.indices where messages[i].streaming {
            messages[i].isStreaming = false
        }
        Haptics.success()
    }

    private func upsert(part: ChatPart, messageID: String) {
        let index: Int
        if let i = messages.firstIndex(where: { $0.id == messageID }) {
            index = i
        } else {
            messages.append(ChatMessage(id: messageID, role: .assistant, isStreaming: true))
            index = messages.count - 1
        }
        if let p = messages[index].parts.firstIndex(where: { $0.id == part.id }) {
            if messages[index].parts[p] != part { messages[index].parts[p] = part }
        } else {
            messages[index].parts.append(part)
        }
    }

    private func applyDelta(_ delta: String, partID: String, messageID: String) {
        guard let i = messages.firstIndex(where: { $0.id == messageID }) else {
            upsert(part: ChatPart(id: partID, kind: .text(delta)), messageID: messageID)
            return
        }
        if let p = messages[i].parts.firstIndex(where: { $0.id == partID }) {
            switch messages[i].parts[p].kind {
            case .text(let t): messages[i].parts[p].kind = .text(t + delta)
            case .reasoning(let t): messages[i].parts[p].kind = .reasoning(t + delta)
            default: break
            }
        } else {
            messages[i].parts.append(ChatPart(id: partID, kind: .text(delta)))
        }
    }
}
