import Foundation

enum ChatRole: String, Codable, Hashable {
    case user, assistant
}

enum ToolStatus: String, Codable, Hashable {
    case pending, running, completed, error
}

struct ToolCallInfo: Codable, Hashable {
    var callID: String
    var name: String
    var input: String
    var output: String?
    var status: ToolStatus
    var title: String?
    var errorText: String?
    /// Files this call created, changed or deleted (for the changes card and undo).
    var changes: [FileChange]?
    /// Tool calls made by a sub-agent (for the `task` tool).
    var subCalls: [ToolCallInfo]?
    var startedAt: Date?
    var endedAt: Date?

    var duration: TimeInterval? {
        guard let startedAt, let endedAt else { return nil }
        return endedAt.timeIntervalSince(startedAt)
    }

    var inputJSON: JSONValue? { JSONValue.parse(input) }

    func arg(_ key: String) -> String? {
        inputJSON?[key]?.string
    }

    /// Short human-readable target of the call (path, pattern, command…).
    var subtitle: String? {
        let json = inputJSON
        for key in ["filePath", "path", "pattern", "command", "url", "source", "description", "query"] {
            if let v = json?[key]?.string, !v.isEmpty { return v }
        }
        return title
    }
}

/// One file touched by the agent, with enough content to show a diff and to undo it.
struct FileChange: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var path: String
    var before: String?
    var after: String?
    var existedBefore: Bool
    var existsAfter: Bool
    var added: Int
    var removed: Int
    /// Copy of the previous file (binary, large or a folder) kept in .pocketcode/trash for undo.
    var backupPath: String?
    /// Set when the file was moved here from another path.
    var movedFrom: String?
    var reverted: Bool?
    /// Encoding of an edited text file; nil keeps old UTF-8 chat snapshots compatible.
    var textEncoding: UInt?

    var isDeletion: Bool { existedBefore && !existsAfter }
    var isCreation: Bool { !existedBefore && existsAfter }

    static func make(path: String, before: String?, after: String?, existedBefore: Bool, existsAfter: Bool,
                     backupPath: String? = nil, movedFrom: String? = nil) -> FileChange {
        let stats = DiffLine.stats(DiffLine.compute(old: before ?? "", new: after ?? ""))
        return FileChange(
            path: path, before: before, after: after,
            existedBefore: existedBefore, existsAfter: existsAfter,
            added: stats.added, removed: stats.removed,
            backupPath: backupPath, movedFrom: movedFrom
        )
    }
}

/// A photo or file the user attached to a message. Stored inside the chat workspace.
struct Attachment: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var name: String
    var mime: String
    /// Path relative to the workspace root (under .pocketcode/attachments).
    var path: String
    var size: Int
    var isImage: Bool
}

enum PartKind: Codable, Hashable {
    case text(String)
    case reasoning(String)
    case tool(ToolCallInfo)
    case file(String)
    case attachment(Attachment)
    /// Everything before this point was summarized to free up context.
    case compaction(String)
}

struct ChatPart: Codable, Identifiable, Hashable {
    var id: String
    var kind: PartKind

    init(id: String = UUID().uuidString, kind: PartKind) {
        self.id = id
        self.kind = kind
    }
}

struct ChatMessage: Codable, Identifiable, Hashable {
    var id: String
    var role: ChatRole
    var parts: [ChatPart]
    var createdAt: Date
    var error: String?
    var model: String?
    var isStreaming: Bool?
    /// Anthropic thinking signature for this step (needed to continue tool use with thinking on).
    var thinkingSignature: String?
    var thinkingSeconds: Double?
    /// Earlier versions of the conversation from this user message on (set after editing or resending it).
    /// Each entry is a whole tail starting with that version of the message.
    var branches: [[ChatMessage]]?
    /// Position of the live version among all versions (0-based).
    var branchPosition: Int?
    /// Context size reported for this reply (remote sessions).
    var usageTokens: Int?
    /// Local provider metadata; never part of the assistant's reply text.
    var stopReason: String?

    var versionCount: Int { (branches?.count ?? 0) + 1 }
    var versionIndex: Int { min(branchPosition ?? (branches?.count ?? 0), branches?.count ?? 0) }

    init(
        id: String = UUID().uuidString,
        role: ChatRole,
        parts: [ChatPart] = [],
        createdAt: Date = Date(),
        error: String? = nil,
        model: String? = nil,
        isStreaming: Bool? = nil
    ) {
        self.id = id
        self.role = role
        self.parts = parts
        self.createdAt = createdAt
        self.error = error
        self.model = model
        self.isStreaming = isStreaming
    }

