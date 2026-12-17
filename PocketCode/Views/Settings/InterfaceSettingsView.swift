import SwiftUI

/// Settings → Interface: every knob of how the app looks, with a live preview on top.
struct InterfaceSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @State private var confirmReset = false

    var body: some View {
        NavyForm {
            Section {
                InterfacePreview()
                    .listRowInsets(EdgeInsets())
            } header: {
                Text("Предпросмотр")
            }

            Section {
                Picker("Тема", selection: $settings.appearance) {
                    ForEach(AppearanceChoice.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Фон тёмной темы")
                        .font(.subheadline)
                    HStack(spacing: 8) {
                        ForEach(InterfaceTone.allCases) { tone in
                            ToneSwatch(tone: tone, selected: settings.ui.tone == tone) {
                                settings.ui.tone = tone
                                Haptics.selection()
                            }
                        }
                    }
                }
                .padding(.vertical, 4)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Акцент")
                        .font(.subheadline)
                    HStack(spacing: 8) {
                        ForEach(AccentChoice.pickable) { choice in
                            Button {
                                settings.accent = choice
                                Haptics.selection()
                            } label: {
                                RoundedRectangle(cornerRadius: Radius.control)
                                    .fill(choice.color)
                                    .frame(height: 28)
                                    .overlay {
                                        if settings.accent == choice {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundStyle(choice.on)
                                        }
                                    }
                                    .overlay(
                                        RoundedRectangle(cornerRadius: Radius.control + 2)
                                            .stroke(settings.accent == choice ? Color.ink : Color.clear, lineWidth: 1.5)
                                            .padding(-3)
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(choice.title)
                        }
                    }
                    .padding(.horizontal, 3)
                }
                .padding(.vertical, 4)
            } header: {
                Text("Цвета")
            } footer: {
                Text("Фон меняет всю тёмную палитру: тёмно-синий как в Hermes, нейтральный графит или чистый чёрный для OLED-экранов. Акцент — цвет главных кнопок, переключателей и отметок.")
            }

            Section {
                Picker(selection: $settings.ui.uiScale) {
                    ForEach(TextScale.allCases) { Text($0.title).tag($0) }
                } label: {
                    Label("Размер интерфейса", systemImage: "textformat.size")
                }
                Picker(selection: $settings.ui.chatScale) {
                    ForEach(TextScale.allCases) { Text($0.title).tag($0) }
                } label: {
                    Label("Размер текста в чате", systemImage: "text.bubble")
                }
                Picker(selection: $settings.ui.replyFont) {
                    ForEach(ReplyFont.allCases) { font in
                        Text(font.title).font(.system(.body, design: font.design)).tag(font)
                    }
                } label: {
                    Label("Шрифт ответов", systemImage: "textformat")
                }
                Picker(selection: $settings.ui.lineSpacing) {
                    ForEach(LineSpacing.allCases) { Text($0.title).tag($0) }
                } label: {
                    Label("Межстрочный интервал", systemImage: "line.3.horizontal")
                }
                Toggle(isOn: $settings.ui.condensedTitles) {
                    Label("Узкие заголовки", systemImage: "character")
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Размер кода", systemImage: "chevron.left.forwardslash.chevron.right")
                        Spacer()
                        Text("\(Int(settings.codeFontSize)) pt")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(value: $settings.codeFontSize, in: 10...18, step: 1)
                    Text("func hello() { print(\"PocketCode\") }")
                        .font(.system(size: CGFloat(settings.codeFontSize), design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .padding(.vertical, 4)
            } header: {
                Text("Текст")
            } footer: {
                Text("Размер интерфейса меняет всё приложение, размер текста в чате — только переписку. Узкие заголовки — тонкий сжатый шрифт крупных надписей, как в Hermes.")
            }

            Section {
                Picker(selection: $settings.ui.density) {
                    ForEach(Density.allCases) { Text($0.title).tag($0) }
                } label: {
                    Label("Плотность", systemImage: "rectangle.compress.vertical")
                }
                Picker(selection: $settings.ui.userBubble) {
                    ForEach(UserBubbleStyle.allCases) { Text($0.title).tag($0) }
                } label: {
                    Label("Мои сообщения", systemImage: "person.crop.square")
                }
                Picker(selection: $settings.ui.steps) {
                    ForEach(StepsDisplay.allCases) { Text($0.title).tag($0) }
                } label: {
                    Label("Шаги агента", systemImage: "list.bullet.indent")
                }
                Toggle(isOn: $settings.ui.showReasoning) {
                    Label("Показывать размышления", systemImage: "brain")
                }
                Toggle(isOn: $settings.ui.statusRow) {
                    Label("Строка «агент работает»", systemImage: "ellipsis.rectangle")
                }
            } header: {
                Text("Чат")
            } footer: {
                Text("«Шаги агента»: свёрнуто — только заголовок группы; последние шаги — живая лента из трёх последних действий; все шаги — группы сразу раскрыты.")
            }

            Section("Поле ввода") {
                Toggle(isOn: $settings.ui.spectrumEdge) {
                    Label("Цветная полоса снизу", systemImage: "rectangle.bottomhalf.filled")
                }
                Toggle(isOn: $settings.ui.contextRing) {
                    Label("Индикатор контекста", systemImage: "circle.dashed")
                }
                Toggle(isOn: $settings.ui.suggestions) {
                    Label("Подсказки в новом чате", systemImage: "lightbulb")
                }
            }

            Section("Боковое меню") {
                Toggle(isOn: $settings.ui.groupSidebar) {
                    Label("Группировать чаты по проектам", systemImage: "folder")
                }
                Toggle(isOn: $settings.ui.sidebarCounts) {
                    Label("Число чатов у проекта", systemImage: "number")
                }
                .disabled(!settings.ui.groupSidebar)
            }

            Section("Поведение") {
                Toggle(isOn: $settings.ui.haptics) {
                    Label("Виброотклик", systemImage: "iphone.radiowaves.left.and.right")
                }
                Toggle(isOn: $settings.ui.animations) {
                    Label("Анимации", systemImage: "sparkles")
                }
            }

            Section {
                Button(role: .destructive) {
                    confirmReset = true
                } label: {
                    Label("Сбросить оформление", systemImage: "arrow.counterclockwise")
                }
            }
        }
        .navigationTitle("Интерфейс")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Вернуть оформление по умолчанию?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Сбросить", role: .destructive) {
                settings.ui = InterfacePrefs()
                settings.accent = .blue
                settings.appearance = .system
                settings.codeFontSize = 13
            }
        }
    }
}

private struct ToneSwatch: View {
    let tone: InterfaceTone
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 0) {
                    ForEach(tone.swatch, id: \.self) { hex in
                        Color(uiColor: Color.hex(hex))
                    }
                }
                .frame(height: 30)
                .clipShape(RoundedRectangle(cornerRadius: Radius.control))
                .overlay(RoundedRectangle(cornerRadius: Radius.control).stroke(Color.hairline, lineWidth: 1))
                Text(tone.title)
                    .font(.caption)
                    .foregroundStyle(selected ? Color.ink : Color.inkSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(6)
            .overlay(
                RoundedRectangle(cornerRadius: Radius.card)
                    .stroke(selected ? Color.ink : Color.clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }
}

/// A small chat drawn with the current preferences.
private struct InterfacePreview: View {
    @Environment(\.ui) private var ui
    @Environment(\.accentInk) private var accentInk

    var body: some View {
        VStack(alignment: .leading, spacing: ui.density.turnSpacing * 0.6) {
            HStack {
                Spacer(minLength: 40)
                Text("Сделай кнопку синей")
                    .font(.body)
                    .lineSpacing(3)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .modifier(UserBubbleBackground())
            }
            VStack(alignment: .leading, spacing: ui.density.blockSpacing) {
                if ui.steps != .collapsed {
                    HStack(spacing: 6) {
                        Image(systemName: "pencil.line")
                        Text("Правка · Button.swift")
                        DiffStats(added: 2, removed: 1)
                    }
                    .font(.footnote)
                    .foregroundStyle(Color.inkSecondary)
                } else {
                    Text("2 действия")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Color.inkSecondary)
                }
                MarkdownView(text: "Готово: кнопка теперь использует **акцентный цвет**, а в `Button.swift` поправлен отступ.")
            }
            if ui.statusRow {
                HStack(spacing: 8) {
                    BrailleSpinner(size: 12)
                    Text("Запускаю тесты")
                        .font(.footnote)
                        .foregroundStyle(Color.inkTertiary)
                    Spacer()
                    BrandPixel(size: 5)
                    Text("0:12")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(accentInk)
                }
            }
            HStack {
                Text("Сообщение")
                    .foregroundStyle(Color.inkTertiary)
                Spacer()
                Image(systemName: "arrow.up")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.onMono)
                    .frame(width: 28, height: 28)
                    .background(Color.mono, in: Circle())
            }
            .font(.subheadline)
            .padding(10)
            .background {
                ZStack(alignment: .bottom) {
                    Color.surface
                    if ui.spectrumEdge { SpectrumEdge(focused: true) }
                }
                .clipShape(RoundedRectangle(cornerRadius: Radius.composer))
            }
        }
        .dynamicTypeSize(ui.chatScale.size)
        .padding(14)
        .background(Color.appBackground)
        .allowsHitTesting(false)
    }
}
