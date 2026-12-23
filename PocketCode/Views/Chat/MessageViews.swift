import SwiftUI
import UIKit

// MARK: - Turns

/// A user message together with everything the assistant did in response.
struct ChatTurn: Identifiable {
    enum Kind { case conversation, shell, compaction }
    var id: String
    var kind: Kind
    var user: ChatMessage?
    var replies: [ChatMessage]

    var streaming: Bool { replies.contains { $0.streaming } }

    var allTools: [ToolCallInfo] {
        replies.flatMap(\.toolCalls)
    }

    /// Every file change in the turn, including those made by sub-agents, in order.
    var changes: [FileChange] {
        func collect(_ tool: ToolCallInfo) -> [FileChange] {
            (tool.changes ?? []) + (tool.subCalls ?? []).flatMap(collect)
        }
        return allTools.flatMap(collect)
    }

    var replyText: String {
        replies.map(\.plainText).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    static func build(_ messages: [ChatMessage]) -> [ChatTurn] {
        var turns: [ChatTurn] = []
        for m in messages {
            if m.compactionSummary != nil {
                turns.append(ChatTurn(id: m.id, kind: .compaction, user: nil, replies: [m]))
            } else if m.role == .user && !m.toolCalls.isEmpty {
                turns.append(ChatTurn(id: m.id, kind: .shell, user: m, replies: []))
            } else if m.role == .user {
                turns.append(ChatTurn(id: m.id, kind: .conversation, user: m, replies: []))
            } else if let last = turns.indices.last, turns[last].kind == .conversation {
                turns[last].replies.append(m)
            } else {
                turns.append(ChatTurn(id: m.id, kind: .conversation, user: nil, replies: [m]))
            }
        }
        return turns
    }
}

/// What a message row can ask the chat to do.
struct TurnActions {
    var canEdit = false
    var canSwitchVersions = false
    var isRunning = false
    var root: URL?
    var onEdit: (ChatMessage) -> Void = { _ in }
    var onRetry: (ChatMessage) -> Void = { _ in }
    var onRewind: (ChatMessage) -> Void = { _ in }
    var onRevert: (ChatMessage) -> Void = { _ in }
    var onOpenPath: (String) -> Void = { _ in }
    var onShowChanges: ([FileChange]) -> Void = { _ in }
    var onSwitchVersion: (ChatMessage, Int) -> Void = { _, _ in }
}

struct TurnView: View {
    let turn: ChatTurn
    let actions: TurnActions
    var fontSize: CGFloat = 13

    var body: some View {
        switch turn.kind {
        case .compaction:
            CompactionDivider(summary: turn.replies.first?.compactionSummary ?? "")
        case .shell:
            if let tool = turn.user?.toolCalls.first {
                ShellCommandView(tool: tool, fontSize: fontSize)
            }
        case .conversation:
            VStack(alignment: .leading, spacing: 14) {
                if let user = turn.user {
                    UserMessageView(message: user, actions: actions)
                        .padding(.bottom, 6)
                }
                AssistantTurnView(turn: turn, actions: actions, fontSize: fontSize)
            }
        }
    }
}

// MARK: - User

/// The user's prompt, in the style picked in Settings → Interface.
struct UserBubbleBackground: ViewModifier {
    @Environment(\.ui) private var ui
    @Environment(\.accent) private var accent
    @Environment(\.accentInk) private var accentInk
    @Environment(\.onAccent) private var onAccent

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.surface)
        switch ui.userBubble {
        case .filled:
            content
                .foregroundStyle(Color.ink)
                .background(Color.userBubble, in: shape)
        case .outlined:
            content
                .foregroundStyle(Color.ink)
                .overlay(shape.stroke(Color.strokeControl, lineWidth: 1))
        case .accent:
            content
                .foregroundStyle(onAccent)
                .background(accent, in: shape)
        case .plain:
            content
                .foregroundStyle(Color.inkSecondary)
                .overlay(alignment: .trailing) {
                    Rectangle().fill(accentInk).frame(width: 2)
                }
        }
    }
}

struct UserMessageView: View {
    let message: ChatMessage
    let actions: TurnActions
    @State private var showActions = false

    private var canAct: Bool { actions.canEdit && !actions.isRunning }
    private var hasVersions: Bool { actions.canSwitchVersions && message.versionCount > 1 }

