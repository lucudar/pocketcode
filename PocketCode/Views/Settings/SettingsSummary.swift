import Foundation

/// The inner settings screens one level below the main settings screen.
enum SettingsPage: String, Hashable, CaseIterable {
    case providers, agent, connections, background, about
    case prompts
    case interfaceText, interfaceChat, interfaceSidebar
}

/// The short values the main settings screen shows next to each group.
enum SettingsSummary {
    static let contextWindows = [32_000, 64_000, 128_000, 200_000, 256_000, 400_000, 1_000_000]

    /// "Авто" or a short size such as "128K" / "1M".
    static func contextWindow(_ tokens: Int) -> String {
        tokens == 0 ? "Авто" : Fmt.tokens(tokens).replacingOccurrences(of: ".0", with: "")
    }

    /// The provider needs an API key and has none. Local servers without a key are fine.
    static func isKeyMissing(_ provider: ProviderConfig, key: String?) -> Bool {
        provider.expectsKey && (key ?? "").isEmpty
    }

    /// How many providers still need an API key.
    static func missingKeys(_ providers: [ProviderConfig], key: (String) -> String?) -> Int {
        providers.filter { isKeyMissing($0, key: key($0.id)) }.count
    }

    /// Everything set up on the connections screen: computers, SSH servers, MCP servers and the GitHub token.
    static func connections(servers: Int, sshHosts: Int, mcpServers: Int, githubToken: String) -> String {
        let hasToken = !githubToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return count(servers + sshHosts + mcpServers + (hasToken ? 1 : 0))
    }

    /// The only provider's name, how many there are, or "Нет".
    static func providers(_ providers: [ProviderConfig]) -> String {
        providers.count == 1 ? providers[0].name : count(providers.count)
    }

    static func count(_ n: Int) -> String { n == 0 ? "Нет" : "\(n)" }

    static func onOff(_ on: Bool) -> String { on ? "Вкл" : "Выкл" }

    static var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }
}
