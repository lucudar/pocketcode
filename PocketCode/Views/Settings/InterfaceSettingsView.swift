import SwiftUI
import UIKit

/// Settings → Interface: a live preview, theme, dark background and accent first, then the
/// rest of how the app looks, grouped one level deeper (text, chat, side menu).
struct InterfaceSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @State private var confirmReset = false
    @State private var origins = ColorOrigins()

    var body: some View {
        ScrollViewReader { proxy in
        NavyForm {
            Section {
                InterfacePreview()
                    .listRowInsets(EdgeInsets())
            } header: {
                Text("Предпросмотр")
            }

            Section {
                Picker("Тема", selection: Binding(get: { settings.appearance }, set: { setAppearance($0) })) {
                    ForEach(AppearanceChoice.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .colorOrigin("theme", in: origins)
                .listRowSeparator(.hidden)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Фон тёмной темы")
                        .font(.subheadline)
                    HStack(spacing: 8) {
                        ForEach(InterfaceTone.allCases) { tone in
                            ToneSwatch(tone: tone, selected: settings.ui.tone == tone) {
                                setTone(tone)
                            }
                            .colorOrigin("tone-\(tone.rawValue)", in: origins)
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
                                setAccent(choice)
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
                            .colorOrigin("accent-\(choice.rawValue)", in: origins)
                        }
                    }
                    .padding(.horizontal, 3)
                }
                .padding(.vertical, 4)
            } header: {
                Text("Цвета")
            } footer: {
                Text("Фон меняет тёмную палитру: тёмно-синий, графит или чёрный для OLED. Акцент — цвет кнопок, переключателей и отметок.")
            }

            Section {
                AppIconPicker()
                    .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
            } header: {
                Text("Иконка приложения")
            }

            Section {
                NavigationLink(value: Route.settingsPage(.interfaceText)) {
                    SettingsRow(title: "Текст", symbol: "textformat.size") {
                        Text(settings.ui.uiScale.title)
                    }
                }
                .id("interface-links")
                NavigationLink(value: Route.settingsPage(.interfaceChat)) {
                    SettingsRow(title: "Чат и поле ввода", symbol: "text.bubble") {
                        Text(settings.ui.density.title)
                    }
                }
                NavigationLink(value: Route.settingsPage(.interfaceSidebar)) {
                    SettingsRow(title: "Боковое меню", symbol: "sidebar.left") {
                        Text(settings.ui.groupSidebar ? "По проектам" : "Списком")
                    }
                }
            }

            Section {
                Toggle(isOn: $settings.ui.glass) {
                    Label("Liquid Glass", systemImage: "circle.lefthalf.filled.righthalf.striped.horizontal")
                }
                Toggle(isOn: $settings.ui.haptics) {
                    Label("Виброотклик", systemImage: "iphone.radiowaves.left.and.right")
                }
                Toggle(isOn: $settings.ui.animations) {
                    Label("Анимации", systemImage: "sparkles")
                }
            } footer: {
                Text(glassFooter)
            }

            Section {
                Button(role: .destructive) {
                    confirmReset = true
                } label: {
                    Label("Сбросить оформление", systemImage: "arrow.counterclockwise")
                }
                .colorOrigin("reset", in: origins)
            }
        }
        .task { await BeforeShots.scroll(proxy) }
        }
        .navigationTitle("Интерфейс")
        .navBarBackground()
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Вернуть оформление по умолчанию?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Сбросить", role: .destructive) {
                recolor(from: origins.center("reset"), appearance: .system) {
                    settings.ui = InterfacePrefs()
                    settings.accent = .blue
                    settings.appearance = .system
                    settings.codeFontSize = 13
                }
            }
        }
        #if DEBUG
        .task { await playColorDemo() }
        #endif
    }

    // MARK: Colour changes

    /// Every colour change spreads from the control that made it (see ColorTransition).
    /// `appearance` is the theme the change switches to, if it switches one.
    private func recolor(from point: CGPoint?, appearance: AppearanceChoice? = nil, _ change: () -> Void) {
        let style = appearance.flatMap { $0 == settings.appearance ? nil : $0 }
            .map { $0.colorScheme.map(UIUserInterfaceStyle.init) ?? .unspecified }
        ColorTransition.run(from: point, style: style, animated: settings.ui.animations, change)
    }

    private func setAccent(_ choice: AccentChoice) {
        guard choice != settings.accent else { return }
        recolor(from: origins.center("accent-\(choice.rawValue)")) { settings.accent = choice }
        Haptics.selection()
    }

    private func setTone(_ tone: InterfaceTone) {
        guard tone != settings.ui.tone else { return }
        recolor(from: origins.center("tone-\(tone.rawValue)")) { settings.ui.tone = tone }
        Haptics.selection()
    }

    private func setAppearance(_ choice: AppearanceChoice) {
        guard choice != settings.appearance else { return }
        let all = AppearanceChoice.allCases
        let point = ColorTransition.segmentCenter(in: origins.frames["theme"], index: all.firstIndex(of: choice) ?? 0, count: all.count)
        recolor(from: point, appearance: choice) { settings.appearance = choice }
    }

    #if DEBUG
    /// CI only (PC_COLOR_DEMO=1): goes through accents, tones and themes for the screen recording,
    /// with three quick taps in a row, and puts everything back at the end.
    private func playColorDemo() async {
        guard ProcessInfo.processInfo.environment["PC_COLOR_DEMO"] == "1" else { return }
        func pause(_ seconds: Double) async {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        }
        settings.appearance = .dark
        settings.accent = .blue
        settings.ui.tone = .navy
        await pause(3.5)
        setAccent(.pink); await pause(1.6)
        setAccent(.teal); await pause(1.6)
        setTone(.graphite); await pause(1.6)
        setTone(.black); await pause(1.6)
        setAppearance(.light); await pause(1.8)
        setAccent(.orange); await pause(1.6)
        setAppearance(.dark); await pause(1.8)
        setAccent(.purple); await pause(0.18)
        setAccent(.red); await pause(0.18)
        setAccent(.green); await pause(1.8)
        setTone(.navy); await pause(1.6)
        setAccent(.blue); await pause(1.6)
        settings.appearance = .system
    }
    #endif
}

