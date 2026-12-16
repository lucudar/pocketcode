import SwiftUI

struct ResolvedModel {
    let provider: ProviderConfig
    let modelID: String

    var ref: ModelRef { ModelRef(providerID: provider.id, modelID: modelID) }
}

@MainActor
final class SettingsStore: ObservableObject {
    @Published var providers: [ProviderConfig] { didSet { save() } }
    @Published var servers: [ServerConfig] { didSet { save() } }
    @Published var defaultModel: ModelRef? { didSet { save() } }
    @Published var accent: AccentChoice { didSet { save() } }
    @Published var appearance: AppearanceChoice { didSet { save() } }
    @Published var contextWindow: Int { didSet { save() } }
    @Published var autoCompact: Bool { didSet { save() } }
    @Published var defaultEffort: ReasoningEffort { didSet { save() } }
    @Published var mcpServers: [MCPServerConfig] { didSet { save() } }
    @Published var sshHosts: [SSHHostConfig] { didSet { save() } }
    @Published var customInstructions: String { didSet { save() } }
    @Published var codeFontSize: Double { didSet { save() } }
    @Published var serifResponses: Bool { didSet { save() } }
    @Published var githubToken: String { didSet { Keychain.set(githubToken, for: "github.token") } }

    private struct Persisted: Codable {
        var providers: [ProviderConfig]?
        var servers: [ServerConfig]?
        var defaultModel: ModelRef?
        var accent: AccentChoice?
        var appearance: AppearanceChoice?
        var contextWindow: Int?
        var autoCompact: Bool?
        var defaultEffort: ReasoningEffort?
        var mcpServers: [MCPServerConfig]?
        var sshHosts: [SSHHostConfig]?
        var customInstructions: String?
        var codeFontSize: Double?
        var serifResponses: Bool?
    }

    private static let storageKey = "pocketcode.settings.v1"

    init() {
        var stored = Persisted()
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(Persisted.self, from: data) {
            stored = decoded
        }
        providers = stored.providers ?? []
        servers = stored.servers ?? []
        defaultModel = stored.defaultModel
        accent = stored.accent ?? .orange
        appearance = stored.appearance ?? .system
        contextWindow = stored.contextWindow ?? 128_000
        autoCompact = stored.autoCompact ?? true
        defaultEffort = stored.defaultEffort ?? .high
        mcpServers = stored.mcpServers ?? []
        sshHosts = stored.sshHosts ?? []
        customInstructions = stored.customInstructions ?? ""
        codeFontSize = stored.codeFontSize ?? 13
        serifResponses = stored.serifResponses ?? true
        githubToken = Keychain.get("github.token") ?? ""
    }

