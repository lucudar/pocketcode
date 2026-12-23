import Foundation

struct OCSession: Identifiable, Hashable {
    let id: String
    var title: String
    var updated: Date
    var directory: String?
    var parentID: String?
}

struct OCFileNode: Identifiable, Hashable {
    let name: String
    let path: String
    let isDirectory: Bool
    let ignored: Bool
    var id: String { path }
}

/// HTTP client for `opencode serve` running on a computer.
final class OpenCodeAPI {
    let base: URL
    private let authHeader: String?
    private let session: URLSession

    init?(server: ServerConfig, password: String?, session: URLSession = .shared) {
        self.session = session
        var s = server.url.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") { s = "http://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s), url.host != nil else { return nil }
        base = url
        if let password, !password.isEmpty {
            let user = server.username.isEmpty ? "opencode" : server.username
            authHeader = "Basic " + Data("\(user):\(password)".utf8).base64EncodedString()
        } else {
            authHeader = nil
        }
    }

    // MARK: Core

    private func makeRequest(_ method: String, _ path: String, query: [String: String] = [:], body: Any? = nil, timeout: TimeInterval = 30) throws -> URLRequest {
        guard var comps = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw LLMError(message: "Некорректный адрес сервера")
        }
        if !query.isEmpty {
            comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = comps.url else { throw LLMError(message: "Некорректный адрес сервера") }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let authHeader { req.setValue(authHeader, forHTTPHeaderField: "Authorization") }
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    @discardableResult
    func json(_ method: String = "GET", _ path: String, query: [String: String] = [:], body: Any? = nil, timeout: TimeInterval = 30) async throws -> JSONValue {
        let req = try makeRequest(method, path, query: query, body: body, timeout: timeout)
        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            if status == 401 { throw LLMError(message: "Сервер требует пароль (401). Укажите его в настройках сервера.") }
            let parsed = JSONValue.parse(data)
            let msg = parsed?["message"]?.string
                ?? parsed?["data"]?["message"]?.string
                ?? parsed?["error"]?.string
                ?? String(data: data, encoding: .utf8)
                ?? ""
            throw LLMError(message: "HTTP \(status): \(msg.prefix(300))")
        }
        if data.isEmpty { return .null }
        return JSONValue.parse(data) ?? .null
    }

    // MARK: Health

    func ping() async -> Bool {
        do {
            _ = try await json("GET", "config", timeout: 5)
            return true
        } catch {
            return false
        }
    }

    // MARK: Sessions

    func sessions() async throws -> [OCSession] {
        let j = try await json("GET", "session")
        return (j.array ?? [])
            .compactMap(OCMapper.session)
            .filter { $0.parentID == nil }
            .sorted { $0.updated > $1.updated }
    }

    func createSession(title: String? = nil) async throws -> OCSession {
        var body: [String: Any] = [:]
        if let title { body["title"] = title }
        let j = try await json("POST", "session", body: body)
        guard let s = OCMapper.session(j) else { throw LLMError(message: "Сервер вернул неожиданный ответ") }
        return s
    }

    func deleteSession(_ id: String) async throws {
        try await json("DELETE", "session/\(id)")
    }

    func renameSession(_ id: String, title: String) async throws {
        try await json("PATCH", "session/\(id)", body: ["title": title])
    }

    func messages(_ sessionID: String) async throws -> [ChatMessage] {
        let j = try await json("GET", "session/\(sessionID)/message")
        return (j.array ?? []).compactMap(OCMapper.message)
    }

    /// Sends a prompt. The server responds once the assistant finishes, so this can take minutes.
    struct FilePart {
        var name: String
        var mime: String
        var data: Data
    }

