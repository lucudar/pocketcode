import SwiftUI

/// Common interface for a chat screen. Subclassed by the local agent and the remote opencode client.
@MainActor
class ChatController: ObservableObject {
    @Published var messages: [ChatMessage] = []
    @Published var isRunning = false
    @Published var title: String = "Новая сессия"
    @Published var errorBanner: String?
    @Published var permission: PermissionRequest?
    @Published var mode: AgentMode = .build
    @Published var model: ModelRef?
    @Published var modelGroups: [ModelGroup] = []
    @Published var usageLabel: String?

    init() {}

    var isRemote: Bool { false }
    var modelLabel: String { model?.short ?? "Модель" }
    var contextLabel: String { "" }
    /// The local project this chat works in (nil for remote chats).
    var contextProject: Project? { nil }
    /// The computer this chat runs on (nil for local chats).
    var contextServer: ServerConfig? { nil }

    func send(_ text: String) {}
    func stop() {}
    func setMode(_ mode: AgentMode) { self.mode = mode }
    func setModel(_ ref: ModelRef) { self.model = ref }
    func rename(_ title: String) { self.title = title }
    func respondPermission(_ response: String) { permission = nil }
    func onAppear() {}
    func onDisappear() {}

    /// Markdown export of the conversation.
    func exportMarkdown() -> String {
        var out = "# \(title)\n\n"
        for m in messages {
            out += m.role == .user ? "## 🧑 Вы\n\n" : "## 🤖 Ассистент\n\n"
            for p in m.parts {
                switch p.kind {
                case .text(let t): out += t + "\n\n"
                case .reasoning: break
                case .tool(let t): out += "> 🔧 `\(t.name)` \(t.subtitle ?? "")\n\n"
                case .file(let f): out += "> 📎 \(f)\n\n"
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

    init(project: Project, session: ChatSession, settings: SettingsStore) {
        self.project = project
        self.settings = settings
        self.session = session
        super.init()
        messages = session.messages
        title = session.title
        mode = session.mode
        model = session.model ?? settings.defaultModel
        modelGroups = settings.modelGroups()
        updateUsage()
    }

    override var contextLabel: String { project.name }
    override var contextProject: Project? { project }

    override var modelLabel: String {
        settings.resolve(model)?.modelID.split(separator: "/").last.map(String.init) ?? "Выберите модель"
    }

    override func onAppear() {
        modelGroups = settings.modelGroups()
        if settings.resolve(model) == nil { model = settings.defaultModel }
    }

    override func onDisappear() {
        if permissionContinuation != nil { respondPermission("reject") }
        persist()
    }

    override func respondPermission(_ response: String) {
        permission = nil
        let continuation = permissionContinuation
        permissionContinuation = nil
        continuation?.resume(returning: response)
    }

    private func askPermission(_ request: PermissionRequest) async -> String {
        if permissionContinuation != nil { respondPermission("reject") }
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
            title: "Агент хочет открыть страницу на \(host)",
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

    override func setMode(_ mode: AgentMode) {
        self.mode = mode
        persist()
    }

    override func setModel(_ ref: ModelRef) {
        model = ref
        persist()
    }

    override func rename(_ title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        self.title = t
        persist(force: true)
    }

    override func stop() {
        task?.cancel()
        if permissionContinuation != nil { respondPermission("reject") }
    }

    override func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isRunning else { return }
        guard settings.resolve(model) != nil else {
            errorBanner = "Сначала добавьте провайдера и модель в настройках."
            Haptics.error()
            return
        }
        errorBanner = nil
        if messages.isEmpty { title = Self.makeTitle(trimmed) }
        messages.append(ChatMessage(role: .user, parts: [ChatPart(kind: .text(trimmed))]))
        persist()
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

    private func persist(force: Bool = false) {
        guard force || !messages.isEmpty else { return }
        session.messages = messages
        session.title = title
        session.mode = mode
        session.model = model
        session.updatedAt = Date()
        SessionStore.save(session, project: project.url)
    }

    // MARK: Agent loop

    private func runAgent() async {
        guard let resolved = settings.resolve(model) else { return }
        isRunning = true
        defer {
            isRunning = false
            persist()
        }

        let client = LLMFactory.client(provider: resolved.provider, model: resolved.modelID, apiKey: settings.apiKey(for: resolved.provider.id))
        let tools = WorkspaceTools(root: project.url)
        let specs = WorkspaceTools.specs(mode: mode)
        let system = AgentPrompt.system(project: project, mode: mode, custom: settings.customInstructions)
        let maxSteps = max(1, settings.maxSteps)
        var step = 0
        var finishedNaturally = false

        while step < maxSteps && !Task.isCancelled {
            step += 1
            let history = Self.llmHistory(messages)
            var current = ChatMessage(role: .assistant, model: resolved.modelID, isStreaming: true)
            messages.append(current)
            let index = messages.count - 1
            var calls: [LLMToolCall] = []
            var lastFlush = Date.distantPast

            do {
                for try await event in client.stream(system: system, messages: history, tools: specs) {
                    switch event {
                    case .text(let t):
                        current.appendText(t)
                    case .reasoning(let t):
                        current.appendReasoning(t)
                    case .toolCall(let call):
                        calls.append(call)
                        let info = ToolCallInfo(callID: call.id, name: call.name, input: call.arguments, output: nil, status: .pending, title: nil, errorText: nil)
                        current.parts.append(ChatPart(id: call.id, kind: .tool(info)))
                    case .usage(let input, let output):
                        session.inputTokens += input
                        session.outputTokens += output
                        updateUsage()
                    case .finished:
                        break
                    }
                    let now = Date()
                    if now.timeIntervalSince(lastFlush) > 0.05 {
                        messages[index] = current
                        lastFlush = now
                    }
                }
            } catch {
                if !Task.isCancelled && !(error is CancellationError) {
                    let message = (error as? LLMError)?.message ?? error.localizedDescription
                    current.error = message
                    Haptics.error()
                }
                current.cancelPendingTools()
                current.isStreaming = false
                messages[index] = current
                return
            }

            messages[index] = current

            if Task.isCancelled {
                current.cancelPendingTools()
                current.isStreaming = false
                messages[index] = current
                return
            }

            if calls.isEmpty {
                current.isStreaming = false
                if current.parts.isEmpty && current.error == nil {
                    current.error = "Модель вернула пустой ответ."
                }
                messages[index] = current
                finishedNaturally = true
                break
            }

            for call in calls {
                if Task.isCancelled { break }
                current.updateTool(call.id) { $0.status = .running }
                messages[index] = current
                let result: ToolResult
                if call.name == "webfetch", let denial = await authorizeWebFetch(call) {
                    result = denial
                } else if Task.isCancelled {
                    break
                } else {
                    result = await tools.run(name: call.name, arguments: call.arguments)
                }
                current.updateTool(call.id) { info in
                    info.status = result.isError ? .error : .completed
                    info.output = result.output
                    info.title = result.title
                    if result.isError { info.errorText = result.output }
                }
                messages[index] = current
                if !result.isError && WorkspaceTools.mutatingTools.contains(call.name) {
                    Haptics.soft()
                }
            }
            current.cancelPendingTools()
            current.isStreaming = false
            messages[index] = current
            persist()
        }

        if finishedNaturally {
            Haptics.success()
        } else if step >= maxSteps && !Task.isCancelled {
            errorBanner = "Достигнут лимит шагов (\(maxSteps)). Напишите «продолжай», чтобы агент продолжил."
        }
    }

    /// Converts the UI transcript into provider-agnostic LLM messages.
    static func llmHistory(_ messages: [ChatMessage]) -> [LLMMessage] {
        var out: [LLMMessage] = []
        for m in messages {
            switch m.role {
            case .user:
                let text = m.plainText
                if !text.isEmpty { out.append(LLMMessage(role: .user, text: text)) }
            case .assistant:
                let text = m.plainText
                var calls: [LLMToolCall] = []
                var results: [LLMMessage] = []
                for tool in m.toolCalls where tool.status == .completed || tool.status == .error {
                    calls.append(LLMToolCall(id: tool.callID, name: tool.name, arguments: tool.input))
                    results.append(LLMMessage(
                        role: .tool,
                        text: tool.output ?? tool.errorText ?? "",
                        toolCallID: tool.callID,
                        isError: tool.status == .error
                    ))
                }
                if text.isEmpty && calls.isEmpty { continue }
                out.append(LLMMessage(role: .assistant, text: text, toolCalls: calls))
                out.append(contentsOf: results)
            }
        }
        return out
    }
}
