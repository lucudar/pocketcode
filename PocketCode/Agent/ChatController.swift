import SwiftUI

/// Common interface for a chat screen. Subclassed by the local agent and the remote opencode client.
@MainActor
class ChatController: ObservableObject {
    @Published var messages: [ChatMessage] = [] {
        didSet { if isRunning { reportLiveActivity() } }
    }
    @Published var isRunning = false {
        didSet { if oldValue != isRunning { runStateChanged() } }
    }
    @Published var title: String = "Новый чат"
    @Published var errorBanner: String?
    @Published var permission: PermissionRequest? {
        didSet { if isRunning { reportLiveActivity() } }
    }
    @Published var mode: AgentMode = .build
    @Published var model: ModelRef?
    @Published var modelGroups: [ModelGroup] = []
    @Published var usageLabel: String?
    @Published var effort: ReasoningEffort = .off
    @Published var terminal: [TerminalEntry] = []
    @Published var sshHostID: String?
    @Published var contextTokens = 0
    @Published var isCompacting = false {
        didSet { if isRunning { reportLiveActivity() } }
    }
    /// Text to put back into the composer (after rewinding to a message).
    @Published var restoredDraft: String?
    /// Shown while the agent reconnects after a dropped connection.
    @Published var retryNote: String? {
        didSet { if isRunning { reportLiveActivity() } }
    }
    /// When the current run started (for the live status and the Dynamic Island timer).
    @Published var runStartedAt: Date?
    /// System prompt chosen for this chat: nil for the default, "none" for no prompt.
    @Published var promptID: String?

    /// Identifies this chat's run for the background keep-alive and the Live Activity.
    let runtimeID = UUID().uuidString
    /// Set by `stop()` so the end of the run reads as stopped rather than finished.
    var stopRequested = false

    init() {}

    var isRemote: Bool { false }
    var modelLabel: String { model?.short ?? "Модель" }
    var contextLabel: String { "" }
    /// The local project this chat works in (nil for remote chats).
    var contextProject: Project? { nil }
    /// The computer this chat runs on (nil for local chats).
    var contextServer: ServerConfig? { nil }
    var sshHost: SSHHostConfig? { nil }
    var supportsEditing: Bool { false }
    var supportsEffort: Bool { false }
    var supportsTerminal: Bool { false }
    var supportsCompaction: Bool { false }
    /// Whether edited or resent messages keep their earlier versions to switch between.
    var supportsVersions: Bool { false }
    var supportsPrompts: Bool { false }
    var contextWindow: Int { 0 }
    /// Folder that relative links in replies resolve against.
    var workspaceRoot: URL? { contextProject?.url }

    func send(_ text: String, attachments: [PendingAttachment]) {}
    func send(_ text: String) { send(text, attachments: []) }
    func stop() {}
    func setMode(_ mode: AgentMode) { self.mode = mode }
    func setModel(_ ref: ModelRef) { self.model = ref }
    func setEffort(_ effort: ReasoningEffort) { self.effort = effort }
    func rename(_ title: String) { self.title = title }
    func respondPermission(_ response: String) { permission = nil }
    func onAppear() {}
    func onDisappear() {}
    func retry(from messageID: String) {}
    func edit(messageID: String, text: String) {}
    func rewind(to messageID: String) {}
    func revertTurn(_ userMessageID: String) {}
    func compact() {}
    func setSSHHost(_ id: String?) {}
    func runShell(_ command: String) {}
    func switchVersion(messageID: String, to index: Int) {}
    func setPrompt(_ id: String?) { promptID = id }
    /// Called when the app comes back to the foreground.
    func appBecameActive() {}

    // MARK: Background, Live Activity, notifications

    private func runStateChanged() {
        if isRunning {
            stopRequested = false
            runStartedAt = Date()
            BackgroundRunner.shared.begin(runtimeID)
            AgentNotifier.requestAuthorizationIfNeeded()
            LiveActivityCenter.shared.start(key: runtimeID, title: title, context: contextLabel, state: liveState())
        } else {
            BackgroundRunner.shared.end(runtimeID)
            let summary = liveState(finished: true)
            LiveActivityCenter.shared.end(key: runtimeID, state: summary)
            if summary.phase != .stopped {
                AgentNotifier.notifyFinished(
                    title: title,
                    body: summary.phase == .failed ? summary.action : lastReplySnippet,
                    failed: summary.phase == .failed
                )
            }
            retryNote = nil
            runStartedAt = nil
        }
    }

    private func reportLiveActivity() {
        LiveActivityCenter.shared.update(key: runtimeID, state: liveState())
    }

    private var lastReplySnippet: String {
        guard let text = messages.last(where: { $0.role == .assistant && !$0.plainText.isEmpty })?.plainText else { return "" }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
    }

    /// The agent's task list: the last successful `todowrite` in the conversation (local or opencode).
    var todos: [AgentTodo] {
        for m in messages.reversed() where m.role == .assistant {
            for tool in m.toolCalls.reversed() where tool.name == "todowrite" && tool.status == .completed {
                return AgentTodo.list(from: tool.inputJSON)
            }
        }
        return []
    }

    /// Every tool call of the current turn, sub-agent calls included.
    var currentTurnTools: [ToolCallInfo] {
        let start = messages.lastIndex { $0.role == .user } ?? -1
        guard start + 1 < messages.count else { return [] }
        var out: [ToolCallInfo] = []
        func collect(_ t: ToolCallInfo) {
            out.append(t)
            t.subCalls?.forEach(collect)
        }
        for m in messages[(start + 1)...] where m.role == .assistant {
            m.toolCalls.forEach(collect)
        }
        return out
    }