    func prompt(_ sessionID: String, text: String, files: [FilePart] = [], model: ModelRef?, agent: String, system: String? = nil, messageID: String? = nil) async throws {
        var parts: [[String: Any]] = files.map {
            ["type": "file", "mime": $0.mime, "filename": $0.name,
             "url": "data:\($0.mime);base64,\($0.data.base64EncodedString())"]
        }
        if !text.isEmpty { parts.append(["type": "text", "text": text]) }
        var body: [String: Any] = [
            "parts": parts,
            "agent": agent,
        ]
        if let model {
            body["model"] = ["providerID": model.providerID, "modelID": model.modelID]
        }
        if let system, !system.isEmpty { body["system"] = system }
        if let messageID { body["messageID"] = messageID }
        try await json("POST", "session/\(sessionID)/message", body: body, timeout: 3600)
    }

    /// Session details, including `revert` when part of the history was undone.
    func session(_ sessionID: String) async throws -> JSONValue {
        try await json("GET", "session/\(sessionID)")
    }

    /// Asks the server to summarize the session so it fits the context window again.
    func summarize(_ sessionID: String, model: ModelRef) async throws {
        try await json("POST", "session/\(sessionID)/summarize",
                       body: ["providerID": model.providerID, "modelID": model.modelID], timeout: 900)
    }

    /// Undoes the message (and everything after it), including its file changes.
    func revert(_ sessionID: String, messageID: String) async throws {
        try await json("POST", "session/\(sessionID)/revert", body: ["messageID": messageID])
    }

    func abort(_ sessionID: String) async throws {
        try await json("POST", "session/\(sessionID)/abort")
    }

    func respondPermission(sessionID: String, permissionID: String, response: String) async throws {
        try await json("POST", "session/\(sessionID)/permissions/\(permissionID)", body: ["response": response])
    }

    // MARK: Models

    func modelGroups() async throws -> (groups: [ModelGroup], defaults: [String: String], limits: [String: Int]) {
        let j = try await json("GET", "config/providers")
        var groups: [ModelGroup] = []
        var limits: [String: Int] = [:]
        for p in j["providers"]?.array ?? [] {
            guard let pid = p["id"]?.string else { continue }
            var options: [ModelOption] = []
            if let models = p["models"]?.object {
                for (key, m) in models {
                    let mid = m["id"]?.string ?? key
                    if let context = m["limit"]?["context"]?.int, context > 0 { limits["\(pid)/\(mid)"] = context }
                    options.append(ModelOption(ref: ModelRef(providerID: pid, modelID: mid), name: m["name"]?.string ?? mid))
                }
            } else if let models = p["models"]?.array {
                for m in models {
                    guard let mid = m["id"]?.string else { continue }
                    if let context = m["limit"]?["context"]?.int, context > 0 { limits["\(pid)/\(mid)"] = context }
                    options.append(ModelOption(ref: ModelRef(providerID: pid, modelID: mid), name: m["name"]?.string ?? mid))
                }
            }
            if options.isEmpty { continue }
            groups.append(ModelGroup(id: pid, name: p["name"]?.string ?? pid, models: options.sorted { $0.name < $1.name }))
        }
        var defaults: [String: String] = [:]
        for (k, v) in j["default"]?.object ?? [:] {
            if let s = v.string { defaults[k] = s }
        }
        return (groups.sorted { $0.name < $1.name }, defaults, limits)
    }

    // MARK: Files

    func files(_ path: String) async throws -> [OCFileNode] {
        let j = try await json("GET", "file", query: ["path": path])
        return (j.array ?? []).compactMap { n -> OCFileNode? in
            guard let name = n["name"]?.string else { return nil }
            return OCFileNode(
                name: name,
                path: n["path"]?.string ?? name,
                isDirectory: n["type"]?.string == "directory",
                ignored: n["ignored"]?.bool ?? false
            )
        }
        .sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.lowercased() < b.name.lowercased()
        }
    }

    func fileContent(_ path: String) async throws -> String {
        let j = try await json("GET", "file/content", query: ["path": path])
        if let c = j["content"]?.string { return c }
        if let s = j.string { return s }
        return ""
    }

    // MARK: Events (SSE)

    func events() -> AsyncThrowingStream<JSONValue, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var req = try self.makeRequest("GET", "event", timeout: 3600)
                    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    let (bytes, response) = try await self.session.bytes(for: req)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard (200..<300).contains(status) else {
                        throw LLMError(message: "Поток событий недоступен (HTTP \(status))")
                    }
                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        guard let payload = HTTP.ssePayload(line), let event = JSONValue.parse(payload) else { continue }
                        continuation.yield(event)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Maps opencode JSON into the app's chat model.