    var body: some View {
        let attachments = message.attachments
        let files = message.parts.compactMap { part -> String? in
            if case .file(let name) = part.kind { return name }
            return nil
        }
        VStack(alignment: .trailing, spacing: 6) {
            if !attachments.isEmpty || !files.isEmpty {
                AttachmentStrip(attachments: attachments, legacyNames: files, root: actions.root, onOpen: actions.onOpenPath)
            }
            let text = message.plainText
            if !text.isEmpty {
                HStack {
                    Spacer(minLength: 56)
                    Text(text)
                        .font(.body)
                        .lineSpacing(3)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .modifier(UserBubbleBackground())
                        .contentShape(RoundedRectangle(cornerRadius: Radius.surface))
                        .onTapGesture {
                            withAnimation(.snappy) { showActions.toggle() }
                            Haptics.selection()
                        }
                        .contextMenu { menu(text) }
                }
            }
            if showActions || hasVersions {
                actionRow(text)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
        .onChange(of: actions.isRunning) { _, running in
            if running { showActions = false }
        }
    }

    private func actionRow(_ text: String) -> some View {
        HStack(spacing: 2) {
            if showActions {
                iconButton("doc.on.doc", "Копировать") {
                    UIPasteboard.general.string = text
                    Haptics.success()
                }
                if canAct {
                    iconButton("pencil", "Изменить") { actions.onEdit(message) }
                    iconButton("arrow.clockwise", "Отправить заново") { actions.onRetry(message) }
                    iconButton("arrow.uturn.backward", "Вернуться сюда") { actions.onRewind(message) }
                }
            }
            if hasVersions {
                VersionSwitcher(
                    index: message.versionIndex,
                    count: message.versionCount,
                    enabled: !actions.isRunning
                ) { actions.onSwitchVersion(message, $0) }
            }
        }
        .foregroundStyle(.secondary)
    }

    private func iconButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
            withAnimation(.snappy) { showActions = false }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 32, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private func menu(_ text: String) -> some View {
        Button {
            UIPasteboard.general.string = text
        } label: {
            Label("Копировать", systemImage: "doc.on.doc")
        }
        if canAct {
            Button {
                actions.onEdit(message)
            } label: {
                Label("Изменить", systemImage: "pencil")
            }
            Button {
                actions.onRetry(message)
            } label: {
                Label("Отправить заново", systemImage: "arrow.clockwise")
            }
            Button(role: .destructive) {
                actions.onRewind(message)
            } label: {
                Label("Вернуться сюда", systemImage: "arrow.uturn.backward")
            }
        }
    }
}

/// "‹ 2 / 3 ›" — switches between versions of an edited or resent message.
struct VersionSwitcher: View {
    let index: Int
    let count: Int
    let enabled: Bool
    let onSelect: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button {
                onSelect(index - 1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 26, height: 28)
                    .contentShape(Rectangle())
            }
            .disabled(!enabled || index <= 0)
            Text("\(index + 1) / \(count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Button {
                onSelect(index + 1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 26, height: 28)
                    .contentShape(Rectangle())
            }
            .disabled(!enabled || index >= count - 1)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Версия \(index + 1) из \(count)")
    }
}

struct AttachmentStrip: View {
    let attachments: [Attachment]
    var legacyNames: [String] = []
    let root: URL?
    let onOpen: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                ForEach(attachments) { a in
                    Button {
                        onOpen(a.path)
                    } label: {
                        if a.isImage, let root {
                            AttachmentImage(url: root.appendingPathComponent(a.path))
                                .frame(width: 92, height: 92)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.floating))
                                .overlay(RoundedRectangle(cornerRadius: Radius.floating).stroke(Color.hairline, lineWidth: 1))
                        } else {
                            FileChip(name: a.name, detail: Fmt.bytes(a.size))
                        }
                    }
                    .buttonStyle(PressableStyle())
                }
                ForEach(legacyNames, id: \.self) { name in
                    FileChip(name: name, detail: nil)
                }
            }
        }
        .defaultScrollAnchor(.trailing)
    }
}

struct FileChip: View {
    let name: String
    let detail: String?

    var body: some View {
        let icon = FileIcons.icon(for: name, isDir: false)
        HStack(spacing: 8) {
            Image(systemName: icon.symbol)
                .font(.system(size: 15))
                .foregroundStyle(icon.color)
                .frame(width: 30, height: 30)
                .background(Color.subtleFill, in: RoundedRectangle(cornerRadius: Radius.card))
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let detail {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: 220, alignment: .leading)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.floating))
        .overlay(RoundedRectangle(cornerRadius: Radius.floating).stroke(Color.hairline, lineWidth: 1))
    }
}

struct AttachmentImage: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.subtleFill
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            }
        }
        .task(id: url) {
            let target = url
            image = await Task.detached(priority: .utility) { () -> UIImage? in
                guard let data = try? Data(contentsOf: target), let full = UIImage(data: data) else { return nil }
                return full.preparingThumbnail(of: CGSize(width: 240, height: 240)) ?? full
            }.value
        }
    }
}

// MARK: - Assistant