    private func save() {
        let p = Persisted(
            providers: providers,
            servers: servers,
            defaultModel: defaultModel,
            accent: accent,
            appearance: appearance,
            contextWindow: contextWindow,
            autoCompact: autoCompact,
            defaultEffort: defaultEffort,
            mcpServers: mcpServers,
            sshHosts: sshHosts,
            customInstructions: customInstructions,
            codeFontSize: codeFontSize,
            serifResponses: serifResponses
        )
        if let data = try? JSONEncoder().encode(p) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    // MARK: Providers

    var hasProvider: Bool { providers.contains { !$0.models.isEmpty } }

    func apiKey(for providerID: String) -> String? {
        Keychain.get("provider.\(providerID)")
    }

    func setAPIKey(_ key: String, for providerID: String) {
        Keychain.set(key.trimmingCharacters(in: .whitespacesAndNewlines), for: "provider.\(providerID)")
    }

    func provider(_ id: String) -> ProviderConfig? {
        providers.first { $0.id == id }
    }

    func addProvider(_ provider: ProviderConfig) {
        providers.append(provider)
        if defaultModel == nil, let first = provider.models.first {
            defaultModel = ModelRef(providerID: provider.id, modelID: first)
        }
    }

    func updateProvider(_ provider: ProviderConfig) {
        guard let i = providers.firstIndex(where: { $0.id == provider.id }) else { return }
        if providers[i] != provider { providers[i] = provider }
        if let dm = defaultModel, dm.providerID == provider.id, !provider.models.contains(dm.modelID) {
            defaultModel = provider.models.first.map { ModelRef(providerID: provider.id, modelID: $0) }
        }
        if defaultModel == nil, let first = provider.models.first {
            defaultModel = ModelRef(providerID: provider.id, modelID: first)
        }
    }

    func deleteProvider(_ id: String) {
        providers.removeAll { $0.id == id }
        Keychain.set(nil, for: "provider.\(id)")
        if defaultModel?.providerID == id {
            defaultModel = providers.first.flatMap { p in p.models.first.map { ModelRef(providerID: p.id, modelID: $0) } }
        }
    }

    func modelGroups() -> [ModelGroup] {
        providers.filter { !$0.models.isEmpty }.map { p in
            ModelGroup(
                id: p.id,
                name: p.name,
                models: p.models.map { ModelOption(ref: ModelRef(providerID: p.id, modelID: $0), name: $0) }
            )
        }
    }

    /// Picks the requested model if it still exists, otherwise the default, otherwise anything available.
    func resolve(_ ref: ModelRef?) -> ResolvedModel? {
        for candidate in [ref, defaultModel] {
            if let c = candidate, let p = provider(c.providerID), p.models.contains(c.modelID) {
                return ResolvedModel(provider: p, modelID: c.modelID)
            }
        }
        if let p = providers.first(where: { !$0.models.isEmpty }), let m = p.models.first {
            return ResolvedModel(provider: p, modelID: m)
        }
        return nil
    }

    // MARK: Servers

    func serverPassword(_ id: String) -> String? {
        Keychain.get("server.\(id)")
    }

    func setServerPassword(_ password: String, for id: String) {
        Keychain.set(password, for: "server.\(id)")
    }

    func upsertServer(_ server: ServerConfig) {
        if let i = servers.firstIndex(where: { $0.id == server.id }) {
            if servers[i] != server { servers[i] = server }
        } else {
            servers.append(server)
        }
    }

    func deleteServer(_ id: String) {
        servers.removeAll { $0.id == id }
        Keychain.set(nil, for: "server.\(id)")
    }

    // MARK: MCP

    func mcpHeader(_ id: String) -> String? { Keychain.get("mcp.\(id)") }
    func setMCPHeader(_ value: String, for id: String) {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        Keychain.set(v.isEmpty ? nil : v, for: "mcp.\(id)")
    }

    func upsertMCP(_ server: MCPServerConfig) {
        if let i = mcpServers.firstIndex(where: { $0.id == server.id }) {
            if mcpServers[i] != server { mcpServers[i] = server }
        } else {
            mcpServers.append(server)
        }
    }

    func deleteMCP(_ id: String) {
        mcpServers.removeAll { $0.id == id }
        Keychain.set(nil, for: "mcp.\(id)")
    }

    // MARK: SSH

    func sshSecret(_ id: String) -> String? { Keychain.get("ssh.\(id)") }
    func setSSHSecret(_ value: String, for id: String) {
        Keychain.set(value.isEmpty ? nil : value, for: "ssh.\(id)")
    }
    func sshPassphrase(_ id: String) -> String? { Keychain.get("ssh.pass.\(id)") }
    func setSSHPassphrase(_ value: String, for id: String) {
        Keychain.set(value.isEmpty ? nil : value, for: "ssh.pass.\(id)")
    }

    func upsertSSH(_ host: SSHHostConfig) {
        if let i = sshHosts.firstIndex(where: { $0.id == host.id }) {
            if sshHosts[i] != host { sshHosts[i] = host }
        } else {
            sshHosts.append(host)
        }
    }

    func deleteSSH(_ id: String) {
        sshHosts.removeAll { $0.id == id }
        Keychain.set(nil, for: "ssh.\(id)")
        Keychain.set(nil, for: "ssh.pass.\(id)")
        SSHKnownHosts.forget(id)
    }

    func sshHost(_ id: String?) -> SSHHostConfig? {
        guard let id else { return nil }
        return sshHosts.first { $0.id == id }
    }

    func api(for server: ServerConfig) -> OpenCodeAPI? {
        OpenCodeAPI(server: server, password: serverPassword(server.id))
    }
}