    /// What the agent is doing, for the status line above the composer and the Live Activity.
    func liveState(finished: Bool = false) -> AgentActivityAttributes.ContentState {
        let tools = currentTurnTools
        let files = Set(tools.flatMap { $0.changes ?? [] }.map(\.path)).count
        var phase: AgentActivityAttributes.ContentState.Phase = .working
        var action = "Работает…"
        var icon = "sparkle"

        if finished {
            let last = messages.last
            if stopRequested || last?.error == "Остановлено" {
                phase = .stopped
                action = "Остановлено"
            } else if let error = last?.error, last?.role == .assistant {
                phase = .failed
                action = error
            } else {
                phase = .done
                action = tools.isEmpty ? "Ответ готов" : ActionSummary.text(tools)
            }
        } else if let permission {
            phase = .waiting
            action = permission.title
        } else if let retryNote {
            phase = .retrying
            action = retryNote
        } else if isCompacting {
            phase = .compacting
            action = "Сжимает контекст…"
        } else if let tool = tools.last(where: { $0.status == .running || $0.status == .pending }) {
            phase = .working
            action = ActionSummary.activity(tool)
            icon = ToolStyle.of(tool.name).icon
        } else if let last = messages.last, last.role == .assistant, let part = last.parts.last {
            switch part.kind {
            case .reasoning:
                phase = .thinking
                action = "Думает…"
            case .text:
                phase = .writing
                action = "Пишет ответ…"
            default:
                break
            }
        } else {
            phase = .thinking
            action = "Думает…"
        }
        return AgentActivityAttributes.ContentState(
            phase: phase,
            action: String(action.prefix(160)),
            icon: icon,
            steps: tools.count,
            files: files,
            startedAt: runStartedAt ?? Date(),
            endedAt: finished ? Date() : nil
        )
    }

    /// Markdown export of the conversation.
    func exportMarkdown() -> String {
        var out = "# \(title)\n\n"
        for m in messages {
            if let summary = m.compactionSummary {
                out += "---\n\n> Контекст сжат. Сводка:\n\n\(summary)\n\n---\n\n"
                continue
            }
            out += m.role == .user ? "## Вы\n\n" : "## Ассистент\n\n"
            for p in m.parts {
                switch p.kind {
                case .text(let t): out += t + "\n\n"
                case .reasoning, .compaction: break
                case .tool(let t): out += "> `\(t.name)` \(t.subtitle ?? "")\n\n"
                case .file(let f): out += "> 📎 \(f)\n\n"
                case .attachment(let a): out += "> 📎 \(a.name)\n\n"
                }
            }
            if let e = m.error { out += "> ⚠️ \(e)\n\n" }
        }
        return out
    }
}

// MARK: - Local agent

@MainActor
final class LocalChatModel: ChatController {
    let project: Project
    private let settings: SettingsStore
    private var session: ChatSession
    private var task: Task<Void, Never>?
    private var permissionContinuation: CheckedContinuation<String, Never>?
    /// Hosts the user allowed with "Всегда" for this chat.
    private var allowedHosts: Set<String> = []
    private var allowedMCPTools: Set<String> = []
    private var allowAllShell = false
    private let mcp = MCPHub()
    private var ssh: SSHTerminal?

    init(project: Project, session: ChatSession, settings: SettingsStore) {
        self.project = project
        self.settings = settings
        self.session = session
        super.init()
        messages = session.messages
        title = session.title
        mode = session.mode
        model = session.model ?? settings.defaultModel
        effort = session.effort ?? settings.defaultEffort
        sshHostID = session.sshHostID
        contextTokens = session.contextTokens ?? 0
        promptID = session.promptID
        modelGroups = settings.modelGroups()
        updateUsage()
    }

    override var contextLabel: String { project.name }
    override var contextProject: Project? { project }
    override var sshHost: SSHHostConfig? { settings.sshHost(sshHostID) }
    override var supportsEditing: Bool { true }
    override var supportsEffort: Bool { true }
    override var supportsTerminal: Bool { true }
    override var supportsCompaction: Bool { true }
    override var supportsVersions: Bool { true }
    override var supportsPrompts: Bool { true }
    override var contextWindow: Int { settings.contextWindow(for: settings.resolve(model)?.modelID) }

    override var modelLabel: String {
        settings.resolve(model)?.modelID.split(separator: "/").last.map(String.init) ?? "Выберите модель"
    }

    override func onAppear() {
        modelGroups = settings.modelGroups()
        if settings.resolve(model) == nil { model = settings.defaultModel }
    }

    /// Also called when a screen is pushed over the chat (files, settings), so a pending permission
    /// request stays open; it is rejected when the user opens another chat (see ChatControllerCache).
    override func onDisappear() {
        persist()
    }

    // MARK: Permissions

    override func respondPermission(_ response: String) {
        permission = nil
        let continuation = permissionContinuation
        permissionContinuation = nil
        continuation?.resume(returning: response)
    }

