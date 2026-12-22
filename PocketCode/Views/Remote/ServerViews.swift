import SwiftUI

struct ServerView: View {
    /// The server as it was when the screen was opened.
    private let opened: ServerConfig
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var shell: Shell
    @Environment(\.accent) private var accent

    @State private var sessions: [OCSession] = []
    @State private var loading = true
    @State private var online: Bool?
    @State private var errorText: String?
    @State private var showEdit = false
    @State private var creating = false

    init(server: ServerConfig) {
        opened = server
    }

    /// The saved settings win: the screen stays open while the server is renamed or its address is changed.
    private var server: ServerConfig {
        settings.servers.first { $0.id == opened.id } ?? opened
    }

    var body: some View {
        NavyList {
            Section {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 14) {
                        Image(systemName: "desktopcomputer")
                            .font(.system(size: 22, weight: .light))
                            .foregroundStyle(.secondary)
                            .frame(width: 56, height: 56)
                            .background(Color.subtleFill, in: RoundedRectangle(cornerRadius: Radius.floating))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(server.name)
                                .displayTitle(34)
                            HStack(spacing: 6) {
                                StatusDot(online: online)
                                Text(online == nil ? "Проверка…" : (online == true ? "В сети" : "Нет связи"))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Text(server.url)
                                .font(.caption.monospaced())
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                    HStack(spacing: 10) {
                        ActionTile(icon: "plus.bubble.fill", title: creating ? "Создаю…" : "Новый чат", color: accent, prominent: true) {
                            Task { await createSession() }
                        }
                        ActionTile(icon: "folder.fill", title: "Файлы", color: .primary) {
                            router.push(.remoteFiles(server, ""))
                        }
                        ActionTile(icon: "slider.horizontal.3", title: "Настройки", color: .gray) {
                            showEdit = true
                        }
                    }
                }
                .padding(.vertical, 6)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))

            if let errorText {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Не удалось подключиться", systemImage: "wifi.exclamationmark")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text("Проверьте, что на компьютере запущен `opencode serve --hostname 0.0.0.0 --port 4096`, и телефон в той же сети (или используйте Tailscale).")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }

            Section("Чаты") {
                if loading && sessions.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                } else if sessions.isEmpty && errorText == nil {
                    EmptyRow(icon: "bubble.left.and.bubble.right", title: "Чатов нет", subtitle: "Начните новый чат — агент будет работать на компьютере")
                }
                ForEach(sessions) { session in
                    Button {
                        shell.open(.remote(server, session))
                    } label: {
                        SessionRow(title: session.title, preview: session.directory ?? "", date: session.updated)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.cardBackground)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            Task { await delete(session) }
                        } label: {
                            Label("Удалить", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .warmBackground()
        .navigationTitle(server.name)
        .navigationBarTitleDisplayMode(.inline)
        .navBarBackground()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await createSession() }
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .disabled(creating)
            }
        }
        // Runs again when the server is edited, so the chats come from the new address.
        .task(id: server) { await load() }
        .refreshable { await load() }
        .sheet(isPresented: $showEdit) {
            NavigationStack {
                ServerEditView(server: settings.servers.first { $0.id == server.id } ?? server, isNew: false)
            }
            .environmentObject(settings)
        }
    }

    private func load() async {
        guard let api = settings.api(for: server) else {
            errorText = "Некорректный адрес сервера"
            loading = false
            online = false
            return
        }
        loading = true
        do {
            sessions = try await api.sessions()
            online = true
            errorText = nil
        } catch {
            online = false
            errorText = (error as? LLMError)?.message ?? error.localizedDescription
        }
        loading = false
    }

    private func createSession() async {
        guard let api = settings.api(for: server), !creating else { return }
        creating = true
        defer { creating = false }
        do {
            let session = try await api.createSession()
            Haptics.success()
            shell.open(.remote(server, session))
        } catch {
            errorText = (error as? LLMError)?.message ?? error.localizedDescription
            Haptics.error()
        }
    }

    private func delete(_ session: OCSession) async {
        guard let api = settings.api(for: server) else { return }
        do {
            try await api.deleteSession(session.id)
            withAnimation { sessions.removeAll { $0.id == session.id } }
        } catch {
            errorText = error.localizedDescription
        }
    }
}

struct ServerEditView: View {
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss

    @State private var draft: ServerConfig
    @State private var password: String
    let isNew: Bool

    @State private var testing = false
    @State private var testResult: Bool?

    init(server: ServerConfig, isNew: Bool) {
        _draft = State(initialValue: server)
        _password = State(initialValue: Keychain.get("server.\(server.id)") ?? "")
        self.isNew = isNew
    }