    var streaming: Bool { isStreaming ?? false }

    var plainText: String {
        parts.compactMap { part -> String? in
            if case .text(let t) = part.kind { return t }
            return nil
        }
        .joined(separator: "\n\n")
    }

    var attachments: [Attachment] {
        parts.compactMap { part -> Attachment? in
            if case .attachment(let a) = part.kind { return a }
            return nil
        }
    }

    var reasoningText: String {
        parts.compactMap { part -> String? in
            if case .reasoning(let t) = part.kind { return t }
            return nil
        }
        .joined()
    }

    var compactionSummary: String? {
        for part in parts {
            if case .compaction(let s) = part.kind { return s }
        }
        return nil
    }

    var toolCalls: [ToolCallInfo] {
        parts.compactMap { part -> ToolCallInfo? in
            if case .tool(let t) = part.kind { return t }
            return nil
        }
    }

    mutating func appendText(_ text: String) {
        if let last = parts.indices.last, case .text(let existing) = parts[last].kind {
            parts[last].kind = .text(existing + text)
        } else {
            parts.append(ChatPart(kind: .text(text)))
        }
    }

    mutating func appendReasoning(_ text: String) {
        if let last = parts.indices.last, case .reasoning(let existing) = parts[last].kind {
            parts[last].kind = .reasoning(existing + text)
        } else {
            parts.append(ChatPart(kind: .reasoning(text)))
        }
    }

    mutating func updateTool(_ callID: String, _ change: (inout ToolCallInfo) -> Void) {
        for i in parts.indices {
            if case .tool(var info) = parts[i].kind, info.callID == callID {
                change(&info)
                parts[i].kind = .tool(info)
                return
            }
        }
    }

    /// Marks unfinished tool calls as cancelled.
    mutating func cancelPendingTools(reason: String? = nil) {
        for i in parts.indices {
            if case .tool(var info) = parts[i].kind, info.status == .pending || info.status == .running {
                info.status = .error
                info.errorText = reason ?? "Отменено"
                info.output = reason ?? "Отменено пользователем"
                parts[i].kind = .tool(info)
            }
        }
    }
}

enum AgentMode: String, Codable, CaseIterable, Identifiable, Hashable {
    case build, plan

    var id: String { rawValue }

    var title: String {
        switch self {
        case .build: return "Build"
        case .plan: return "Plan"
        }
    }

    var icon: String {
        switch self {
        case .build: return "hammer.fill"
        case .plan: return "map.fill"
        }
    }

    var subtitle: String {
        switch self {
        case .build: return "читает и меняет файлы"
        case .plan: return "только анализ, без изменений"
        }
    }
}

struct ModelRef: Codable, Hashable {
    var providerID: String
    var modelID: String

    var short: String {
        modelID.split(separator: "/").last.map(String.init) ?? modelID
    }
}

struct ChatSession: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var messages: [ChatMessage]
    var model: ModelRef?
    var mode: AgentMode
    var inputTokens: Int
    var outputTokens: Int
    var effort: ReasoningEffort?
    /// SSH host this chat's terminal is attached to.
    var sshHostID: String?
    /// Prompt size of the last request, used for the context meter and auto-compaction.
    var contextTokens: Int?
    /// System prompt chosen for this chat: nil for the default, "none" for no prompt.
    var promptID: String?

    static func new(id: String = UUID().uuidString, model: ModelRef?) -> ChatSession {
        ChatSession(
            id: id,
            title: "Новая сессия",
            createdAt: Date(),
            updatedAt: Date(),
            messages: [],
            model: model,
            mode: .build,
            inputTokens: 0,
            outputTokens: 0
        )
    }

    var preview: String {
        for message in messages.reversed() {
            let text = message.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return text.replacingOccurrences(of: "\n", with: " ") }
        }
        return "Пустая сессия"
    }
}

struct ModelOption: Identifiable, Hashable {
    let ref: ModelRef
    let name: String
    var id: String { "\(ref.providerID)/\(ref.modelID)" }
}

struct ModelGroup: Identifiable, Hashable {
    let id: String
    let name: String
    let models: [ModelOption]
}

struct PermissionRequest: Identifiable, Hashable {
    let id: String
    let title: String
    let detail: String?
}

