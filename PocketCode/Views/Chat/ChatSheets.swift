import SwiftUI
import WebKit

// MARK: - File preview

struct PreviewTarget: Identifiable {
    let url: URL
    let root: URL
    var id: String { url.path }
}

/// Opens a project file from a link in the chat: pages, images and PDFs rendered, everything else as code.
struct FilePreviewSheet: View {
    let target: PreviewTarget
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var settings: SettingsStore
    @State private var showSource = false
    @State private var text: String?
    @State private var reloadToken = 0

    private var ext: String { target.url.pathExtension.lowercased() }
    private var isPage: Bool { ["html", "htm", "xhtml"].contains(ext) }
    private var isRendered: Bool { isPage || ["pdf", "png", "jpg", "jpeg", "gif", "webp", "heic", "svg", "bmp", "ico"].contains(ext) }

    var body: some View {
        NavigationStack {
            Group {
                if isRendered && !showSource {
                    WebPreview(url: target.url, root: target.root, reloadToken: reloadToken)
                        .ignoresSafeArea(edges: .bottom)
                } else if let text {
                    CodeFileView(text: text, language: ext, fontSize: CGFloat(settings.codeFontSize))
                } else {
                    ContentUnavailableView("Не удалось открыть файл", systemImage: "doc.questionmark",
                                           description: Text("Похоже, это двоичный файл."))
                }
            }
            .navigationTitle(target.url.lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Готово") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if isPage {
                        Button {
                            reloadToken += 1
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .disabled(showSource)
                        Button {
                            withAnimation { showSource.toggle() }
                        } label: {
                            Image(systemName: showSource ? "eye" : "chevron.left.forwardslash.chevron.right")
                        }
                    }
                    ShareLink(item: target.url) {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
            }
        }
        .task {
            let url = target.url
            text = await Task.detached { () -> String? in
                guard let data = try? Data(contentsOf: url), data.count < 3_000_000, !data.prefix(8000).contains(0) else { return nil }
                return String(data: data, encoding: .utf8)
            }.value
        }
    }
}

struct WebPreview: UIViewRepresentable {
    let url: URL
    let root: URL
    var reloadToken = 0

    final class Coordinator: NSObject, WKNavigationDelegate {
        var token = -1
        let root: URL
        init(root: URL) { self.root = root }

        // Links to other sites open in the browser instead of inside the preview.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            if let url = action.request.url, action.navigationType == .linkActivated,
               let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" || scheme == "mailto" || scheme == "tel" {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(root: root) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        view.isOpaque = false
        view.backgroundColor = .systemBackground
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        guard context.coordinator.token != reloadToken else { return }
        context.coordinator.token = reloadToken
        view.loadFileURL(url, allowingReadAccessTo: root)
    }
}

// MARK: - Changes

struct ChangesSheet: View {
    let changes: [FileChange]
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(changes) { change in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text(change.movedFrom.map { "\($0) → \(change.path)" } ?? change.path)
                                    .font(.footnote.monospaced().weight(.semibold))
                                    .lineLimit(2)
                                    .strikethrough(change.reverted == true)
                                Spacer()
                                if change.reverted == true {
                                    Text("отменено").font(.caption2).foregroundStyle(.secondary)
                                }
                                DiffStats(added: change.added, removed: change.removed, muted: change.reverted == true)
                            }
                            if change.before == nil && change.after == nil && change.movedFrom == nil {
                                Text(change.isDeletion ? "Файл удалён" : "Двоичный файл")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            } else if change.movedFrom != nil && change.before == nil {
                                Text("Файл перемещён").font(.footnote).foregroundStyle(.secondary)
                            } else {
                                DiffView(lines: DiffLine.compute(old: change.before ?? "", new: change.after ?? ""),
                                         fontSize: max(10, CGFloat(settings.codeFontSize) - 1))
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(Color.appBackground)
            .navigationTitle("Изменения")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Editing a message

struct EditMessageSheet: View {
    @State var text: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                TextEditor(text: $text)
                    .focused($focused)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.floating))
                    .overlay(RoundedRectangle(cornerRadius: Radius.floating).stroke(Color.hairline, lineWidth: 1))
                Text("Ответы после этого сообщения и изменения файлов в них будут отменены.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .background(Color.appBackground)
            .navigationTitle("Изменить сообщение")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Отправить") {
                        onSave(text)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { focused = true }
        }
    }
}