    var body: some View {
        NavyForm {
            Section {
                TextField("Название", text: $draft.name)
                TextField("http://192.168.1.10:4096", text: $draft.url)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
            } header: {
                Text("Компьютер")
            } footer: {
                Text("IP-адрес компьютера в локальной сети или адрес Tailscale.")
            }

            Section {
                TextField("Пользователь", text: $draft.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Пароль (если задан)", text: $password)
            } header: {
                Text("Авторизация")
            } footer: {
                Text("Если opencode запущен с переменной OPENCODE_SERVER_PASSWORD. Пользователь по умолчанию — opencode.")
            }

            Section {
                Button {
                    Task { await test() }
                } label: {
                    HStack {
                        Label("Проверить подключение", systemImage: "bolt.horizontal.circle")
                        Spacer()
                        if testing {
                            ProgressView()
                        } else if let testResult {
                            Image(systemName: testResult ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(testResult ? Color.statusLive : Color.statusDanger)
                        }
                    }
                }
                .disabled(testing)
            }

            Section("Как запустить на компьютере") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("1. Установите opencode: `npm i -g opencode-ai`")
                    Text("2. В папке проекта выполните:")
                    Text("opencode serve --hostname 0.0.0.0 --port 4096")
                        .font(.caption.monospaced())
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.codeBackground, in: RoundedRectangle(cornerRadius: Radius.card))
                        .textSelection(.enabled)
                    Text("3. Укажите здесь IP компьютера и порт 4096.")
                }
                .font(.footnote)
                .padding(.vertical, 4)
            }

            if !isNew {
                Section {
                    Button("Удалить сервер", role: .destructive) {
                        settings.deleteServer(draft.id)
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(isNew ? "Новый компьютер" : "Сервер")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Отмена") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Сохранить") {
                    settings.upsertServer(draft)
                    settings.setServerPassword(password, for: draft.id)
                    Haptics.success()
                    dismiss()
                }
                .fontWeight(.semibold)
                .disabled(draft.url.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func test() async {
        testing = true
        testResult = nil
        let api = OpenCodeAPI(server: draft, password: password)
        let ok = await api?.ping() ?? false
        testResult = ok
        testing = false
        if ok { Haptics.success() } else { Haptics.error() }
    }
}

// MARK: - Remote files

struct RemoteFilesView: View {
    let server: ServerConfig
    let path: String
    @EnvironmentObject private var settings: SettingsStore

    @State private var nodes: [OCFileNode] = []
    @State private var loading = true
    @State private var errorText: String?

    var body: some View {
        NavyList {
            if loading && nodes.isEmpty {
                HStack { Spacer(); ProgressView(); Spacer() }
            }
            if let errorText {
                Text(errorText).font(.footnote).foregroundStyle(Color.statusDanger)
            }
            ForEach(nodes) { node in
                NavigationLink(value: node.isDirectory ? Route.remoteFiles(server, node.path) : Route.remoteFile(server, node.path)) {
                    let icon = FileIcons.icon(for: node.name, isDir: node.isDirectory)
                    HStack(spacing: 12) {
                        Image(systemName: icon.symbol)
                            .foregroundStyle(icon.color)
                            .frame(width: 28)
                        Text(node.name)
                            .foregroundStyle(node.ignored ? Color.secondary : Color.primary)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(path.isEmpty ? "Файлы" : (path as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard let api = settings.api(for: server) else { return }
        loading = true
        do {
            if path.isEmpty {
                do {
                    nodes = try await api.files("")
                } catch {
                    nodes = try await api.files(".")
                }
            } else {
                nodes = try await api.files(path)
            }
            errorText = nil
        } catch {
            errorText = (error as? LLMError)?.message ?? error.localizedDescription
        }
        loading = false
    }
}

struct RemoteFileView: View {
    let server: ServerConfig
    let path: String
    @EnvironmentObject private var settings: SettingsStore

    @State private var content: String?
    @State private var errorText: String?

    var body: some View {
        Group {
            if let content {
                CodeFileView(text: content, language: SyntaxHighlighter.language(forFile: path), fontSize: CGFloat(settings.codeFontSize))
            } else if let errorText {
                ContentUnavailableView("Не удалось открыть", systemImage: "doc.questionmark", description: Text(errorText))
            } else {
                ProgressView()
            }
        }
        .navigationTitle((path as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let content {
                ToolbarItem(placement: .topBarTrailing) {
                    CopyButton(text: content)
                }
            }
        }
        .task {
            guard let api = settings.api(for: server) else { return }
            do {
                content = try await api.fileContent(path)
            } catch {
                errorText = (error as? LLMError)?.message ?? error.localizedDescription
            }
        }
    }
}
