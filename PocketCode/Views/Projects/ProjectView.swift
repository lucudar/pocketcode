import SwiftUI

struct ProjectView: View {
    let project: Project
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var shell: Shell
    @Environment(\.accent) private var accent

    @State private var sessions: [ChatSession] = []
    @State private var fileCount = 0
    @State private var shareItem: ShareItem?
    @State private var errorText: String?

    var body: some View {
        NavyList {
            Section {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 14) {
                        Image(systemName: "folder")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(.secondary)
                            .frame(width: 56, height: 56)
                            .background(Color.subtleFill, in: RoundedRectangle(cornerRadius: Radius.floating))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(project.name)
                                .font(Typo.screenTitle)
                                .lineLimit(2)
                            Text("\(Fmt.plural(fileCount, "файл", "файла", "файлов")) · \(Fmt.plural(sessions.count, "чат", "чата", "чатов"))")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 10) {
                        ActionTile(icon: "plus.bubble.fill", title: "Новый чат", color: accent, prominent: true) {
                            shell.newChat(in: project)
                        }
                        ActionTile(icon: "folder.fill", title: "Файлы", color: .secondary) {
                            router.push(.files(project, project.url))
                        }
                        ActionTile(icon: "square.and.arrow.up", title: "Экспорт", color: .secondary) {
                            exportZip()
                        }
                    }
                }
                .padding(.vertical, 6)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))

            Section("Чаты") {
                if sessions.isEmpty {
                    EmptyRow(icon: "bubble.left.and.bubble.right", title: "Чатов пока нет", subtitle: "Начните новый чат с агентом")
                }
                ForEach(sessions) { session in
                    Button {
                        shell.open(.local(project, session.id))
                    } label: {
                        SessionRow(title: session.title, preview: session.preview, date: session.updatedAt, badge: session.model?.short, mode: session.mode)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.cardBackground)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            SessionStore.delete(session.id, project: project.url)
                            withAnimation { sessions.removeAll { $0.id == session.id } }
                        } label: {
                            Label("Удалить", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .warmBackground()
        .navigationTitle(project.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.appBackground, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    shell.newChat(in: project)
                } label: {
                    Image(systemName: "square.and.pencil")
                }
            }
        }
        .onAppear(perform: reload)
        .refreshable { reload() }
        .sheet(item: $shareItem) { item in
            ShareSheet(items: [item.url])
                .presentationDetents([.medium, .large])
        }
        .alert("Ошибка", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private func reload() {
        sessions = SessionStore.list(project.url)
        let url = project.url
        Task.detached(priority: .utility) {
            let count = FileCounter.count(url)
            await MainActor.run { fileCount = count }
        }
    }

    private func exportZip() {
        do {
            let zip = try ProjectStore.zip(project.url)
            shareItem = ShareItem(url: zip)
        } catch {
            errorText = error.localizedDescription
        }
    }
}

enum FileCounter {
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

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text(Fmt.relative(date))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(preview)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            if badge != nil || mode == .plan {
                HStack(spacing: 6) {
                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.medium).monospaced())
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: Radius.control))
                            .foregroundStyle(.secondary)
                    }
                    if mode == .plan {
                        Label("Plan", systemImage: "map.fill")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.subtleFill, in: RoundedRectangle(cornerRadius: Radius.control))
                            .foregroundStyle(.primary)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}