/// Pieces of an assistant turn, in display order.
private enum Segment: Identifiable {
    case text(String, String)
    case reasoning(String, String, live: Bool, seconds: Double?)
    case tools(String, [GroupItem])
    case note(String, String)
    case error(String, String)

    var id: String {
        switch self {
        case .text(let id, _), .reasoning(let id, _, _, _), .tools(let id, _), .note(let id, _), .error(let id, _): return id
        }
    }
}

enum GroupItem: Identifiable {
    case tool(ToolCallInfo)
    case thought(String, String)

    var id: String {
        switch self {
        case .tool(let t): return t.callID
        case .thought(let id, _): return id
        }
    }
}

struct AssistantTurnView: View {
    let turn: ChatTurn
    let actions: TurnActions
    let fontSize: CGFloat
    @Environment(\.ui) private var ui

    private var segments: [Segment] {
        var out: [Segment] = []
        var run: [(ChatPart, ChatMessage)] = []

        func flush() {
            guard !run.isEmpty else { return }
            let hasTool = run.contains { if case .tool = $0.0.kind { return true } else { return false } }
            if hasTool {
                let items: [GroupItem] = run.compactMap { part, _ in
                    switch part.kind {
                    case .tool(let t): return .tool(t)
                    case .reasoning(let r):
                        let trimmed = r.trimmingCharacters(in: .whitespacesAndNewlines)
                        return trimmed.isEmpty ? nil : .thought(part.id, trimmed)
                    default: return nil
                    }
                }
                out.append(.tools(run[0].0.id, items))
            } else {
                for (part, message) in run {
                    if case .reasoning(let r) = part.kind, !r.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        let live = message.streaming && part.id == message.parts.last?.id
                        out.append(.reasoning(part.id, r, live: live, seconds: message.thinkingSeconds))
                    }
                }
            }
            run = []
        }

