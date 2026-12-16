import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent

    @State private var showPresets = false
    @State private var showModelPicker = false
    @State private var editingServer: ServerConfig?
    @State private var newProvider: ProviderConfig?

    var body: some View {
        NavigationStack {
            Form {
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
                    Button { showPresets = true } label: {
                        Label("Добавить провайдера", systemImage: "plus.circle.fill")
                    }
                } header: {
                    Text("Провайдеры моделей")
                } footer: {
                    Text("Ключи хранятся в Связке ключей iOS и отправляются только выбранному провайдеру.")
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
                    Stepper(value: $settings.maxSteps, in: 5...200, step: 5) {
                        HStack {
                            Label("Лимит шагов", systemImage: "figure.walk")
                            Spacer()
                            Text("\(settings.maxSteps)")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    NavigationLink {
                        InstructionsEditor(text: $settings.customInstructions)
                    } label: {
                        HStack {
                            Label("Свои инструкции", systemImage: "text.quote")
                            Spacer()
                            Text(settings.customInstructions.isEmpty ? "Нет" : "Заданы")
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Агент")
                } footer: {
                    Text("Сколько вызовов инструментов агент может сделать за один ответ. Инструкции добавляются к системному промпту, как AGENTS.md.")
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
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Акцентный цвет")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 0) {
                            ForEach(AccentChoice.allCases) { choice in
                                Button {
                                    withAnimation(.snappy) { settings.accent = choice }
                                    Haptics.selection()
                                } label: {
                                    ZStack {
                                        Circle()
                                            .fill(choice.color.gradient)
                                            .frame(width: 30, height: 30)
                                        if settings.accent == choice {
                                            Circle()
                                                .stroke(choice.color, lineWidth: 2)
                                                .frame(width: 38, height: 38)
                                            Image(systemName: "checkmark")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 40)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(choice.title)
                            }
                        }
                    }
                    .padding(.vertical, 4)

                    Picker(selection: $settings.appearance) {
                        ForEach(AppearanceChoice.allCases) { Text($0.title).tag($0) }
                    } label: {
                        Label("Тема", systemImage: "circle.lefthalf.filled")
                    }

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
            .navigationTitle("Настройки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .sheet(isPresented: $showPresets) {
                ProviderPresetsSheet { preset in
                    showPresets = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        newProvider = preset.makeConfig()
                    }
                }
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
                ModelPickerView(groups: settings.modelGroups(), selected: settings.defaultModel) { ref in
                    if let ref { settings.defaultModel = ref }
                }
                .presentationDetents([.medium, .large])
            }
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
        let preset = ProviderPreset.find(provider.presetID)
        HStack(spacing: 12) {
            IconTile(symbol: provider.icon, color: preset?.color ?? .gray, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(provider.name)
                Text(provider.models.isEmpty ? "Нет моделей" : Fmt.plural(provider.models.count, "модель", "модели", "моделей"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !hasKey && provider.presetID != "ollama" {
                Image(systemName: "key.slash")
                    .foregroundStyle(.orange)
                    .font(.footnote)
            }
        }
    }
}

struct InstructionsEditor: View {
    @Binding var text: String

    var body: some View {
        TextEditor(text: $text)
            .font(.body)
            .padding(.horizontal, 12)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Например: «Отвечай кратко. Пиши код на TypeScript со строгой типизацией. Комментарии на русском.»")
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 17)
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                }
            }
            .navigationTitle("Инструкции")
            .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Presets

struct ProviderPresetsSheet: View {
    let onPick: (ProviderPreset) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(ProviderPreset.all) { preset in
                        Button {
                            Haptics.tap()
                            onPick(preset)
                        } label: {
                            HStack(spacing: 14) {
                                IconTile(symbol: preset.icon, color: preset.color, size: 40)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(preset.name)
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    Text(preset.note)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                } footer: {
                    Text("Любой сервис с OpenAI-совместимым API можно добавить через «Свой провайдер».")
                }
            }
            .navigationTitle("Провайдер")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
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
    @State private var errorText: String?
    @State private var keyVisible = false

    init(provider: ProviderConfig, isNew: Bool) {
        _draft = State(initialValue: provider)
        _apiKey = State(initialValue: Keychain.get("provider.\(provider.id)") ?? "")
        self.isNew = isNew
    }

    private var preset: ProviderPreset? { ProviderPreset.find(draft.presetID) }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    IconTile(symbol: draft.icon, color: preset?.color ?? .gray, size: 48)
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
                if let keyURL = preset?.keyURL, let url = URL(string: keyURL) {
                    Link(destination: url) {
                        Label("Получить ключ", systemImage: "arrow.up.right.square")
                    }
                }
            } header: {
                Text("Ключ")
            } footer: {
                if let note = preset?.note { Text(note) }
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
                                .foregroundStyle(.yellow)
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
                        .tint(.yellow)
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
                        Label("Загрузить список с сервера", systemImage: "arrow.down.circle")
                        Spacer()
                        if fetching { ProgressView() }
                    }
                }
                .disabled(fetching || draft.baseURL.isEmpty)

                if let errorText {
                    Text(errorText)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            } header: {
                Text("Модели")
            } footer: {
                Text("Свайп вправо — сделать моделью по умолчанию.")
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
        do {
            let ids = try await ModelFetcher.fetch(provider: draft, apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines))
            if ids.isEmpty {
                errorText = "Сервер вернул пустой список"
            } else {
                fetched = ids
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
            }
        }
    }
}
