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

enum PartKind: Codable, Hashable {
    case text(String)
    case reasoning(String)
    case tool(ToolCallInfo)
    case file(String)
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
    mutating func cancelPendingTools() {
        for i in parts.indices {
            if case .tool(var info) = parts[i].kind, info.status == .pending || info.status == .running {
                info.status = .error
                info.errorText = "Отменено"
                info.output = "Отменено пользователем"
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
