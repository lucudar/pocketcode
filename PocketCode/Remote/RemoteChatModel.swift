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
    private var contextLimits: [String: Int] = [:]
    private let settings: SettingsStore
    /// Default recovery pacing; tests can run deterministic offline polls without sleeping.
    var recoveryDelayNanoseconds: UInt64 = 3_000_000_000

    init(api: OpenCodeAPI, server: ServerConfig, session: OCSession, settings: SettingsStore) {
        self.api = api
        self.settings = settings
        self.server = server
        self.sessionID = session.id
        super.init()
        title = session.title
        promptID = UserDefaults.standard.string(forKey: promptKey)
    }

    private var promptKey: String { "remotePrompt.\(sessionID)" }

    override var isRemote: Bool { true }
    override var contextLabel: String { server.name }
    override var contextServer: ServerConfig? { server }
    override var supportsEditing: Bool { true }
    override var supportsCompaction: Bool { true }
    override var supportsPrompts: Bool { true }

    override var contextWindow: Int {
        guard let ref = effectiveModel else { return 0 }
        return contextLimits["\(ref.providerID)/\(ref.modelID)"] ?? SettingsStore.guessContextWindow(ref.modelID)
    }

    /// The chosen model, or the server's default one.
    private var effectiveModel: ModelRef? {
        if let model { return model }
        if let last = messages.last(where: { $0.role == .assistant && $0.model != nil })?.model,
           let provider = defaults.first(where: { $0.value == last })?.key ?? defaults.keys.sorted().first {
            return ModelRef(providerID: provider, modelID: last)
        }
        guard let first = defaults.sorted(by: { $0.key < $1.key }).first else { return nil }
        return ModelRef(providerID: first.key, modelID: first.value)
    }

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

    override func appBecameActive() {
        startEvents()
        Task { await reload() }
    }

    override func setPrompt(_ id: String?) {
        promptID = id
        UserDefaults.standard.set(id, forKey: promptKey)
    }

    override func send(_ text: String, attachments: [PendingAttachment]) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty, !isRunning else { return }
        errorBanner = nil
        var localParts: [ChatPart] = attachments.map { ChatPart(kind: .file($0.name)) }
        if !trimmed.isEmpty { localParts.append(ChatPart(kind: .text(trimmed))) }
        let messageID = Self.makeMessageID()
        messages.append(ChatMessage(id: "local-\(messageID)", role: .user, parts: localParts))
        let files = attachments.map { OpenCodeAPI.FilePart(name: $0.name, mime: $0.mime, data: $0.data) }
        isRunning = true
        let model = self.model
        let agent = mode.rawValue
        let system = settings.prompt(forChat: promptID)?.text
        sendTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.api.prompt(self.sessionID, text: trimmed, files: files, model: model, agent: agent, system: system, messageID: messageID)
                await self.reload()
            } catch {
                if Task.isCancelled { return }
                // The connection dropped (e.g. the phone went to sleep) but the server keeps working:
                // follow the session until it's done instead of reporting an error.
                await self.followUntilIdle(messageID: messageID, draft: trimmed, error: error)
            }
            if !Task.isCancelled { self.finishRun(quiet: true) }
        }
    }

    /// OpenCode's ascending message IDs: timestamp/counter prefix and a unique base62 suffix.
    /// Supplying the ID in PromptInput lets HTTP history and SSE acknowledge this send exactly.
    private static func makeMessageID() -> String {
        let milliseconds = UInt64(Date().timeIntervalSince1970 * 1_000)
        let prefix = String(format: "%012llx", (milliseconds << 12) & 0xffffffffffff)
        let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(14)
        return "msg_" + prefix + suffix
    }

    /// Polls the session after the prompt request failed, until the reply is finished.
    private func followUntilIdle(messageID: String, draft: String, error: Error) async {
        var misses = 0
        var attempt = 0
        while !Task.isCancelled && isRunning {
            attempt += 1
            retryNote = attempt == 1 ? nil : "Связь восстанавливается…"
            try? await Task.sleep(nanoseconds: recoveryDelayNanoseconds)
            guard let loaded = try? await api.messages(sessionID) else {
                retryNote = "Нет связи с \(server.name) — жду…"
                continue
            }
            retryNote = nil
            apply(loaded: loaded, revert: nil)
            guard let accepted = loaded.firstIndex(where: { $0.role == .user && $0.id == messageID }) else {
                misses += 1
                // The server never got the message.
                if misses >= 3 {
                    messages.removeAll { $0.id == "local-\(messageID)" }
                    errorBanner = (error as? LLMError)?.message ?? error.localizedDescription
                    restoredDraft = draft
                    Haptics.error()
                    return
                }
                continue
            }
            misses = 0
            if loaded.index(after: accepted) < loaded.endIndex,
               let last = loaded.last, last.role == .assistant, !last.streaming { return }
        }
    }

    override func stop() {
        if isRunning { stopRequested = true }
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

    // MARK: Compaction

    override func compact() {
        guard !isRunning else { return }
        guard let ref = effectiveModel else {
            errorBanner = "Не удалось определить модель для сжатия."
            return
        }
        isRunning = true
        isCompacting = true
        sendTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.api.summarize(self.sessionID, model: ref)
                Haptics.success()
            } catch {
                if !Task.isCancelled {
                    self.errorBanner = "Не удалось сжать контекст: \((error as? LLMError)?.message ?? error.localizedDescription)"
                }
            }
            await self.reload()
            self.isCompacting = false
            self.finishRun(quiet: true)
        }
    }

    // MARK: Editing history (opencode reverts the files too)

    private func serverIndex(_ messageID: String) -> Int? {
        guard !messageID.hasPrefix("local-") else { return nil }
        return messages.firstIndex { $0.id == messageID }
    }

    private func userIndex(atOrBefore index: Int) -> Int? {
        var i = index
        while i >= 0 {
            if messages[i].role == .user { return i }
            i -= 1
        }
        return nil
    }

    private func revertAndSend(from u: Int, text: String) {
        let id = messages[u].id
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.api.revert(self.sessionID, messageID: id)
                if let i = self.messages.firstIndex(where: { $0.id == id }) { self.messages.removeSubrange(i...) }
                self.send(text, attachments: [])
            } catch {
                self.errorBanner = "Не удалось откатить: \((error as? LLMError)?.message ?? error.localizedDescription)"
                Haptics.error()
            }
        }
    }

    override func edit(messageID: String, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isRunning, !trimmed.isEmpty, let u = serverIndex(messageID) else { return }
        revertAndSend(from: u, text: trimmed)
    }

    override func retry(from messageID: String) {
        guard !isRunning, let i = serverIndex(messageID), let u = userIndex(atOrBefore: i) else { return }
        let text = messages[u].plainText
        guard !text.isEmpty else { return }
        revertAndSend(from: u, text: text)
    }

    override func rewind(to messageID: String) {
        guard !isRunning, let u = serverIndex(messageID) else { return }
        let text = messages[u].plainText
        let id = messages[u].id
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.api.revert(self.sessionID, messageID: id)
                if let i = self.messages.firstIndex(where: { $0.id == id }) { self.messages.removeSubrange(i...) }
                self.restoredDraft = text
                Haptics.success()
            } catch {
                self.errorBanner = "Не удалось откатить: \((error as? LLMError)?.message ?? error.localizedDescription)"
            }
        }
    }

    // MARK: Loading

    func reload() async {
        do {
            let loaded = try await api.messages(sessionID)
            let info = try? await api.session(sessionID)
            apply(loaded: loaded, revert: info?["revert"]?["messageID"]?.string)
            if let last = messages.last, last.role == .assistant, last.streaming {
                isRunning = true
            }
        } catch {
            if messages.isEmpty { errorBanner = (error as? LLMError)?.message ?? error.localizedDescription }
        }
    }

    /// Replaces the transcript, hiding messages undone with "revert" and empty service messages.
    private func apply(loaded: [ChatMessage], revert: String?) {
        var list = loaded
        if let revert, let cut = list.firstIndex(where: { $0.id == revert }) {
            list.removeSubrange(cut...)
        }
        list.removeAll { $0.role == .user && $0.parts.isEmpty }
        let pending = messages.filter { $0.id.hasPrefix("local-") }
        let acceptedIDs = Set(list.filter { $0.role == .user }.map(\.id))
        // History from another client (or an older page) is not this request's receipt.
        // Each optimistic ID wraps the exact client-supplied OpenCode message ID.
        let unacknowledged = pending.filter {
            !acceptedIDs.contains(String($0.id.dropFirst("local-".count)))
        }
        messages = list + unacknowledged
        updateContextTokens()
    }

    private func updateContextTokens() {
        if let tokens = messages.last(where: { $0.role == .assistant && ($0.usageTokens ?? 0) > 0 })?.usageTokens {
            contextTokens = tokens
        }
    }

    private func loadModels() async {
        do {
            let result = try await api.modelGroups()
            modelGroups = result.groups
            defaults = result.defaults
            contextLimits = result.limits
            objectWillChange.send()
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

    func handle(_ event: JSONValue) {
        guard let type = event["type"]?.string else { return }
        let props = event["properties"]

        switch type {
        case "message.updated":
            guard let info = props?["info"], belongs(info["sessionID"]), let id = info["id"]?.string else { return }
            if info["role"]?.string == "user" {
                messages.removeAll { $0.id == "local-\(id)" }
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
            updateContextTokens()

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

    private func finishRun(quiet: Bool = false) {
        guard isRunning else { return }
        for i in messages.indices where messages[i].streaming {
            messages[i].isStreaming = false
        }
        updateContextTokens()
        isRunning = false
        if !quiet { Haptics.success() }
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