        for message in turn.replies {
            for part in message.parts {
                switch part.kind {
                case .tool, .reasoning:
                    run.append((part, message))
                case .text(let t):
                    if t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
                    flush()
                    out.append(.text(part.id, t))
                case .file(let name):
                    flush()
                    out.append(.note(part.id, name))
                case .attachment(let a):
                    flush()
                    out.append(.note(part.id, a.name))
                case .compaction:
                    break
                }
            }
            if let error = message.error {
                flush()
                out.append(.error(message.id + "-error", error))
            }
        }
        flush()
        return out
    }

    var body: some View {
        let segments = self.segments
        let streaming = turn.streaming
        VStack(alignment: .leading, spacing: ui.density.blockSpacing + 2) {
            ForEach(segments) { segment in
                view(segment, live: streaming && segment.id == segments.last?.id)
            }

            if streaming && !hasActivity(segments) {
                TypingIndicator()
                    .padding(.vertical, 4)
            }

            if !streaming {
                let changes = turn.changes
                if !changes.isEmpty, let user = turn.user {
                    ChangesCard(
                        changes: changes,
                        canRevert: actions.canEdit && !actions.isRunning,
                        onRevert: { actions.onRevert(user) },
                        onOpen: actions.onOpenPath,
                        onShowAll: { actions.onShowChanges(changes) }
                    )
                }
                footer
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func hasActivity(_ segments: [Segment]) -> Bool {
        guard let last = segments.last else { return false }
        switch last {
        case .tools(_, let items):
            return items.contains {
                if case .tool(let t) = $0 { return t.status == .running || t.status == .pending }
                return false
            }
        case .reasoning, .text: return true
        default: return false
        }
    }

    @ViewBuilder
    private var footer: some View {
        let text = turn.replyText
        if !turn.replies.isEmpty && !text.isEmpty || (actions.canEdit && turn.user != nil && !turn.replies.isEmpty) {
            HStack(spacing: 20) {
                if !text.isEmpty {
                    CopyButton(text: text)
                }
                if actions.canEdit, let user = turn.user, !actions.isRunning {
                    Button {
                        Haptics.tap()
                        actions.onRetry(user)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Повторить ответ")
                }
                if !text.isEmpty {
                    ShareLink(item: text) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .buttonStyle(.plain)
                }
            }
            .font(.system(size: 14))
            .foregroundStyle(.secondary)
            .padding(.top, 2)
        }
    }

    @ViewBuilder
    private func view(_ segment: Segment, live: Bool) -> some View {
        switch segment {
        case .text(_, let text):
            MarkdownView(text: text, codeFontSize: fontSize)
        case .reasoning(_, let text, let isLive, let seconds):
            if ui.showReasoning {
                ReasoningView(text: text, live: isLive, seconds: seconds)
            }
        case .tools(_, let items):
            if items.count == 1, case .tool(let tool) = items[0] {
                ToolCallCard(tool: tool, fontSize: fontSize)
            } else {
                ToolGroupView(items: items, live: live, fontSize: fontSize)
            }
        case .note(_, let name):
            Label(name, systemImage: "paperclip")
                .font(.footnote)
                .foregroundStyle(.secondary)
        case .error(_, let error):
            let stopped = error == "Остановлено"
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: stopped ? "stop.circle" : "exclamationmark.circle")
                Text(error)
                    .textSelection(.enabled)
            }
            .font(.footnote)
            .foregroundStyle(stopped ? Color.secondary : Color.statusDanger)
        }
    }
}

// MARK: - Thinking

struct ReasoningView: View {
    let text: String
    let live: Bool
    var seconds: Double?
    @State private var expanded = false

    private var label: String {
        if live { return "Думает…" }
        if let seconds {
            let s = max(1, Int(seconds.rounded()))
            return s < 60 ? "Размышлял \(s) с" : "Размышлял \(s / 60) мин \(s % 60) с"
        }
        return "Ход мыслей"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
                Haptics.selection()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "clock")
                        .symbolEffect(.pulse, isActive: live)
                    Text(label)
                        .modifier(Shimmer(active: live))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded || live {
                Text(text.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(expanded ? nil : 3)
                    .textSelection(.enabled)
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) {
                        Rectangle().fill(Color.hairline).frame(width: 2)
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

/// Soft moving highlight over text while something is in progress.
struct Shimmer: ViewModifier {
    let active: Bool
    @State private var phase: CGFloat = -1

    func body(content: Content) -> some View {
        if active {
            content
                .overlay {
                    GeometryReader { geo in
                        LinearGradient(colors: [.clear, Color.primary.opacity(0.55), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: geo.size.width * 0.6)
                            .offset(x: phase * geo.size.width * 1.3)
                    }
                    .mask(content)
                    .allowsHitTesting(false)
                }
                .onAppear {
                    phase = -1
                    withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { phase = 1 }
                }
        } else {
            content
        }
    }
}

// MARK: - Grouped actions

enum ActionSummary {
    static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let n10 = n % 10, n100 = n % 100
        if n10 == 1 && n100 != 11 { return one }
        if (2...4).contains(n10) && !(12...14).contains(n100) { return few }
        return many
    }

    private static func fileName(_ tool: ToolCallInfo) -> String {
        let path = tool.arg("filePath") ?? tool.arg("path") ?? tool.arg("destination") ?? ""
        return (path as NSString).lastPathComponent
    }

    /// "Прочитал 3 файла, изменил ChatView.swift, выполнил 2 команды".
    static func text(_ tools: [ToolCallInfo]) -> String {
        var reads: [String] = [], searches = 0, created: [String] = [], edited: [String] = []
        var deleted: [String] = [], moved = 0, commands = 0, pages = 0, agents = 0, mcp = 0, other = 0
        for t in tools where t.status != .error {
            switch t.name.lowercased() {
            case "read": reads.append(fileName(t))
            case "list", "ls", "glob", "grep": searches += 1
            case "write":
                let name = fileName(t)
                if t.changes?.first?.isCreation == true { if !created.contains(name) { created.append(name) } }
                else if !edited.contains(name) { edited.append(name) }
            case "edit", "multiedit", "patch":
                let name = fileName(t)
                if !edited.contains(name) && !created.contains(name) { edited.append(name) }
            case "delete": deleted.append(fileName(t))
            case "move": moved += 1
            case "bash", "shell": commands += 1
            case "webfetch", "fetch": pages += 1
            case "task": agents += 1
            default: if t.name.hasPrefix("mcp__") { mcp += 1 } else { other += 1 }
            }
        }
        func files(_ verb: String, _ names: [String]) -> String? {
            guard !names.isEmpty else { return nil }
            if names.count == 1 { return "\(verb) \(names[0])" }
            return "\(verb) \(names.count) \(plural(names.count, "файл", "файла", "файлов"))"
        }
        var parts: [String] = []
        if let s = files("прочитал", reads) { parts.append(s) }
        if searches > 0 { parts.append("\(searches) \(plural(searches, "поиск", "поиска", "поисков"))") }
        if let s = files("создал", created) { parts.append(s) }
        if let s = files("изменил", edited) { parts.append(s) }
        if let s = files("удалил", deleted) { parts.append(s) }
        if moved > 0 { parts.append("переместил \(moved) \(plural(moved, "файл", "файла", "файлов"))") }
        if commands > 0 { parts.append("выполнено \(commands) \(plural(commands, "команда", "команды", "команд"))") }
        if pages > 0 { parts.append("открыл \(pages) \(plural(pages, "страницу", "страницы", "страниц"))") }
        if agents > 0 { parts.append("\(agents) \(plural(agents, "агент", "агента", "агентов"))") }
        if mcp > 0 { parts.append("\(mcp) MCP-\(plural(mcp, "вызов", "вызова", "вызовов"))") }
        if other > 0 { parts.append("\(other) \(plural(other, "действие", "действия", "действий"))") }
        let failed = tools.filter { $0.status == .error }.count
        if failed > 0 { parts.append("\(failed) с ошибкой") }
        guard var result = parts.first.map({ _ in parts.joined(separator: ", ") }) else { return "Действия" }
        result = result.prefix(1).uppercased() + result.dropFirst()
        return result
    }

    /// What the agent is doing right now, for the live header.
    static func activity(_ tool: ToolCallInfo) -> String {
        let target = tool.name == "task" ? (tool.arg("description") ?? "") : (tool.subtitle.map { ($0 as NSString).lastPathComponent } ?? "")
        let verb: String
        switch tool.name.lowercased() {
        case "read": verb = "Читает"
        case "list", "ls": verb = "Смотрит"
        case "glob", "grep": verb = "Ищет"
        case "write": verb = "Пишет"
        case "edit", "multiedit", "patch": verb = "Правит"
        case "delete": verb = "Удаляет"
        case "move": verb = "Перемещает"
        case "bash", "shell": verb = "Выполняет"
        case "webfetch", "fetch": verb = "Открывает"
        case "task": verb = "Агент:"
        default: verb = tool.name.hasPrefix("mcp__") ? "MCP:" : "Работает"
        }
        return target.isEmpty ? verb + "…" : "\(verb) \(target)"
    }

    static func stats(_ changes: [FileChange]) -> (added: Int, removed: Int) {
        changes.reduce((0, 0)) { ($0.0 + $1.added, $0.1 + $1.removed) }
    }

    /// "0,4 с", "12 с", "2 мин 5 с".
    static func duration(_ seconds: TimeInterval) -> String {
        if seconds < 1 { return String(format: "%.1f с", seconds).replacingOccurrences(of: ".", with: ",") }
        let s = Int(seconds.rounded())
        if s < 60 { return "\(s) с" }
        return s % 60 == 0 ? "\(s / 60) мин" : "\(s / 60) мин \(s % 60) с"
    }

    /// Exit code from a shell tool's output ("[код выхода 1 · /path]" or opencode's metadata line).
    static func exitCode(_ tool: ToolCallInfo) -> Int? {
        guard ["bash", "shell"].contains(tool.name.lowercased()), let output = tool.output else { return nil }
        guard let range = output.range(of: "[код выхода ", options: .backwards) else { return nil }
        let digits = output[range.upperBound...].prefix { $0.isNumber || $0 == "-" }
        return Int(digits)
    }
}

/// One compact line of the live feed: "✓ Чтение ChatView.swift 0,3 с".
struct ToolStepLine: View {
    let tool: ToolCallInfo

    var body: some View {
        let style = ToolStyle.of(tool.name)
        HStack(spacing: 6) {
            Group {
                switch tool.status {
                case .pending, .running:
                    BrailleSpinner(size: 12)
                case .completed:
                    Image(systemName: style.icon)
                case .error:
                    Image(systemName: "exclamationmark.circle")
                }
            }
            .font(.system(size: 10, weight: .medium))
            .frame(width: 14)
            Text(tool.status == .running || tool.status == .pending ? ActionSummary.activity(tool) : style.label)
                .font(.caption.weight(.medium))
                .lineLimit(1)
            if tool.status != .running && tool.status != .pending, let subtitle = tool.subtitle {
                Text((subtitle as NSString).lastPathComponent)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4)
            if let d = tool.duration {
                Text(ActionSummary.duration(d))
                    .font(.caption2.monospacedDigit())
            }
        }
        .foregroundStyle(tool.status == .error ? Color.statusDanger : Color.secondary)
    }
}

struct DiffStats: View {
    let added: Int
    let removed: Int
    var muted = false

    var body: some View {
        HStack(spacing: 4) {
            if added > 0 || removed == 0 { Text("+\(added)").foregroundStyle(muted ? Color.secondary : Color.statusLive) }
            if removed > 0 { Text("−\(removed)").foregroundStyle(muted ? Color.secondary : Color.statusDanger) }
        }
        .font(.caption.monospacedDigit().weight(.semibold))
        .strikethrough(muted)
    }
}

/// Several consecutive actions folded into one line: "Изменил ChatView.swift, выполнено 2 команды +361 −171 ›".
struct ToolGroupView: View {
    let items: [GroupItem]
    let live: Bool
    var fontSize: CGFloat = 13
    @State private var expandedChoice: Bool?
    @Environment(\.ui) private var ui

    /// Starts as chosen in Settings → Interface, then follows the user's taps.
    private var expanded: Bool { expandedChoice ?? (ui.steps == .expanded) }

    private var tools: [ToolCallInfo] {
        items.compactMap { if case .tool(let t) = $0 { return t } else { return nil } }
    }

    var body: some View {
        let tools = self.tools
        let running = tools.last { $0.status == .running || $0.status == .pending }
        let changes = tools.flatMap { ($0.changes ?? []) + ($0.subCalls ?? []).flatMap { $0.changes ?? [] } }
        let stats = ActionSummary.stats(changes)
        let allReverted = !changes.isEmpty && changes.allSatisfy { $0.reverted == true }
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.snappy(duration: 0.28)) { expandedChoice = !expanded }
                Haptics.selection()
            } label: {
                HStack(spacing: 7) {
                    if running != nil || live && thinkingNow {
                        BrailleSpinner(size: 12).frame(width: 16)
                    }
                    Text(headerText(running: running))
                        .font(.footnote.weight(.medium))
                        .lineLimit(1)
                        .modifier(Shimmer(active: running != nil))
                    if !changes.isEmpty {
                        DiffStats(added: stats.added, removed: stats.removed, muted: allReverted)
                            .layoutPriority(1)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Spacer(minLength: 0)
                    if running == nil {
                        Text("\(tools.count)")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.subtleFill, in: RoundedRectangle(cornerRadius: Radius.control))
                    }
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !expanded && live && ui.steps != .collapsed {
                // Live feed: the latest steps, so it's clear what the agent is doing.
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(tools.suffix(3).enumerated()), id: \.element.callID) { _, tool in
                        ToolStepLine(tool: tool)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    Rectangle().fill(Color.hairline).frame(width: 2)
                }
                .animation(.snappy, value: tools.map(\.callID))
                .transition(.opacity)
            }

            if expanded {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(items) { item in
                        switch item {
                        case .tool(let tool):
                            ToolCallCard(tool: tool, fontSize: fontSize)
                        case .thought(_, let text):
                            Text(text)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(6)
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    Rectangle().fill(Color.hairline).frame(width: 2)
                }
                .transition(.opacity)
            }
        }
    }

    private var thinkingNow: Bool {
        if case .thought = items.last { return true }
        return false
    }

    private func headerText(running: ToolCallInfo?) -> String {
        if let running { return ActionSummary.activity(running) }
        if live && thinkingNow { return "Думает…" }
        return ActionSummary.text(tools)
    }
}

/// One tool call as a quiet line ("Чтение main.swift ›"); tap to see the details.
struct ToolCallCard: View {
    let tool: ToolCallInfo
    var fontSize: CGFloat = 13
    @State private var expanded = false

    private var style: ToolStyle { ToolStyle.of(tool.name) }
    private var isMCP: Bool { tool.name.hasPrefix("mcp__") }

    private var subtitle: String? {
        if isMCP { return tool.title ?? tool.name.components(separatedBy: "__").last }
        if tool.name == "task" { return tool.arg("description") }
        return tool.subtitle
    }

    private var diffLines: [DiffLine]? {
        if let change = tool.changes?.first, tool.changes?.count == 1, change.before != nil || change.after != nil {
            return DiffLine.compute(old: change.before ?? "", new: change.after ?? "")
        }
        let name = tool.name.lowercased()
        if name == "edit", let old = tool.arg("oldString"), let new = tool.arg("newString") {
            return DiffLine.compute(old: old, new: new)
        }
        if name == "write", let content = tool.arg("content") {
            return content.components(separatedBy: "\n").map { DiffLine(kind: .added, text: $0) }
        }
        return nil
    }

    var body: some View {
        let reverted = tool.changes?.isEmpty == false && tool.changes!.allSatisfy { $0.reverted == true }
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.snappy(duration: 0.28)) { expanded.toggle() }
                Haptics.selection()
            } label: {
                HStack(spacing: 7) {
                    statusIcon
                        .frame(width: 16)
                    Text(style.label)
                        .font(.footnote.weight(.medium))
                        .layoutPriority(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(.footnote.monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if let changes = tool.changes, !changes.isEmpty, tool.status == .completed {
                        let s = ActionSummary.stats(changes)
                        DiffStats(added: s.added, removed: s.removed, muted: reverted)
                            .layoutPriority(1)
                    } else if tool.changes == nil, let diff = diffLines, tool.status == .completed {
                        let s = DiffLine.stats(diff)
                        DiffStats(added: s.added, removed: s.removed)
                            .layoutPriority(1)
                    }
                    if let code = ActionSummary.exitCode(tool), code != 0 {
                        Text("код \(code)")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .overlay(RoundedRectangle(cornerRadius: Radius.control).stroke(Color.hairline, lineWidth: 1))
                            .layoutPriority(1)
                    }
                    if let subs = tool.subCalls, !subs.isEmpty {
                        Text("\(subs.count)")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.subtleFill, in: RoundedRectangle(cornerRadius: Radius.control))
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Spacer(minLength: 0)
                    if let d = tool.duration, d >= 1 {
                        Text(ActionSummary.duration(d))
                            .font(.caption2.monospacedDigit())
                            .layoutPriority(1)
                    }
                }
                .foregroundStyle(tool.status == .error ? Color.statusDanger : Color.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !expanded, tool.name == "task", tool.status == .running, let subs = tool.subCalls, !subs.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(subs.suffix(3), id: \.callID) { sub in
                        ToolStepLine(tool: sub)
                    }
                }
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    Rectangle().fill(Color.hairline).frame(width: 2)
                }
                .animation(.snappy, value: subs.map(\.callID))
            }

            if expanded {
                detail
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.subtleFill.opacity(0.7), in: RoundedRectangle(cornerRadius: Radius.surface))
                    .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch tool.status {
        case .pending, .running:
            BrailleSpinner(size: 12)
        case .completed:
            Image(systemName: isMCP ? "puzzlepiece.extension" : style.icon)
                .font(.system(size: 12, weight: .medium))
        case .error:
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 12, weight: .medium))
        }
    }

    @ViewBuilder
    private var detail: some View {
        let name = tool.name.lowercased()
        let small = max(10, fontSize - 1)
        VStack(alignment: .leading, spacing: 8) {
            if tool.status == .error, let err = tool.errorText ?? tool.output {
                Text(err)
                    .font(.footnote)
                    .foregroundStyle(Color.statusDanger)
                    .textSelection(.enabled)
            }
            if name == "task" {
                if let subs = tool.subCalls, !subs.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(subs, id: \.callID) { sub in
                            ToolCallCard(tool: sub, fontSize: fontSize)
                        }
                    }
                }
                if let out = tool.output, tool.status == .completed {
                    Divider()
                    MarkdownView(text: out, codeFontSize: small)
                }
            } else if let diff = diffLines {
                DiffView(lines: diff, fontSize: small)
            } else if name == "bash" || name == "shell" {
                if let cmd = tool.arg("command") {
                    Text("$ " + cmd)
                        .font(.system(size: small, design: .monospaced).weight(.semibold))
                        .textSelection(.enabled)
                }
                if let out = tool.output, tool.status != .error {
                    MonoBox(text: out, fontSize: small)
                }
            } else if name == "todowrite" || name == "todoread" {
                TodoListView(input: tool.inputJSON, output: tool.output)
            } else if let out = tool.output, tool.status != .error {
                MonoBox(text: out, fontSize: small)
            } else if tool.status != .error {
                MonoBox(text: tool.inputJSON?.prettyString ?? tool.input, fontSize: small)
            }
        }
    }
}