/// Settings → Interface → Текст.
struct InterfaceTextSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        NavyForm {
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
            } footer: {
                Text("Размер интерфейса меняет всё приложение, размер текста в чате — только переписку. Узкие заголовки — сжатый шрифт крупных надписей.")
            }
        }
        .navigationTitle("Текст")
        .navBarBackground()
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Settings → Interface → Чат и поле ввода.
struct InterfaceChatSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        NavyForm {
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
                Toggle(isOn: $settings.ui.scrollButton) {
                    Label("Кнопка «вниз»", systemImage: "arrow.down.circle")
                }
            } header: {
                Text("Чат")
            } footer: {
                Text("Шаги агента: только заголовок группы, три последних действия или все сразу.")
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
        }
        .navigationTitle("Чат и поле ввода")
        .navBarBackground()
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Settings → Interface → Боковое меню.
struct InterfaceSidebarSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        NavyForm {
            Section {
                Toggle(isOn: $settings.ui.groupSidebar) {
                    Label("Группировать чаты по проектам", systemImage: "folder")
                }
                Toggle(isOn: $settings.ui.sidebarCounts) {
                    Label("Число чатов у проекта", systemImage: "number")
                }
                .disabled(!settings.ui.groupSidebar)
            }
        }
        .navigationTitle("Боковое меню")
        .navBarBackground()
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension InterfaceSettingsView {
    private var glassFooter: String {
        if #available(iOS 26.0, *) {
            return "Liquid Glass — «жидкое стекло» Apple у поля ввода, баннеров и кнопок. Выключите для плоского стиля."
        }
        return "Liquid Glass появился в iOS 26, здесь вместо него матовое стекло."
    }
}

/// The app's icon: the main navy one or an alternate.
private struct AppIconPicker: View {
    @State private var current: String? = UIApplication.shared.alternateIconName
    @State private var errorText: String?

    private struct Option: Identifiable {
        let name: String?
        let title: String
        let preview: String
        var id: String { name ?? "default" }
    }

    private let options = [
        Option(name: nil, title: "Синяя", preview: "IconPreviewNavy"),
        Option(name: "AppIcon-Light", title: "Светлая", preview: "IconPreviewLight"),
        Option(name: "AppIcon-Black", title: "Чёрная", preview: "IconPreviewBlack"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                ForEach(options) { option in
                    let selected = current == option.name
                    Button {
                        set(option.name)
                    } label: {
                        VStack(spacing: 6) {
                            Image(option.preview)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 64, height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .stroke(selected ? Color.ink : Color.clear, lineWidth: 2)
                                        .padding(-4)
                                )
                            Text(option.title)
                                .font(.caption)
                                .foregroundStyle(selected ? Color.ink : Color.inkSecondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Иконка \(option.title)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            if let errorText {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(Color.statusDanger)
            }
        }
    }

    private func set(_ name: String?) {
        guard name != current, UIApplication.shared.supportsAlternateIcons else { return }
        UIApplication.shared.setAlternateIconName(name) { error in
            DispatchQueue.main.async {
                if let error {
                    errorText = error.localizedDescription
                } else {
                    errorText = nil
                    current = name
                    Haptics.success()
                }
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
            .glassSurface(RoundedRectangle(cornerRadius: ui.composerRadius, style: .continuous), stroke: false)
            .overlay {
                if ui.spectrumEdge {
                    ZStack(alignment: .bottom) {
                        Color.clear
                        SpectrumEdge(focused: true)
                            .padding(.horizontal, ui.glassActive ? ui.composerRadius * 0.6 : 0)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: ui.composerRadius, style: .continuous))
                }
            }
        }
        .dynamicTypeSize(ui.chatScale.size)
        .padding(14)
        .background(Color.appBackground)
        .allowsHitTesting(false)
    }
}
