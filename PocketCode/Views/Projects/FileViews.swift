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

    private var dirty: Bool { text != original }

    var body: some View {
        Group {
            if let loadError {
                ContentUnavailableView("Не удалось открыть", systemImage: "doc.questionmark", description: Text(loadError))
            } else if !loaded {
                ProgressView()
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
    }

    private func load() {
        guard !loaded else { return }
        do {
            let data = try Data(contentsOf: url)
            if data.prefix(8000).contains(0) {
                loadError = "Это бинарный файл, его нельзя открыть как текст."
                return
            }
            guard let s = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                loadError = "Неизвестная кодировка"
                return
            }
            text = s
            original = s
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
            try text.write(to: url, atomically: true, encoding: .utf8)
            original = text
            editing = false
            Haptics.success()
        } catch {
            loadError = error.localizedDescription
        }
    }
}