/// How hard the model should think before answering. `off` keeps the raw value "auto" so older saved chats still decode.
enum ReasoningEffort: String, Codable, CaseIterable, Identifiable, Hashable {
    case off = "auto"
    case low, medium, high, xhigh, max

    var id: String { rawValue }

    /// The five thinking levels, without `off`.
    static let levels: [ReasoningEffort] = [.low, .medium, .high, .xhigh, .max]

    var isOn: Bool { self != .off }

    /// Name shown in the UI: the level as the API calls it.
    var title: String {
        switch self {
        case .off: return "off"
        default: return rawValue
        }
    }

    var icon: String {
        switch self {
        case .off: return "brain"
        case .low: return "lightbulb"
        case .medium: return "lightbulb.max"
        case .high, .xhigh, .max: return "brain.head.profile"
        }
    }

    /// Value for OpenAI-style `reasoning_effort`. Only OpenAI and OpenRouter know "xhigh"; others top out at "high".
    func openAIValue(extended: Bool) -> String? {
        switch self {
        case .off: return nil
        case .low, .medium, .high: return rawValue
        case .xhigh, .max: return extended ? "xhigh" : "high"
        }
    }

    /// Thinking budget for older Claude models that still take `budget_tokens`.
    var anthropicBudget: Int? {
        switch self {
        case .off: return nil
        case .low: return 4_000
        case .medium: return 10_000
        case .high: return 20_000
        case .xhigh: return 32_000
        case .max: return 48_000
        }
    }
}

// MARK: - Tolerant decoding

/// Decodes one element of an array, turning a failure into nil instead of failing the whole array.
private struct Lossy<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

/// A chat with one unreadable message (an unknown part from a newer version, a cut-off write)
/// still opens: the bad message is skipped instead of the whole chat disappearing.
extension ChatSession {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? "Чат"
        let created = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil
        let updated = (try? c.decodeIfPresent(Date.self, forKey: .updatedAt)) ?? nil
        createdAt = created ?? updated ?? Date()
        updatedAt = updated ?? created ?? Date()
        messages = ((try? c.decodeIfPresent([Lossy<ChatMessage>].self, forKey: .messages)) ?? nil)?.compactMap(\.value) ?? []
        model = (try? c.decodeIfPresent(ModelRef.self, forKey: .model)) ?? nil
        mode = ((try? c.decodeIfPresent(AgentMode.self, forKey: .mode)) ?? nil) ?? .build
        inputTokens = ((try? c.decodeIfPresent(Int.self, forKey: .inputTokens)) ?? nil) ?? 0
        outputTokens = ((try? c.decodeIfPresent(Int.self, forKey: .outputTokens)) ?? nil) ?? 0
        effort = (try? c.decodeIfPresent(ReasoningEffort.self, forKey: .effort)) ?? nil
        sshHostID = (try? c.decodeIfPresent(String.self, forKey: .sshHostID)) ?? nil
        contextTokens = (try? c.decodeIfPresent(Int.self, forKey: .contextTokens)) ?? nil
        promptID = (try? c.decodeIfPresent(String.self, forKey: .promptID)) ?? nil
    }
}

extension ChatMessage {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        role = try c.decode(ChatRole.self, forKey: .role)
        parts = ((try? c.decodeIfPresent([Lossy<ChatPart>].self, forKey: .parts)) ?? nil)?.compactMap(\.value) ?? []
        createdAt = ((try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil) ?? Date()
        error = (try? c.decodeIfPresent(String.self, forKey: .error)) ?? nil
        model = (try? c.decodeIfPresent(String.self, forKey: .model)) ?? nil
        isStreaming = (try? c.decodeIfPresent(Bool.self, forKey: .isStreaming)) ?? nil
        thinkingSignature = (try? c.decodeIfPresent(String.self, forKey: .thinkingSignature)) ?? nil
        thinkingSeconds = (try? c.decodeIfPresent(Double.self, forKey: .thinkingSeconds)) ?? nil
        branches = (try? c.decodeIfPresent([[ChatMessage]].self, forKey: .branches)) ?? nil
        branchPosition = (try? c.decodeIfPresent(Int.self, forKey: .branchPosition)) ?? nil
        usageTokens = (try? c.decodeIfPresent(Int.self, forKey: .usageTokens)) ?? nil
        stopReason = (try? c.decodeIfPresent(String.self, forKey: .stopReason)) ?? nil
    }
}