// MARK: - Changes card

struct ChangesCard: View {
    let changes: [FileChange]
    let canRevert: Bool
    let onRevert: () -> Void
    let onOpen: (String) -> Void
    let onShowAll: () -> Void
    @State private var confirm = false
    @State private var showAllRows = false

    private struct FileRow: Identifiable {
        var id: String { path }
        var path: String
        var added: Int
        var removed: Int
        var created: Bool
        var deleted: Bool
        var reverted: Bool
    }

    private var rows: [FileRow] {
        var order: [String] = []
        var map: [String: FileRow] = [:]
        for c in changes {
            if var row = map[c.path] {
                row.added += c.added
                row.removed += c.removed
                row.deleted = c.isDeletion
                row.reverted = row.reverted && c.reverted == true
                map[c.path] = row
            } else {
                order.append(c.path)
                map[c.path] = FileRow(path: c.path, added: c.added, removed: c.removed,
                                      created: c.isCreation, deleted: c.isDeletion, reverted: c.reverted == true)
            }
        }
        return order.compactMap { map[$0] }
    }

    var body: some View {
        let rows = self.rows
        let allReverted = rows.allSatisfy(\.reverted)
        let visible = showAllRows ? rows : Array(rows.prefix(5))
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(allReverted
                     ? "Изменения отменены"
                     : "Изменено \(rows.count) \(ActionSummary.plural(rows.count, "файл", "файла", "файлов"))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(allReverted ? Color.secondary : Color.primary)
                Spacer()
                if canRevert && !allReverted {
                    Button {
                        confirm = true
                    } label: {
                        HStack(spacing: 4) {
                            Text("Отменить")
                            Image(systemName: "arrow.uturn.backward")
                        }
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider().overlay(Color.hairline)

            ForEach(visible) { row in
                Button {
                    if !row.deleted || row.reverted { onOpen(row.path) }
                } label: {
                    HStack(spacing: 10) {
                        let icon = FileIcons.icon(for: row.path, isDir: false)
                        Image(systemName: row.deleted ? "trash" : icon.symbol)
                            .font(.system(size: 13))
                            .foregroundStyle(row.deleted ? Color.statusDanger : icon.color)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text((row.path as NSString).lastPathComponent)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.primary)
                                .strikethrough(row.reverted)
                            let dir = (row.path as NSString).deletingLastPathComponent
                            if !dir.isEmpty {
                                Text(dir)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.head)
                            }
                        }
                        Spacer(minLength: 8)
                        if row.created && !row.reverted {
                            Text("новый")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Color.statusLive)
                        }
                        DiffStats(added: row.added, removed: row.removed, muted: row.reverted)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if rows.count > 5 && !showAllRows {
                Button {
                    withAnimation(.snappy) { showAllRows = true }
                } label: {
                    Text("Ещё \(rows.count - 5)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
            }

            Divider().overlay(Color.hairline)

            Button(action: onShowAll) {
                HStack {
                    Text("Посмотреть изменения")
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 11, weight: .semibold))
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.floating))
        .overlay(RoundedRectangle(cornerRadius: Radius.floating).stroke(Color.hairline, lineWidth: 1))
        .confirmationDialog("Отменить изменения этого ответа?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Отменить изменения", role: .destructive) {
                onRevert()
                Haptics.success()
            }
        } message: {
            Text("Файлы вернутся к состоянию до этого ответа. Созданные файлы будут удалены, удалённые — восстановлены.")
        }
    }
}

// MARK: - Other rows

struct CompactionDivider: View {
    let summary: String
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Rectangle().fill(Color.hairline).frame(height: 1)
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                        Text("Контекст сжат")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8, weight: .bold))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    Rectangle().fill(Color.hairline).frame(height: 1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded {
                MarkdownView(text: summary, codeFontSize: 12)
                    .font(.footnote)
                    .padding(12)
                    .background(Color.subtleFill.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.surface))
                    .transition(.opacity)
            }
        }
    }
}

