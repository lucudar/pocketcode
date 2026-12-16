import Foundation

struct LLMToolCall {
    var id: String
    var name: String
    var arguments: String
}

struct LLMMessage {
    enum Role { case user, assistant, tool }

    var role: Role
    var text: String
    var toolCalls: [LLMToolCall] = []
    var toolCallID: String? = nil
    var isError: Bool = false
}

struct LLMToolSpec {
    let name: String
    let description: String
    let parameters: [String: Any]
}

enum LLMEvent {
    case text(String)
    case reasoning(String)
    case toolCall(LLMToolCall)
    case usage(input: Int, output: Int)
    case finished(String?)
}

struct LLMError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

protocol LLMClient {
    func stream(system: String, messages: [LLMMessage], tools: [LLMToolSpec]) -> AsyncThrowingStream<LLMEvent, Error>
}

enum LLMFactory {
    static func client(provider: ProviderConfig, model: String, apiKey: String?) -> LLMClient {
        switch provider.kind {
        case .openai:
            return OpenAIClient(baseURL: provider.baseURL, apiKey: apiKey, model: model)
        case .anthropic:
            return AnthropicClient(baseURL: provider.baseURL, apiKey: apiKey, model: model)
        }
    }
}

enum HTTP {
    static func endpoint(_ base: String, _ path: String) throws -> URL {
        var b = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while b.hasSuffix("/") { b.removeLast() }
        guard let url = URL(string: b + "/" + path), url.scheme != nil, url.host != nil else {
            throw LLMError(message: "Некорректный адрес API: \(base)")
        }
        return url
    }

    static func errorMessage(data: Data, status: Int) -> String {
        var message = String(data: data, encoding: .utf8) ?? ""
        if let json = JSONValue.parse(data) {
            if let m = json["error"]?["message"]?.string ?? json["error"]?.string ?? json["message"]?.string ?? json["detail"]?.string {
                message = m
            }
        }
        message = String(message.prefix(500))
        switch status {
        case 401: return "Неверный API-ключ (401). \(message)"
        case 402: return "Недостаточно средств на счёте (402). \(message)"
        case 403: return "Доступ запрещён (403). \(message)"
        case 404: return "Не найдено (404) — проверьте адрес и модель. \(message)"
        case 429: return "Слишком много запросов (429). \(message)"
        default: return "HTTP \(status): \(message)"
        }
    }

    static func error(from bytes: URLSession.AsyncBytes, response: URLResponse) async -> LLMError {
        var data = Data()
        do {
            for try await b in bytes {
                data.append(b)
                if data.count > 64_000 { break }
            }
        } catch {}
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return LLMError(message: errorMessage(data: data, status: status))
    }

    static func ssePayload(_ line: String) -> String? {
        guard line.hasPrefix("data:") else { return nil }
        return String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
    }
}

enum ModelFetcher {
    static func fetch(provider: ProviderConfig, apiKey: String?) async throws -> [String] {
        var req = URLRequest(url: try HTTP.endpoint(provider.baseURL, "models"))
        req.timeoutInterval = 30
        if let apiKey, !apiKey.isEmpty {
            switch provider.kind {
            case .openai:
                req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            case .anthropic:
                req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
                req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            }
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw LLMError(message: HTTP.errorMessage(data: data, status: status))
        }
        guard let json = JSONValue.parse(data) else { throw LLMError(message: "Непонятный ответ сервера") }
        let list = json["data"]?.array ?? json["models"]?.array ?? json.array ?? []
        let ids = list.compactMap { $0["id"]?.string ?? $0["name"]?.string }
        return Array(Set(ids)).sorted()
    }
}
