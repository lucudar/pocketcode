import SwiftUI

/// Settings: a short main screen of four cards. Every group opens one level deeper, where the
/// settings and their (short) explanations live.
struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsStore

    @State private var showModelPicker = false

    var body: some View {
            NavyForm {
                Section {
                    Button { showModelPicker = true } label: {
                        SettingsRow(title: "Модель", symbol: "cpu") {
                            // Model names matter more than the title: long ones are cut in the middle.
                            Text(defaultModelLabel)
                                .truncationMode(.middle)
                        }
                    }
                    NavigationLink(value: Route.settingsPage(.providers)) {
                        SettingsRow(title: "Провайдеры", symbol: "key") {
                            if missingKeys > 0 {
                                StatusChip(text: "Нет ключа", tint: .statusPending)
                                    .accessibilityLabel(missingKeys == 1 ? "Ключ API не задан" : "Ключ API не задан у \(missingKeys) провайдеров")
                            } else {
                                Text(SettingsSummary.providers(settings.providers))
                            }
                        }
                    }
                    NavigationLink(value: Route.settingsPage(.agent)) {
                        SettingsRow(title: "Агент", symbol: "slider.horizontal.3") {
                            Text(SettingsSummary.contextWindow(settings.contextWindow))
                        }
                    }
                }

                Section {
                    NavigationLink(value: Route.settingsPage(.connections)) {
                        SettingsRow(title: "Подключения", symbol: "point.3.connected.trianglepath.dotted") {
                            Text(SettingsSummary.connections(
                                servers: settings.servers.count,
                                sshHosts: settings.sshHosts.count,
                                mcpServers: settings.mcpServers.count,
                                githubToken: settings.githubToken
                            ))
                        }
                    }
                }

                Section {
                    NavigationLink(value: Route.interface) {
                        SettingsRow(title: "Интерфейс", symbol: "paintpalette") {
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: Radius.chip)
                                    .fill(settings.accent.color)
                                    .frame(width: 14, height: 14)
                                Text(settings.ui.tone.title)
                            }
                        }
                    }
                    NavigationLink(value: Route.settingsPage(.background)) {
                        SettingsRow(title: "Фон и уведомления", symbol: "moon.zzz") {
                            Text(SettingsSummary.onOff(settings.backgroundMode))
                        }
                    }
                }

                Section {
                    NavigationLink(value: Route.settingsPage(.about)) {
                        SettingsRow(title: "О приложении", symbol: "info.circle") {
                            Text(SettingsSummary.appVersion)
                        }
                    }
                }
            }
            .warmBackground()
            .navigationTitle("Настройки")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showModelPicker) {
                ModelPickerView(groups: settings.modelGroups(), selected: settings.defaultModel, effort: $settings.defaultEffort) { ref in
                    if let ref { settings.defaultModel = ref }
                }
                .environmentObject(settings)
                .presentationDetents([.medium, .large])
            }
    }

    private var missingKeys: Int {
        SettingsSummary.missingKeys(settings.providers) { settings.apiKey(for: $0) }
    }

    /// "model · effort", the same way the chat's model button shows it.
    private var defaultModelLabel: String {
        guard let short = settings.resolve(settings.defaultModel)?.ref.short else { return "Не выбрана" }
        return settings.defaultEffort.isOn ? "\(short) · \(settings.defaultEffort.title)" : short
    }
}

/// One row of a settings card: an icon and a title on the left, a quiet value on the right.
struct SettingsRow<Value: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder var value: () -> Value

    var body: some View {
        HStack(spacing: 8) {
            Label(title, systemImage: symbol)
                .foregroundStyle(Color.ink)
                .lineLimit(1)
                .layoutPriority(2)
            Spacer(minLength: 8)
            value()
                .font(.subheadline)
                .foregroundStyle(Color.inkSecondary)
                .lineLimit(1)
                .layoutPriority(1)
        }
    }
}

struct ProviderRow: View {
    let provider: ProviderConfig
    let keyMissing: Bool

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
            if keyMissing {
                StatusChip(text: "Нет ключа", tint: .statusPending)
                    .accessibilityLabel("Ключ API не задан")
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
            // After "Удалить провайдера" the provider is gone; saving the draft here would add it back.
            if !isNew && settings.providers.contains(where: { $0.id == draft.id }) { commit() }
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
