import SwiftUI

/// Model and thinking picker: the current model on top, the thinking level as one row of segments,
/// then search, provider filters, recent and starred models, and every model by provider.
struct ModelPickerView: View {
    let groups: [ModelGroup]
    let selected: ModelRef?
    var allowDefault: Bool = false
    /// When set, the picker also shows the thinking level.
    var effort: Binding<ReasoningEffort>? = nil
    let onSelect: (ModelRef?) -> Void

    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent
    @Environment(\.accentInk) private var accentInk
    @Environment(\.ui) private var ui
    @State private var query = ""
    @State private var filter: Filter = .all
    @FocusState private var searchFocused: Bool

    private enum Filter: Hashable {
        case all, favorites
        case provider(String)
    }

    // MARK: Data

    private var allOptions: [ModelOption] {
        groups.flatMap(\.models)
    }

    private func option(_ ref: ModelRef) -> ModelOption? {
        allOptions.first { $0.ref == ref }
    }

    private func groupName(_ providerID: String) -> String {
        groups.first { $0.id == providerID }?.name ?? providerID
    }

    private var searchText: String {
        query.trimmingCharacters(in: .whitespaces).lowercased()
    }

    private func matches(_ option: ModelOption, in group: ModelGroup) -> Bool {
        let q = searchText
        guard !q.isEmpty else { return true }
        return option.name.lowercased().contains(q)
            || option.ref.modelID.lowercased().contains(q)
            || group.name.lowercased().contains(q)
    }

    private var visibleGroups: [ModelGroup] {
        groups.compactMap { group -> ModelGroup? in
            switch filter {
            case .provider(let id) where id != group.id: return nil
            default: break
            }
            let models = group.models.filter { option in
                matches(option, in: group) && (filter != .favorites || settings.isFavorite(option.ref))
            }
            return models.isEmpty ? nil : ModelGroup(id: group.id, name: group.name, models: models)
        }
    }

    private var recents: [ModelOption] {
        settings.recentModels.compactMap { option($0) }.filter { $0.ref != selected }.prefix(4).map { $0 }
    }

    private var favorites: [ModelOption] {
        settings.favoriteModels.compactMap { option($0) }
    }

    private var showsShortcuts: Bool {
        searchText.isEmpty && filter == .all
    }

    // MARK: Body

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    currentCard
                    if let effort {
                        EffortSelector(effort: effort)
                    }
                    if groups.isEmpty {
                        emptyState
                    } else {
                        searchField
                        if groups.count > 1 || !settings.favoriteModels.isEmpty {
                            filterChips
                        }
                        lists
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.immediately)
            .background(Color.groupedBackground.ignoresSafeArea())
            .navigationTitle("Модель")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    // MARK: Pieces

