import SwiftUI
import UIKit

struct FileItem: Identifiable, Hashable {
    let url: URL
    let isDirectory: Bool
    let size: Int
    let modified: Date?
    var id: URL { url }
    var name: String { url.lastPathComponent }
}

struct FileBrowserView: View {
    let project: Project
    let dir: URL
    @EnvironmentObject private var router: Router

    @State private var items: [FileItem] = []
    @State private var newKind: NewKind?
    @State private var newName = ""
    @State private var renameTarget: FileItem?
    @State private var renameText = ""
    @State private var errorText: String?
    @State private var query = ""

    enum NewKind: Identifiable {
        case file, folder
        var id: Int { self == .file ? 0 : 1 }
    }

    private var isRoot: Bool {
        dir.standardizedFileURL.path == project.url.standardizedFileURL.path
    }

    private var newTitle: String { newKind == .folder ? "Новая папка" : "Новый файл" }
    private var newPlaceholder: String { newKind == .folder ? "Название" : "main.swift" }

    private var filtered: [FileItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? items : items.filter { $0.name.lowercased().contains(q) }
    }

    var body: some View {
        NavyList {
            if items.isEmpty {
                ContentUnavailableView(
                    "Папка пуста",
                    systemImage: "folder",
                    description: Text("Создайте файл или попросите агента написать код.")
                )
                .listRowBackground(Color.clear)
            }
            ForEach(filtered) { item in
                NavigationLink(value: item.isDirectory ? Route.files(project, item.url) : Route.fileEditor(project, item.url)) {
                    FileRow(item: item)
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) { remove(item) } label: {
                        Label("Удалить", systemImage: "trash")
                    }
                    Button {
                        renameText = item.name
                        renameTarget = item
                    } label: {
                        Label("Переименовать", systemImage: "pencil")
                    }
                    .tint(.gray)
                }
                .contextMenu {
                    Button {
                        renameText = item.name
                        renameTarget = item
                    } label: { Label("Переименовать", systemImage: "pencil") }
                    if !item.isDirectory {
                        ShareLink(item: item.url) { Label("Поделиться", systemImage: "square.and.arrow.up") }
                    }
                    Button(role: .destructive) { remove(item) } label: { Label("Удалить", systemImage: "trash") }
                }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $query, prompt: "Фильтр")
        .navigationTitle(isRoot ? "Файлы" : dir.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { newName = ""; newKind = .file } label: { Label("Новый файл", systemImage: "doc.badge.plus") }
                    Button { newName = ""; newKind = .folder } label: { Label("Новая папка", systemImage: "folder.badge.plus") }
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .onAppear(perform: load)
        .refreshable { load() }
        .alert(
            newTitle,
            isPresented: Binding(get: { newKind != nil }, set: { if !$0 { newKind = nil } })
        ) {
            TextField(newPlaceholder, text: $newName)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Создать") { createItem() }
            Button("Отмена", role: .cancel) { newKind = nil }
        }
        .alert("Переименовать", isPresented: Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })) {
            TextField("Название", text: $renameText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Сохранить") { renameItem() }
            Button("Отмена", role: .cancel) { renameTarget = nil }
        }
        .alert("Ошибка", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private func load() {
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys)) ?? []
        items = urls
            .filter { $0.lastPathComponent != ".pocketcode" && $0.lastPathComponent != ".DS_Store" }
            .map { url in
                let v = try? url.resourceValues(forKeys: Set(keys))
                return FileItem(url: url, isDirectory: v?.isDirectory ?? false, size: v?.fileSize ?? 0, modified: v?.contentModificationDate)
            }
            .sorted { a, b in
                if a.isDirectory != b.isDirectory { return a.isDirectory }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
    }

    private func createItem() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        let kind = newKind
        newKind = nil
        guard !name.isEmpty, !name.contains("..") else { return }
        let url = dir.appendingPathComponent(name)
        do {
            if kind == .folder {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            } else {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard !FileManager.default.fileExists(atPath: url.path) else {
                    errorText = "Файл уже существует"
                    return
                }
                try "".write(to: url, atomically: true, encoding: .utf8)
            }
            Haptics.success()
            load()
            if kind == .file { router.push(.fileEditor(project, url)) }
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func renameItem() {
        guard let target = renameTarget else { return }
        renameTarget = nil
        let name = renameText.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name != target.name, !name.contains("/") else { return }
        do {
            try FileManager.default.moveItem(at: target.url, to: target.url.deletingLastPathComponent().appendingPathComponent(name))
            load()
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func remove(_ item: FileItem) {
        do {
            try FileManager.default.removeItem(at: item.url)
            withAnimation { items.removeAll { $0.id == item.id } }
            Haptics.soft()
        } catch {
            errorText = error.localizedDescription
        }
    }
}

struct FileRow: View {
    let item: FileItem

    var body: some View {
        let icon = FileIcons.icon(for: item.name, isDir: item.isDirectory)
        HStack(spacing: 12) {
            Image(systemName: icon.symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(icon.color)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.body)
                    .lineLimit(1)
                if !item.isDirectory {
                    Text(details)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var details: String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file)
        if let m = item.modified { return "\(size) · \(Fmt.relative(m))" }
        return size
    }
}

struct FileEditorView: View {
    let project: Project
    let url: URL
    @EnvironmentObject private var settings: SettingsStore

    @State private var text = ""
    @State private var original = ""
    @State private var editing = false
    @State private var loadError: String?
    @State private var loaded = false
    @State private var encoding = String.Encoding.utf8
    @State private var saveError: String?
    @State private var finding = false
    @State private var findQuery = ""
    @State private var matchIndex = 0
    @State private var navigationToken = 0
    @State private var matches: [NSRange] = []

    private var dirty: Bool { text != original }

    var body: some View {
        Group {
            if let loadError {
                ContentUnavailableView("Не удалось открыть", systemImage: "doc.questionmark", description: Text(loadError))
            } else if !loaded {
                ProgressView()
            } else if finding {
                VStack(spacing: 0) {
                    findBar
                    SearchableCodeEditor(text: $text, fontSize: CGFloat(settings.codeFontSize),
                                         editable: editing, match: matches.indices.contains(matchIndex) ? matches[matchIndex] : nil,
                                         navigationToken: navigationToken)
                        .background(Color.codeBackground)
                }
            } else if editing {
                CodeTextEditor(text: $text, fontSize: CGFloat(settings.codeFontSize))
                    .background(Color.codeBackground)
                    .ignoresSafeArea(.container, edges: .bottom)
            } else {
                CodeFileView(text: text, language: SyntaxHighlighter.language(forFile: url.lastPathComponent), fontSize: CGFloat(settings.codeFontSize))
            }
        }
        .navigationTitle(url.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(editing && dirty)
        .toolbar {
            if loaded {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { finding.toggle() } label: { Image(systemName: "magnifyingglass") }
                        .accessibilityLabel("Найти в файле")
                }
            }
            if editing {
                if dirty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Отменить") {
                            text = original
                            editing = false
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Готово") { save() }
                        .fontWeight(.semibold)
                }
            } else if loadError == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        editing = true
                    } label: {
                        Image(systemName: "pencil")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            UIPasteboard.general.string = text
                            Haptics.success()
                        } label: { Label("Скопировать всё", systemImage: "doc.on.doc") }
                        ShareLink(item: url) { Label("Поделиться", systemImage: "square.and.arrow.up") }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .task { load() }
        .onChange(of: findQuery) { _, _ in updateMatches(reset: true) }
        .onChange(of: text) { _, _ in updateMatches() }
        .alert("Не удалось сохранить", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
            Button("ОК", role: .cancel) { saveError = nil }
        } message: { Text(saveError ?? "") }
    }

    private var findBar: some View {
        HStack(spacing: 10) {
            TextField("Найти в файле", text: $findQuery)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { moveMatch() }
            Text(matches.isEmpty ? "0/0" : "\(matchIndex + 1)/\(matches.count)\(matches.count == TextSearch.matchLimit ? "+" : "")")
                .font(.caption.monospacedDigit())
                .foregroundStyle(Color.inkSecondary)
                .accessibilityLabel("Совпадение \(matches.isEmpty ? 0 : matchIndex + 1) из \(matches.count)")
            Button { moveMatch(backwards: true) } label: { Image(systemName: "chevron.up") }
                .accessibilityLabel("Предыдущее совпадение")
                .disabled(matches.isEmpty)
            Button { moveMatch() } label: { Image(systemName: "chevron.down") }
                .accessibilityLabel("Следующее совпадение")
                .disabled(matches.isEmpty)
            Button { finding = false } label: { Image(systemName: "xmark") }
                .accessibilityLabel("Закрыть поиск")
        }
        .padding(12)
        .background(Color.subtleFill)
    }

    private func updateMatches(reset: Bool = false) {
        matches = TextSearch.ranges(in: text, query: findQuery)
        if reset {
            matchIndex = 0
            navigationToken += 1
        } else {
            // Typing updates highlights, not the caret or viewport.
            matchIndex = min(matchIndex, max(0, matches.count - 1))
        }
    }

    private func moveMatch(backwards: Bool = false) {
        matchIndex = TextSearch.nextIndex(matchIndex, count: matches.count, backwards: backwards)
        navigationToken += 1
    }

    private func load() {
        guard !loaded else { return }
        do {
            let file = try TextFile.read(url)
            text = file.text
            original = file.text
            encoding = file.encoding
            #if DEBUG
            if ProcessInfo.processInfo.environment["PC_SCREEN"] == "editor-find" {
                finding = true
                findQuery = "header"
            }
            #endif
            loaded = true
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func save() {
        guard dirty else {
            editing = false
            return
        }
        do {
            try TextFile.encode(text, encoding: encoding).write(to: url, options: .atomic)
            original = text
            editing = false
            Haptics.success()
        } catch {
            saveError = error.localizedDescription
        }
    }
}
