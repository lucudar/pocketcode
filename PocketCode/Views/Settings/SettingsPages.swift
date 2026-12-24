import SwiftUI

/// The screens one level below the main settings screen. Each holds the settings that used to
/// sit on the long main screen, unchanged, with shorter explanations.
struct SettingsPageView: View {
    let page: SettingsPage

    var body: some View {
        switch page {
        case .providers: ProvidersSettingsView()
        case .agent: AgentSettingsView()
        case .prompts: SystemPromptsView()
        case .connections: ConnectionsSettingsView()
        case .background: BackgroundSettingsView()
        case .about: AboutSettingsView()
        case .interfaceText: InterfaceTextSettingsView()
        case .interfaceChat: InterfaceChatSettingsView()
        case .interfaceSidebar: InterfaceSidebarSettingsView()
        }
    }
}

// MARK: - Providers

struct ProvidersSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @State private var newProvider: ProviderConfig?

    var body: some View {
        NavyForm {
            Section {
                ForEach(settings.providers) { provider in
                    NavigationLink {
                        ProviderEditView(provider: provider, isNew: false)
                    } label: {
                        ProviderRow(provider: provider, keyMissing: SettingsSummary.isKeyMissing(provider, key: settings.apiKey(for: provider.id)))
                    }
                }
                .onDelete { offsets in
                    for i in offsets { settings.deleteProvider(settings.providers[i].id) }
                }
                Button { newProvider = ProviderConfig.custom() } label: {
                    Label("Добавить провайдера", systemImage: "plus.circle.fill")
                }
            } footer: {
                Text("OpenAI-совместимый или Anthropic API: адрес, ключ и «Загрузить все модели». Ключи хранятся в Связке ключей iOS.")
            }
        }
        .warmBackground()
        .navigationTitle("Провайдеры")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $newProvider) { provider in
            NavigationStack {
                ProviderEditView(provider: provider, isNew: true)
            }
            .environmentObject(settings)
        }
    }
}

// MARK: - Agent

struct AgentSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        NavyForm {
            Section {
                Picker(selection: $settings.contextWindow) {
                    Text("Авто").tag(0)
                    ForEach(SettingsSummary.contextWindows, id: \.self) { n in
                        Text(SettingsSummary.contextWindow(n)).tag(n)
                    }
                } label: {
                    Label("Окно контекста", systemImage: "rectangle.stack")
                }
                Toggle(isOn: $settings.autoCompact) {
                    Label("Автосжатие контекста", systemImage: "arrow.down.right.and.arrow.up.left")
                }
            } footer: {
                Text("«Авто» подбирает окно по модели. При 80% окна старая история сжимается в сводку, последние сообщения остаются как есть.")
            }

            Section {
                NavigationLink(value: Route.settingsPage(.prompts)) {
                    SettingsRow(title: "Системные промпты", symbol: "text.quote") {
                        Text(settings.activePrompt?.name ?? (settings.systemPrompts.isEmpty ? "Нет" : "Не выбран"))
                    }
                }
            } footer: {
                Text("Агент работает без лимита шагов, пока не закончит задачу.")
            }
        }
        .warmBackground()
        .navigationTitle("Агент")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Connections

