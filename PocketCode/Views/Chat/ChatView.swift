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

    private var isEmpty: Bool { controller.messages.isEmpty }

    private struct ChangesBox: Identifiable {
        let id = UUID()
        let changes: [FileChange]
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    ForEach(ChatTurn.build(controller.messages)) { turn in
                        TurnView(turn: turn, actions: turnActions, fontSize: CGFloat(settings.codeFontSize))
                            .id(turn.id)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 8)
                .environment(\.serifText, settings.serifResponses)
                .environment(\.openURL, OpenURLAction(handler: openLink))
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .overlay {
                if isEmpty {
                    ChatGreeting(
                        subtitle: greetingSubtitle,
                        needsSetup: controller.contextServer == nil && !settings.hasProvider,
                        onSetup: { shell.showSettings = true }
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
        .toolbarBackground(Color.appBackground, for: .navigationBar)
        .toolbar { toolbarContent }
        .onAppear { controller.onAppear() }
        .onDisappear { controller.onDisappear() }
        .sheet(isPresented: $showModelPicker) {
            ModelPickerView(groups: controller.modelGroups, selected: controller.model, allowDefault: controller.isRemote) { ref in
                if let ref { controller.setModel(ref) } else { controller.model = nil }
            }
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
        .sheet(item: $editing) { message in
            EditMessageSheet(text: message.plainText) { text in
                controller.edit(messageID: message.id, text: text)
            }
            .presentationDetents([.medium, .large])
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
        .onChange(of: controller.restoredDraft) { _, text in
            guard let text else { return }
            draft = text
            controller.restoredDraft = nil
            inputFocused = true
        }
        .animation(.snappy, value: controller.permission)
        .animation(.snappy, value: controller.errorBanner)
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
                        Section(contextSummary) {
                            Button {
                                controller.compact()
                            } label: {
                                Label("Сжать контекст", systemImage: "arrow.down.right.and.arrow.up.left")
                            }
                            .disabled(controller.isRunning)
                        }
                    }
                    if let usage = controller.usageLabel {
                        Section("Токены") { Text(usage) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(controller.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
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

    private var greetingSubtitle: String {
        if let server = controller.contextServer { return "Подключено к «\(server.name)»" }
        if let project = controller.contextProject, !project.isGeneral { return "Работаем над «\(project.name)»" }
        return "Чем могу помочь?"
    }

    // MARK: Bottom

    private var bottomBar: some View {
        VStack(spacing: 10) {
            if let permission = controller.permission {
                PermissionCard(request: permission) { controller.respondPermission($0) }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let error = controller.errorBanner {
                ErrorBanner(text: error) { controller.errorBanner = nil }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if isEmpty && controller.permission == nil {
                SuggestionChips(inProject: controller.contextServer != nil || !(controller.contextProject?.isGeneral ?? true)) { text in
                    draft = text
                    inputFocused = true
                }
            }
            if controller.isCompacting {
                Label("Сжимаю контекст…", systemImage: "arrow.down.right.and.arrow.up.left")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .modifier(Shimmer(active: true))
            }
            Composer(
                text: $draft,
                focused: $inputFocused,
                isRunning: controller.isRunning,
                attachments: attachments,
                modelLabel: controller.modelLabel,
                menu: { composerMenu },
                chips: { composerChips },
                trailing: { contextGauge },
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
        .background(
            LinearGradient(colors: [Color.appBackground.opacity(0), Color.appBackground], startPoint: .top, endPoint: .center)
                .ignoresSafeArea()
        )
    }

    // MARK: Composer pieces

    @ViewBuilder
    private var composerChips: some View {
        if controller.mode == .plan {
            ChipButton(icon: "map", text: "План", tint: .blue) {
                controller.setMode(.build)
                Haptics.selection()
            }
        }
        if controller.supportsEffort && controller.effort != .auto {
            Menu {
                effortPicker
            } label: {
                ChipLabel(icon: controller.effort.icon, text: controller.effort.short, tint: accent)
            }
        }
        if let host = controller.sshHost {
            ChipButton(icon: "terminal", text: host.name, tint: .purple) {
                showTerminal = true
            }
        }
        if let server = controller.contextServer {
            ChipLabel(icon: "desktopcomputer", text: server.name, tint: nil)
        } else if let project = controller.contextProject, !project.isGeneral {
            ChipLabel(icon: "folder", text: project.name, tint: nil)
        }
    }

    @ViewBuilder
    private var contextGauge: some View {
        if controller.supportsCompaction && controller.contextTokens > 0 && controller.contextWindow > 0 {
            Menu {
                Section(contextSummary) {
                    Button {
                        controller.compact()
                    } label: {
                        Label("Сжать контекст", systemImage: "arrow.down.right.and.arrow.up.left")
                    }
                    .disabled(controller.isRunning)
                }
            } label: {
                ContextRing(fraction: Double(controller.contextTokens) / Double(controller.contextWindow))
                    .frame(width: 28, height: 34)
                    .contentShape(Rectangle())
            }
        }
    }

    private var contextSummary: String {
        let window = max(1, controller.contextWindow)
        let percent = Int(Double(controller.contextTokens) / Double(window) * 100)
        return "Контекст: \(Fmt.tokens(controller.contextTokens)) из \(Fmt.tokens(window)) (\(percent)%)"
    }

    private var effortPicker: some View {
        Picker("Размышление", selection: Binding(get: { controller.effort }, set: { controller.setEffort($0) })) {
            ForEach(ReasoningEffort.allCases) { effort in
                Label(effort.title, systemImage: effort.icon).tag(effort)
            }
        }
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
        if controller.supportsEffort {
            Menu {
                effortPicker
            } label: {
                Label("Размышление: \(controller.effort.short)", systemImage: "brain")
            }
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
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty else { return }
        draft = ""
        let files = attachments
        attachments = []
        Haptics.tap()
        controller.send(text, attachments: files)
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
            isRunning: controller.isRunning,
            root: controller.workspaceRoot,
            onEdit: { editing = $0 },
            onRetry: { controller.retry(from: $0.id) },
            onRewind: { rewindTarget = $0 },
            onRevert: { controller.revertTurn($0.id) },
            onOpenPath: { openPath($0) },
            onShowChanges: { changesToShow = ChangesBox(changes: $0) }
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
    @Environment(\.accent) private var accent

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: return "Доброе утро"
        case 12..<18: return "Добрый день"
        case 18..<23: return "Добрый вечер"
        default: return "Доброй ночи"
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkle")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(accent)
            Text(greeting)
                .font(Typo.greeting)
                .foregroundStyle(.primary)
            Text(subtitle)
                .font(.body)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            if needsSetup {
                Button(action: onSetup) {
                    Label("Подключить модель", systemImage: "key")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.surface, in: Capsule())
                        .overlay(Capsule().stroke(Color.hairline, lineWidth: 1))
                }
                .buttonStyle(PressableStyle())
                .padding(.top, 8)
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
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(Color.surface, in: Capsule())
                            .overlay(Capsule().stroke(Color.hairline, lineWidth: 1))
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
        }
        .frame(maxWidth: 760)
    }
}

// MARK: - Composer

struct ChipLabel: View {
    let icon: String
    let text: String
    let tint: Color?

    var body: some View {
        Label(text, systemImage: icon)
            .font(.footnote.weight(tint == nil ? .regular : .medium))
            .foregroundStyle(tint ?? Color.secondary)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background((tint ?? Color.secondary).opacity(tint == nil ? 0.1 : 0.12), in: Capsule())
    }
}

struct ChipButton: View {
    let icon: String
    let text: String
    let tint: Color?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ChipLabel(icon: icon, text: text, tint: tint)
        }
        .buttonStyle(.plain)
    }
}

struct Composer<MenuContent: View, Chips: View, Trailing: View>: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    let isRunning: Bool
    let attachments: [PendingAttachment]
    let modelLabel: String
    @ViewBuilder let menu: () -> MenuContent
    @ViewBuilder let chips: () -> Chips
    @ViewBuilder let trailing: () -> Trailing
    let onRemoveAttachment: (PendingAttachment) -> Void
    let onModel: () -> Void
    let onSend: () -> Void
    let onStop: () -> Void

    @Environment(\.accent) private var accent

    private var canSend: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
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
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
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

            TextField("Сообщение", text: $text, axis: .vertical)
                .lineLimit(1...8)
                .focused(focused)
                .font(.body)
                .padding(.horizontal, 6)
                .padding(.top, attachments.isEmpty ? 6 : 0)

            HStack(spacing: 8) {
                Menu {
                    menu()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 34)
                        .overlay(Circle().stroke(Color.hairline, lineWidth: 1))
                        .contentShape(Circle())
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        chips()
                    }
                }
                .scrollBounceBehavior(.basedOnSize)

                trailing()

                Button(action: onModel) {
                    HStack(spacing: 3) {
                        Text(modelLabel)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 120, alignment: .trailing)
                }
                .buttonStyle(.plain)
                .layoutPriority(1)

                Button {
                    if isRunning { onStop() } else { onSend() }
                } label: {
                    Image(systemName: isRunning ? "stop.fill" : "arrow.up")
                        .font(.system(size: isRunning ? 12 : 15, weight: .bold))
                        .foregroundStyle(isRunning ? Color.appBackground : Color.white)
                        .frame(width: 34, height: 34)
                        .background(
                            Circle().fill(isRunning ? Color.primary : (canSend ? accent : Color.secondary.opacity(0.3)))
                        )
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(PressableStyle())
                .disabled(!canSend && !isRunning)
                .animation(.snappy, value: isRunning)
                .animation(.snappy, value: canSend)
            }
        }
        .padding(10)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.hairline, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.06), radius: 14, y: 4)
        .animation(.snappy, value: attachments)
    }
}

// MARK: - Banners

struct ErrorBanner: View {
    let text: String
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.circle")
                .foregroundStyle(.orange)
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
        .background(Color.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.hairline, lineWidth: 1))
        .frame(maxWidth: 760)
    }
}

struct PermissionCard: View {
    let request: PermissionRequest
    let respond: (String) -> Void
    @Environment(\.accent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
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
                Button("Разрешить") { respond("once") }
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.small)
        }
        .padding(14)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.06), radius: 12, y: 4)
        .frame(maxWidth: 760)
    }
}
