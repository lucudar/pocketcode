import SwiftUI
import UIKit

struct ChatView: View {
    @ObservedObject var controller: ChatController
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.accent) private var accent

    @State private var draft = ""
    @FocusState private var inputFocused: Bool
    @State private var showModelPicker = false
    @State private var showRename = false
    @State private var renameText = ""

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    if controller.messages.isEmpty {
                        ChatEmptyState(isRemote: controller.isRemote) { suggestion in
                            draft = suggestion
                            inputFocused = true
                        }
                    }
                    ForEach(Array(controller.messages.enumerated()), id: \.element.id) { index, message in
                        MessageRow(
                            message: message,
                            showHeader: index == 0 || controller.messages[index - 1].role != .assistant,
                            fontSize: CGFloat(settings.codeFontSize)
                        )
                        .id(message.id)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 8)
                .animation(.snappy(duration: 0.25), value: controller.messages.count)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .onChange(of: controller.messages.count) { _, _ in
                withAnimation(.snappy) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: controller.messages.last) { _, _ in
                if controller.isRunning { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: inputFocused) { _, focused in
                if focused {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                bottomBar
            }
        }
        .background(Color(uiColor: .systemBackground))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text(controller.title)
                        .font(.headline)
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        if controller.isRunning {
                            ProgressView().controlSize(.mini)
                            Text("работает…")
                        } else {
                            Text(controller.contextLabel)
                            if let usage = controller.usageLabel {
                                Text("·")
                                Text(usage)
                            }
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                .frame(maxWidth: 240)
            }
            ToolbarItem(placement: .topBarTrailing) {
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
                        Label("Скопировать диалог", systemImage: "doc.on.doc")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .onAppear { controller.onAppear() }
        .onDisappear { controller.onDisappear() }
        .sheet(isPresented: $showModelPicker) {
            ModelPickerView(groups: controller.modelGroups, selected: controller.model, allowDefault: controller.isRemote) { ref in
                if let ref { controller.setModel(ref) } else { controller.model = nil }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .alert("Переименовать сессию", isPresented: $showRename) {
            TextField("Название", text: $renameText)
            Button("Сохранить") { controller.rename(renameText) }
            Button("Отмена", role: .cancel) {}
        }
        .animation(.snappy, value: controller.permission)
        .animation(.snappy, value: controller.errorBanner)
    }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            if let permission = controller.permission {
                PermissionCard(request: permission) { controller.respondPermission($0) }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let error = controller.errorBanner {
                ErrorBanner(text: error) { controller.errorBanner = nil }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            Composer(
                text: $draft,
                focused: $inputFocused,
                isRunning: controller.isRunning,
                mode: controller.mode,
                modelLabel: controller.modelLabel,
                onMode: { mode in
                    controller.setMode(mode)
                    Haptics.selection()
                },
                onModel: { showModelPicker = true },
                onSend: send,
                onStop: {
                    controller.stop()
                    Haptics.tap()
                }
            )
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .padding(.top, 4)
    }

    private func send() {
        let text = draft
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        draft = ""
        Haptics.tap()
        controller.send(text)
    }
}

// MARK: - Composer

struct Composer: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    let isRunning: Bool
    let mode: AgentMode
    let modelLabel: String
    let onMode: (AgentMode) -> Void
    let onModel: () -> Void
    let onSend: () -> Void
    let onStop: () -> Void

    @Environment(\.accent) private var accent

    private var canSend: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Спросите или поручите задачу…", text: $text, axis: .vertical)
                .lineLimit(1...8)
                .focused(focused)
                .font(.body)
                .padding(.horizontal, 6)
                .padding(.top, 4)

            HStack(spacing: 8) {
                Menu {
                    ForEach(AgentMode.allCases) { m in
                        Button {
                            onMode(m)
                        } label: {
                            Label("\(m.title) — \(m.subtitle)", systemImage: m.icon)
                        }
                    }
                } label: {
                    ChipLabel(icon: mode.icon, text: mode.title, tint: mode == .build ? accent : .blue)
                }

                Button(action: onModel) {
                    ChipLabel(icon: "cpu", text: modelLabel, tint: .secondary)
                        .frame(maxWidth: 190, alignment: .leading)
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)

                Button {
                    if isRunning { onStop() } else { onSend() }
                } label: {
                    Image(systemName: isRunning ? "stop.fill" : "arrow.up")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(
                            Circle().fill(isRunning ? Color.primary.opacity(0.85) : (canSend ? accent : Color.gray.opacity(0.35)))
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
        .glass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

// MARK: - Banners

struct ErrorBanner: View {
    let text: String
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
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
        .glass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct PermissionCard: View {
    let request: PermissionRequest
    let respond: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Запрос разрешения", systemImage: "hand.raised.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)
            Text(request.title)
                .font(.callout)
            if let detail = request.detail {
                Text(detail)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            HStack {
                Button("Отклонить", role: .destructive) { respond("reject") }
                    .buttonStyle(.bordered)
                Spacer()
                Button("Всегда") { respond("always") }
                    .buttonStyle(.bordered)
                Button("Разрешить") { respond("once") }
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.small)
        }
        .padding(14)
        .glass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

// MARK: - Empty state

struct ChatEmptyState: View {
    let isRemote: Bool
    let onPick: (String) -> Void
    @Environment(\.accent) private var accent

    private struct Suggestion: Identifiable {
        let icon: String
        let title: String
        let prompt: String
        var id: String { title }
    }

    private let suggestions: [Suggestion] = [
        Suggestion(icon: "map", title: "Объясни структуру проекта", prompt: "Изучи проект и кратко объясни его структуру и назначение основных файлов."),
        Suggestion(icon: "ladybug", title: "Найди возможные баги", prompt: "Просмотри код и найди возможные ошибки и проблемы. Предложи исправления."),
        Suggestion(icon: "doc.text", title: "Напиши README", prompt: "Напиши понятный README.md для этого проекта: описание, установка, использование."),
        Suggestion(icon: "wand.and.stars", title: "Улучши код", prompt: "Найди места, где код можно упростить или сделать чище, и улучши их."),
    ]

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: isRemote ? "desktopcomputer" : "sparkles")
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 76, height: 76)
                .background(
                    LinearGradient(colors: [accent.opacity(0.7), accent], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                )
                .shadow(color: accent.opacity(0.35), radius: 18, y: 8)

            VStack(spacing: 6) {
                Text("Чем займёмся?")
                    .font(.title2.bold())
                Text(isRemote
                     ? "Агент работает на вашем компьютере через opencode: файлы, терминал, git."
                     : "Агент читает и меняет файлы проекта. В режиме Plan — только анализ.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
            }

            VStack(spacing: 8) {
                ForEach(suggestions) { s in
                    Button {
                        Haptics.tap()
                        onPick(s.prompt)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: s.icon)
                                .foregroundStyle(accent)
                                .frame(width: 22)
                            Text(s.title)
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "arrow.up.left")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .font(.subheadline)
                        .padding(14)
                        .background(Color.softFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            .padding(.top, 6)
        }
        .padding(.top, 36)
        .frame(maxWidth: .infinity)
    }
}