    private var currentCard: some View {
        let current = selected.flatMap { option($0) }
        return HStack(spacing: 12) {
            ModelGlyph(providerID: selected?.providerID, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(current.map { Self.title($0) } ?? (allowDefault ? "По умолчанию" : "Модель не выбрана"))
                    .font(Typo.display(24))
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                HStack(spacing: 6) {
                    if let selected {
                        Text(groupName(selected.providerID))
                        Text("·")
                        Text(Fmt.tokens(SettingsStore.guessContextWindow(selected.modelID)) + " контекст")
                    } else {
                        Text(allowDefault ? "Как настроено по умолчанию" : "Выберите модель ниже")
                    }
                }
                .font(.caption.monospaced())
                .foregroundStyle(Color.inkTertiary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let selected {
                StarButton(on: settings.isFavorite(selected)) { settings.toggleFavorite(selected) }
            }
        }
        .padding(14)
        .glassSurface(RoundedRectangle(cornerRadius: ui.floatingRadius, style: .continuous), fallback: .cardBackground)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Color.inkTertiary)
            TextField("Поиск модели", text: $query)
                .focused($searchFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Color.inkTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 12)
        .frame(height: 40)
        .glassSurface(RoundedRectangle(cornerRadius: ui.glassActive ? 20 : Radius.control, style: .continuous), fallback: .cardBackground)
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                filterChip("Все", icon: nil, value: .all)
                if !settings.favoriteModels.isEmpty {
                    filterChip("Избранные", icon: "star.fill", value: .favorites)
                }
                ForEach(groups) { group in
                    filterChip(group.name, icon: nil, value: .provider(group.id))
                }
            }
            .padding(.vertical, 1)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func filterChip(_ title: String, icon: String?, value: Filter) -> some View {
        let on = filter == value
        return Button {
            withAnimation(.snappy(duration: 0.2)) { filter = value }
            Haptics.selection()
        } label: {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 10, weight: .semibold))
                }
                Text(title).lineLimit(1)
            }
            .font(.footnote.weight(on ? .semibold : .regular))
            .foregroundStyle(on ? Color.ink : Color.inkSecondary)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(on ? accent.opacity(0.22) : Color.subtleFill, in: Capsule())
            .overlay(Capsule().stroke(on ? accentInk.opacity(0.6) : Color.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var lists: some View {
        if showsShortcuts {
            if allowDefault {
                ModelSection(title: nil) {
                    ModelRow(
                        title: "По умолчанию",
                        subtitle: "Модель из настроек",
                        providerID: nil,
                        isSelected: selected == nil,
                        favorite: nil,
                        action: { pick(nil) }
                    )
                }
            }
            if !recents.isEmpty {
                ModelSection(title: "Недавние") {
                    ForEach(recents) { row($0, showProvider: true) }
                }
            }
            if !favorites.isEmpty {
                ModelSection(title: "Избранные") {
                    ForEach(favorites) { row($0, showProvider: true) }
                }
            }
        }
        let shown = visibleGroups
        if shown.isEmpty {
            Text(filter == .favorites ? "Отметьте модели звёздочкой — они появятся здесь." : "Ничего не найдено")
                .font(.subheadline)
                .foregroundStyle(Color.inkTertiary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
        }
        ForEach(shown) { group in
            ModelSection(title: group.name, count: group.models.count) {
                ForEach(group.models) { row($0, showProvider: false) }
            }
        }
    }

    private func row(_ option: ModelOption, showProvider: Bool) -> some View {
        ModelRow(
            title: Self.title(option),
            subtitle: subtitle(option, showProvider: showProvider),
            providerID: option.ref.providerID,
            isSelected: selected == option.ref,
            favorite: settings.isFavorite(option.ref),
            onFavorite: { settings.toggleFavorite(option.ref) },
            action: { pick(option.ref) }
        )
    }

    private func subtitle(_ option: ModelOption, showProvider: Bool) -> String {
        var parts: [String] = []
        if showProvider { parts.append(groupName(option.ref.providerID)) }
        if Self.title(option) != option.ref.modelID { parts.append(option.ref.modelID) }
        parts.append(Fmt.tokens(SettingsStore.guessContextWindow(option.ref.modelID)))
        return parts.joined(separator: " · ")
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "cpu")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(Color.inkTertiary)
            Text("Нет моделей")
                .font(.headline)
            Text("Добавьте провайдера и модели в настройках.")
                .font(.subheadline)
                .foregroundStyle(Color.inkSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    private func pick(_ ref: ModelRef?) {
        Haptics.selection()
        if let ref { settings.noteRecent(ref) }
        onSelect(ref)
        dismiss()
    }

    /// "openrouter/anthropic/claude-sonnet-4.5" → "claude-sonnet-4.5".
    static func title(_ option: ModelOption) -> String {
        let name = option.name.split(separator: "/").last.map(String.init) ?? option.name
        return name.isEmpty ? option.ref.modelID : name
    }
}

// MARK: - Thinking level

/// Off plus five levels as one segmented meter, with a line on what the level does.
struct EffortSelector: View {
    @Binding var effort: ReasoningEffort
    @Environment(\.accent) private var accent
    @Environment(\.accentInk) private var accentInk
    @Environment(\.onAccent) private var onAccent
    @Environment(\.ui) private var ui

    private static let all: [ReasoningEffort] = [.off] + ReasoningEffort.levels

    private func level(_ effort: ReasoningEffort) -> Int {
        Self.all.firstIndex(of: effort) ?? 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: effort.isOn ? "brain.head.profile" : "brain")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(effort.isOn ? accentInk : Color.inkTertiary)
                Text("Мышление")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.ink)
                Spacer()
                Text(effort.isOn ? effort.title : "выкл")
                    .font(.footnote.monospaced().weight(.medium))
                    .foregroundStyle(effort.isOn ? accentInk : Color.inkTertiary)
                    .contentTransition(.opacity)
            }
            HStack(spacing: 4) {
                ForEach(Self.all) { item in
                    let on = item.isOn && level(item) <= level(effort)
                    let current = item == effort
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { effort = item }
                        Haptics.selection()
                    } label: {
                        VStack(spacing: 5) {
                            if item.isOn {
                                // Bars grow with the level.
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(on ? accent : Color.subtleFill)
                                    .frame(height: 6 + CGFloat(level(item)) * 3)
                                    .frame(height: 22, alignment: .bottom)
                            } else {
                                Image(systemName: "nosign")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(current ? Color.ink : Color.inkTertiary)
                                    .frame(height: 22)
                            }
                            Text(item.isOn ? item.title : "off")
                                .font(.caption2.monospaced().weight(current ? .bold : .regular))
                                .foregroundStyle(current ? Color.ink : Color.inkTertiary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background {
                            if current {
                                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                                    .fill(Color.subtleFill)
                                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                                    .stroke(Color.strokeControl, lineWidth: 1)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.isOn ? "Мышление \(item.title)" : "Без мышления")
                    .accessibilityAddTraits(current ? .isSelected : [])
                }
            }
            Text(Self.hint(effort))
                .font(.footnote)
                .foregroundStyle(Color.inkSecondary)
                .contentTransition(.opacity)
        }
        .padding(14)
        .glassSurface(RoundedRectangle(cornerRadius: ui.floatingRadius, style: .continuous), fallback: .cardBackground)
    }

    static func hint(_ effort: ReasoningEffort) -> String {
        switch effort {
        case .off: return "Отвечает сразу, без размышления. Быстрее и дешевле."
        case .low: return "Немного думает перед ответом — для простых задач."
        case .medium: return "Баланс скорости и качества."
        case .high: return "Думает глубоко. Хороший выбор для кода."
        case .xhigh: return "Очень глубоко: дольше и больше токенов."
        case .max: return "Максимум размышлений — для самых сложных задач."
        }
    }
}

// MARK: - Rows

private struct ModelSection<Content: View>: View {
    let title: String?
    var count: Int? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                HStack {
                    SectionCaption(title)
                    Spacer()
                    if let count, count > 1 {
                        Text("\(count)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color.inkTertiary)
                    }
                }
                .padding(.horizontal, 4)
            }
            VStack(spacing: 0) {
                content()
            }
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.panel, style: .continuous).stroke(Color.hairline, lineWidth: 1))
        }
    }
}

