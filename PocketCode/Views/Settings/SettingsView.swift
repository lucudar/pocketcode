import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent

    @State private var showModelPicker = false
    @State private var editingServer: ServerConfig?
    @State private var newProvider: ProviderConfig?
    @State private var editingMCP: MCPServerConfig?
    @State private var editingSSH: SSHHostConfig?

    var body: some View {
            NavyForm {
                Section {
                    Button { showModelPicker = true } label: {
                        HStack {
                            Label("Модель по умолчанию", systemImage: "cpu")
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(settings.resolve(settings.defaultModel)?.ref.short ?? "Не выбрана")
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }

                Section {
                    ForEach(settings.providers) { provider in
                        NavigationLink {
                            ProviderEditView(provider: provider, isNew: false)
                        } label: {
                            ProviderRow(provider: provider, hasKey: !(settings.apiKey(for: provider.id) ?? "").isEmpty)
                        }
                    }
                    .onDelete { offsets in
                        for i in offsets { settings.deleteProvider(settings.providers[i].id) }
                    }
                    Button { newProvider = ProviderConfig.custom() } label: {
                        Label("Добавить провайдера", systemImage: "plus.circle.fill")
                    }
                } header: {
                    Text("Провайдеры")
                } footer: {
                    Text("Любой сервис с OpenAI-совместимым или Anthropic API: укажите адрес и ключ, затем загрузите все модели одной кнопкой. Ключи хранятся в Связке ключей iOS.")
                }

                Section("Компьютеры с opencode") {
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
                }

                Section {
                    Picker(selection: $settings.defaultEffort) {
                        ForEach(ReasoningEffort.allCases) { Text($0.title).tag($0) }
                    } label: {
                        Label("Thinking effort", systemImage: "brain")
                    }
                    Picker(selection: $settings.contextWindow) {
                        Text("Авто").tag(0)
                        ForEach([32_000, 64_000, 128_000, 200_000, 256_000, 400_000, 1_000_000], id: \.self) { n in
                            Text(Fmt.tokens(n).replacingOccurrences(of: ".0", with: "")).tag(n)
                        }
                    } label: {
                        Label("Окно контекста", systemImage: "rectangle.stack")
                    }
                    Toggle(isOn: $settings.autoCompact) {
                        Label("Автосжатие контекста", systemImage: "arrow.down.right.and.arrow.up.left")
                    }
                    NavigationLink {
                        SystemPromptsView()
                    } label: {
                        HStack {
                            Label("Системные промпты", systemImage: "text.quote")
                            Spacer()
                            Text(settings.activePrompt?.name ?? (settings.systemPrompts.isEmpty ? "Нет" : "Не выбран"))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                } header: {
                    Text("Агент")
                } footer: {
                    Text("Агент работает без лимита шагов, пока не закончит задачу. Когда разговор займёт 80% окна контекста, он сам сожмёт старую историю в сводку, а последние сообщения оставит как есть. «Авто» подбирает окно по названию модели. Промптов может быть несколько: один основной, а в любом чате можно выбрать другой через «+».")
                }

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
                } header: {
                    Text("Фон")
                } footer: {
                    Text("Пока агент работает, приложение не засыпает после сворачивания, поэтому запрос к модели не обрывается с ошибкой соединения. Ход работы виден в Dynamic Island и на экране блокировки, а по окончании приходит уведомление. Если связь всё же пропадёт, агент сам повторит запрос.")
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
                    Text("Подключите VPS к чату через «+» → Терминал: команды можно выполнять самому (начните сообщение с «!») или поручать агенту.")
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
                    Text("Удалённые MCP-серверы (Streamable HTTP). Их инструменты доступны агенту; первый вызов каждого инструмента вы подтверждаете.")
                }

                Section {
                    SecureField("ghp_…", text: $settings.githubToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                } header: {
                    Text("Токен GitHub")
                } footer: {
                    Text("Необязательно. Нужен для приватных репозиториев и чтобы не упираться в лимиты API при импорте.")
                }

                Section("Оформление") {
                    Picker(selection: $settings.appearance) {
                        ForEach(AppearanceChoice.allCases) { Text($0.title).tag($0) }
                    } label: {
                        Label("Тема", systemImage: "circle.lefthalf.filled")
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Label("Акцент", systemImage: "paintpalette")
                        HStack(spacing: 8) {
                            ForEach(AccentChoice.pickable) { choice in
                                Button {
                                    settings.accent = choice
                                    Haptics.selection()
                                } label: {
                                    RoundedRectangle(cornerRadius: Radius.control)
                                        .fill(choice.color)
                                        .frame(height: 28)
                                        .overlay {
                                            if settings.accent == choice {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 11, weight: .bold))
                                                    .foregroundStyle(choice.on)
                                            }
                                        }
                                        .overlay(
                                            RoundedRectangle(cornerRadius: Radius.control + 2)
                                                .stroke(settings.accent == choice ? Color.ink : Color.clear, lineWidth: 1.5)
                                                .padding(-3)
                                        )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(choice.title)
                            }
                        }
                        .padding(.horizontal, 3)
                    }
                    .padding(.vertical, 4)

                    Toggle(isOn: $settings.serifResponses) {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("Книжный шрифт ответов", systemImage: "textformat")
                            Text("Ответы агента набираются шрифтом с засечками — так длинный текст легче читать.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("Размер кода", systemImage: "textformat.size")
                            Spacer()
                            Text("\(Int(settings.codeFontSize)) pt")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $settings.codeFontSize, in: 10...18, step: 1)
                        Text("func hello() { print(\"PocketCode\") }")
                            .font(.system(size: CGFloat(settings.codeFontSize), design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    HStack {
                        Text("Версия")
                        Spacer()
                        Text(appVersion).foregroundStyle(.secondary)
                    }
                    Link(destination: URL(string: "https://opencode.ai/docs")!) {
                        Label("Документация opencode", systemImage: "book")
                    }
                } footer: {
                    Text("PocketCode — мобильный ИИ-агент для кода в духе opencode.")
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)
                }
            }
            .warmBackground()
            .navigationTitle("Настройки")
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
            .sheet(item: $newProvider) { provider in
                NavigationStack {
                    ProviderEditView(provider: provider, isNew: true)
                }
                .environmentObject(settings)
            }
            .sheet(item: $editingServer) { server in
                NavigationStack {
                    ServerEditView(server: server, isNew: !settings.servers.contains { $0.id == server.id })
                }
                .environmentObject(settings)
            }
            .sheet(isPresented: $showModelPicker) {
                ModelPickerView(groups: settings.modelGroups(), selected: settings.defaultModel, effort: $settings.defaultEffort) { ref in
                    if let ref { settings.defaultModel = ref }
                }
                .presentationDetents([.medium, .large])
            }
    }

    private var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }
}

struct ProviderRow: View {
    let provider: ProviderConfig
    let hasKey: Bool

    var body: some View {
        HStack(spacing: 12) {
            IconTile(symbol: provider.icon, color: .indigo, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(provider.name)
                Text(provider.models.isEmpty ? "Нет моделей" : Fmt.plural(provider.models.count, "модель", "модели", "моделей"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !hasKey {
                Image(systemName: "key.slash")
                    .foregroundStyle(.secondary)
                    .font(.footnote)
            }
        }
    }
}

// MARK: - System prompts

struct SystemPromptsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @State private var newPrompt: SystemPrompt?

    var body: some View {
        NavyForm {
            Section {
                Button {
                    settings.activePromptID = nil
                    Haptics.selection()
                } label: {
                    HStack {
                        Text("Без промпта").foregroundStyle(.primary)
                        Spacer()
                        if settings.activePromptID == nil {
                            Image(systemName: "checkmark").fontWeight(.semibold)
                        }
                    }
                }
                ForEach(settings.systemPrompts) { prompt in
                    NavigationLink {
                        SystemPromptEditor(prompt: prompt, isNew: false)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: settings.activePromptID == prompt.id ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(settings.activePromptID == prompt.id ? Color.primary : Color.secondary)
                                .onTapGesture {
                                    settings.activePromptID = prompt.id
                                    Haptics.selection()
                                }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(prompt.name.isEmpty ? "Без названия" : prompt.name)
                                Text(prompt.text.isEmpty ? "Пусто" : prompt.text.replacingOccurrences(of: "\n", with: " "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                    .swipeActions(edge: .leading) {
                        Button {
                            settings.activePromptID = prompt.id
                            Haptics.success()
                        } label: {
                            Label("Основной", systemImage: "checkmark")
                        }
                        .tint(.gray)
                    }
                }
                .onDelete { offsets in
                    for i in offsets { settings.deletePrompt(settings.systemPrompts[i].id) }
                }
                Button {
                    newPrompt = SystemPrompt(name: "", text: "")
                } label: {
                    Label("Новый промпт", systemImage: "plus.circle.fill")
                }
            } header: {
                Text("Основной промпт")
            } footer: {
                Text("Основной промпт добавляется ко всем чатам, как AGENTS.md. В конкретном чате можно выбрать другой: «+» → Системный промпт. Кружок слева или свайп вправо делает промпт основным.")
            }
        }
        .warmBackground()
        .navigationTitle("Системные промпты")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $newPrompt) { prompt in
            NavigationStack {
                SystemPromptEditor(prompt: prompt, isNew: true)
            }
            .environmentObject(settings)
        }
    }
}

struct SystemPromptEditor: View {
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: SystemPrompt
    @State private var makeDefault: Bool
    let isNew: Bool

    init(prompt: SystemPrompt, isNew: Bool) {
        _draft = State(initialValue: prompt)
        _makeDefault = State(initialValue: false)
        self.isNew = isNew
    }

    var body: some View {
        NavyForm {
            Section {
                TextField("Название, например «Ревьюер»", text: $draft.name)
            }
            Section {
                TextEditor(text: $draft.text)
                    .frame(minHeight: 260)
                    .overlay(alignment: .topLeading) {
                        if draft.text.isEmpty {
                            Text("Например: «Отвечай кратко. Пиши код на TypeScript со строгой типизацией. Комментарии на русском.»")
                                .foregroundStyle(.tertiary)
                                .padding(.top, 8)
                                .padding(.leading, 4)
                                .allowsHitTesting(false)
                        }
                    }
            } header: {
                Text("Текст")
            }
            Section {
                Toggle("Основной промпт", isOn: Binding(
                    get: { makeDefault || settings.activePromptID == draft.id },
                    set: { on in
                        makeDefault = on
                        if !isNew {
                            if on { settings.activePromptID = draft.id } else if settings.activePromptID == draft.id { settings.activePromptID = nil }
                        }
                    }
                ))
            }
            if !isNew {
                Section {
                    Button("Удалить промпт", role: .destructive) {
                        settings.deletePrompt(draft.id)
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(isNew ? "Новый промпт" : (draft.name.isEmpty ? "Промпт" : draft.name))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isNew {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        commit()
                        Haptics.success()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .onDisappear {
            if !isNew && settings.systemPrompts.contains(where: { $0.id == draft.id }) { commit() }
        }
    }

    private func commit() {
        var prompt = draft
        prompt.name = prompt.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if prompt.name.isEmpty { prompt.name = "Промпт \(settings.systemPrompts.count + (isNew ? 1 : 0))" }
        settings.upsertPrompt(prompt)
        if makeDefault { settings.activePromptID = prompt.id }
    }
}

// MARK: - Provider editor

struct ProviderEditView: View {
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent

    @State private var draft: ProviderConfig
    @State private var apiKey: String
    let isNew: Bool

    @State private var newModel = ""
    @State private var fetching = false
    @State private var fetched: [String]?
    @State private var lastFetched: [String]?
    @State private var errorText: String?
    @State private var infoText: String?
    @State private var keyVisible = false

    init(provider: ProviderConfig, isNew: Bool) {
        _draft = State(initialValue: provider)
        _apiKey = State(initialValue: Keychain.get("provider.\(provider.id)") ?? "")
        self.isNew = isNew
    }

    var body: some View {
        NavyForm {
            Section {
                HStack(spacing: 14) {
                    IconTile(symbol: draft.icon, color: .indigo, size: 48)
                    TextField("Название", text: $draft.name)
                        .font(.title3.weight(.semibold))
                }
                .padding(.vertical, 4)
            }

            Section {
                HStack {
                    Group {
                        if keyVisible {
                            TextField("API-ключ", text: $apiKey)
                        } else {
                            SecureField("API-ключ", text: $apiKey)
                        }
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
                    Button {
                        keyVisible.toggle()
                    } label: {
                        Image(systemName: keyVisible ? "eye.slash" : "eye")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("Ключ")
            }

            Section {
                Picker("Тип API", selection: $draft.kind) {
                    ForEach(ProviderKind.allCases) { Text($0.title).tag($0) }
                }
                TextField("https://api.example.com/v1", text: $draft.baseURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.callout.monospaced())
            } header: {
                Text("Подключение")
            } footer: {
                Text("Адрес API вместе с версией, например https://api.openai.com/v1 или https://openrouter.ai/api/v1.")
            }

            Section {
                ForEach(draft.models, id: \.self) { model in
                    HStack {
                        Text(model)
                            .font(.callout.monospaced())
                            .lineLimit(1)
                        Spacer()
                        if settings.defaultModel == ModelRef(providerID: draft.id, modelID: model) {
                            Image(systemName: "star.fill")
                                .foregroundStyle(.primary)
                                .font(.caption)
                        }
                    }
                    .contextMenu {
                        Button {
                            commit()
                            settings.defaultModel = ModelRef(providerID: draft.id, modelID: model)
                        } label: {
                            Label("Сделать моделью по умолчанию", systemImage: "star")
                        }
                    }
                    .swipeActions(edge: .leading) {
                        Button {
                            commit()
                            settings.defaultModel = ModelRef(providerID: draft.id, modelID: model)
                            Haptics.success()
                        } label: {
                            Label("По умолчанию", systemImage: "star.fill")
                        }
                        .tint(.gray)
                    }
                }
                .onDelete { draft.models.remove(atOffsets: $0) }
                .onMove { draft.models.move(fromOffsets: $0, toOffset: $1) }

                HStack {
                    TextField("id модели", text: $newModel)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.callout.monospaced())
                        .onSubmit(addModel)
                    Button(action: addModel) {
                        Image(systemName: "plus.circle.fill")
                    }
                    .disabled(newModel.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                Button {
                    Task { await fetchModels() }
                } label: {
                    HStack {
                        Label("Загрузить все модели", systemImage: "arrow.down.circle")
                        Spacer()
                        if fetching { ProgressView() }
                    }
                }
                .disabled(fetching || draft.baseURL.count < 10)

                if let all = lastFetched {
                    Button {
                        fetched = all
                    } label: {
                        Label("Выбрать вручную (\(all.count))", systemImage: "checklist")
                    }
                }

                if !draft.models.isEmpty {
                    Button(role: .destructive) {
                        withAnimation { draft.models.removeAll() }
                    } label: {
                        Label("Удалить все модели", systemImage: "trash")
                    }
                }

                if let infoText {
                    Text(infoText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if let errorText {
                    Text(errorText)
                        .font(.footnote)
                        .foregroundStyle(Color.statusDanger)
                }
            } header: {
                Text("Модели · \(draft.models.count)")
            } footer: {
                Text("«Загрузить все модели» добавляет сразу весь список провайдера. Свайп вправо — сделать моделью по умолчанию.")
            }

            if !isNew {
                Section {
                    Button("Удалить провайдера", role: .destructive) {
                        settings.deleteProvider(draft.id)
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(isNew ? "Новый провайдер" : draft.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isNew {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Добавить") {
                        commit()
                        Haptics.success()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(draft.name.isEmpty || draft.baseURL.isEmpty)
                }
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    EditButton()
                }
            }
        }
        .onDisappear {
            if !isNew { commit() }
        }
        .sheet(item: Binding(
            get: { fetched.map { FetchedModels(ids: $0) } },
            set: { if $0 == nil { fetched = nil } }
        )) { list in
            ModelSelectionSheet(available: list.ids, selected: Set(draft.models)) { chosen in
                let existing = draft.models.filter { chosen.contains($0) }
                let added = chosen.filter { !draft.models.contains($0) }.sorted()
                draft.models = existing + added
            }
        }
    }

    private func addModel() {
        let m = newModel.trimmingCharacters(in: .whitespaces)
        guard !m.isEmpty, !draft.models.contains(m) else { return }
        withAnimation { draft.models.append(m) }
        newModel = ""
    }

    private func commit() {
        if settings.providers.contains(where: { $0.id == draft.id }) {
            settings.updateProvider(draft)
        } else {
            settings.addProvider(draft)
        }
        settings.setAPIKey(apiKey.trimmingCharacters(in: .whitespacesAndNewlines), for: draft.id)
    }

    private func fetchModels() async {
        fetching = true
        errorText = nil
        infoText = nil
        do {
            let ids = try await ModelFetcher.fetch(provider: draft, apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines))
            if ids.isEmpty {
                errorText = "Сервер вернул пустой список"
            } else {
                let added = ids.filter { !draft.models.contains($0) }.sorted()
                withAnimation { draft.models += added }
                lastFetched = ids
                infoText = added.isEmpty
                    ? "Все \(ids.count) моделей уже добавлены."
                    : "Добавлено \(Fmt.plural(added.count, "модель", "модели", "моделей"))."
                if !isNew { commit() }
                Haptics.success()
            }
        } catch {
            errorText = (error as? LLMError)?.message ?? error.localizedDescription
        }
        fetching = false
    }
}

private struct FetchedModels: Identifiable {
    let ids: [String]
    var id: Int { ids.count }
}

struct ModelSelectionSheet: View {
    let available: [String]
    let onDone: ([String]) -> Void
    @State private var selected: Set<String>
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent

    init(available: [String], selected: Set<String>, onDone: @escaping ([String]) -> Void) {
        self.available = available
        self.onDone = onDone
        _selected = State(initialValue: selected)
    }

    private var filtered: [String] {
        let q = query.lowercased()
        return q.isEmpty ? available : available.filter { $0.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            List(filtered, id: \.self) { id in
                Button {
                    if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
                    Haptics.selection()
                } label: {
                    HStack {
                        Image(systemName: selected.contains(id) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected.contains(id) ? accent : Color.secondary)
                            .font(.title3)
                        Text(id)
                            .font(.callout.monospaced())
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                }
            }
            .searchable(text: $query, prompt: "Поиск")
            .navigationTitle("Выбрано: \(selected.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") {
                        onDone(Array(selected))
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
                ToolbarItem(placement: .bottomBar) {
                    let allSelected = filtered.allSatisfy { selected.contains($0) }
                    Button(allSelected ? "Снять все" : "Выбрать все") {
                        if allSelected {
                            selected.subtract(filtered)
                        } else {
                            selected.formUnion(filtered)
                        }
                        Haptics.selection()
                    }
                }
            }
        }
    }
}

// MARK: - MCP

struct MCPEditView: View {
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: MCPServerConfig
    @State private var header: String
    @State private var testing = false
    @State private var testResult: String?
    @State private var testFailed = false
    let isNew: Bool

    init(server: MCPServerConfig, isNew: Bool) {
        _draft = State(initialValue: server)
        _header = State(initialValue: Keychain.get("mcp.\(server.id)") ?? "")
        self.isNew = isNew
    }

    private var valid: Bool {
        !draft.name.trimmingCharacters(in: .whitespaces).isEmpty &&
        URL(string: draft.url).flatMap { $0.host }.map { !$0.isEmpty } == true
    }

    var body: some View {
        NavyForm {
            Section {
                TextField("Название", text: $draft.name)
                TextField("https://example.com/mcp", text: $draft.url)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.callout.monospaced())
                Toggle("Включён", isOn: $draft.enabled)
            }
            Section {
                SecureField("Bearer … или Header: value", text: $header)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.callout.monospaced())
            } header: {
                Text("Авторизация")
            } footer: {
                Text("Необязательно. Токен отправляется как Authorization: Bearer, либо укажите заголовок целиком. Хранится в Связке ключей.")
            }
            Section {
                Button {
                    Task { await test() }
                } label: {
                    HStack {
                        Label("Проверить подключение", systemImage: "bolt.horizontal")
                        Spacer()
                        if testing { ProgressView() }
                    }
                }
                .disabled(!valid || testing)
                if let testResult {
                    Text(testResult)
                        .font(.footnote)
                        .foregroundStyle(testFailed ? Color.statusDanger : Color.secondary)
                }
            }
            if !isNew {
                Section {
                    Button("Удалить сервер", role: .destructive) {
                        settings.deleteMCP(draft.id)
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(isNew ? "MCP-сервер" : draft.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Отмена") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Сохранить") {
                    settings.upsertMCP(draft)
                    settings.setMCPHeader(header.trimmingCharacters(in: .whitespacesAndNewlines), for: draft.id)
                    Haptics.success()
                    dismiss()
                }
                .fontWeight(.semibold)
                .disabled(!valid)
            }
        }
    }

    private func test() async {
        testing = true
        testResult = nil
        defer { testing = false }
        let client = MCPClient(config: draft, header: header)
        do {
            let tools = try await client.listTools()
            testFailed = false
            let names = tools.prefix(8).map(\.name).joined(separator: ", ")
            testResult = "Работает: \(Fmt.plural(tools.count, "инструмент", "инструмента", "инструментов"))" + (names.isEmpty ? "" : " — \(names)\(tools.count > 8 ? "…" : "")")
        } catch {
            testFailed = true
            testResult = (error as? LLMError)?.message ?? error.localizedDescription
        }
    }
}

// MARK: - SSH hosts

struct SSHHostEditView: View {
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: SSHHostConfig
    @State private var secret: String
    @State private var passphrase: String
    @State private var portText: String
    @State private var testing = false
    @State private var testResult: String?
    @State private var testFailed = false
    @State private var knownKey: String?
    let isNew: Bool

    init(host: SSHHostConfig, isNew: Bool) {
        _draft = State(initialValue: host)
        _secret = State(initialValue: Keychain.get("ssh.\(host.id)") ?? "")
        _passphrase = State(initialValue: Keychain.get("ssh.pass.\(host.id)") ?? "")
        _portText = State(initialValue: String(host.port))
        _knownKey = State(initialValue: SSHKnownHosts.key(host.id))
        self.isNew = isNew
    }

    private var valid: Bool {
        !draft.name.trimmingCharacters(in: .whitespaces).isEmpty &&
        !draft.host.trimmingCharacters(in: .whitespaces).isEmpty &&
        !draft.username.trimmingCharacters(in: .whitespaces).isEmpty &&
        (Int(portText) ?? 0) > 0
    }

    var body: some View {
        NavyForm {
            Section {
                TextField("Название", text: $draft.name)
                TextField("IP или домен", text: $draft.host)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.callout.monospaced())
                HStack {
                    Text("Порт")
                    TextField("22", text: $portText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .font(.callout.monospaced())
                }
                HStack {
                    Text("Пользователь")
                    TextField("root", text: $draft.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .multilineTextAlignment(.trailing)
                        .font(.callout.monospaced())
                }
            }
            Section {
                Picker("Вход", selection: $draft.auth) {
                    ForEach(SSHHostConfig.Auth.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                if draft.auth == .password {
                    SecureField("Пароль", text: $secret)
                } else {
                    TextEditor(text: $secret)
                        .font(.caption.monospaced())
                        .frame(minHeight: 120)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .overlay(alignment: .topLeading) {
                            if secret.isEmpty {
                                Text("-----BEGIN OPENSSH PRIVATE KEY-----")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.tertiary)
                                    .padding(.top, 8)
                                    .padding(.leading, 4)
                                    .allowsHitTesting(false)
                            }
                        }
                    SecureField("Пароль ключа (если есть)", text: $passphrase)
                }
            } header: {
                Text("Авторизация")
            } footer: {
                Text(draft.auth == .key
                     ? "Вставьте приватный ключ OpenSSH (ed25519 или RSA). Он хранится в Связке ключей и никуда не отправляется."
                     : "Пароль хранится в Связке ключей iOS.")
            }
            Section {
                Button {
                    Task { await test() }
                } label: {
                    HStack {
                        Label("Проверить подключение", systemImage: "bolt.horizontal")
                        Spacer()
                        if testing { ProgressView() }
                    }
                }
                .disabled(!valid || testing || secret.isEmpty)
                if let testResult {
                    Text(testResult)
                        .font(.footnote.monospaced())
                        .foregroundStyle(testFailed ? Color.statusDanger : Color.secondary)
                }
            }
            if let knownKey {
                Section {
                    Text(SSHKnownHosts.fingerprint(knownKey))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                    Button("Сбросить ключ сервера", role: .destructive) {
                        SSHKnownHosts.forget(draft.id)
                        self.knownKey = nil
                    }
                } header: {
                    Text("Ключ сервера")
                } footer: {
                    Text("Запоминается при первом подключении. Если ключ изменится, подключение будет заблокировано — это защищает от перехвата.")
                }
            }
            if !isNew {
                Section {
                    Button("Удалить сервер", role: .destructive) {
                        settings.deleteSSH(draft.id)
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(isNew ? "Новый сервер" : draft.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Отмена") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Сохранить") {
                    save()
                    Haptics.success()
                    dismiss()
                }
                .fontWeight(.semibold)
                .disabled(!valid)
            }
        }
    }

    private func normalized() -> SSHHostConfig {
        var host = draft
        host.host = host.host.trimmingCharacters(in: .whitespacesAndNewlines)
        host.username = host.username.trimmingCharacters(in: .whitespacesAndNewlines)
        host.port = Int(portText) ?? 22
        return host
    }

    private func save() {
        settings.upsertSSH(normalized())
        settings.setSSHSecret(secret.trimmingCharacters(in: draft.auth == .key ? .whitespacesAndNewlines : .newlines), for: draft.id)
        settings.setSSHPassphrase(passphrase, for: draft.id)
    }

    private func test() async {
        testing = true
        testResult = nil
        defer { testing = false }
        let terminal = SSHTerminal(host: normalized(),
                                   secret: secret.trimmingCharacters(in: draft.auth == .key ? .whitespacesAndNewlines : .newlines),
                                   passphrase: passphrase)
        do {
            let result = try await terminal.run("uname -sr; whoami", timeout: 20)
            await terminal.disconnect()
            testFailed = false
            testResult = "Подключено: " + result.output.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " · ")
            knownKey = SSHKnownHosts.key(draft.id)
        } catch {
            await terminal.disconnect()
            testFailed = true
            testResult = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
