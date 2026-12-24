import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

struct ChatView: View {
    @ObservedObject var controller: ChatController
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var shell: Shell
    @EnvironmentObject private var router: Router
    @Environment(\.accent) private var accent
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.ui) private var ui

    @State private var draft = ""
    @FocusState private var inputFocused: Bool
    @State private var showModelPicker = false
    @State private var showRename = false
    @State private var renameText = ""
    @State private var creatingRemote = false
    @State private var attachments: [PendingAttachment] = []
    @State private var showPhotos = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showFiles = false
    @State private var preview: PreviewTarget?
    @State private var changesToShow: ChangesBox?
    @State private var editing: ChatMessage?
    @State private var rewindTarget: ChatMessage?
    @State private var showTerminal = false
    @State private var atBottom = true
    @State private var scrollRequest = 0

    private var isEmpty: Bool { controller.messages.isEmpty }

    private struct ChangesBox: Identifiable {
        let id = UUID()
        let changes: [FileChange]
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: ui.density.turnSpacing) {
                    ForEach(ChatTurn.build(controller.messages)) { turn in
                        TurnView(turn: turn, actions: turnActions, fontSize: CGFloat(settings.codeFontSize))
                            .id(turn.id)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                        .onAppear { atBottom = true }
                        .onDisappear { atBottom = false }
                }
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 8)
                .dynamicTypeSize(ui.chatScale.size)
                .environment(\.openURL, OpenURLAction(handler: openLink))
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .overlay {
                if isEmpty {
                    ChatGreeting(
                        subtitle: greetingSubtitle,
                        needsSetup: controller.contextServer == nil && !settings.hasProvider,
                        onSetup: { shell.showSettings = true },
                        recent: greetingRecents,
                        showProject: controller.contextProject?.isGeneral ?? true,
                        onOpen: { chat in shell.open(.local(chat.project, chat.sessionID)) }
                    )
                    .transition(.opacity)
                }
            }
            .onChange(of: controller.messages.count) { _, _ in
                withAnimation(.snappy) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: controller.messages.last) { _, _ in
                if controller.isRunning { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: scrollRequest) { _, _ in
                withAnimation(.snappy) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: inputFocused) { _, focused in
                guard focused else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                bottomBar
            }
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .navBarBackground()
        .toolbar { toolbarContent }
        .onAppear { controller.onAppear() }
        .onDisappear { controller.onDisappear() }
        .sheet(isPresented: $showModelPicker) {
            ModelPickerView(
                groups: controller.modelGroups,
                selected: controller.model,
                allowDefault: controller.isRemote,
                effort: controller.supportsEffort
                    ? Binding(get: { controller.effort }, set: { controller.setEffort($0) })
                    : nil
            ) { ref in
                if let ref { controller.setModel(ref) } else { controller.model = nil }
            }
            .environmentObject(settings)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .alert("Переименовать чат", isPresented: $showRename) {
            TextField("Название", text: $renameText)
            Button("Сохранить") { controller.rename(renameText) }
            Button("Отмена", role: .cancel) {}
        }
        .sheet(item: $preview) { target in
            FilePreviewSheet(target: target)
        }
        .sheet(item: $changesToShow) { box in
            ChangesSheet(changes: box.changes)
        }
        .sheet(isPresented: $showTerminal) {
            TerminalSheet(controller: controller) { shell.showSettings = true }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .confirmationDialog("Вернуться к этому сообщению?", isPresented: Binding(
            get: { rewindTarget != nil }, set: { if !$0 { rewindTarget = nil } }
        ), titleVisibility: .visible) {
            Button("Вернуться", role: .destructive) {
                if let target = rewindTarget { controller.rewind(to: target.id) }
                rewindTarget = nil
            }
        } message: {
            Text("Это сообщение и всё после него будет удалено, а изменения файлов — отменены. Текст вернётся в поле ввода.")
        }
        .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 6, matching: .images)
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            photoItems = []
            Task { await loadPhotos(items) }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            addFiles(result)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { controller.appBecameActive() }
        }
        .onChange(of: controller.restoredDraft) { _, text in
            guard let text else { return }
            draft = text
            controller.restoredDraft = nil
            inputFocused = true
        }
        .animation(.snappy, value: controller.permission)
        .animation(.snappy, value: controller.errorBanner)
        .animation(.snappy, value: controller.isRunning)
        .animation(.snappy, value: editing?.id)
        .animation(.easeOut(duration: 0.2), value: isEmpty)
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                shell.setSidebar(true)
                Haptics.selection()
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 17, weight: .medium))
            }
            .tint(.primary)
            .accessibilityLabel("Меню")
        }
        ToolbarItem(placement: .principal) {
            if !isEmpty {
                Menu {
                    Button {
                        renameText = controller.title
                        showRename = true
                    } label: {
                        Label("Переименовать", systemImage: "pencil")
                    }
                    ShareLink(item: controller.exportMarkdown()) {
                        Label("Экспорт в Markdown", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        UIPasteboard.general.string = controller.exportMarkdown()
                        Haptics.success()
                    } label: {
                        Label("Скопировать чат", systemImage: "doc.on.doc")
                    }
                    if controller.supportsCompaction {
                        SwiftUI.Section(contextSummary) { // plain Text title for the menu
                            Button {
                                controller.compact()
                            } label: {
                                Label("Сжать контекст", systemImage: "arrow.down.right.and.arrow.up.left")
                            }
                            .disabled(controller.isRunning)
                        }
                    }
                    if let usage = controller.usageLabel {
                        SwiftUI.Section("Токены") { Text(usage) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(controller.title)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.ink)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: 230)
                }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button(action: newChat) {
                if creatingRemote {
                    ProgressView()
                } else {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 16, weight: .medium))
                }
            }
            .tint(.primary)
            .disabled(isEmpty && controller.contextServer == nil || creatingRemote)
            .accessibilityLabel("Новый чат")
        }
    }

    private func newChat() {
        if let server = controller.contextServer {
            guard let api = settings.api(for: server) else { return }
            creatingRemote = true
            Task {
                defer { creatingRemote = false }
                if let session = try? await api.createSession() {
                    shell.open(.remote(server, session))
                } else {
                    controller.errorBanner = "Не удалось создать сессию на компьютере"
                }
            }
        } else {
            shell.newChat(in: controller.contextProject)
        }
    }

    /// Recent chats to pick up on the empty screen: this project's, or all of them outside a project.
    private var greetingRecents: [RecentChat] {
        guard controller.contextServer == nil, let project = controller.contextProject else { return [] }
        let pool = project.isGeneral
            ? shell.recents
            : shell.recents.filter { $0.project.url.path == project.url.path }
        return Array(pool.filter { !shell.isCurrent($0) }.prefix(3))
    }

    private var greetingSubtitle: String {
        if let server = controller.contextServer { return "Подключено к «\(server.name)»" }
        if let project = controller.contextProject, !project.isGeneral { return "Работаем над «\(project.name)»" }
        return "Чем могу помочь?"
    }

    // MARK: Bottom

    private var bottomBar: some View {
        VStack(spacing: 10) {
            if !atBottom && !isEmpty && ui.scrollButton {
                GlassIconButton(icon: "arrow.down", size: 36, label: "Вниз") {
                    scrollRequest += 1
                    Haptics.selection()
                }
                .transition(.scale.combined(with: .opacity))
            }
            if let permission = controller.permission {
                PermissionCard(request: permission) { controller.respondPermission($0) }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let error = controller.errorBanner {
                ErrorBanner(text: error) { controller.errorBanner = nil }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if isEmpty && controller.permission == nil && ui.suggestions {
                SuggestionChips(inProject: controller.contextServer != nil || !(controller.contextProject?.isGeneral ?? true)) { text in
                    draft = text
                    inputFocused = true
                }
            }
            if controller.isRunning && controller.permission == nil {
                let todos = controller.todos
                if todos.contains(where: \.isOpen) {
                    TodoStrip(todos: todos)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            if controller.isRunning && controller.permission == nil && ui.statusRow {
                AgentStatusBar(state: controller.liveState(), note: controller.retryNote)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            Composer(
                text: $draft,
                focused: $inputFocused,
                isRunning: controller.isRunning,
                attachments: attachments,
                modelLabel: modelButtonLabel,
                editingLabel: editing.map { _ in "Изменение сообщения" },
                hasChips: hasChips,
                menu: { composerMenu },
                chips: { composerChips },
                trailing: { contextGauge },
                onCancelEdit: cancelEdit,
                onRemoveAttachment: { item in
                    withAnimation(.snappy) { attachments.removeAll { $0.id == item.id } }
                },
                onModel: { showModelPicker = true },
                onSend: send,
                onStop: {
                    controller.stop()
                    Haptics.tap()
                }
            )
            .frame(maxWidth: 760)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .padding(.top, 4)
        .background {
            // Liquid Glass lets the transcript show through; the flat style fades it out instead.
            if !ui.glass {
                LinearGradient(colors: [Color.appBackground.opacity(0), Color.appBackground], startPoint: .top, endPoint: .center)
                    .ignoresSafeArea()
            }
        }
        .animation(.snappy, value: atBottom)
    }

    // MARK: Composer pieces

    private var hasChips: Bool {
        controller.mode == .plan || controller.sshHost != nil || controller.contextServer != nil
            || !(controller.contextProject?.isGeneral ?? true) || promptChipVisible
    }

    private var promptChipVisible: Bool {
        controller.supportsPrompts && controller.promptID != nil
    }

    @ViewBuilder
    private var composerChips: some View {
        if controller.mode == .plan {
            ChipButton(icon: "map", text: "План", tint: .primary, closable: true) {
                controller.setMode(.build)
                Haptics.selection()
            }
        }
        if promptChipVisible {
            Menu {
                promptPicker
            } label: {
                ChipLabel(icon: "text.quote", text: promptName, tint: .primary)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
        }
        if let host = controller.sshHost {
            ChipButton(icon: "terminal", text: host.name, tint: nil) {
                showTerminal = true
            }
        }
        if let server = controller.contextServer {
            ChipLabel(icon: "desktopcomputer", text: server.name, tint: nil)
        } else if let project = controller.contextProject, !project.isGeneral {
            ChipLabel(icon: "folder", text: project.name, tint: nil)
        }
    }

    private var promptName: String {
        guard let prompt = settings.prompt(forChat: controller.promptID) else { return "Без промпта" }
        return prompt.name
    }

    @ViewBuilder
    private var promptPicker: some View {
        Picker("Системный промпт", selection: Binding(
            get: { controller.promptID ?? "default" },
            set: { controller.setPrompt($0 == "default" ? nil : $0); Haptics.selection() }
        )) {
            Label("По умолчанию" + (settings.activePrompt.map { " (\($0.name))" } ?? ""), systemImage: "star")
                .tag("default")
            ForEach(settings.systemPrompts) { prompt in
                Label(prompt.name, systemImage: "text.quote").tag(prompt.id)
            }
            Label("Без промпта", systemImage: "nosign").tag(SettingsStore.noPromptID)
        }
    }

    @ViewBuilder
    private var contextGauge: some View {
        if ui.contextRing && controller.supportsCompaction && controller.contextTokens > 0 && controller.contextWindow > 0 {
            Menu {
                SwiftUI.Section(contextSummary) { // plain Text title for the menu
                    Button {
                        controller.compact()
                    } label: {
                        Label("Сжать контекст", systemImage: "arrow.down.right.and.arrow.up.left")
                    }
                    .disabled(controller.isRunning)
                }
            } label: {
                ContextRing(fraction: Double(controller.contextTokens) / Double(controller.contextWindow))
                    .frame(width: 26, height: 32)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private var contextSummary: String {
        let window = max(1, controller.contextWindow)
        let percent = Int(Double(controller.contextTokens) / Double(window) * 100)
        return "Контекст: \(Fmt.tokens(controller.contextTokens)) из \(Fmt.tokens(window)) (\(percent)%)"
    }

    /// "model · effort", as in Claude's composer.
    private var modelButtonLabel: String {
        guard controller.supportsEffort, controller.effort.isOn else { return controller.modelLabel }
        return "\(controller.modelLabel) · \(controller.effort.title)"
    }

    @ViewBuilder
    private var composerMenu: some View {
        Section {
            Button {
                showPhotos = true
            } label: {
                Label("Фото", systemImage: "photo.on.rectangle")
            }
            Button {
                showFiles = true
            } label: {
                Label("Файлы", systemImage: "paperclip")
            }
        }
        Picker("Режим", selection: Binding(get: { controller.mode }, set: { controller.setMode($0) })) {
            ForEach(AgentMode.allCases) { mode in
                Label("\(mode.title) — \(mode.subtitle)", systemImage: mode.icon).tag(mode)
            }
        }
        if controller.supportsPrompts {
            Menu {
                promptPicker
                Divider()
                Button {
                    router.push(.settingsPage(.prompts))
                } label: {
                    Label("Настроить промпты", systemImage: "slider.horizontal.3")
                }
            } label: {
                Label("Промпт: \(promptName)", systemImage: "text.quote")
            }
        }
        if controller.supportsCompaction && !isEmpty {
            Button {
                controller.compact()
            } label: {
                Label("Сжать контекст", systemImage: "arrow.down.right.and.arrow.up.left")
            }
            .disabled(controller.isRunning)
        }
        if controller.supportsTerminal {
            Button {
                showTerminal = true
            } label: {
                Label(controller.sshHost.map { "Терминал: \($0.name)" } ?? "Терминал (SSH)", systemImage: "terminal")
            }
        }
        if let project = controller.contextProject {
            if isEmpty {
                Menu {
                    Picker("Проект", selection: Binding(
                        get: { project.url.path },
                        set: { path in switchProject(to: path) }
                    )) {
                        Label("Без проекта", systemImage: "bubble.left").tag(Workspace.generalURL.path)
                        ForEach(projects.projects) { p in
                            Label(p.name, systemImage: "folder").tag(p.url.path)
                        }
                    }
                } label: {
                    Label("Проект: \(project.isGeneral ? "нет" : project.name)", systemImage: "folder")
                }
            }
            if !project.isGeneral {
                Button {
                    router.push(.files(project, project.url))
                } label: {
                    Label("Файлы проекта", systemImage: "doc.text")
                }
            }
        }
        if let server = controller.contextServer {
            Button {
                router.push(.remoteFiles(server, ""))
            } label: {
                Label("Файлы на компьютере", systemImage: "doc.text")
            }
        }
    }

    private func switchProject(to path: String) {
        let target = path == Workspace.generalURL.path
            ? Workspace.general
            : projects.projects.first { $0.url.path == path }
        guard let target, target.url.path != controller.contextProject?.url.path else { return }
        shell.open(.local(target, UUID().uuidString))
        Haptics.selection()
    }

    private func send() {
        let text = draft
        if let message = editing {
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            editing = nil
            draft = ""
            inputFocused = false
            Haptics.tap()
            controller.edit(messageID: message.id, text: text)
            return
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty else { return }
        draft = ""
        let files = attachments
        attachments = []
        Haptics.tap()
        controller.send(text, attachments: files)
    }

    private func startEditing(_ message: ChatMessage) {
        guard !controller.isRunning else { return }
        editing = message
        draft = message.plainText
        inputFocused = true
        Haptics.selection()
    }

    private func cancelEdit() {
        editing = nil
        draft = ""
        Haptics.selection()
    }

    // MARK: Attachments

    private func loadPhotos(_ items: [PhotosPickerItem]) async {
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data),
                  let pending = PendingAttachment.image(image) else {
                controller.errorBanner = "Не удалось загрузить фото"
                continue
            }
            withAnimation(.snappy) { attachments.append(pending) }
        }
    }

    private func addFiles(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            for url in urls {
                do {
                    let pending = try PendingAttachment.file(at: url)
                    withAnimation(.snappy) { attachments.append(pending) }
                } catch {
                    controller.errorBanner = (error as? LLMError)?.message ?? "Не удалось прочитать «\(url.lastPathComponent)»"
                }
            }
        case .failure(let error):
            controller.errorBanner = error.localizedDescription
        }
    }

    // MARK: Turn actions & links

    private var turnActions: TurnActions {
        TurnActions(
            canEdit: controller.supportsEditing,
            canSwitchVersions: controller.supportsVersions,
            isRunning: controller.isRunning,
            root: controller.workspaceRoot,
            onEdit: { startEditing($0) },
            onRetry: { controller.retry(from: $0.id) },
            onRewind: { rewindTarget = $0 },
            onRevert: { controller.revertTurn($0.id) },
            onOpenPath: { openPath($0) },
            onShowChanges: { changesToShow = ChangesBox(changes: $0) },
            onSwitchVersion: { message, index in controller.switchVersion(messageID: message.id, to: index) }
        )
    }

    private func openLink(_ url: URL) -> OpenURLAction.Result {
        let scheme = url.scheme?.lowercased()
        if scheme == nil || scheme == "file" {
            let raw = scheme == "file" ? url.path : (url.path.isEmpty ? url.absoluteString : url.path)
            openPath(raw.removingPercentEncoding ?? raw)
            return .handled
        }
        return .systemAction
    }

    /// Opens a file mentioned in the chat: inside the app for local projects, via the file browser for remote ones.
    private func openPath(_ rawPath: String) {
        var path = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if let hash = path.firstIndex(of: "#") { path = String(path[..<hash]) }
        // "file.swift:42" → "file.swift"
        if let colon = path.lastIndex(of: ":"), path[path.index(after: colon)...].allSatisfy(\.isNumber) {
            path = String(path[..<colon])
        }
        while path.hasPrefix("./") { path.removeFirst(2) }
        guard !path.isEmpty else { return }

        if let server = controller.contextServer {
            router.push(.remoteFile(server, path))
            return
        }
        guard let root = controller.workspaceRoot else { return }
        let tools = WorkspaceTools(root: root)
        let relative = path.hasPrefix(root.path) ? String(path.dropFirst(root.path.count)) : path
        guard let url = try? tools.resolve(relative.hasPrefix("/") ? String(relative.dropFirst()) : relative),
              FileManager.default.fileExists(atPath: url.path) else {
            controller.errorBanner = "Файл «\(path)» не найден в проекте"
            Haptics.error()
            return
        }
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        if isDir.boolValue, let project = controller.contextProject {
            router.push(.files(project, url))
        } else {
            preview = PreviewTarget(url: url, root: root)
        }
        Haptics.selection()
    }
}

// MARK: - Greeting

struct ChatGreeting: View {
    let subtitle: String
    let needsSetup: Bool
    let onSetup: () -> Void
    var recent: [RecentChat] = []
    var showProject = true
    var onOpen: (RecentChat) -> Void = { _ in }
    @Environment(\.accent) private var accent
    @Environment(\.onAccent) private var onAccent

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: return "Доброе утро"
        case 12..<18: return "Добрый день"
        case 18..<23: return "Добрый вечер"
        default: return "Доброй ночи"
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            BrandPixel(size: 10, pulsing: false)
                .padding(.bottom, 6)
            Text(greeting)
                .displayTitle(44)
                .foregroundStyle(Color.ink)
            Text(subtitle)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(Color.inkSecondary)
                .lineLimit(2)
            if needsSetup {
                Button(action: onSetup) {
                    Label("Подключить модель", systemImage: "key")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(onAccent)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(accent, in: RoundedRectangle(cornerRadius: Radius.control))
                }
                .buttonStyle(PressableStyle())
                .padding(.top, 8)
            }
            if !needsSetup && !recent.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    SectionCaption("Продолжить")
                        .padding(.horizontal, 12)
                        .padding(.bottom, 4)
                    ForEach(recent) { chat in
                        Button { onOpen(chat) } label: {
                            HStack(spacing: 10) {
                                if showProject {
                                    ProjectTile(project: chat.project, size: 18)
                                } else {
                                    Image(systemName: "bubble.left")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Color.inkTertiary)
                                        .frame(width: 18)
                                }
                                Text(chat.title)
                                    .font(.subheadline)
                                    .foregroundStyle(Color.inkSecondary)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                Text(Fmt.short(chat.updatedAt))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(Color.inkTertiary)
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 38)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: 360)
                .padding(.top, 22)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 32)
        .padding(.bottom, 80)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SuggestionChips: View {
    let inProject: Bool
    let onPick: (String) -> Void
    @Environment(\.ui) private var ui

    private struct Item: Identifiable {
        let icon: String
        let title: String
        let prompt: String
        var id: String { title }
    }

    private var items: [Item] {
        inProject ? [
            Item(icon: "map", title: "Объясни проект", prompt: "Изучи проект и кратко объясни его структуру и назначение основных файлов."),
            Item(icon: "ladybug", title: "Найди баги", prompt: "Просмотри код и найди возможные ошибки. Предложи исправления."),
            Item(icon: "doc.text", title: "Напиши README", prompt: "Напиши понятный README.md для этого проекта."),
            Item(icon: "wand.and.stars", title: "Улучши код", prompt: "Найди места, где код можно упростить, и улучши их."),
        ] : [
            Item(icon: "chevron.left.forwardslash.chevron.right", title: "Напиши скрипт", prompt: "Напиши скрипт, который "),
            Item(icon: "exclamationmark.bubble", title: "Разбери ошибку", prompt: "Объясни, что значит эта ошибка и как её исправить:\n"),
            Item(icon: "text.magnifyingglass", title: "Объясни код", prompt: "Объясни, что делает этот код:\n"),
            Item(icon: "asterisk", title: "Регулярка", prompt: "Составь регулярное выражение, которое "),
        ]
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items) { item in
                    Button {
                        Haptics.tap()
                        onPick(item.prompt)
                    } label: {
                        Label(item.title, systemImage: item.icon)
                            .font(.subheadline)
                            .foregroundStyle(Color.inkSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .glassSurface(RoundedRectangle(cornerRadius: ui.chipRadius, style: .continuous),
                                          interactive: true, fallback: .subtleFill)
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
        }
        // The glass chips cast a soft shadow; clipped to the scroll view it showed as a grey band.
        .scrollClipDisabled()
        .frame(maxWidth: 760)
    }
}

// MARK: - Composer

struct ChipLabel: View {
    let icon: String
    let text: String
    let tint: Color?
    var closable: Bool = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
            Text(text)
                .lineLimit(1)
            if closable {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .opacity(0.6)
            }
        }
        .font(.caption.weight(tint == nil ? .regular : .medium))
        .foregroundStyle(tint == nil ? Color.inkSecondary : Color.ink)
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(Color.subtleFill, in: RoundedRectangle(cornerRadius: Radius.control))
        .overlay(RoundedRectangle(cornerRadius: Radius.control).stroke(tint == nil ? Color.clear : Color.strokeControl, lineWidth: 1))
        .fixedSize()
    }
}

struct ChipButton: View {
    let icon: String
    let text: String
    let tint: Color?
    var closable: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ChipLabel(icon: icon, text: text, tint: tint, closable: closable)
        }
        .buttonStyle(.plain)
    }
}

/// What the agent is doing right now, shown above the composer while it works:
/// a quiet "working" row with a braille spinner, and a brand-ink timer beside the brand pixel.
struct AgentStatusBar: View {
    let state: AgentActivityAttributes.ContentState
    let note: String?
    @Environment(\.accentInk) private var accentInk
    @Environment(\.ui) private var ui

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if state.phase == .waiting {
                    Image(systemName: "hand.raised")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.statusPending)
                } else if state.phase == .retrying {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.statusPending)
                } else {
                    BrailleSpinner(size: 13)
                }
            }
            .frame(width: 14)
            Text(note ?? state.action)
                .font(.footnote)
                .foregroundStyle(Color.inkTertiary)
                .lineLimit(1)
                .truncationMode(.tail)
                .contentTransition(.opacity)
            Spacer(minLength: 6)
            if state.steps > 0 {
                Text("\(state.steps) " + ActionSummary.plural(state.steps, "шаг", "шага", "шагов"))
                    .font(.caption)
                    .foregroundStyle(Color.inkTertiary)
                    .monospacedDigit()
            }
            BrandPixel(size: 5)
            Text(timerInterval: state.startedAt...Date.distantFuture, countsDown: false)
                .font(.caption.monospacedDigit())
                .foregroundStyle(accentInk)
                .frame(minWidth: 34, alignment: .trailing)
                .fixedSize()
        }
        .padding(.horizontal, 14)
        .frame(height: ui.glass ? 34 : 24)
        .background {
            if ui.glass {
                Color.clear.glassSurface(Capsule(), fallback: .surface)
            }
        }
        .frame(maxWidth: 760)
        .animation(.snappy, value: state.action)
    }
}