private struct ModelRow: View {
    let title: String
    let subtitle: String?
    let providerID: String?
    let isSelected: Bool
    /// nil hides the star.
    let favorite: Bool?
    var onFavorite: () -> Void = {}
    let action: () -> Void
    @Environment(\.accentInk) private var accentInk

    var body: some View {
        HStack(spacing: 10) {
            Button(action: action) {
                HStack(spacing: 12) {
                    ModelGlyph(providerID: providerID, size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(Color.ink)
                            .lineLimit(1)
                        if let subtitle {
                            Text(subtitle)
                                .font(.caption2.monospaced())
                                .foregroundStyle(Color.inkTertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    Spacer(minLength: 4)
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(accentInk)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let favorite {
                StarButton(on: favorite, action: onFavorite)
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 52)
        .background(isSelected ? Color.subtleFill : Color.clear)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.hairline).frame(height: 0.5).padding(.leading, 54)
        }
    }
}

private struct StarButton: View {
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: on ? "star.fill" : "star")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(on ? Color(uiColor: Color.hex(0xF2C230)) : Color.inkTertiary)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "Убрать из избранного" : "В избранное")
    }
}

/// The provider's icon in a tile; a computer for models served by opencode.
private struct ModelGlyph: View {
    let providerID: String?
    let size: CGFloat
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        IconTile(symbol: symbol, size: size)
    }

    private var symbol: String {
        guard let providerID else { return "sparkles" }
        return settings.provider(providerID)?.icon ?? "desktopcomputer"
    }
}