enum OCMapper {
    static func date(_ value: JSONValue?) -> Date? {
        guard let v = value?.double else { return nil }
        return Date(timeIntervalSince1970: v > 10_000_000_000 ? v / 1000 : v)
    }

    static func session(_ j: JSONValue) -> OCSession? {
        guard let id = j["id"]?.string else { return nil }
        let title = j["title"]?.string ?? ""
        return OCSession(
            id: id,
            title: title.isEmpty ? "Без названия" : title,
            updated: date(j["time"]?["updated"]) ?? date(j["time"]?["created"]) ?? Date(),
            directory: j["directory"]?.string,
            parentID: j["parentID"]?.string
        )
    }

    static func message(_ entry: JSONValue) -> ChatMessage? {
        guard let info = entry["info"], let id = info["id"]?.string else { return nil }
        var m = ChatMessage(id: id, role: .assistant)
        apply(info: info, to: &m)
        m.parts = (entry["parts"]?.array ?? []).compactMap(part)
        // The reply written by "summarize" replaces everything above it.
        if m.role == .assistant, info["summary"]?.bool == true {
            let text = m.plainText
            m.parts = [ChatPart(id: id + "-summary", kind: .compaction(text.isEmpty ? "Контекст сжат" : text))]
        }
        return m
    }

    static func apply(info: JSONValue, to m: inout ChatMessage) {
        m.role = info["role"]?.string == "user" ? .user : .assistant
        if let created = date(info["time"]?["created"]) { m.createdAt = created }
        if let model = info["modelID"]?.string { m.model = model }
        if let err = info["error"], !err.isNull {
            let name = err["name"]?.string ?? ""
            if name == "MessageAbortedError" {
                m.error = "Остановлено"
            } else {
                m.error = err["data"]?["message"]?.string ?? (name.isEmpty ? "Ошибка" : name)
            }
        } else {
            m.error = nil
        }
        if let tokens = info["tokens"], !tokens.isNull {
            let input: Int = tokens["input"]?.int ?? 0
            let output: Int = tokens["output"]?.int ?? 0
            let reasoning: Int = tokens["reasoning"]?.int ?? 0
            let cacheRead: Int = tokens["cache"]?["read"]?.int ?? 0
            let cacheWrite: Int = tokens["cache"]?["write"]?.int ?? 0
            let total = input + output + reasoning + cacheRead + cacheWrite
            if total > 0 { m.usageTokens = total }
        }
        let completed = info["time"]?["completed"]
        m.isStreaming = m.role == .assistant && (completed == nil || completed?.isNull == true) && m.error == nil
    }

    static func part(_ p: JSONValue) -> ChatPart? {
        guard let id = p["id"]?.string, let type = p["type"]?.string else { return nil }
        switch type {
        case "text":
            if p["synthetic"]?.bool == true { return nil }
            return ChatPart(id: id, kind: .text(p["text"]?.string ?? ""))
        case "reasoning":
            return ChatPart(id: id, kind: .reasoning(p["text"]?.string ?? ""))
        case "tool":
            let state = p["state"]
            let status = ToolStatus(rawValue: state?["status"]?.string ?? "pending") ?? .pending
            let inputValue: JSONValue? = state?["input"]
            var info = ToolCallInfo(
                callID: p["callID"]?.string ?? id,
                name: p["tool"]?.string ?? "tool",
                input: inputValue?.compactString ?? "{}",
                output: state?["output"]?.string,
                status: status,
                title: state?["title"]?.string,
                errorText: state?["error"]?.string
            )
            info.startedAt = date(state?["time"]?["start"])
            info.endedAt = date(state?["time"]?["end"])
            return ChatPart(id: id, kind: .tool(info))
        case "file":
            return ChatPart(id: id, kind: .file(p["filename"]?.string ?? p["url"]?.string ?? "файл"))
        default:
            return nil
        }
    }
}