/// The agent's task list while it works: progress and the current item; tap to see the whole list.
struct TodoStrip: View {
    let todos: [AgentTodo]
    @State private var expanded = false
    @Environment(\.accentInk) private var accentInk
    @Environment(\.ui) private var ui

    private var done: Int { todos.filter { $0.status == .completed }.count }
    private var current: AgentTodo? {
        todos.first(where: { $0.status == .inProgress }) ?? todos.first(where: { $0.status == .pending })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
                Haptics.selection()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "checklist")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accentInk)
                    Text("\(done)/\(todos.count)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color.ink)
                    if let current, !expanded {
                        Text(current.content)
                            .font(.footnote)
                            .foregroundStyle(Color.inkSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    } else {
                        Text("Задачи агента")
                            .font(.footnote)
                            .foregroundStyle(Color.inkSecondary)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: expanded ? "chevron.down" : "chevron.up")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.inkTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Задачи: выполнено \(done) из \(todos.count)")

            if expanded {
                ScrollView {
                    TodoListView(todos: todos)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 220)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background {
            if ui.glass {
                Color.clear.glassSurface(RoundedRectangle(cornerRadius: 17, style: .continuous), fallback: .surface)
            } else {
                RoundedRectangle(cornerRadius: Radius.floating).fill(Color.surface)
                    .overlay(RoundedRectangle(cornerRadius: Radius.floating).stroke(Color.hairline, lineWidth: 1))
            }
        }
        .frame(maxWidth: 760)
    }
}

/// The 2px gradient under the composer card: brand → red → yellow.
struct SpectrumEdge: View {
    var focused: Bool
    @Environment(\.accent) private var accent

    var body: some View {
        LinearGradient(
            stops: [
                .init(color: accent, location: 0),
                .init(color: Color(uiColor: Color.hex(0xAA1515)), location: 0.84),
                .init(color: Color(uiColor: Color.hex(0xDDD61C)), location: 1),
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
        .frame(height: 2)
        .opacity(focused ? 0.8 : 0.4)
        .animation(.easeOut(duration: 0.18), value: focused)
    }
}

struct Composer<MenuContent: View, Chips: View, Trailing: View>: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    let isRunning: Bool
    let attachments: [PendingAttachment]
    let modelLabel: String
    var editingLabel: String? = nil
    var hasChips: Bool = true
    @ViewBuilder let menu: () -> MenuContent
    @ViewBuilder let chips: () -> Chips
    @ViewBuilder let trailing: () -> Trailing
    var onCancelEdit: () -> Void = {}
    let onRemoveAttachment: (PendingAttachment) -> Void
    let onModel: () -> Void
    let onSend: () -> Void
    let onStop: () -> Void
    @Environment(\.ui) private var ui

    private var canSend: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let editingLabel {
                HStack(spacing: 6) {
                    Image(systemName: "pencil")
                        .font(.system(size: 11, weight: .semibold))
                    Text(editingLabel)
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Button(action: onCancelEdit) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .background(Color.subtleFill, in: RoundedRectangle(cornerRadius: Radius.control))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Отменить изменение")
                }
                .padding(.horizontal, 6)
                .padding(.top, 2)
            }

            if !attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(attachments) { item in
                            ZStack(alignment: .topTrailing) {
                                if let thumb = item.thumbnail {
                                    Image(uiImage: thumb)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 64, height: 64)
                                        .clipShape(RoundedRectangle(cornerRadius: Radius.surface))
                                } else {
                                    FileChip(name: item.name, detail: Fmt.bytes(item.data.count))
                                        .frame(height: 64)
                                }
                                Button {
                                    onRemoveAttachment(item)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 18))
                                        .symbolRenderingMode(.palette)
                                        .foregroundStyle(.white, .black.opacity(0.6))
                                }
                                .buttonStyle(.plain)
                                .offset(x: 5, y: -5)
                            }
                            .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .padding(.top, 6)
                    .padding(.horizontal, 4)
                }
            }

            if hasChips && editingLabel == nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        chips()
                    }
                    .padding(.horizontal, 2)
                }
                .scrollBounceBehavior(.basedOnSize)
            }

            TextField("Сообщение", text: $text, axis: .vertical)
                .lineLimit(1...8)
                .focused(focused)
                .font(.system(size: 16))
                .padding(.horizontal, 6)
                .padding(.top, attachments.isEmpty && !hasChips ? 4 : 0)

            HStack(spacing: 6) {
                Menu {
                    menu()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.ink)
                        .frame(width: 32, height: 32)
                        .overlay {
                            if !ui.glassActive {
                                RoundedRectangle(cornerRadius: 10).stroke(Color.strokeControl, lineWidth: 1)
                            }
                        }
                        .background {
                            if ui.glassActive { Circle().fill(Color.subtleFill) }
                        }
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()

                Spacer(minLength: 4)

                trailing()

                Button(action: onModel) {
                    HStack(spacing: 3) {
                        Text(modelLabel)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(Color.inkSecondary)
                    .padding(.horizontal, 6)
                    .frame(height: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .layoutPriority(-1)

                Button {
                    if isRunning { onStop() } else { onSend() }
                } label: {
                    Image(systemName: isRunning ? "stop.fill" : (editingLabel == nil ? "arrow.up" : "checkmark"))
                        .font(.system(size: isRunning ? 12 : 15, weight: .bold))
                        .foregroundStyle(isRunning || canSend ? Color.onMono : Color.inkTertiary)
                        .frame(width: 32, height: 32)
                        .background(
                            Circle().fill(isRunning || canSend ? Color.mono : Color.subtleFill)
                        )
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(PressableStyle())
                .disabled(!canSend && !isRunning)
                .animation(.snappy, value: isRunning)
                .animation(.snappy, value: canSend)
            }
        }
        .padding(12)
        .glassSurface(RoundedRectangle(cornerRadius: ui.composerRadius, style: .continuous), stroke: false)
        .overlay {
            if ui.spectrumEdge {
                ZStack(alignment: .bottom) {
                    Color.clear
                    SpectrumEdge(focused: focused.wrappedValue)
                        .padding(.horizontal, ui.glassActive ? ui.composerRadius * 0.6 : 0)
                }
                .clipShape(RoundedRectangle(cornerRadius: ui.composerRadius, style: .continuous))
                .allowsHitTesting(false)
            }
        }
        .shadow(color: .black.opacity(ui.glassActive ? 0 : 0.22), radius: 18, y: 8)
        .animation(.snappy, value: attachments)
        .animation(.snappy, value: editingLabel)
    }
}

// MARK: - Banners

struct ErrorBanner: View {
    let text: String
    let onClose: () -> Void
    @Environment(\.ui) private var ui

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.circle")
                .foregroundStyle(Color.statusDanger)
            Text(text)
                .font(.footnote)
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .glassSurface(RoundedRectangle(cornerRadius: ui.floatingRadius, style: .continuous), tint: Color.statusDanger.opacity(0.12), stroke: false)
        .overlay(RoundedRectangle(cornerRadius: ui.floatingRadius, style: .continuous).stroke(Color.statusDanger.opacity(0.35), lineWidth: 1))
        .frame(maxWidth: 760)
    }
}

struct PermissionCard: View {
    let request: PermissionRequest
    let respond: (String) -> Void
    @Environment(\.accent) private var accent
    @Environment(\.onAccent) private var onAccent
    @Environment(\.ui) private var ui

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                StatusChip(text: "Разрешение", tint: .statusPending)
                Spacer()
            }
            Text(request.title)
                .font(.subheadline.weight(.semibold))
            if let detail = request.detail {
                Text(detail)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            HStack(spacing: 8) {
                Button("Отклонить") { respond("reject") }
                    .buttonStyle(.bordered)
                    .tint(.secondary)
                Spacer()
                Button("Всегда") { respond("always") }
                    .buttonStyle(.bordered)
                    .tint(.primary)
                Button {
                    respond("once")
                } label: {
                    Text("Разрешить").foregroundStyle(onAccent)
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
            }
            .controlSize(.small)
            .buttonBorderShape(.roundedRectangle(radius: Radius.control))
        }
        .padding(14)
        .glassSurface(RoundedRectangle(cornerRadius: ui.floatingRadius, style: .continuous))
        .shadow(color: .black.opacity(ui.glassActive ? 0 : 0.2), radius: 14, y: 6)
        .frame(maxWidth: 760)
    }
}