/// A command the user ran with "!" or from the terminal panel.
struct ShellCommandView: View {
    let tool: ToolCallInfo
    var fontSize: CGFloat = 13
    @State private var expanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    if tool.status == .running || tool.status == .pending {
                        BrailleSpinner(size: 12)
                    } else {
                        Image(systemName: "terminal")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(tool.status == .error ? Color.statusDanger : Color.secondary)
                    }
                    Text("$ " + (tool.arg("command") ?? ""))
                        .font(.system(size: fontSize, design: .monospaced).weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(expanded ? nil : 1)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .padding(12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded, let out = tool.output, !out.isEmpty {
                Divider().overlay(Color.hairline)
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(out.count > 8000 ? "…" + String(out.suffix(8000)) : out)
                        .font(.system(size: max(10, fontSize - 1), design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(12)
                }
                .frame(maxHeight: 320)
            }
        }
        .background(Color.codeBackground, in: RoundedRectangle(cornerRadius: Radius.floating))
        .overlay(RoundedRectangle(cornerRadius: Radius.floating).stroke(Color.hairline, lineWidth: 1))
    }
}

struct TodoListView: View {
    let todos: [AgentTodo]

    init(todos: [AgentTodo]) {
        self.todos = todos
    }

    /// The list from a tool card: the input of `todowrite`, or the output of `todoread`.
    init(input: JSONValue?, output: String? = nil) {
        var list = AgentTodo.list(from: input)
        if list.isEmpty, let output { list = AgentTodo.list(from: JSONValue.parse(output)) }
        self.todos = list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(todos.enumerated()), id: \.offset) { _, todo in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: Self.icon(todo.status))
                        .foregroundStyle(todo.status == .inProgress ? Color.primary : Color.secondary)
                    Text(todo.content)
                        .font(.subheadline)
                        .fontWeight(todo.status == .inProgress ? .semibold : .regular)
                        .strikethrough(todo.status == .completed || todo.status == .cancelled)
                        .foregroundStyle(todo.isOpen ? Color.primary : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if todos.isEmpty {
                Text("Список задач пуст").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    static func icon(_ status: AgentTodo.Status) -> String {
        switch status {
        case .completed: return "checkmark.circle.fill"
        case .inProgress: return "circle.dotted.circle"
        case .cancelled: return "xmark.circle"
        case .pending: return "circle"
        }
    }
}
