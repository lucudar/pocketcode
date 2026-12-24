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
    @Published var systemPrompts: [SystemPrompt] { didSet { save() } }
    /// Prompt used by chats that didn't pick their own; nil means none.
    @Published var activePromptID: String? { didSet { save() } }
    /// Keep the agent running while the app is in the background.
    @Published var backgroundMode: Bool { didSet { save(); applyRuntimeFlags() } }
    /// Show the agent's progress in the Dynamic Island and on the Lock Screen.
    @Published var liveActivities: Bool { didSet { save(); applyRuntimeFlags() } }
    /// Notify when the agent finishes while the app is in the background.
    @Published var notifyOnFinish: Bool { didSet { save(); applyRuntimeFlags() } }
    @Published var codeFontSize: Double { didSet { save() } }
    @Published var serifResponses: Bool { didSet { save() } }
    /// Everything about how the interface looks.
    @Published var ui: InterfacePrefs { didSet { save(); applyInterface() } }
    /// Starred models, shown first in the model picker.
    @Published var favoriteModels: [ModelRef] { didSet { save() } }
    /// Recently picked models, newest first.
    @Published var recentModels: [ModelRef] { didSet { save() } }
    @Published var githubToken: String { didSet { Keychain.set(githubToken, for: "github.token") } }

    private struct Persisted: Codable {
        var providers: [ProviderConfig]?
        var servers: [ServerConfig]?
        var defaultModel: ModelRef?
        var accent: AccentChoice?
        /// The Hermes-style brand pick; replaces `accent`, whose old default was orange.
        var brand: AccentChoice?
        var appearance: AppearanceChoice?
        var contextWindow: Int?
        var autoCompact: Bool?
        var defaultEffort: ReasoningEffort?
        var mcpServers: [MCPServerConfig]?
        var sshHosts: [SSHHostConfig]?
        var customInstructions: String?
        var systemPrompts: [SystemPrompt]?
        var activePromptID: String?
        var backgroundMode: Bool?
        var liveActivities: Bool?
        var notifyOnFinish: Bool?
        var codeFontSize: Double?
        var serifResponses: Bool?
        /// Replaces `serifResponses`: replies are now set in the sans face by default.
        var serifReplies: Bool?
        var ui: InterfacePrefs?
        var favoriteModels: [ModelRef]?
        var recentModels: [ModelRef]?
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
        accent = stored.brand ?? .blue
        appearance = stored.appearance ?? .system
        contextWindow = stored.contextWindow ?? 0
        autoCompact = stored.autoCompact ?? true
        defaultEffort = stored.defaultEffort ?? .high
        mcpServers = stored.mcpServers ?? []
        sshHosts = stored.sshHosts ?? []
        if let prompts = stored.systemPrompts {
            systemPrompts = prompts
            activePromptID = stored.activePromptID
        } else if let legacy = stored.customInstructions?.trimmingCharacters(in: .whitespacesAndNewlines), !legacy.isEmpty {
            // Older versions had a single prompt: keep it as the default one.
            let migrated = SystemPrompt(name: "Основной", text: legacy)
            systemPrompts = [migrated]
            activePromptID = migrated.id
        } else {
            systemPrompts = []
            activePromptID = nil
        }
        backgroundMode = stored.backgroundMode ?? true
        liveActivities = stored.liveActivities ?? true
        notifyOnFinish = stored.notifyOnFinish ?? true
        codeFontSize = stored.codeFontSize ?? 13
        serifResponses = stored.serifReplies ?? false
        if let prefs = stored.ui {
            ui = prefs
        } else {
            var prefs = InterfacePrefs()
            if stored.serifReplies == true { prefs.replyFont = .serif }
            ui = prefs
        }
        favoriteModels = stored.favoriteModels ?? []
        recentModels = stored.recentModels ?? []
        githubToken = Keychain.get("github.token") ?? ""
        applyRuntimeFlags()
        Appearance.tone = ui.tone
        Haptics.enabled = ui.haptics
        LiveActivityCenter.shared.cleanUpStale()
    }

    private func applyInterface() {
        Haptics.enabled = ui.haptics
        Appearance.apply(ui.tone)
    }

    private func applyRuntimeFlags() {
        BackgroundRunner.shared.keepAliveEnabled = backgroundMode
        LiveActivityCenter.shared.enabled = liveActivities
        AgentNotifier.enabled = notifyOnFinish
    }

    private func save() {
        let p = Persisted(
            providers: providers,
            servers: servers,
            defaultModel: defaultModel,
            accent: nil,
            brand: accent,
            appearance: appearance,
            contextWindow: contextWindow,
            autoCompact: autoCompact,
            defaultEffort: defaultEffort,
            mcpServers: mcpServers,
            sshHosts: sshHosts,
            customInstructions: nil,
            systemPrompts: systemPrompts,
            activePromptID: activePromptID,
            backgroundMode: backgroundMode,
            liveActivities: liveActivities,
            notifyOnFinish: notifyOnFinish,
            codeFontSize: codeFontSize,
            serifResponses: nil,
            serifReplies: serifResponses,
            ui: ui,
            favoriteModels: favoriteModels,
            recentModels: recentModels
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
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        // Keys live in the keychain, not in a @Published property: without this the settings
        // screens keep showing "Нет ключа" after only the key was changed.
        if key != (apiKey(for: providerID) ?? "") { objectWillChange.send() }
        Keychain.set(key, for: "provider.\(providerID)")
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

    // MARK: Favorites & recents

    func isFavorite(_ ref: ModelRef) -> Bool {
        favoriteModels.contains(ref)
    }

    func toggleFavorite(_ ref: ModelRef) {
        if let i = favoriteModels.firstIndex(of: ref) {
            favoriteModels.remove(at: i)
        } else {
            favoriteModels.append(ref)
        }
        Haptics.selection()
    }

    func noteRecent(_ ref: ModelRef) {
        var list = recentModels.filter { $0 != ref }
        list.insert(ref, at: 0)
        recentModels = Array(list.prefix(6))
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

    // MARK: Context window

    /// The window to plan for: the user's choice, or a guess from the model's name when set to automatic (0).
    func contextWindow(for modelID: String?) -> Int {
        if contextWindow > 0 { return contextWindow }
        return Self.guessContextWindow(modelID ?? "")
    }

    static func guessContextWindow(_ model: String) -> Int {
        let m = model.lowercased()
        if m.contains("[1m]") || m.hasSuffix("-1m") { return 1_000_000 }
        if m.contains("gemini") || m.contains("gpt-4.1") || m.contains("llama-4") { return 1_000_000 }
        if m.contains("gpt-5") || m.contains("codex") { return 400_000 }
        if m.contains("grok-4") || m.contains("kimi") || m.contains("qwen3-coder") { return 256_000 }
        if m.contains("claude") || m.contains("o1") || m.contains("o3") || m.contains("o4") { return 200_000 }
        if m.contains("minimax") { return 1_000_000 }
        return 128_000
    }

    // MARK: System prompts

    static let noPromptID = "none"

    var activePrompt: SystemPrompt? {
        guard let id = activePromptID else { return nil }
        return systemPrompts.first { $0.id == id }
    }

    /// The prompt a chat uses: its own choice, "none", or the default (nil).
    func prompt(forChat choice: String?) -> SystemPrompt? {
        guard let choice else { return activePrompt }
        if choice == Self.noPromptID { return nil }
        return systemPrompts.first { $0.id == choice } ?? activePrompt
    }

    func upsertPrompt(_ prompt: SystemPrompt) {
        if let i = systemPrompts.firstIndex(where: { $0.id == prompt.id }) {
            if systemPrompts[i] != prompt { systemPrompts[i] = prompt }
        } else {
            systemPrompts.append(prompt)
            if systemPrompts.count == 1 { activePromptID = prompt.id }
        }
    }

    func deletePrompt(_ id: String) {
        systemPrompts.removeAll { $0.id == id }
        if activePromptID == id { activePromptID = nil }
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
