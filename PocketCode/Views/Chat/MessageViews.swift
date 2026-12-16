import SwiftUI
import UIKit

struct MessageRow: View {
    let message: ChatMessage
    var showHeader: Bool = true
    var fontSize: CGFloat = 13

    var body: some View {
        if message.role == .user {
            UserBubble(text: message.plainText)
        } else {
            AssistantBlock(message: message, showHeader: showHeader, fontSize: fontSize)
        }
    }
}

struct UserBubble: View {
    let text: String
    @Environment(\.accent) private var accent

    var body: some View {
        HStack {
            Spacer(minLength: 48)
            Text(text)
                .font(.body)
                .foregroundStyle(.white)
                .textSelection(.enabled)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    LinearGradient(colors: [accent.opacity(0.9), accent], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )
                .contextMenu {
                    Button {
                        UIPasteboard.general.string = text
                    } label: {
                        Label("Копировать", systemImage: "doc.on.doc")
                    }
                }
        }
        .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
    }
}

struct AssistantBlock: View {
    let message: ChatMessage
    let showHeader: Bool
    let fontSize: CGFloat
    @Environment(\.accent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showHeader {
                HStack(spacing: 7) {
                    Image(systemName: "sparkle")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(accent.gradient, in: Circle())
                    Text(message.model.map { $0.split(separator: "/").last.map(String.init) ?? $0 } ?? "Ассистент")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }

            ForEach(message.parts) { part in
                partView(part)
            }

            if message.streaming && !hasVisibleText {
                TypingIndicator()
            }

            if let error = message.error {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: error == "Остановлено" ? "stop.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(error == "Остановлено" ? Color.secondary : Color.red)
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(error == "Остановлено" ? Color.secondary : Color.red)
                        .textSelection(.enabled)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background((error == "Остановлено" ? Color.secondary : Color.red).opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if !message.streaming && !message.plainText.isEmpty {
                HStack(spacing: 16) {
                    CopyButton(text: message.plainText)
                    ShareLink(item: message.plainText) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .buttonStyle(.plain)
                }
                .font(.footnote)
                .foregroundStyle(.tertiary)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var hasVisibleText: Bool {
        message.parts.contains { part in
            switch part.kind {
            case .text(let t): return !t.isEmpty
            case .tool(let t): return t.status == .running || t.status == .pending
            default: return false
            }
        }
    }

    @ViewBuilder
    private func partView(_ part: ChatPart) -> some View {
        switch part.kind {
        case .text(let text):
            if !text.isEmpty {
                MarkdownView(text: text, codeFontSize: fontSize)
            }
        case .reasoning(let text):
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ReasoningView(text: text, live: message.streaming && part.id == message.parts.last?.id)
            }
        case .tool(let tool):
            ToolCallCard(tool: tool, fontSize: fontSize)
        case .file(let name):
            ChipLabel(icon: "paperclip", text: name, tint: .secondary)
        }
    }
}

struct ReasoningView: View {
    let text: String
    let live: Bool
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
                Haptics.selection()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "brain")
                        .symbolEffect(.pulse, isActive: live)
                    Text(live ? "Размышляет…" : "Размышления")
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)

            if expanded {
                Text(text.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.footnote)
                    .italic()
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) {
                        Rectangle().fill(Color.secondary.opacity(0.3)).frame(width: 2)
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

struct ToolCallCard: View {
    let tool: ToolCallInfo
    var fontSize: CGFloat = 13
    @State private var expanded = false

    private var style: ToolStyle { ToolStyle.of(tool.name) }

    private var diffLines: [DiffLine]? {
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
        let diff = diffLines
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.snappy(duration: 0.28)) { expanded.toggle() }
                Haptics.selection()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: style.icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(style.color.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                    VStack(alignment: .leading, spacing: 1) {
                        Text(style.label)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        if let subtitle = tool.subtitle {
                            Text(subtitle)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    Spacer(minLength: 4)

                    if let diff, tool.status == .completed {
                        let s = DiffLine.stats(diff)
                        HStack(spacing: 4) {
                            if s.added > 0 { Text("+\(s.added)").foregroundStyle(.green) }
                            if s.removed > 0 { Text("−\(s.removed)").foregroundStyle(.red) }
                        }
                        .font(.caption.monospacedDigit().weight(.semibold))
                    }

                    statusView

                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .padding(10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                Divider().padding(.horizontal, 10)
                detail(diff: diff)
                    .padding(10)
                    .transition(.opacity)
            }
        }
        .background(Color.softFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(tool.status == .error ? Color.red.opacity(0.35) : Color.primary.opacity(0.05), lineWidth: 0.5)
        )
    }

    @ViewBuilder
    private var statusView: some View {
        switch tool.status {
        case .pending, .running:
            ProgressView().controlSize(.small)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .transition(.scale.combined(with: .opacity))
        case .error:
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.red)
        }
    }

    @ViewBuilder
    private func detail(diff: [DiffLine]?) -> some View {
        let name = tool.name.lowercased()
        VStack(alignment: .leading, spacing: 8) {
            if tool.status == .error, let err = tool.errorText ?? tool.output {
                Text(err)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
            if let diff {
                DiffView(lines: diff, fontSize: max(10, fontSize - 1))
            } else if name == "bash" || name == "shell" {
                if let cmd = tool.arg("command") {
                    Text("$ " + cmd)
                        .font(.system(size: fontSize - 1, design: .monospaced).weight(.semibold))
                        .textSelection(.enabled)
                }
                if let out = tool.output, tool.status != .error {
                    MonoBox(text: out, fontSize: max(10, fontSize - 1))
                }
            } else if name == "todowrite" || name == "todoread" {
                TodoListView(input: tool.inputJSON)
            } else if let out = tool.output, tool.status != .error {
                MonoBox(text: out, fontSize: max(10, fontSize - 1))
            } else if tool.status != .error {
                MonoBox(text: tool.inputJSON?.prettyString ?? tool.input, fontSize: max(10, fontSize - 1))
            }
        }
    }
}

struct TodoListView: View {
    let input: JSONValue?

    var body: some View {
        let todos = input?["todos"]?.array ?? []
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(todos.enumerated()), id: \.offset) { _, todo in
                let status = todo["status"]?.string ?? "pending"
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: icon(status))
                        .foregroundStyle(status == "completed" ? Color.green : (status == "in_progress" ? Color.orange : Color.secondary))
                    Text(todo["content"]?.string ?? "")
                        .font(.subheadline)
                        .strikethrough(status == "completed")
                        .foregroundStyle(status == "completed" ? Color.secondary : Color.primary)
                }
            }
            if todos.isEmpty {
                Text("Список задач пуст").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func icon(_ status: String) -> String {
        switch status {
        case "completed": return "checkmark.circle.fill"
        case "in_progress": return "circle.dotted.circle"
        case "cancelled": return "xmark.circle"
        default: return "circle"
        }
    }
}