    /// Requests are queued: sub-agents running in parallel ask one at a time.
    private func askPermission(_ request: PermissionRequest) async -> String {
        while permissionContinuation != nil {
            if Task.isCancelled { return "reject" }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        if Task.isCancelled { return "reject" }
        return await withCheckedContinuation { continuation in
            permissionContinuation = continuation
            permission = request
            Haptics.tap()
        }
    }

    /// Network access is the one way project data could leave the device besides the model
    /// provider, so every new host needs the user's explicit OK. Returns a denial result or nil.
    private func authorizeWebFetch(_ call: LLMToolCall) async -> ToolResult? {
        let target: URL
        do {
            let args = JSONValue.parse(call.arguments) ?? .object([:])
            target = try WorkspaceTools.webTarget(args["url"]?.string)
        } catch {
            return ToolResult(output: "Error: \(error.localizedDescription)", isError: true, title: nil)
        }
        let host = (target.host ?? "").lowercased()
        if allowedHosts.contains(host) { return nil }
        let answer = await askPermission(PermissionRequest(
            id: call.id,
            title: "Открыть страницу на \(host)?",
            detail: target.absoluteString
        ))
        switch answer {
        case "always":
            allowedHosts.insert(host)
            return nil
        case "once":
            return nil
        default:
            return ToolResult(output: "Error: пользователь запретил доступ к \(host)", isError: true, title: host)
        }
    }

    private func authorizeShell(_ command: String, callID: String) async -> Bool {
        if allowAllShell { return true }
        let answer = await askPermission(PermissionRequest(
            id: callID,
            title: "Выполнить команду на \(sshHost?.name ?? "сервере")?",
            detail: command
        ))
        if answer == "always" { allowAllShell = true }
        return answer == "always" || answer == "once"
    }

    private func authorizeMCP(_ call: LLMToolCall, entryName: String) async -> Bool {
        if allowedMCPTools.contains(call.name) { return true }
        let args = JSONValue.parse(call.arguments)?.prettyString ?? call.arguments
        let answer = await askPermission(PermissionRequest(
            id: call.id,
            title: "Вызвать инструмент MCP «\(entryName)»?",
            detail: String(args.prefix(300))
        ))
        if answer == "always" { allowedMCPTools.insert(call.name) }
        return answer == "always" || answer == "once"
    }

    // MARK: Settings of this chat

    override func setMode(_ mode: AgentMode) {
        if mode != self.mode {
            allowAllShell = false
            allowedMCPTools = []
        }
        self.mode = mode
        persist()
    }

    override func setModel(_ ref: ModelRef) {
        model = ref
        persist()
    }

    override func setEffort(_ effort: ReasoningEffort) {
        self.effort = effort
        persist()
    }

    override func setPrompt(_ id: String?) {
        promptID = id
        persist()
    }

    override func setSSHHost(_ id: String?) {
        guard id != sshHostID else { return }
        sshHostID = id
        let old = ssh
        ssh = nil
        allowAllShell = false
        Task { await old?.disconnect() }
        persist(force: !messages.isEmpty)
        if id != nil { Task { await connectTerminal() } }
    }

    private func connectTerminal() async {
        guard let terminal = terminalSession() else { return }
        do {
            try await terminal.connect()
            Haptics.success()
        } catch {
            errorBanner = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    override func rename(_ title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        self.title = t
        persist(force: true)
    }

    override func stop() {
        if isRunning { stopRequested = true }
        task?.cancel()
        if permissionContinuation != nil { respondPermission("reject") }
    }

    // MARK: Sending

    override func send(_ text: String, attachments: [PendingAttachment]) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty, !isRunning else { return }

        if trimmed.hasPrefix("!"), attachments.isEmpty {
            runShell(String(trimmed.dropFirst()))
            return
        }
        guard settings.resolve(model) != nil else {
            errorBanner = "Сначала добавьте провайдера и модель в настройках."
            Haptics.error()
            return
        }
        errorBanner = nil
        var parts: [ChatPart] = []
        for pending in attachments {
            do {
                parts.append(ChatPart(kind: .attachment(try AttachmentStore.save(pending, root: project.url))))
            } catch {
                errorBanner = "Не удалось сохранить «\(pending.name)»: \(error.localizedDescription)"
            }
        }
        if !trimmed.isEmpty { parts.append(ChatPart(kind: .text(trimmed))) }
        if messages.isEmpty {
            title = Self.makeTitle(trimmed.isEmpty ? (attachments.first?.name ?? "Вложение") : trimmed)
        }
        messages.append(ChatMessage(role: .user, parts: parts))
        persist()
        startAgent()
    }

    private func startAgent() {
        // Reserve the run before yielding to the Task: a second send/rewind must not
        // start another agent against the same messages and files in this gap.
        guard !isRunning else { return }
        isRunning = true
        task = Task { [weak self] in
            await self?.runAgent()
        }
    }

    private static func makeTitle(_ text: String) -> String {
        let firstLine = text.components(separatedBy: .newlines).first ?? text
        let t = firstLine.trimmingCharacters(in: .whitespaces)
        return t.count > 48 ? String(t.prefix(48)) + "…" : t
    }

    private func updateUsage() {
        let total = session.inputTokens + session.outputTokens
        usageLabel = total > 0 ? "\(Fmt.tokens(session.inputTokens)) ↑ · \(Fmt.tokens(session.outputTokens)) ↓" : nil
    }

    /// Set when the chat (or its project) is deleted or moved: nothing more is written to disk.
    private var detached = false

    /// Writes the chat to disk now (before it is moved or its project renamed).
    func saveNow() {
        persist()
    }

    /// Stops the run and stops saving, so a deleted chat or project is not written back.
    func detach() {
        detached = true
        stop()
    }

    private func persist(force: Bool = false) {
        guard !detached, force || !messages.isEmpty else { return }
        session.messages = messages
        session.title = title
        session.mode = mode
        session.model = model
        session.effort = effort
        session.sshHostID = sshHostID
        session.contextTokens = contextTokens
        session.promptID = promptID
        session.updatedAt = Date()
        SessionStore.save(session, project: project.url)
    }

    // MARK: Editing history

    private func userIndex(atOrBefore index: Int) -> Int? {
        var i = index
        while i >= 0 {
            if messages[i].role == .user && messages[i].toolCalls.isEmpty { return i }
            i -= 1
        }
        return nil
    }

    /// Undoes file changes made in `range`, newest first. Returns how many were undone.
    @discardableResult
    private func revertChanges(in range: Range<Int>) -> Int {
        let tools = WorkspaceTools(root: project.url)
        var count = 0
        var failures: [String] = []

        func revert(_ info: inout ToolCallInfo) {
            if var subs = info.subCalls {
                for i in subs.indices.reversed() { revert(&subs[i]) }
                info.subCalls = subs
            }
            guard var changes = info.changes else { return }
            for i in changes.indices.reversed() where changes[i].reverted != true {
                do {
                    try tools.revert(changes[i])
                    changes[i].reverted = true
                    count += 1
                } catch {
                    failures.append(changes[i].path)
                }
            }
            info.changes = changes
        }

        for m in range.reversed() where messages.indices.contains(m) {
            for p in messages[m].parts.indices.reversed() {
                if case .tool(var info) = messages[m].parts[p].kind {
                    revert(&info)
                    messages[m].parts[p].kind = .tool(info)
                }
            }
        }
        if !failures.isEmpty {
            errorBanner = "Не удалось отменить: " + failures.prefix(3).joined(separator: ", ")
        }
        return count
    }

    override func revertTurn(_ userMessageID: String) {
        guard !isRunning, let u = messages.firstIndex(where: { $0.id == userMessageID }) else { return }
        var end = u + 1
        while end < messages.count, !(messages[end].role == .user && messages[end].toolCalls.isEmpty) { end += 1 }
        let n = revertChanges(in: u..<end)
        if n > 0 { Haptics.success() }
        persist()
    }

    override func retry(from messageID: String) {
        guard !isRunning, let i = messages.firstIndex(where: { $0.id == messageID }),
              let u = userIndex(atOrBefore: i) else { return }
        replaceTail(from: u, with: messages[u].parts)
    }

    override func edit(messageID: String, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isRunning, !trimmed.isEmpty, let u = messages.firstIndex(where: { $0.id == messageID }) else { return }
        let attachments = messages[u].parts.filter {
            if case .attachment = $0.kind { return true }
            return false
        }
        if u == 0 { title = Self.makeTitle(trimmed) }
        replaceTail(from: u, with: attachments + [ChatPart(kind: .text(trimmed))])
    }

    /// Starts a new version of the conversation from the user message at `u`.
    /// The current tail is undone and kept as an earlier version the user can switch back to.
    private func replaceTail(from u: Int, with parts: [ChatPart]) {
        revertChanges(in: u..<messages.count)
        let old = messages[u]
        var versions = old.branches ?? []
        let hasReply = messages[(u + 1)...].contains { !$0.parts.isEmpty }
        if hasReply || old.plainText != ChatMessage(role: .user, parts: parts).plainText {
            var archived = Array(messages[u...])
            archived[0].branches = nil
            archived[0].branchPosition = nil
            versions.insert(archived, at: min(old.versionIndex, versions.count))
        }
        var fresh = ChatMessage(role: .user, parts: parts.map { ChatPart(kind: $0.kind) })
        if !versions.isEmpty {
            fresh.branches = versions
            fresh.branchPosition = versions.count
        }
        messages.removeSubrange(u...)
        messages.append(fresh)
        errorBanner = nil
        persist()
        startAgent()
    }

    override func switchVersion(messageID: String, to index: Int) {
        guard !isRunning, let u = messages.firstIndex(where: { $0.id == messageID }) else { return }
        let current = messages[u]
        guard let branches = current.branches, !branches.isEmpty,
              index >= 0, index <= branches.count, index != current.versionIndex else { return }
        revertChanges(in: u..<messages.count)
        var live = Array(messages[u...])
        live[0].branches = nil
        live[0].branchPosition = nil
        var all = branches
        all.insert(live, at: current.versionIndex)
        var target = all.remove(at: index)
        reapplyChanges(in: &target)
        target[0].branches = all
        target[0].branchPosition = index
        messages.removeSubrange(u...)
        messages.append(contentsOf: target)
        errorBanner = nil
        persist()
        Haptics.tap()
    }

    /// Redoes the file changes of a version being switched back to, oldest first.
    private func reapplyChanges(in tail: inout [ChatMessage]) {
        let tools = WorkspaceTools(root: project.url)
        var failures: [String] = []

        func redo(_ info: inout ToolCallInfo) {
            if var changes = info.changes {
                for i in changes.indices where changes[i].reverted == true {
                    do {
                        try tools.reapply(changes[i])
                        changes[i].reverted = nil
                    } catch {
                        failures.append(changes[i].path)
                    }
                }
                info.changes = changes
            }
            if var subs = info.subCalls {
                for i in subs.indices { redo(&subs[i]) }
                info.subCalls = subs
            }
        }

        for m in tail.indices {
            for p in tail[m].parts.indices {
                if case .tool(var info) = tail[m].parts[p].kind {
                    redo(&info)
                    tail[m].parts[p].kind = .tool(info)
                }
            }
        }
        if !failures.isEmpty {
            errorBanner = "Не удалось вернуть: " + failures.prefix(3).joined(separator: ", ")
        }
    }

    override func rewind(to messageID: String) {
        guard !isRunning, let u = messages.firstIndex(where: { $0.id == messageID }) else { return }
        let text = messages[u].plainText
        revertChanges(in: u..<messages.count)
        messages.removeSubrange(u...)
        errorBanner = nil
        persist(force: true)
        restoredDraft = text
        Haptics.success()
    }

    // MARK: Terminal

    private func terminalSession() -> SSHTerminal? {
        guard let host = sshHost else { return nil }
        if let ssh, ssh.host == host { return ssh }
        let terminal = SSHTerminal(host: host, secret: settings.sshSecret(host.id), passphrase: settings.sshPassphrase(host.id))
        ssh = terminal
        return terminal
    }

    /// Runs a command on the attached server and mirrors it in the terminal panel.
    private func executeShell(_ command: String, timeout: Int, byAgent: Bool) async -> ToolResult {
        guard let terminal = terminalSession() else {
            return ToolResult(output: "Error: к чату не подключён сервер. Попросите пользователя подключить терминал.", isError: true, title: nil)
        }
        let entry = TerminalEntry(command: command, byAgent: byAgent)
        self.terminal.append(entry)
        func update(_ change: (inout TerminalEntry) -> Void) {
            if let i = self.terminal.firstIndex(where: { $0.id == entry.id }) { change(&self.terminal[i]) }
        }
        do {
            let result = try await terminal.run(command, timeout: timeout)
            update {
                $0.output = result.output
                $0.exitCode = result.exitCode
                $0.cwd = result.cwd
                $0.running = false
            }
            var out = result.output.trimmingCharacters(in: .newlines)
            if out.count > 30_000 { out = "… (начало обрезано)\n" + String(out.suffix(30_000)) }
            if out.isEmpty { out = "(нет вывода)" }
            out += "\n[код выхода \(result.exitCode) · \(result.cwd)]"
            return ToolResult(output: out, isError: result.exitCode != 0, title: command)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            update {
                $0.output = message
                $0.exitCode = -1
                $0.running = false
            }
            return ToolResult(output: "Error: \(message)", isError: true, title: command)
        }
    }

    override func runShell(_ command: String) {
        let cmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty, !isRunning else { return }
        guard sshHost != nil else {
            errorBanner = "Подключите сервер через «+» → Терминал, чтобы выполнять команды."
            Haptics.error()
            return
        }
        let callID = "shell-" + UUID().uuidString
        let input = JSONValue.object(["command": .string(cmd)]).compactString
        var info = ToolCallInfo(callID: callID, name: "bash", input: input, output: nil, status: .running, title: nil, errorText: nil)
        info.startedAt = Date()
        if messages.isEmpty { title = Self.makeTitle(cmd) }
        messages.append(ChatMessage(role: .user, parts: [ChatPart(id: callID, kind: .tool(info))]))
        let index = messages.count - 1
        isRunning = true
        task = Task { [weak self] in
            guard let self else { return }
            let result = await self.executeShell(cmd, timeout: 300, byAgent: false)
            self.messages[index].updateTool(callID) {
                $0.status = result.isError ? .error : .completed
                $0.output = result.output
                $0.endedAt = Date()
                if result.isError { $0.errorText = result.output }
            }
            self.isRunning = false
            self.persist()
        }
    }

    // MARK: Context

    private var needsCompaction: Bool {
        settings.autoCompact && contextWindow > 0 && contextTokens > Int(Double(contextWindow) * 0.8)
    }

    override func compact() {
        guard !isRunning, let resolved = settings.resolve(model) else { return }
        let client = LLMFactory.client(provider: resolved.provider, model: resolved.modelID, apiKey: settings.apiKey(for: resolved.provider.id))
        isRunning = true
        task = Task { [weak self] in
            guard let self else { return }
            if await self.performCompaction(client: client) { Haptics.success() }
            self.isRunning = false
            self.persist()
        }
    }

    /// Summarizes the conversation so it fits the context window again.
    /// When the latest user turn is small, it is kept word for word and only what came before
    /// is summarized; otherwise everything is.
    private func performCompaction(client: LLMClient) async -> Bool {
        let lastSummary = messages.lastIndex { $0.compactionSummary != nil } ?? -1
        let lastUser = messages.lastIndex { $0.role == .user && $0.toolCalls.isEmpty }
        var cut = messages.count
        if let u = lastUser, u > lastSummary + 1 {
            let tail = Self.estimateTokens(llmHistory(Array(messages[u...]), includeThinking: false))
            if contextWindow > 0 && tail < Int(Double(contextWindow) * 0.35) { cut = u }
        }

        // Long tool outputs are trimmed so the summarization request itself fits.
        let history = llmHistory(Array(messages[..<cut]), includeThinking: false, outputLimit: 2_000)
        guard !history.isEmpty else { return false }
        isCompacting = true
        defer { isCompacting = false }
        var request = history
        request.append(LLMMessage(role: .user, text: AgentPrompt.compactionRequest))
        do {
            let summary = try await client.complete(system: AgentPrompt.compactionSystem, messages: request)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !summary.isEmpty, !Task.isCancelled else { return false }
            let marker = ChatMessage(role: .assistant, parts: [ChatPart(kind: .compaction(summary))])
            messages.insert(marker, at: cut)
            contextTokens = Self.estimateTokens(llmHistory(messages, includeThinking: false)) + 2_000
            persist()
            return true
        } catch {
            if !Task.isCancelled {
                errorBanner = "Не удалось сжать контекст: \((error as? LLMError)?.message ?? error.localizedDescription)"
            }
            return false
        }
    }

    private static func estimateTokens(_ history: [LLMMessage]) -> Int {
        var chars = 0
        for m in history {
            chars += m.text.count + (m.reasoning?.count ?? 0)
            chars += m.toolCalls.reduce(0) { $0 + $1.arguments.count }
            chars += m.images.count * 6_000
        }
        return chars / 4
    }

    /// Dropped connections and overloaded servers are worth another try; bad keys and requests are not.
    private static func isTransient(_ error: Error) -> Bool {
        if let url = error as? URLError {
            switch url.code {
            case .networkConnectionLost, .notConnectedToInternet, .timedOut, .cannotConnectToHost,
                 .cannotFindHost, .dnsLookupFailed, .secureConnectionFailed, .dataNotAllowed,
                 .internationalRoamingOff, .callIsActive, .backgroundSessionWasDisconnected,
                 .cannotLoadFromNetwork, .resourceUnavailable, .badServerResponse, .zeroByteResource:
                return true
            default:
                return false
            }
        }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain { return true }
        if ns.domain == NSPOSIXErrorDomain { return true }
        let text = ((error as? LLMError)?.message ?? error.localizedDescription).lowercased()
        let markers = ["(429)", "http 500", "http 502", "http 503", "http 504", "http 520", "http 522", "http 524", "http 529",
                       "overloaded", "rate limit", "temporarily", "try again", "connection", "соединени", "stream ended", "timed out"]
        return markers.contains { text.contains($0) }
    }

    private static func isContextOverflow(_ error: Error) -> Bool {
        let text = ((error as? LLMError)?.message ?? error.localizedDescription).lowercased()
        let markers = ["context length", "context_length", "maximum context", "context window", "prompt is too long",
                       "too many tokens", "input is too long", "reduce the length", "exceeds the maximum", "token limit"]
        return markers.contains { text.contains($0) }
    }

    // MARK: Agent loop

    struct Context {
        let client: LLMClient
        let resolved: ResolvedModel
        let tools: WorkspaceTools
        let specs: [LLMToolSpec]
        let subSpecs: [LLMToolSpec]
        let system: String
        let subSystem: String
        let options: LLMOptions

        var allowed: Set<String> { Set(specs.map(\.name)) }
        var subAllowed: Set<String> { Set(subSpecs.map(\.name)) }
    }

    private func makeContext(_ resolved: ResolvedModel) async -> Context {
        let client = LLMFactory.client(provider: resolved.provider, model: resolved.modelID, apiKey: settings.apiKey(for: resolved.provider.id))
        await mcp.load(servers: settings.mcpServers) { [settings] id in settings.mcpHeader(id) }
        let host = sshHost
        var base = WorkspaceTools.specs(mode: mode)
        // Plan mode stays read-only: no shell, and no MCP tools (they may change things).
        if host != nil && mode == .build { base.append(Self.bashSpec) }
        if mode == .build { base += mcp.specs }
        let mcpNames = mode == .build ? settings.mcpServers.filter(\.enabled).map(\.name) : []
        return Context(
            client: client,
            resolved: resolved,
            tools: WorkspaceTools(root: project.url),
            specs: base + [Self.taskSpec, AgentTodo.toolSpec],
            subSpecs: base,
            system: AgentPrompt.system(project: project, mode: mode, custom: settings.prompt(forChat: promptID)?.text ?? "",
                                       shell: host, mcpServers: mcpNames, mcpProblems: mcp.problems),
            subSystem: AgentPrompt.subagent(project: project, mode: mode, shell: host),
            options: LLMOptions(effort: effort)
        )
    }

    private func runAgent() async {
        defer {
            retryNote = nil
            isRunning = false
            persist()
        }
        guard !Task.isCancelled, let resolved = settings.resolve(model) else { return }
        let ctx = await makeContext(resolved)
        var failures = 0
        var compactedForOverflow = false
        let maxRetries = 5

        while !Task.isCancelled {
            if needsCompaction {
                guard await performCompaction(client: ctx.client) else { return }
            }
            switch await runStep(ctx) {
            case .finished:
                Haptics.success()
                return
            case .failed:
                return
            case .continue:
                failures = 0
                retryNote = nil
                continue
            case .overflow(let message):
                if !compactedForOverflow, await performCompaction(client: ctx.client) {
                    compactedForOverflow = true
                    continue
                }
                showFailure(message)
                return
            case .transient(let message):
                failures += 1
                guard failures <= maxRetries else {
                    showFailure(message)
                    return
                }
                let delay = min(30, 2 << (failures - 1))
                for left in stride(from: delay, to: 0, by: -1) {
                    if Task.isCancelled { return }
                    retryNote = "Нет связи — повтор через \(left) с (\(failures)/\(maxRetries))"
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
                retryNote = "Переподключение… (\(failures)/\(maxRetries))"
            }
        }
    }

    private func showFailure(_ message: String) {
        var m = ChatMessage(role: .assistant, model: settings.resolve(model)?.modelID)
        m.error = message
        messages.append(m)
        Haptics.error()
    }

    enum StepOutcome {
        case finished, failed, `continue`
        /// The step failed for a reason worth retrying; its partial reply was dropped.
        case transient(String)
        /// The request didn't fit the model's context window.
        case overflow(String)
    }

    func runStep(_ ctx: Context) async -> StepOutcome {
        let history = llmHistory(messages, includeThinking: true)
        var current = ChatMessage(role: .assistant, model: ctx.resolved.modelID, isStreaming: true)
        messages.append(current)
        let index = messages.count - 1
        var calls: [LLMToolCall] = []
        var lastFlush = Date.distantPast
        var parser = ThinkTagParser()
        var thinkStart: Date?
        var gotUsage = false

        func apply(_ pieces: [ThinkTagParser.Piece]) {
            for piece in pieces {
                switch piece {
                case .text(let s):
                    if let start = thinkStart, current.thinkingSeconds == nil {
                        current.thinkingSeconds = Date().timeIntervalSince(start)
                    }
                    current.appendText(s)
                case .reasoning(let s):
                    if thinkStart == nil { thinkStart = Date() }
                    current.appendReasoning(s)
                }
            }
        }

        do {
            for try await event in ctx.client.stream(system: ctx.system, messages: history, tools: ctx.specs, options: ctx.options) {
                switch event {
                case .text(let t):
                    apply(parser.feed(t))
                case .reasoning(let t):
                    apply([.reasoning(t)])
                case .reasoningSignature(let sig):
                    current.thinkingSignature = (current.thinkingSignature ?? "") + sig
                case .toolCall(let call):
                    if let start = thinkStart, current.thinkingSeconds == nil {
                        current.thinkingSeconds = Date().timeIntervalSince(start)
                    }
                    calls.append(call)
                    let info = ToolCallInfo(callID: call.id, name: call.name, input: call.arguments, output: nil, status: .pending, title: nil, errorText: nil)
                    current.parts.append(ChatPart(id: call.id, kind: .tool(info)))
                case .usage(let input, let output):
                    session.inputTokens += input
                    session.outputTokens += output
                    contextTokens = input + output
                    gotUsage = true
                    updateUsage()
                case .finished(let reason):
                    current.stopReason = reason
                }
                let now = Date()
                if now.timeIntervalSince(lastFlush) > 0.05 {
                    messages[index] = current
                    lastFlush = now
                }
            }
            apply(parser.flush())
        } catch {
            let cancelled = Task.isCancelled || error is CancellationError
            let message = (error as? LLMError)?.message ?? error.localizedDescription
            if !cancelled && (Self.isTransient(error) || Self.isContextOverflow(error)) {
                // Drop the half-written reply; the step is retried from the same history.
                if index < messages.count, messages[index].id == current.id { messages.remove(at: index) }
                return Self.isContextOverflow(error) ? .overflow(message) : .transient(message)
            }
            if !cancelled {
                current.error = message
                Haptics.error()
            }
            current.cancelPendingTools()
            current.isStreaming = false
            messages[index] = current
            return .failed
        }

        if let start = thinkStart, current.thinkingSeconds == nil {
            current.thinkingSeconds = Date().timeIntervalSince(start)
        }
        if !gotUsage {
            contextTokens = Self.estimateTokens(history) + current.plainText.count / 4
        }
        messages[index] = current

        if Task.isCancelled {
            messages[index].cancelPendingTools()
            messages[index].isStreaming = false
            return .failed
        }

        // Even a syntactically valid tool call may be only part of a cut response.
        // Stop the entire step before executing any of its calls.
        if LLMStopReason.isOutputLimit(current.stopReason) {
            messages[index].error = LLMStopReason.outputLimitNote
            messages[index].cancelPendingTools(reason: LLMStopReason.outputLimitNote)
            messages[index].isStreaming = false
            return .failed
        }

        if calls.isEmpty {
            messages[index].isStreaming = false
            if messages[index].parts.isEmpty && messages[index].error == nil {
                messages[index].error = "Модель вернула пустой ответ."
            }
            return .finished
        }

        let subagentCalls = calls.filter { $0.name == "task" }
        for call in calls where call.name != "task" {
            if Task.isCancelled { break }
            messages[index].updateTool(call.id) {
                $0.status = .running
                $0.startedAt = Date()
            }
            let result = await execute(call, ctx: ctx, allowed: ctx.allowed)
            finish(call.id, in: index, with: result)
        }
        if !subagentCalls.isEmpty && !Task.isCancelled {
            await withTaskGroup(of: Void.self) { group in
                for call in subagentCalls {
                    group.addTask { await self.runSubagent(call, index: index, ctx: ctx) }
                }
            }
        }
        messages[index].cancelPendingTools()
        messages[index].isStreaming = false
        persist()
        return Task.isCancelled ? .failed : .continue
    }

    private func finish(_ callID: String, in index: Int, with result: ToolResult) {
        messages[index].updateTool(callID) { info in
            info.status = result.isError ? .error : .completed
            info.output = result.output
            info.title = result.title
            info.endedAt = Date()
            if !result.changes.isEmpty { info.changes = result.changes }
            if result.isError { info.errorText = result.output }
        }
        if !result.isError && !result.changes.isEmpty { Haptics.soft() }
    }

    /// Runs one tool call, asking the user first where the call reaches outside the project.
    private func execute(_ call: LLMToolCall, ctx: Context, allowed: Set<String>) async -> ToolResult {
        // Only tools offered in this request may run (e.g. no writes in plan mode).
        guard allowed.contains(call.name) else {
            return ToolResult(output: "Error: инструмент \(call.name) недоступен в этом режиме", isError: true, title: nil)
        }
        if call.name == "webfetch", let denial = await authorizeWebFetch(call) {
            return denial
        }
        if call.name == "bash" {
            let args = JSONValue.parse(call.arguments) ?? .object([:])
            let command = args["command"]?.string ?? ""
            guard !command.isEmpty else { return ToolResult(output: "Error: пустая команда", isError: true, title: nil) }
            guard await authorizeShell(command, callID: call.id) else {
                return ToolResult(output: "Error: пользователь отклонил команду", isError: true, title: command)
            }
            let timeout = min(max(args["timeout"]?.int ?? 120, 5), 1800)
            return await executeShell(command, timeout: timeout, byAgent: true)
        }
        if call.name == "todowrite" {
            do {
                let list = try AgentTodo.validate(JSONValue.parse(call.arguments))
                let open = list.filter(\.isOpen).count
                return ToolResult(output: AgentTodo.summary(list), isError: false,
                                  title: open > 0 ? "\(list.count - open) из \(list.count)" : "все выполнены")
            } catch {
                let message = (error as? LLMError)?.message ?? error.localizedDescription
                return ToolResult(output: "Error: \(message)", isError: true, title: nil)
            }
        }
        if call.name.hasPrefix("mcp__") {
            let label = mcp.entries[call.name]?.toolName ?? call.name
            guard await authorizeMCP(call, entryName: label) else {
                return ToolResult(output: "Error: пользователь отклонил вызов", isError: true, title: label)
            }
            return await mcp.run(name: call.name, arguments: call.arguments)
        }
        if Task.isCancelled { return ToolResult(output: "Отменено", isError: true, title: nil) }
        return await ctx.tools.run(name: call.name, arguments: call.arguments)
    }

    // MARK: Sub-agents

    private func runSubagent(_ call: LLMToolCall, index: Int, ctx: Context) async {
        let args = JSONValue.parse(call.arguments) ?? .object([:])
        let prompt = args["prompt"]?.string ?? ""
        messages[index].updateTool(call.id) {
            $0.status = .running
            $0.startedAt = Date()
            $0.subCalls = []
        }
        guard !prompt.isEmpty else {
            finish(call.id, in: index, with: ToolResult(output: "Error: пустое задание", isError: true, title: nil))
            return
        }

        var history = [LLMMessage(role: .user, text: prompt)]
        var changes: [FileChange] = []
        var report = ""
        var failures = 0
        while !Task.isCancelled {
            do {
                var text = ""
                var reasoning = ""
                var signature = ""
                var stopReason: String?
                var calls: [LLMToolCall] = []
                var parser = ThinkTagParser()
                for try await event in ctx.client.stream(system: ctx.subSystem, messages: history, tools: ctx.subSpecs, options: ctx.options) {
                    switch event {
                    case .text(let t):
                        for piece in parser.feed(t) {
                            switch piece {
                            case .text(let s): text += s
                            case .reasoning(let s): reasoning += s
                            }
                        }
                    case .reasoning(let t): reasoning += t
                    case .reasoningSignature(let s): signature += s
                    case .toolCall(let c): calls.append(c)
                    case .usage(let input, let output):
                        session.inputTokens += input
                        session.outputTokens += output
                        updateUsage()
                    case .finished(let reason): stopReason = reason
                    }
                }
                for piece in parser.flush() {
                    if case .text(let s) = piece { text += s }
                }
                // A cut sub-agent report is not a successful task result. Do not
                // execute its tool calls or feed a partial report to the parent.
                if LLMStopReason.isOutputLimit(stopReason) {
                    finish(call.id, in: index, with: ToolResult(
                        output: "Error: \(LLMStopReason.outputLimitNote)", isError: true, title: nil
                    ))
                    return
                }
                history.append(LLMMessage(role: .assistant, text: text, toolCalls: calls,
                                          reasoning: reasoning.isEmpty ? nil : reasoning,
                                          reasoningSignature: signature.isEmpty ? nil : signature))
                if calls.isEmpty {
                    report = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    break
                }
                for c in calls {
                    if Task.isCancelled { break }
                    var info = ToolCallInfo(callID: c.id, name: c.name, input: c.arguments, output: nil, status: .running, title: nil, errorText: nil)
                    info.startedAt = Date()
                    messages[index].updateTool(call.id) { $0.subCalls = ($0.subCalls ?? []) + [info] }
                    let result = await execute(c, ctx: ctx, allowed: ctx.subAllowed)
                    changes += result.changes
                    messages[index].updateTool(call.id) { parent in
                        guard var subs = parent.subCalls, let i = subs.firstIndex(where: { $0.callID == c.id }) else { return }
                        subs[i].status = result.isError ? .error : .completed
                        subs[i].output = String(result.output.prefix(4000))
                        subs[i].title = result.title
                        subs[i].endedAt = Date()
                        if !result.changes.isEmpty { subs[i].changes = result.changes }
                        parent.subCalls = subs
                    }
                    history.append(LLMMessage(role: .tool, text: result.output, toolCallID: c.id, isError: result.isError))
                }
                failures = 0
            } catch {
                if Task.isCancelled { return }
                failures += 1
                if Self.isTransient(error) && failures <= 4 {
                    try? await Task.sleep(nanoseconds: UInt64(2 << (failures - 1)) * 1_000_000_000)
                    continue
                }
                let message = (error as? LLMError)?.message ?? error.localizedDescription
                finish(call.id, in: index, with: ToolResult(output: "Error: \(message)", isError: true, title: nil))
                return
            }
        }
        if Task.isCancelled { return }
        // Changes live on the sub-calls; the parent only reports.
        messages[index].updateTool(call.id) { info in
            info.status = .completed
            info.endedAt = Date()
            info.output = report.isEmpty ? "(агент не вернул отчёт)" : report
        }
        if !changes.isEmpty { Haptics.soft() }
    }

    private static let taskSpec = LLMToolSpec(
        name: "task",
        description: "Launch a sub-agent that works on its own with the same tools and reports back. Use it for independent pieces of work (researching a part of the codebase, implementing a separate module, reviewing). Several `task` calls in one response run in parallel. The sub-agent sees nothing of this conversation, so the prompt must be self-contained.",
        parameters: [
            "type": "object",
            "properties": [
                "description": ["type": "string", "description": "3-6 word summary shown to the user"],
                "prompt": ["type": "string", "description": "Complete, self-contained instructions and what to report back"],
            ] as [String: Any],
            "required": ["description", "prompt"],
        ]
    )

    private static let bashSpec = LLMToolSpec(
        name: "bash",
        description: "Run a shell command on the user's server over SSH and return its output and exit code. Non-interactive: no TTY, stdin is closed, so avoid editors, pagers and prompts (use -y flags, `git --no-pager`). The working directory persists between calls.",
        parameters: [
            "type": "object",
            "properties": [
                "command": ["type": "string", "description": "Shell command to run"],
                "description": ["type": "string", "description": "What the command does, in a few words"],
                "timeout": ["type": "integer", "description": "Seconds before giving up (default 120, max 1800)"],
            ] as [String: Any],
            "required": ["command"],
        ]
    )

    // MARK: History for the model

    /// Converts the UI transcript into provider-agnostic LLM messages, starting from the last summary.
    /// Tool outputs older than the last two user turns are trimmed to `staleLimit` characters, and
    /// every output to `outputLimit` when given, so long sessions don't fill the context with stale logs.
    func llmHistory(_ messages: [ChatMessage], includeThinking: Bool, outputLimit: Int? = nil) -> [LLMMessage] {
        var out: [LLMMessage] = []
        var start = 0
        let staleLimit = 3_000
        let userIndices = messages.indices.filter { messages[$0].role == .user && messages[$0].toolCalls.isEmpty }
        let freshFrom = userIndices.count >= 2 ? userIndices[userIndices.count - 2] : 0
        func trimmed(_ text: String, at index: Int) -> String {
            let limit = outputLimit ?? (index < freshFrom ? staleLimit : Int.max)
            guard text.count > limit else { return text }
            let head = text.prefix(limit * 2 / 3)
            let tail = text.suffix(limit / 3)
            return "\(head)\n… [вывод сокращён: \(text.count - head.count - tail.count) символов] …\n\(tail)"
        }
        if let last = messages.lastIndex(where: { $0.compactionSummary != nil }) {
            start = last + 1
            var summary = AgentPrompt.summaryPreamble + messages[last].compactionSummary!
            // Earlier todowrite calls are gone from the model's view; keep the live list in front of it.
            let todos = self.todos
            if todos.contains(where: \.isOpen) {
                summary += "\n\nYour task list (todowrite) as it stands:\n" + AgentTodo.summary(todos)
            }
            out.append(LLMMessage(role: .user, text: summary))
            if start < messages.count, messages[start].role == .user {
                out.append(LLMMessage(role: .assistant, text: "Понял, продолжаю с учётом этой сводки."))
            }
        }
        for (offset, m) in messages[start...].enumerated() {
            let position = start + offset
            switch m.role {
            case .user:
                if let shell = m.toolCalls.first {
                    let output = shell.output ?? shell.errorText ?? ""
                    out.append(LLMMessage(role: .user, text: "Я выполнил в терминале `\(shell.arg("command") ?? "")`:\n```\n\(trimmed(String(output.prefix(20_000)), at: position))\n```"))
                    continue
                }
                var text = ""
                var images: [LLMImage] = []
                for a in m.attachments {
                    if a.isImage, let b64 = AttachmentStore.base64(a, root: project.url) {
                        images.append(LLMImage(mime: a.mime, base64: b64))
                        text += "[Изображение «\(a.name)», сохранено в проекте как `\(a.path)`]\n"
                    } else if let content = AttachmentStore.text(a, root: project.url) {
                        text += "Файл «\(a.name)» (сохранён как `\(a.path)`):\n```\n\(content.prefix(100_000))\n```\n"
                    } else {
                        text += "[Файл «\(a.name)», \(a.size / 1024) КБ, сохранён в проекте как `\(a.path)`]\n"
                    }
                }
                text += m.plainText
                if !text.isEmpty || !images.isEmpty {
                    out.append(LLMMessage(role: .user, text: text, images: images))
                }
            case .assistant:
                if m.compactionSummary != nil { continue }
                let text = m.plainText
                var calls: [LLMToolCall] = []
                var results: [LLMMessage] = []
                for tool in m.toolCalls where !LLMStopReason.isOutputLimit(m.stopReason)
                    && (tool.status == .completed || tool.status == .error) {
                    calls.append(LLMToolCall(id: tool.callID, name: tool.name, arguments: tool.input))
                    results.append(LLMMessage(
                        role: .tool,
                        text: trimmed(tool.output ?? tool.errorText ?? "", at: position),
                        toolCallID: tool.callID,
                        isError: tool.status == .error
                    ))
                }
                if text.isEmpty && calls.isEmpty { continue }
                var msg = LLMMessage(role: .assistant, text: text, toolCalls: calls)
                if includeThinking, let sig = m.thinkingSignature {
                    msg.reasoning = m.reasoningText
                    msg.reasoningSignature = sig
                }
                out.append(msg)
                out.append(contentsOf: results)
            }
        }
        return out
    }
}
