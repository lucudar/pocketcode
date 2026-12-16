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

struct ProviderPreset: Identifiable {
    let id: String
    let name: String
    let kind: ProviderKind
    let baseURL: String
    let models: [String]
    let icon: String
    let color: Color
    let note: String
    let keyURL: String?

    func makeConfig() -> ProviderConfig {
        ProviderConfig(
            id: UUID().uuidString,
            name: name,
            kind: kind,
            baseURL: baseURL,
            models: models,
            icon: icon,
            presetID: id
        )
    }

    static func find(_ id: String?) -> ProviderPreset? {
        guard let id else { return nil }
        return all.first { $0.id == id }
    }

    static let all: [ProviderPreset] = [
        ProviderPreset(
            id: "openrouter", name: "OpenRouter", kind: .openai,
            baseURL: "https://openrouter.ai/api/v1",
            models: ["anthropic/claude-sonnet-4.5", "openai/gpt-5", "google/gemini-2.5-pro", "deepseek/deepseek-chat-v3.1", "qwen/qwen3-coder"],
            icon: "point.3.connected.trianglepath.dotted", color: .indigo,
            note: "Сотни моделей по одному ключу", keyURL: "https://openrouter.ai/keys"
        ),
        ProviderPreset(
            id: "anthropic", name: "Anthropic", kind: .anthropic,
            baseURL: "https://api.anthropic.com/v1",
            models: ["claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"],
            icon: "asterisk", color: .orange,
            note: "Модели Claude напрямую", keyURL: "https://console.anthropic.com/settings/keys"
        ),
        ProviderPreset(
            id: "openai", name: "OpenAI", kind: .openai,
            baseURL: "https://api.openai.com/v1",
            models: ["gpt-5", "gpt-5-mini", "gpt-4.1"],
            icon: "circle.hexagonpath", color: .green,
            note: "Модели GPT", keyURL: "https://platform.openai.com/api-keys"
        ),
        ProviderPreset(
            id: "gemini", name: "Google Gemini", kind: .openai,
            baseURL: "https://generativelanguage.googleapis.com/v1beta/openai",
            models: ["gemini-2.5-pro", "gemini-2.5-flash"],
            icon: "sparkle", color: .blue,
            note: "OpenAI-совместимый API Gemini", keyURL: "https://aistudio.google.com/apikey"
        ),
        ProviderPreset(
            id: "deepseek", name: "DeepSeek", kind: .openai,
            baseURL: "https://api.deepseek.com/v1",
            models: ["deepseek-chat", "deepseek-reasoner"],
            icon: "water.waves", color: .cyan,
            note: "Недорогие и сильные модели", keyURL: "https://platform.deepseek.com/api_keys"
        ),
        ProviderPreset(
            id: "groq", name: "Groq", kind: .openai,
            baseURL: "https://api.groq.com/openai/v1",
            models: ["moonshotai/kimi-k2-instruct", "openai/gpt-oss-120b", "llama-3.3-70b-versatile"],
            icon: "bolt.fill", color: .pink,
            note: "Очень быстрый инференс", keyURL: "https://console.groq.com/keys"
        ),
        ProviderPreset(
            id: "ollama", name: "Ollama (локально)", kind: .openai,
            baseURL: "http://192.168.1.10:11434/v1",
            models: ["qwen2.5-coder:14b"],
            icon: "desktopcomputer", color: .gray,
            note: "Модель на вашем компьютере в той же сети", keyURL: nil
        ),
        ProviderPreset(
            id: "custom", name: "Свой провайдер", kind: .openai,
            baseURL: "https://",
            models: [],
            icon: "slider.horizontal.3", color: .purple,
            note: "Любой OpenAI-совместимый API", keyURL: nil
        ),
    ]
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

    var id: String { name }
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
