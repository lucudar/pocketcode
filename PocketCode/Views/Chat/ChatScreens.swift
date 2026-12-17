import SwiftUI

// MARK: - Local

struct LocalChatScreen: View {
    let project: Project
    let sessionID: String
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        LocalChatHost(
            project: project,
            session: SessionStore.load(project.url, id: sessionID) ?? newSession(),
            settings: settings
        )
    }

    /// A new chat starts with the project's own model and prompt, when it has them.
    private func newSession() -> ChatSession {
        let meta = ProjectStore.loadMeta(project.url)
        var session = ChatSession.new(id: sessionID, model: meta.model ?? settings.defaultModel)
        session.promptID = meta.promptID
        return session
    }
}

private struct LocalChatHost: View {
    @StateObject private var controller: LocalChatModel

    init(project: Project, session: ChatSession, settings: SettingsStore) {
        _controller = StateObject(wrappedValue: LocalChatModel(project: project, session: session, settings: settings))
    }

    var body: some View {
        ChatView(controller: controller)
    }
}

// MARK: - Remote

struct RemoteChatScreen: View {
    let server: ServerConfig
    let session: OCSession
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        if let api = settings.api(for: server) {
            RemoteChatHost(api: api, server: server, session: session, settings: settings)
        } else {
            ContentUnavailableView("Некорректный адрес сервера", systemImage: "exclamationmark.triangle")
        }
    }
}

private struct RemoteChatHost: View {
    @StateObject private var controller: RemoteChatModel

    init(api: OpenCodeAPI, server: ServerConfig, session: OCSession, settings: SettingsStore) {
        _controller = StateObject(wrappedValue: RemoteChatModel(api: api, server: server, session: session, settings: settings))
    }

    var body: some View {
        ChatView(controller: controller)
    }
}

// MARK: - Model picker

struct ModelPickerView: View {
    let groups: [ModelGroup]
    let selected: ModelRef?
    var allowDefault: Bool = false
    /// When set, the picker also shows the thinking toggle and effort level, like Claude's model menu.
    var effort: Binding<ReasoningEffort>? = nil
    let onSelect: (ModelRef?) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent
    @State private var query = ""
    @State private var lastLevel: ReasoningEffort = .high

    private var filtered: [ModelGroup] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return groups }
        return groups.compactMap { g -> ModelGroup? in
            let models = g.models.filter {
                $0.name.lowercased().contains(q) || $0.ref.modelID.lowercased().contains(q) || g.name.lowercased().contains(q)
            }
            return models.isEmpty ? nil : ModelGroup(id: g.id, name: g.name, models: models)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if groups.isEmpty {
                    ContentUnavailableView(
                        "Нет моделей",
                        systemImage: "cpu",
                        description: Text("Добавьте провайдера и модели в настройках.")
                    )
                } else {
                    NavyList {
                        if let effort, query.isEmpty {
                            effortSection(effort)
                        }
                        if allowDefault && query.isEmpty {
                            Section {
                                row(title: "По умолчанию", subtitle: "Модель из конфигурации opencode", isSelected: selected == nil) {
                                    onSelect(nil)
                                    dismiss()
                                }
                            }
                        }
                        ForEach(filtered) { group in
                            Section(group.name) {
                                ForEach(group.models) { option in
                                    row(
                                        title: option.name,
                                        subtitle: option.name == option.ref.modelID ? nil : option.ref.modelID,
                                        isSelected: selected == option.ref
                                    ) {
                                        Haptics.selection()
                                        onSelect(option.ref)
                                        dismiss()
                                    }
                                }
                            }
                        }
                    }
                    .searchable(text: $query, prompt: "Поиск модели")
                }
            }
            .navigationTitle("Модель")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func effortSection(_ effort: Binding<ReasoningEffort>) -> some View {
        Section {
            Toggle(isOn: Binding(
                get: { effort.wrappedValue.isOn },
                set: { on in
                    if on {
                        effort.wrappedValue = lastLevel
                    } else {
                        if effort.wrappedValue.isOn { lastLevel = effort.wrappedValue }
                        effort.wrappedValue = .off
                    }
                    Haptics.selection()
                }
            )) {
                Label("Thinking", systemImage: "brain")
            }
            if effort.wrappedValue.isOn {
                Picker("Effort", selection: Binding(
                    get: { effort.wrappedValue },
                    set: { level in
                        effort.wrappedValue = level
                        lastLevel = level
                        Haptics.selection()
                    }
                )) {
                    ForEach(ReasoningEffort.levels) { level in
                        Text(level.title).tag(level)
                    }
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)
            }
        } header: {
            Text("Effort")
        } footer: {
            Text(effort.wrappedValue.isOn
                 ? "Чем выше уровень, тем глубже модель думает и тем больше тратит токенов."
                 : "Модель отвечает сразу, без размышления.")
        }
        .onAppear {
            if effort.wrappedValue.isOn { lastLevel = effort.wrappedValue }
        }
    }

    private func row(title: String, subtitle: String?, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .foregroundStyle(.primary)
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(accent)
                }
            }
            .contentShape(Rectangle())
        }
    }
}
