import Foundation

/// Minimal client for remote MCP servers over the Streamable HTTP transport.
actor MCPClient {
    struct Tool {
        let name: String
        let description: String
        let schema: JSONValue
    }

    let config: MCPServerConfig
    private let header: (name: String, value: String)?
    private var sessionID: String?
    private var nextID = 1
    private var initialized = false
    private static let protocolVersion = "2025-06-18"
    /// The version the server agreed to in `initialize`. Later requests must carry it rather than the one
    /// we asked for: a server that only speaks an older version rejects the newer header.
    private var negotiatedVersion: String?

    init(config: MCPServerConfig, header rawHeader: String?) {
        self.config = config
        self.header = Self.parseHeader(rawHeader)
    }

    /// Accepts "Header-Name: value", "Bearer token" or a bare token (sent as a bearer token).
    private static func parseHeader(_ raw: String?) -> (name: String, value: String)? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if let colon = raw.firstIndex(of: ":") {
            let name = raw[raw.startIndex..<colon]
            if !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) {
                let value = raw[raw.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                return (String(name), value)
            }
        }
        if raw.lowercased().hasPrefix("bearer ") { return ("Authorization", raw) }
        return ("Authorization", "Bearer \(raw)")
    }

    func listTools() async throws -> [Tool] {
        try await ensureInitialized()
        var tools: [Tool] = []
        var cursor: String?
        repeat {
            var params: [String: JSONValue] = [:]
            if let cursor { params["cursor"] = .string(cursor) }
            let result = try await request("tools/list", params: .object(params))
            for t in result["tools"]?.array ?? [] {
                guard let name = t["name"]?.string else { continue }
                tools.append(Tool(
                    name: name,
                    description: t["description"]?.string ?? "",
                    schema: t["inputSchema"] ?? .object(["type": .string("object"), "properties": .object([:])])
                ))
            }
            cursor = result["nextCursor"]?.string
        } while cursor != nil && tools.count < 500
        return tools
    }

    func call(_ name: String, arguments: JSONValue) async throws -> (text: String, isError: Bool) {
        try await ensureInitialized()
        let result = try await request("tools/call", params: .object(["name": .string(name), "arguments": arguments]))
        var pieces: [String] = []
        for item in result["content"]?.array ?? [] {
            switch item["type"]?.string ?? "" {
            case "text":
                pieces.append(item["text"]?.string ?? "")
            case "resource":
                pieces.append(item["resource"]?["text"]?.string ?? item["resource"]?["uri"]?.string ?? "")
            case "resource_link":
                pieces.append("[ресурс] \(item["uri"]?.string ?? "")")
            case "image":
                pieces.append("[изображение \(item["mimeType"]?.string ?? "")]")
            default:
                pieces.append(item.compactString)
            }
        }
        if pieces.isEmpty, let structured = result["structuredContent"] {
            pieces.append(structured.prettyString)
        }
        return (pieces.joined(separator: "\n"), result["isError"]?.bool ?? false)
    }

    // MARK: Protocol

    private func ensureInitialized() async throws {
        guard !initialized else { return }
        let params: JSONValue = .object([
            "protocolVersion": .string(Self.protocolVersion),
            "capabilities": .object([:]),
            "clientInfo": .object(["name": .string("PocketCode"), "version": .string("1.0")]),
        ])
        let result = try await request("initialize", params: params)
        negotiatedVersion = result["protocolVersion"]?.string
        initialized = true
        try? await send(["jsonrpc": "2.0", "method": "notifications/initialized"], expectResponseID: nil)
    }

    /// The server answered 404 to a request carrying a session id: the session expired (MCP spec, Session Management).
    private struct SessionExpired: Error {}

    private func request(_ method: String, params: JSONValue) async throws -> JSONValue {
        let id = nextID
        nextID += 1
        let body: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method, "params": params.anyValue]
        var reply: JSONValue?
        do {
            reply = try await send(body, expectResponseID: id)
        } catch is SessionExpired {
            // Start a new session once and repeat the request.
            sessionID = nil
            initialized = false
            negotiatedVersion = nil
            try await ensureInitialized()
            reply = try await send(body, expectResponseID: id)
        }
        guard let response = reply else {
            throw LLMError(message: "MCP «\(config.name)»: нет ответа на \(method)")
        }
        if let err = response["error"], !err.isNull {
            throw LLMError(message: "MCP «\(config.name)»: \(err["message"]?.string ?? err.compactString)")
        }
        return response["result"] ?? .null
    }

    @discardableResult
    private func send(_ body: [String: Any], expectResponseID: Int?) async throws -> JSONValue? {
        guard let url = URL(string: config.url.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            throw LLMError(message: "MCP «\(config.name)»: некорректный адрес")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if initialized || body["method"] as? String != "initialize" {
            req.setValue(negotiatedVersion ?? Self.protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
        }
        if let sessionID { req.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id") }
        if let header { req.setValue(header.value, forHTTPHeaderField: header.name) }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        let http = response as? HTTPURLResponse
        if let sid = http?.value(forHTTPHeaderField: "Mcp-Session-Id") { sessionID = sid }
        let status = http?.statusCode ?? 0
        if status == 404, req.value(forHTTPHeaderField: "Mcp-Session-Id") != nil, body["method"] as? String != "initialize" {
            throw SessionExpired()
        }
        guard (200..<300).contains(status) else {
            throw LLMError(message: "MCP «\(config.name)»: " + (await HTTP.error(from: bytes, response: response)).message)
        }
        guard let expected = expectResponseID else { return nil }

        let contentType = http?.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        if contentType.contains("text/event-stream") {
            var dataLines: [String] = []
            for try await line in bytes.lines {
                if line.hasPrefix("data:") {
                    dataLines.append(String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces))
                    // `lines` skips blank separators, so try to parse each accumulated event eagerly.
                    if let json = JSONValue.parse(dataLines.joined(separator: "\n")) {
                        dataLines = []
                        if json["id"]?.int == expected { return json }
                    }
                }
            }
            return nil
        }
        var data = Data()
        for try await b in bytes { data.append(b) }
        guard let json = JSONValue.parse(data) else { return nil }
        if let batch = json.array { return batch.first { $0["id"]?.int == expected } }
        return json
    }
}

/// The MCP tools available to one chat, loaded lazily from the enabled servers.
@MainActor
final class MCPHub {
    struct Entry {
        let client: MCPClient
        let serverName: String
        let toolName: String
    }

    private(set) var specs: [LLMToolSpec] = []
    private(set) var entries: [String: Entry] = [:]
    private(set) var problems: [String] = []
    private var loadedKey: String?

    /// Connects to the enabled servers once per configuration and caches their tools.
    func load(servers: [MCPServerConfig], header: (String) -> String?) async {
        let enabled = servers.filter(\.enabled)
        // The header is part of the key so that editing a server's key reconnects it.
        let key = enabled.map { "\($0.id)|\($0.url)|\(header($0.id)?.hashValue ?? 0)" }.joined(separator: ",")
        guard key != loadedKey else { return }
        loadedKey = key
        specs = []
        entries = [:]
        problems = []
        for server in enabled {
            let client = MCPClient(config: server, header: header(server.id))
            do {
                let tools = try await withThrowingTaskGroup(of: [MCPClient.Tool].self) { group in
                    group.addTask { try await client.listTools() }
                    group.addTask {
                        try await Task.sleep(nanoseconds: 20_000_000_000)
                        throw LLMError(message: "MCP «\(server.name)»: сервер не ответил за 20 секунд")
                    }
                    let first = try await group.next() ?? []
                    group.cancelAll()
                    return first
                }
                for tool in tools {
                    let name = Self.toolName(server: server.slug, tool: tool.name)
                    entries[name] = Entry(client: client, serverName: server.name, toolName: tool.name)
                    var schema = tool.schema.anyValue as? [String: Any] ?? [:]
                    // Providers reject tool schemas that aren't objects (some servers omit "type").
                    if schema["type"] == nil { schema["type"] = "object" }
                    if schema["properties"] == nil { schema["properties"] = [String: Any]() }
                    specs.append(LLMToolSpec(
                        name: name,
                        description: "[MCP: \(server.name)] " + String(tool.description.prefix(1000)),
                        parameters: schema
                    ))
                }
            } catch {
                problems.append((error as? LLMError)?.message ?? "MCP «\(server.name)»: \(error.localizedDescription)")
            }
        }
        // A server that couldn't be reached is tried again on the next request instead of staying off for the chat.
        if !problems.isEmpty { loadedKey = nil }
    }

    static func toolName(server: String, tool: String) -> String {
        let raw = "mcp__\(server)__\(tool)"
        let cleaned = String(raw.map { c -> Character in
            (c.isASCII && (c.isLetter || c.isNumber || c == "_" || c == "-")) ? c : "_"
        })
        return String(cleaned.prefix(64))
    }

    func run(name: String, arguments: String) async -> ToolResult {
        guard let entry = entries[name] else {
            return ToolResult(output: "Error: неизвестный MCP-инструмент \(name)", isError: true, title: nil)
        }
        do {
            let args = JSONValue.parse(arguments) ?? .object([:])
            let result = try await entry.client.call(entry.toolName, arguments: args)
            var text = result.text.isEmpty ? "(пустой ответ)" : result.text
            if text.count > 40_000 { text = String(text.prefix(40_000)) + "\n… (вывод обрезан)" }
            return ToolResult(output: text, isError: result.isError, title: entry.toolName)
        } catch {
            return ToolResult(output: "Error: \((error as? LLMError)?.message ?? error.localizedDescription)", isError: true, title: entry.toolName)
        }
    }
}
