import SwiftUI
import UIKit

struct MessageRow: View {
    let message: ChatMessage
    var fontSize: CGFloat = 13

    var body: some View {
        if message.role == .user {
            UserBubble(text: message.plainText)
        } else {
            AssistantBlock(message: message, fontSize: fontSize)
        }
    }
}

struct UserBubble: View {
    let text: String

    var body: some View {
        HStack {
            Spacer(minLength: 56)
            Text(text)
                .font(.body)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .padding(.horizontal, 15)
                .padding(.vertical, 10)
                .background(Color.userBubble, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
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

/// Assistant reply: plain text on the page, no bubble, quiet actions underneath.
struct AssistantBlock: View {
    let message: ChatMessage
    let fontSize: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(message.parts) { part in
                partView(part)
            }

            if message.streaming && !hasVisibleText {
                TypingIndicator()
                    .padding(.vertical, 4)
            }

            if let error = message.error {
                let stopped = error == "Остановлено"
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: stopped ? "stop.circle" : "exclamationmark.circle")
                    Text(error)
                        .textSelection(.enabled)
                }
                .font(.footnote)
                .foregroundStyle(stopped ? Color.secondary : Color.red)
            }

            if !message.streaming && !message.plainText.isEmpty {
                HStack(spacing: 20) {
                    CopyButton(text: message.plainText)
                    ShareLink(item: message.plainText) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .buttonStyle(.plain)
                }
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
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
            Label(name, systemImage: "paperclip")
                .font(.footnote)
                .foregroundStyle(.secondary)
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
                    Image(systemName: "lightbulb")
                        .symbolEffect(.pulse, isActive: live)
                    Text(live ? "Размышляет…" : "Ход мыслей")
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                Text(text.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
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

/// A tool call as a single quiet line ("Чтение main.swift ›"); tap to see the details.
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
                    if let subtitle = tool.subtitle {
                        Text(subtitle)
                            .font(.footnote.monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if let diff, tool.status == .completed {
                        let s = DiffLine.stats(diff)
                        HStack(spacing: 3) {
                            if s.added > 0 { Text("+\(s.added)").foregroundStyle(.green) }
                            if s.removed > 0 { Text("−\(s.removed)").foregroundStyle(.red) }
                        }
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .layoutPriority(1)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(tool.status == .error ? Color.red : Color.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                detail(diff: diff)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.subtleFill.opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch tool.status {
        case .pending, .running:
            ProgressView().controlSize(.mini)
        case .completed:
            Image(systemName: style.icon)
                .font(.system(size: 12, weight: .medium))
        case .error:
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 12, weight: .medium))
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
