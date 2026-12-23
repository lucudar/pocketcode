import SwiftUI

/// One project: its chats, files and the actions to manage it.
struct ProjectView: View {
    let project: Project
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var shell: Shell
    @Environment(\.accent) private var accent

    @State private var sessions: [SessionSummary] = []
    @State private var loadingChats = true
    @State private var stats: (files: Int, bytes: Int)?
    @State private var shareItem: ShareItem?
    @State private var errorText: String?
    @State private var query = ""
    @State private var chatToRename: SessionSummary?
    @State private var renameText = ""
    @State private var confirmClear = false
    @State private var confirmDelete = false
    @State private var githubLink: GitHubLink?
    @State private var headerVisible = true

    private var live: Project { projects.current(project) }

    private var filtered: [SessionSummary] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return sessions }
        return sessions.filter { $0.title.lowercased().contains(q) || $0.preview.lowercased().contains(q) }
    }

    var body: some View {
        NavyList {
            Section {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 14) {
                        ProjectTile(project: live, size: 56)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(live.name)
                                    .displayTitle(32)
                                    .lineLimit(2)
                                if live.meta.pinned {
                                    Image(systemName: "pin.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Color.inkTertiary)
                                }
                            }
                            Text(statsLine)
                                .font(.subheadline)
                                .foregroundStyle(Color.inkSecondary)
                        }
                    }
                    if !live.meta.summary.isEmpty {
                        Text(live.meta.summary)
                            .font(.subheadline)
                            .foregroundStyle(Color.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 8) {
                        ActionTile(icon: "plus.bubble.fill", title: "Новый чат", color: accent, prominent: true) {
                            shell.newChat(in: live)
                        }
                        ActionTile(icon: "folder.fill", title: "Файлы", color: .secondary) {
                            router.push(.files(live, live.url))
                        }
                        ActionTile(icon: "text.badge.star", title: "Инструкции", color: .secondary) {
                            router.push(.projectInstructions(live))
                        }
                        ActionTile(icon: "slider.horizontal.3", title: "Настройки", color: .secondary) {
                            router.push(.projectSettings(live))
                        }
                    }
                }
                .padding(.vertical, 6)
                .onAppear { headerVisible = true }
                .onDisappear { headerVisible = false }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))

            if sessions.isEmpty || !query.trimmingCharacters(in: .whitespaces).isEmpty {
                Section {
                    if sessions.isEmpty && loadingChats {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                        .padding(.vertical, 8)
                    } else if sessions.isEmpty {
                        EmptyRow(icon: "bubble.left.and.bubble.right", title: "Чатов пока нет", subtitle: "Начните новый чат с агентом")
                    } else if filtered.isEmpty {
                        Text("Ничего не найдено").foregroundStyle(Color.inkTertiary)
                    }
                    ForEach(filtered) { session in chatRow(session) }
                } header: {
                    chatsHeader("Чаты", count: filtered.count)
                }
            } else {
                ForEach(Array(DayGroup.split(sessions).enumerated()), id: \.element.title) { index, group in
                    Section {
                        ForEach(group.items) { session in chatRow(session) }
                    } header: {
                        chatsHeader(group.title, count: index == 0 ? sessions.count : nil)
                    }
                }
            }
            Section("О проекте") {
                infoRow("Папка", value: live.url.lastPathComponent, mono: true)
                if let stats {
                    infoRow("Файлов", value: "\(stats.files)")
                    infoRow("Размер", value: Fmt.bytes(stats.bytes))
                }
                if let created = live.meta.createdAt {
                    infoRow("Создан", value: created.formatted(date: .abbreviated, time: .omitted))
                }
                if live.modified != .distantPast {
                    infoRow("Активность", value: Fmt.relative(live.modified))
                }
                infoRow("Модель чатов", value: live.meta.model.flatMap { settings.resolve($0)?.ref.short } ?? "Как в настройках")
                Button { router.push(.github(live)) } label: {
                    HStack {
                        Text("GitHub").foregroundStyle(Color.inkSecondary)
                        Spacer()
                        Text(githubLink?.fullName ?? "Не привязан")
                            .font(githubLink == nil ? .body : .footnote.monospaced())
                            .foregroundStyle(githubLink == nil ? Color.inkTertiary : Color.ink)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.inkTertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .listStyle(.insetGrouped)
        .warmBackground()
        .headerTitle(live.name, headerVisible: headerVisible)
        .navBarBackground()
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Поиск по чатам")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { shell.newChat(in: live) } label: { Label("Новый чат", systemImage: "square.and.pencil") }
                    Button { projects.togglePin(live) } label: {
                        Label(live.meta.pinned ? "Открепить" : "Закрепить", systemImage: live.meta.pinned ? "pin.slash" : "pin")
                    }
                    Button { router.push(.projectSettings(live)) } label: { Label("Настройки проекта", systemImage: "slider.horizontal.3") }
                    Divider()
                    Button { duplicate() } label: { Label("Дублировать", systemImage: "plus.square.on.square") }
                    Button { exportZip() } label: { Label("Экспорт в ZIP", systemImage: "square.and.arrow.up") }
                    Button { router.push(.github(live)) } label: { Label("GitHub", systemImage: "arrow.triangle.branch") }
                    if !sessions.isEmpty {
                        Button(role: .destructive) { confirmClear = true } label: { Label("Удалить все чаты", systemImage: "bubble.left.and.exclamationmark.bubble.right") }
                    }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Удалить проект", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .onAppear(perform: reload)
        .refreshable { reload() }
        .sheet(item: $shareItem) { item in
            ShareSheet(items: [item.url])
                .presentationDetents([.medium, .large])
        }
        .alert("Переименовать чат", isPresented: Binding(get: { chatToRename != nil }, set: { if !$0 { chatToRename = nil } })) {
            TextField("Название", text: $renameText)
            Button("Сохранить") {
                if let chat = chatToRename {
                    ChatActions.rename(chat.id, in: live, to: renameText, shell: shell)
                    reload()
                }
                chatToRename = nil
            }
            Button("Отмена", role: .cancel) { chatToRename = nil }
        }
        .confirmationDialog("Удалить все чаты проекта?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Удалить \(Fmt.plural(sessions.count, "чат", "чата", "чатов"))", role: .destructive) {
                ChatActions.clearChats(live, projects: projects, shell: shell)
                reload()
            }
        } message: {
            Text("Файлы проекта останутся. Историю чатов вернуть не получится.")
        }
        .confirmationDialog("Удалить проект «\(live.name)»?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить проект и чаты", role: .destructive) {
                ProjectActions.delete(live, projects: projects, shell: shell, router: router)
            }
        } message: {
            Text("Файлы проекта будут удалены с устройства. Это нельзя отменить.")
        }
        .alert("Ошибка", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private func chatsHeader(_ title: String, count: Int?) -> some View {
        HStack {
            Text(title)
            Spacer()
            if let count, count > 1 {
                Text(Fmt.plural(count, "чат", "чата", "чатов")).monospacedDigit()
            }
        }
    }

    /// The model badge is shown only when a chat uses something other than the usual model.
    private func badge(for session: SessionSummary) -> String? {
        guard let model = session.model else { return nil }
        let usual = live.meta.model ?? settings.defaultModel
        return model == usual ? nil : model.short
    }

    private func chatRow(_ session: SessionSummary) -> some View {
        Button {
            shell.open(.local(live, session.id))
        } label: {
            SessionRow(title: session.title, preview: session.preview, date: session.updatedAt, badge: badge(for: session), mode: session.mode,
                       running: ChatControllerCache.shared.isRunning(ChatActions.key(live, session.id)),
                       current: ChatActions.isCurrent(session.id, in: live, shell: shell),
                       broken: session.broken)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                deleteChat(session)
            } label: {
                Label("Удалить", systemImage: "trash")
            }
            Button {
                renameText = session.title
                chatToRename = session
            } label: {
                Label("Переименовать", systemImage: "pencil")
            }
            .tint(.gray)
        }
        .contextMenu {
            Button {
                shell.open(.local(live, session.id))
            } label: { Label("Открыть", systemImage: "bubble.left") }
            Button {
                renameText = session.title
                chatToRename = session
            } label: { Label("Переименовать", systemImage: "pencil") }
            Button(role: .destructive) { deleteChat(session) } label: {
                Label("Удалить", systemImage: "trash")
            }
        }
    }

    private var statsLine: String {
        let chats = Fmt.plural(sessions.count, "чат", "чата", "чатов")
        guard let stats else { return chats }
        return "\(Fmt.plural(stats.files, "файл", "файла", "файлов")) · \(chats)"
    }

    private func infoRow(_ title: String, value: String, mono: Bool = false) -> some View {
        HStack {
            Text(title).foregroundStyle(Color.inkSecondary)
            Spacer()
            Text(value)
                .font(mono ? .footnote.monospaced() : .body)
                .foregroundStyle(Color.ink)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    /// Chats are listed from cached summaries off the main thread: decoding every full chat here
    /// used to freeze the screen on projects with long histories.
    private func reload() {
        projects.reload()
        let url = live.url
        githubLink = GitHubLink.load(url)
        Task.detached(priority: .userInitiated) {
            let list = SessionStore.summaries(url)
            await MainActor.run {
                sessions = list.filter { $0.messageCount > 0 }
                loadingChats = false
            }
        }
        Task.detached(priority: .utility) {
            let result = FileCounter.stats(url)
            await MainActor.run { stats = result }
        }
    }

    private func deleteChat(_ session: SessionSummary) {
        ChatActions.delete(session.id, in: live, shell: shell)
        withAnimation { sessions.removeAll { $0.id == session.id } }
    }

    private func duplicate() {
        do {
            let copy = try projects.duplicate(live)
            Haptics.success()
            router.push(.project(copy))
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func exportZip() {
        do {
            let zip = try ProjectStore.zip(live.url)
            shareItem = ShareItem(url: zip)
        } catch {
            errorText = error.localizedDescription
        }
    }
}

// MARK: - Project settings

struct ProjectSettingsView: View {
    let project: Project
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var shell: Shell
    @Environment(\.accentInk) private var accentInk

    @State private var name = ""
    @State private var summary = ""
    @State private var showModelPicker = false
    @State private var confirmDelete = false
    @State private var confirmClear = false
    @State private var errorText: String?
    @State private var loaded = false

    private var live: Project { projects.current(project) }

    var body: some View {
        NavyForm {
            Section {
                HStack(spacing: 14) {
                    ProjectTile(project: live, size: 52)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(name.isEmpty ? live.name : name)
                            .displayTitle(28)
                            .lineLimit(1)
                        Text(summary.isEmpty ? "Без описания" : summary)
                            .font(.footnote)
                            .foregroundStyle(Color.inkTertiary)
                            .lineLimit(2)
                    }
                }
                .padding(.vertical, 4)
            }
            .listRowBackground(Color.clear)

            Section {
                TextField("Название", text: $name)
                    .submitLabel(.done)
                    .onSubmit(applyName)
                TextField("Описание: что это за проект", text: $summary, axis: .vertical)
                    .lineLimit(1...5)
                if name.trimmingCharacters(in: .whitespaces) != live.name && !name.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button("Переименовать папку", action: applyName)
                }
            } header: {
                Text("Основное")
            } footer: {
                Text("Название — это имя папки проекта. Описание видно в списке проектов.")
            }

            Section("Цвет") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 8), spacing: 8) {
                    colorCell(nil)
                    ForEach(Palette.tiles.indices, id: \.self) { i in colorCell(i) }
                }
                .padding(.vertical, 4)
            }

            Section("Значок") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 7), spacing: 8) {
                    iconCell(nil)
                    ForEach(ProjectTile.icons, id: \.self) { icon in iconCell(icon) }
                }
                .padding(.vertical, 4)
            }

            Section {
                NavigationLink(value: Route.projectInstructions(live)) {
                    HStack {
                        Label("Инструкции агенту", systemImage: "text.badge.star")
                        Spacer()
                        Text(hasInstructions ? "AGENTS.md" : "Нет")
                            .font(.footnote.monospaced())
                            .foregroundStyle(Color.inkTertiary)
                    }
                }
                Button { showModelPicker = true } label: {
                    HStack {
                        Label("Модель новых чатов", systemImage: "cpu")
                            .foregroundStyle(Color.ink)
                        Spacer()
                        Text(live.meta.model.flatMap { settings.resolve($0)?.ref.short } ?? "Как в настройках")
                            .foregroundStyle(Color.inkTertiary)
                            .lineLimit(1)
                    }
                }
                Picker(selection: Binding(
                    get: { live.meta.promptID ?? "default" },
                    set: { value in projects.updateMeta(live) { $0.promptID = value == "default" ? nil : value } }
                )) {
                    Text("Как в настройках").tag("default")
                    ForEach(settings.systemPrompts) { prompt in
                        Text(prompt.name).tag(prompt.id)
                    }
                    Text("Без промпта").tag(SettingsStore.noPromptID)
                } label: {
                    Label("Промпт новых чатов", systemImage: "text.quote")
                }
            } header: {
                Text("Агент")
            } footer: {
                Text("Инструкции хранятся в файле AGENTS.md в корне проекта, агент читает их перед каждым запросом. Модель и промпт применяются к новым чатам этого проекта.")
            }

            Section {
                Toggle(isOn: Binding(get: { live.meta.pinned }, set: { value in projects.updateMeta(live) { $0.pinned = value } })) {
                    Label("Закрепить вверху", systemImage: "pin")
                }
            }

            Section("Действия") {
                Button { router.push(.files(live, live.url)) } label: { Label("Открыть файлы", systemImage: "folder") }
                Button { router.push(.github(live)) } label: { Label("GitHub: отправить и получить", systemImage: "arrow.triangle.branch") }
                Button(action: duplicate) { Label("Дублировать проект", systemImage: "plus.square.on.square") }
                Button(role: .destructive) { confirmClear = true } label: {
                    Label("Удалить все чаты", systemImage: "bubble.left.and.exclamationmark.bubble.right")
                }
                .disabled(live.sessionCount == 0)
                Button(role: .destructive) { confirmDelete = true } label: {
                    Label("Удалить проект", systemImage: "trash")
                }
            }
        }
        .navigationTitle("Настройки проекта")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            name = live.name
            summary = live.meta.summary
        }
        .onDisappear(perform: saveSummary)
        .sheet(isPresented: $showModelPicker) {
            ModelPickerView(groups: settings.modelGroups(), selected: live.meta.model, allowDefault: true) { ref in
                projects.updateMeta(live) { $0.model = ref }
            }
            .environmentObject(settings)
            .presentationDetents([.medium, .large])
        }
        .confirmationDialog("Удалить все чаты проекта?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Удалить чаты", role: .destructive) {
                ChatActions.clearChats(live, projects: projects, shell: shell)
            }
        } message: {
            Text("Файлы проекта останутся.")
        }
        .confirmationDialog("Удалить проект «\(live.name)»?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить проект и чаты", role: .destructive) {
                ProjectActions.delete(live, projects: projects, shell: shell, router: router)
            }
        } message: {
            Text("Файлы проекта будут удалены с устройства. Это нельзя отменить.")
        }
        .alert("Ошибка", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private func saveSummary() {
        let text = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard loaded, text != live.meta.summary else { return }
        projects.updateMeta(live) { $0.summary = text }
    }

    private var hasInstructions: Bool {
        FileManager.default.fileExists(atPath: ProjectStore.instructionsURL(live.url).path)
    }

    private func colorCell(_ index: Int?) -> some View {
        let selected = live.meta.colorIndex == index
        let fill = index.map { Palette.tiles[$0] } ?? Palette.color(for: live.name)
        return Button {
            projects.updateMeta(live) { $0.colorIndex = index }
            Haptics.selection()
        } label: {
            RoundedRectangle(cornerRadius: Radius.control)
                .fill(fill)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if index == nil {
                        Text("A").font(.caption2.weight(.bold)).foregroundStyle(.white.opacity(0.9))
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.control + 2)
                        .stroke(selected ? Color.ink : .clear, lineWidth: 1.5)
                        .padding(-3)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(index == nil ? "Автоматический цвет" : "Цвет \(index! + 1)")
    }

    private func iconCell(_ icon: String?) -> some View {
        let selected = live.meta.icon == icon
        return Button {
            projects.updateMeta(live) { $0.icon = icon }
            Haptics.selection()
        } label: {
            Group {
                if let icon {
                    Image(systemName: icon).font(.system(size: 15))
                } else {
                    Text(String(live.name.prefix(1)).uppercased()).font(Typo.display(20))
                }
            }
            .foregroundStyle(selected ? accentInk : Color.inkSecondary)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(selected ? Color.subtleFill : Color.clear, in: RoundedRectangle(cornerRadius: Radius.control))
            .overlay(RoundedRectangle(cornerRadius: Radius.control).stroke(selected ? Color.strokeControl : Color.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func applyName() {
        saveSummary()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != live.name else { return }
        do {
            let renamed = try ProjectActions.rename(live, to: trimmed, projects: projects, shell: shell, router: router,
                                                    reopen: [{ .project($0) }, { .projectSettings($0) }])
            name = renamed.name
            Haptics.success()
        } catch {
            errorText = "Не удалось переименовать: \(error.localizedDescription)"
            name = live.name
        }
    }

    private func duplicate() {
        do {
            let copy = try projects.duplicate(live)
            Haptics.success()
            router.push(.project(copy))
        } catch {
            errorText = error.localizedDescription
        }
    }
}

// MARK: - Instructions (AGENTS.md)

struct ProjectInstructionsView: View {
    let project: Project
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var document: ProjectInstructions?
    @State private var loaded = false
    @State private var errorText: String?
    @State private var confirmingDiscard = false

    private var url: URL { ProjectStore.instructionsURL(project.url) }
    private var isDirty: Bool { document.map { text != $0.text } ?? false }

    var body: some View {
        VStack(spacing: 0) {
            Text("Правила для агента в этом проекте: стиль кода, команды сборки и тестов, что нельзя трогать. Хранятся в AGENTS.md и добавляются к каждому запросу.")
                .font(.footnote)
                .foregroundStyle(Color.inkTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            Rectangle().fill(Color.hairline).frame(height: 1)
            TextEditor(text: $text)
                .font(.system(.callout, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 12)
                .disabled(document == nil)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("# Инструкции\n- Пиши на TypeScript\n- Тесты: npm test")
                            .font(.system(.callout, design: .monospaced))
                            .foregroundStyle(Color.inkTertiary)
                            .padding(.horizontal, 17)
                            .padding(.top, 8)
                            .allowsHitTesting(false)
                    }
                }
        }
        .background(Color.appBackground.ignoresSafeArea())
        .navigationTitle("AGENTS.md")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isDirty)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if isDirty {
                    Button("Отмена") { confirmingDiscard = true }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Сохранить") {
                    if save() { dismiss() }
                }
                .disabled(!isDirty)
            }
        }
        .confirmationDialog("Отменить изменения в AGENTS.md?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button("Не сохранять", role: .destructive) { dismiss() }
            Button("Продолжить редактирование", role: .cancel) {}
        }
        .alert("Инструкции проекта", isPresented: Binding(
            get: { errorText != nil },
            set: { if !$0 { errorText = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            do {
                let loaded = try ProjectInstructions.load(url)
                document = loaded
                text = loaded.text
            } catch {
                errorText = "Не удалось открыть AGENTS.md: \(error.localizedDescription)"
            }
        }
    }

    private func save() -> Bool {
        guard var document else { return false }
        do {
            try document.save(text)
            self.document = document
            Haptics.success()
            return true
        } catch {
            errorText = "Не удалось сохранить AGENTS.md: \(error.localizedDescription)"
            Haptics.error()
            return false
        }
    }
}

enum FileCounter {
    /// Number of files and their total size, skipping build folders and dependencies.
    static func stats(_ url: URL) -> (files: Int, bytes: Int) {
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey]) else { return (0, 0) }
        var count = 0
        var bytes = 0
        while let next = e.nextObject() as? URL {
            if WorkspaceTools.ignoredNames.contains(next.lastPathComponent) {
                e.skipDescendants()
                continue
            }
            let values = try? next.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            if values?.isDirectory != true {
                count += 1
                bytes += values?.fileSize ?? 0
            }
        }
        return (count, bytes)
    }

    static func count(_ url: URL) -> Int {
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey]) else { return 0 }
        var count = 0
        while let next = e.nextObject() as? URL {
            if WorkspaceTools.ignoredNames.contains(next.lastPathComponent) {
                e.skipDescendants()
                continue
            }
            let isDir = (try? next.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if !isDir { count += 1 }
        }
        return count
    }
}

struct SessionRow: View {
    let title: String
    let preview: String
    let date: Date
    var badge: String?
    var mode: AgentMode?
    var running: Bool = false
    /// The chat that is open on the main screen.
    var current: Bool = false
    var broken: Bool = false
    @Environment(\.accentInk) private var accentInk

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if broken {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if running {
                    BrailleSpinner(size: 11)
                } else if current {
                    Text("открыт")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(accentInk)
                } else {
                    Text(Fmt.relative(date))
                        .font(.caption)
                        .foregroundStyle(Color.inkTertiary)
                }
            }
            if !preview.isEmpty {
                Text(preview)
                    .font(.subheadline)
                    .foregroundStyle(Color.inkSecondary)
                    .lineLimit(2)
            }
            if badge != nil || mode == .plan {
                HStack(spacing: 6) {
                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.medium).monospaced())
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.subtleFill, in: RoundedRectangle(cornerRadius: Radius.control))
                            .foregroundStyle(Color.inkSecondary)
                    }
                    if mode == .plan {
                        Label("Plan", systemImage: "map.fill")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.subtleFill, in: RoundedRectangle(cornerRadius: Radius.control))
                            .foregroundStyle(Color.ink)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// Chats grouped by when they were last active: today, yesterday, this week, this month, earlier.
struct DayGroup {
    let title: String
    let items: [SessionSummary]

    static func split(_ items: [SessionSummary], now: Date = Date()) -> [DayGroup] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        func bucket(_ date: Date) -> Int {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day ?? 0
            switch days {
            case ..<1: return 0
            case 1: return 1
            case 2..<7: return 2
            case 7..<30: return 3
            default: return 4
            }
        }
        let titles = ["Сегодня", "Вчера", "На этой неделе", "В этом месяце", "Ранее"]
        var buckets = Array(repeating: [SessionSummary](), count: titles.count)
        for item in items { buckets[bucket(item.updatedAt)].append(item) }
        return buckets.enumerated().compactMap { index, list in
            list.isEmpty ? nil : DayGroup(title: titles[index], items: list)
        }
    }
}
