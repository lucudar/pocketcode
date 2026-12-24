import SwiftUI

enum ProviderKind: String, Codable, CaseIterable, Identifiable, Hashable {
    case openai, anthropic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openai: return "OpenAI-совместимый"
        case .anthropic: return "Anthropic"
        }
    }
}

struct ProviderConfig: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var kind: ProviderKind
    var baseURL: String
    var models: [String]
    var icon: String
    var presetID: String?
}

extension ProviderConfig {
    /// A blank provider the user fills in with their own endpoint and key.
    static func custom() -> ProviderConfig {
        ProviderConfig(
            id: UUID().uuidString,
            name: "Мой провайдер",
            kind: .openai,
            baseURL: "https://",
            models: [],
            icon: "server.rack",
            presetID: nil
        )
    }

    /// Hosted APIs need a key. A server on this device, in the local network or in Tailscale (Ollama,
    /// LM Studio) usually works without one, so an empty key there is not a problem to point out.
    var expectsKey: Bool {
        guard let host = URL(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines))?.host, !host.isEmpty else {
            return true
        }
        return !WorkspaceTools.isPrivateHost(host) && !host.lowercased().hasSuffix(".ts.net")
    }
}

/// A named system prompt. Several can be kept; one is the default and any chat can pick another.
struct SystemPrompt: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String
    var text: String
}

/// A remote MCP server (Streamable HTTP transport).
struct MCPServerConfig: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String
    var url: String
    var enabled: Bool = true

    /// Short identifier used in tool names: lowercase letters, digits and "_".
    var slug: String {
        let mapped = name.lowercased().map { c -> Character in
            (c.isASCII && (c.isLetter || c.isNumber)) ? c : "_"
        }
        let s = String(mapped).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return s.isEmpty ? "mcp" : String(s.prefix(20))
    }
}

/// A server the chat terminal can connect to over SSH.
struct SSHHostConfig: Codable, Identifiable, Hashable {
    enum Auth: String, Codable, CaseIterable, Identifiable {
        case password, key
        var id: String { rawValue }
        var title: String { self == .password ? "Пароль" : "Ключ" }
    }

    var id: String = UUID().uuidString
    var name: String
    var host: String
    var port: Int = 22
    var username: String = "root"
    var auth: Auth = .password

    var address: String { "\(username)@\(host)" + (port == 22 ? "" : ":\(port)") }
}

struct ServerConfig: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var url: String
    var username: String

    static func new() -> ServerConfig {
        ServerConfig(id: UUID().uuidString, name: "Мой компьютер", url: "http://192.168.1.10:4096", username: "opencode")
    }
}

struct Project: Identifiable, Hashable {
    let name: String
    let url: URL
    var sessionCount: Int
    var modified: Date
    var meta: ProjectMeta = ProjectMeta()

    var id: String { name }
}

/// Per-project settings, stored in `<project>/.pocketcode/project.json`.
struct ProjectMeta: Codable, Hashable {
    /// Index into `Palette.tiles`; nil picks a color from the name.
    var colorIndex: Int?
    /// SF Symbol for the tile; nil shows the first letter.
    var icon: String?
    var summary: String = ""
    var pinned: Bool = false
    var createdAt: Date?
    /// Model new chats in this project start with; nil uses the app default.
    var model: ModelRef?
    /// System prompt new chats in this project start with; nil uses the app default.
    var promptID: String?

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        colorIndex = try c.decodeIfPresent(Int.self, forKey: .colorIndex)
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
        model = try c.decodeIfPresent(ModelRef.self, forKey: .model)
        promptID = try c.decodeIfPresent(String.self, forKey: .promptID)
    }
}

/// Chats started without a project live in their own small workspace, so the agent
/// still has a sandboxed folder to work in. It is visible in Files as "Chats".
enum Workspace {
    static var generalURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Chats", isDirectory: true)
    }

    static var general: Project {
        let url = generalURL
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return Project(name: "Без проекта", url: url, sessionCount: 0, modified: Date.distantPast)
    }
}

extension Project {
    var isGeneral: Bool {
        url.standardizedFileURL.path == Workspace.generalURL.standardizedFileURL.path
    }
}
