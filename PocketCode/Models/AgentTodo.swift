import Foundation

/// One item of the agent's task list (the `todowrite` tool, same shape as in opencode).
struct AgentTodo: Identifiable, Hashable {
    enum Status: String, CaseIterable {
        case pending
        case inProgress = "in_progress"
        case completed
        case cancelled

        /// Accepts the spellings models tend to use.
        init?(loose raw: String) {
            let key = raw.lowercased()
                .replacingOccurrences(of: "-", with: "_")
                .replacingOccurrences(of: " ", with: "_")
            switch key {
            case "pending", "todo", "open", "not_started": self = .pending
            case "in_progress", "inprogress", "active", "doing", "started": self = .inProgress
            case "completed", "complete", "done", "finished": self = .completed
            case "cancelled", "canceled", "skipped", "dropped": self = .cancelled
            default: return nil
            }
        }
    }

    var id: String
    var content: String
    var status: Status
    var priority: String?

    var isOpen: Bool { status == .pending || status == .inProgress }

    // MARK: Parsing

    /// Reads a list from a tool input (`{"todos": [...]}`), a bare array, or either one serialized as a string.
    static func list(from value: JSONValue?) -> [AgentTodo] {
        (try? parse(value, strict: false)) ?? []
    }

    /// Validates `todowrite` arguments; throws a message the model can act on.
    static func validate(_ args: JSONValue?) throws -> [AgentTodo] {
        try parse(args, strict: true)
    }

    private static func parse(_ value: JSONValue?, strict: Bool) throws -> [AgentTodo] {
        guard var value else { throw LLMError(message: "нет аргументов") }
        if let text = value.string, let decoded = JSONValue.parse(text) { value = decoded }
        var items: JSONValue?
        if value.array != nil { items = value } else { items = value["todos"] }
        if let text = items?.string { items = JSONValue.parse(text) }
        guard let array = items?.array else {
            throw LLMError(message: "ожидается массив todos: [{content, status}]")
        }
        var out: [AgentTodo] = []
        for (index, item) in array.enumerated() {
            let content = (item["content"]?.string ?? item["text"]?.string ?? item["title"]?.string ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if content.isEmpty {
                if strict { throw LLMError(message: "у задачи №\(index + 1) пустое поле content") }
                continue
            }
            let rawStatus = item["status"]?.string ?? "pending"
            guard let status = Status(loose: rawStatus) else {
                if strict {
                    throw LLMError(message: "у задачи №\(index + 1) неизвестный статус «\(rawStatus)»; допустимы pending, in_progress, completed, cancelled")
                }
                continue
            }
            let id = item["id"]?.string ?? item["id"]?.int.map { String($0) } ?? String(index + 1)
            out.append(AgentTodo(id: id, content: content, status: status, priority: item["priority"]?.string))
        }
        return out
    }

    // MARK: Output

    /// What the tool returns to the model: the list as it now stands.
    static func summary(_ todos: [AgentTodo]) -> String {
        guard !todos.isEmpty else { return "Список задач очищен." }
        let done = todos.filter { $0.status == .completed }.count
        var lines = ["Задачи: \(done) из \(todos.count) выполнено."]
        for todo in todos {
            let mark: String
            switch todo.status {
            case .pending: mark = "[ ]"
            case .inProgress: mark = "[~]"
            case .completed: mark = "[x]"
            case .cancelled: mark = "[-]"
            }
            lines.append("\(mark) \(todo.content)")
        }
        return lines.joined(separator: "\n")
    }

    static let toolSpec: LLMToolSpec = {
        let content: [String: Any] = ["type": "string", "description": "Short description of the task"]
        let status: [String: Any] = [
            "type": "string",
            "enum": Status.allCases.map { $0.rawValue },
            "description": "Current state",
        ]
        let priority: [String: Any] = ["type": "string", "enum": ["high", "medium", "low"]]
        let id: [String: Any] = ["type": "string", "description": "Stable id of the item"]
        let itemProperties: [String: Any] = ["content": content, "status": status, "priority": priority, "id": id]
        let item: [String: Any] = ["type": "object", "properties": itemProperties, "required": ["content", "status"]]
        let todos: [String: Any] = ["type": "array", "description": "The full, updated task list", "items": item]
        let properties: [String: Any] = ["todos": todos]
        let parameters: [String: Any] = ["type": "object", "properties": properties, "required": ["todos"]]
        return LLMToolSpec(
            name: "todowrite",
            description: "Create or update your task list for this conversation. Use it for work with three or more steps: write the plan first, keep exactly one item in_progress while you work on it, and mark items completed as soon as they are done. Always send the complete list; it replaces the previous one. The user sees the list live on their phone, so keep each item short and concrete. Skip it for simple one-step requests.",
            parameters: parameters
        )
    }()
}