// MARK: - Terminal

struct TerminalSheet: View {
    @ObservedObject var controller: ChatController
    let onManageHosts: () -> Void
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @State private var command = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let host = controller.sshHost {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 14) {
                                Text("Подключение к \(host.address)")
                                    .foregroundStyle(.secondary)
                                ForEach(controller.terminal) { entry in
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Text(entry.byAgent ? "агент $" : "$")
                                                .foregroundStyle(entry.byAgent ? Color.secondary : Color.primary)
                                            Text(entry.command)
                                                .foregroundStyle(.primary)
                                            if entry.running { ProgressView().controlSize(.mini) }
                                        }
                                        .fontWeight(.semibold)
                                        if !entry.output.isEmpty {
                                            Text(entry.output)
                                                .foregroundStyle(entry.exitCode ?? 0 == 0 ? Color.primary.opacity(0.8) : Color.statusDanger)
                                        }
                                    }
                                    .id(entry.id)
                                }
                                Color.clear.frame(height: 1).id("end")
                            }
                            .font(.system(size: CGFloat(settings.codeFontSize), design: .monospaced))
                            .textSelection(.enabled)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .defaultScrollAnchor(.bottom)
                        .onChange(of: controller.terminal) { _, _ in
                            withAnimation { proxy.scrollTo("end", anchor: .bottom) }
                        }
                    }
                    .background(Color.codeBackground)

                    HStack(spacing: 8) {
                        Text("$").font(.system(.body, design: .monospaced).weight(.semibold)).foregroundStyle(.primary)
                        TextField("команда", text: $command)
                            .font(.system(.body, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focused)
                            .submitLabel(.go)
                            .onSubmit(run)
                        Button(action: run) {
                            Image(systemName: "return")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .disabled(command.trimmingCharacters(in: .whitespaces).isEmpty || controller.isRunning)
                    }
                    .padding(12)
                    .background(Color.surface)
                } else {
                    hostPicker
                }
            }
            .navigationTitle(controller.sshHost?.name ?? "Терминал")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Готово") { dismiss() }
                }
                if controller.sshHost != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            hostMenu
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
            }
            .onAppear { if controller.sshHost != nil { focused = true } }
        }
    }

    @ViewBuilder
    private var hostMenu: some View {
        Picker("Сервер", selection: Binding(get: { controller.sshHostID }, set: { controller.setSSHHost($0) })) {
            ForEach(settings.sshHosts) { host in
                Text(host.name).tag(Optional(host.id))
            }
        }
        Button(role: .destructive) {
            controller.setSSHHost(nil)
        } label: {
            Label("Отключить", systemImage: "xmark.circle")
        }
    }

    private var hostPicker: some View {
        NavyList {
            if settings.sshHosts.isEmpty {
                Section {
                    Text("Добавьте сервер (VPS) в Настройки → Подключения, чтобы выполнять на нём команды прямо из чата — вручную или поручая агенту.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                Section("Подключить к чату") {
                    ForEach(settings.sshHosts) { host in
                        Button {
                            controller.setSSHHost(host.id)
                        } label: {
                            HStack {
                                Image(systemName: "server.rack")
                                VStack(alignment: .leading) {
                                    Text(host.name).foregroundStyle(.primary)
                                    Text(host.address).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            Section {
                Button {
                    dismiss()
                    onManageHosts()
                } label: {
                    Label("Добавить сервер", systemImage: "plus")
                }
            }
        }
    }

    private func run() {
        let cmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty, !controller.isRunning else { return }
        command = ""
        controller.runShell(cmd)
    }
}

/// A small ring showing how full the context window is.
struct ContextRing: View {
    let fraction: Double
    @Environment(\.accentInk) private var accentInk

    var body: some View {
        ZStack {
            Circle().stroke(Color.hairline, lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: min(1, max(0.02, fraction)))
                .stroke(fraction > 0.8 ? Color.statusPending : accentInk, style: StrokeStyle(lineWidth: 2.5, lineCap: .butt))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 16, height: 16)
    }
}