struct ConnectionsSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @State private var editingServer: ServerConfig?
    @State private var editingMCP: MCPServerConfig?
    @State private var editingSSH: SSHHostConfig?

    var body: some View {
        NavyForm {
            Section {
                ForEach(settings.servers) { server in
                    Button { editingServer = server } label: {
                        HStack(spacing: 12) {
                            IconTile(symbol: "desktopcomputer", color: .indigo, size: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(server.name).foregroundStyle(.primary)
                                Text(server.url).font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .onDelete { offsets in
                    for i in offsets { settings.deleteServer(settings.servers[i].id) }
                }
                Button { editingServer = ServerConfig.new() } label: {
                    Label("Подключить компьютер", systemImage: "plus.circle.fill")
                }
            } header: {
                Text("Компьютеры с opencode")
            }

            Section {
                ForEach(settings.sshHosts) { host in
                    Button { editingSSH = host } label: {
                        HStack(spacing: 12) {
                            IconTile(symbol: "server.rack", color: .purple, size: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(host.name).foregroundStyle(.primary)
                                Text(host.address).font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .onDelete { offsets in
                    for i in offsets { settings.deleteSSH(settings.sshHosts[i].id) }
                }
                Button { editingSSH = SSHHostConfig(name: "Мой сервер", host: "") } label: {
                    Label("Добавить сервер", systemImage: "plus.circle.fill")
                }
            } header: {
                Text("Серверы (SSH)")
            } footer: {
                Text("В чате: «+» → Терминал. Сообщение с «!» выполняется как команда.")
            }

            Section {
                ForEach(settings.mcpServers) { server in
                    Button { editingMCP = server } label: {
                        HStack(spacing: 12) {
                            IconTile(symbol: "puzzlepiece.extension", color: .teal, size: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(server.name).foregroundStyle(.primary)
                                Text(server.url).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            if !server.enabled {
                                Text("Выкл").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .onDelete { offsets in
                    for i in offsets { settings.deleteMCP(settings.mcpServers[i].id) }
                }
                Button { editingMCP = MCPServerConfig(name: "", url: "https://") } label: {
                    Label("Добавить MCP-сервер", systemImage: "plus.circle.fill")
                }
            } header: {
                Text("MCP")
            } footer: {
                Text("Streamable HTTP. Первый вызов каждого инструмента вы подтверждаете.")
            }

            Section {
                SecureField("ghp_…", text: $settings.githubToken)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
            } header: {
                Text("Токен GitHub")
            } footer: {
                Text("Необязательно: для приватных репозиториев и лимитов API.")
            }
        }
        .warmBackground()
        .navigationTitle("Подключения")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editingMCP) { server in
            NavigationStack {
                MCPEditView(server: server, isNew: !settings.mcpServers.contains { $0.id == server.id })
            }
            .environmentObject(settings)
        }
        .sheet(item: $editingSSH) { host in
            NavigationStack {
                SSHHostEditView(host: host, isNew: !settings.sshHosts.contains { $0.id == host.id })
            }
            .environmentObject(settings)
        }
        .sheet(item: $editingServer) { server in
            NavigationStack {
                ServerEditView(server: server, isNew: !settings.servers.contains { $0.id == server.id })
            }
            .environmentObject(settings)
        }
    }
}

// MARK: - Background and notifications

struct BackgroundSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        NavyForm {
            Section {
                Toggle(isOn: $settings.backgroundMode) {
                    Label("Работать в фоне", systemImage: "moon.zzz")
                }
                Toggle(isOn: $settings.liveActivities) {
                    Label("Dynamic Island", systemImage: "capsule.inset.filled")
                }
                Toggle(isOn: $settings.notifyOnFinish) {
                    Label("Уведомлять о завершении", systemImage: "bell")
                }
            } footer: {
                Text("После сворачивания ответ не обрывается, ход работы виден в Dynamic Island и на экране блокировки. Пропала связь — агент повторит запрос.")
            }
        }
        .warmBackground()
        .navigationTitle("Фон и уведомления")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - About

struct AboutSettingsView: View {
    var body: some View {
        NavyForm {
            Section {
                HStack {
                    Text("Версия")
                    Spacer()
                    Text(SettingsSummary.appVersion).foregroundStyle(.secondary)
                }
                Link(destination: URL(string: "https://opencode.ai/docs")!) {
                    Label("Документация opencode", systemImage: "book")
                }
            } footer: {
                Text("PocketCode — мобильный ИИ-агент для кода в духе opencode.")
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
            }
        }
        .warmBackground()
        .navigationTitle("О приложении")
        .navigationBarTitleDisplayMode(.inline)
    }
}
