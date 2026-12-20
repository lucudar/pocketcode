import SwiftUI
import UIKit

// MARK: - Interface preferences

/// The dark canvas family.
enum InterfaceTone: String, Codable, CaseIterable, Identifiable {
    case navy, graphite, black

    var id: String { rawValue }

    var title: String {
        switch self {
        case .navy: return "Тёмно-синий"
        case .graphite: return "Графит"
        case .black: return "Чёрный (OLED)"
        }
    }

    /// Preview swatches: canvas, card, surface.
    var swatch: [UInt32] {
        switch self {
        case .navy: return [0x0D0D1C, 0x14142A, 0x171635]
        case .graphite: return [0x141416, 0x1C1C1F, 0x232327]
        case .black: return [0x000000, 0x121212, 0x1A1A1A]
        }
    }
}

enum TextScale: String, Codable, CaseIterable, Identifiable {
    case xSmall, small, standard, large, xLarge, xxLarge

    var id: String { rawValue }

    var title: String {
        switch self {
        case .xSmall: return "Очень мелкий"
        case .small: return "Мелкий"
        case .standard: return "Обычный"
        case .large: return "Крупный"
        case .xLarge: return "Очень крупный"
        case .xxLarge: return "Огромный"
        }
    }

    var size: DynamicTypeSize {
        switch self {
        case .xSmall: return .xSmall
        case .small: return .small
        case .standard: return .large
        case .large: return .xLarge
        case .xLarge: return .xxLarge
        case .xxLarge: return .xxxLarge
        }
    }
}

enum ReplyFont: String, Codable, CaseIterable, Identifiable {
    case sans, serif, rounded, mono

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sans: return "Обычный"
        case .serif: return "С засечками"
        case .rounded: return "Округлый"
        case .mono: return "Моноширинный"
        }
    }

    var design: Font.Design {
        switch self {
        case .sans: return .default
        case .serif: return .serif
        case .rounded: return .rounded
        case .mono: return .monospaced
        }
    }
}

enum LineSpacing: String, Codable, CaseIterable, Identifiable {
    case tight, normal, airy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tight: return "Плотный"
        case .normal: return "Обычный"
        case .airy: return "Свободный"
        }
    }

    var points: CGFloat {
        switch self {
        case .tight: return 1
        case .normal: return 3
        case .airy: return 6
        }
    }
}

enum Density: String, Codable, CaseIterable, Identifiable {
    case compact, normal, comfortable

    var id: String { rawValue }

    var title: String {
        switch self {
        case .compact: return "Компактно"
        case .normal: return "Обычно"
        case .comfortable: return "Просторно"
        }
    }

    /// Space between turns of the conversation.
    var turnSpacing: CGFloat {
        switch self {
        case .compact: return 14
        case .normal: return 24
        case .comfortable: return 34
        }
    }

    /// Space between blocks of one reply.
    var blockSpacing: CGFloat {
        switch self {
        case .compact: return 6
        case .normal: return 10
        case .comfortable: return 14
        }
    }
}

enum UserBubbleStyle: String, Codable, CaseIterable, Identifiable {
    case filled, outlined, accent, plain

    var id: String { rawValue }

    var title: String {
        switch self {
        case .filled: return "Подложка"
        case .outlined: return "Рамка"
        case .accent: return "Цвет акцента"
        case .plain: return "Без фона"
        }
    }
}

enum StepsDisplay: String, Codable, CaseIterable, Identifiable {
    case collapsed, live, expanded

    var id: String { rawValue }

    var title: String {
        switch self {
        case .collapsed: return "Свёрнуто"
        case .live: return "Последние шаги"
        case .expanded: return "Все шаги"
        }
    }
}

/// Everything about how the app looks, stored as one value.
struct InterfacePrefs: Codable, Equatable {
    var tone: InterfaceTone = .navy
    var uiScale: TextScale = .standard
    var chatScale: TextScale = .standard
    var replyFont: ReplyFont = .sans
    var lineSpacing: LineSpacing = .normal
    var condensedTitles = true
    var density: Density = .normal
    var userBubble: UserBubbleStyle = .filled
    var steps: StepsDisplay = .live
    var showReasoning = true
    var spectrumEdge = true
    var suggestions = true
    var contextRing = true
    var statusRow = true
    var groupSidebar = true
    var sidebarCounts = true
    var haptics = true
    var animations = true
    /// Liquid Glass surfaces (iOS 26); a frosted material on older systems.
    var glass = true
    /// Shows a button to jump to the end of a long chat.
    var scrollButton = true

    /// Glass is on and the system draws real Liquid Glass.
    var glassActive: Bool {
        guard glass else { return false }
        if #available(iOS 26.0, *) { return true }
        return false
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = InterfacePrefs()
        tone = (try? c.decodeIfPresent(InterfaceTone.self, forKey: .tone)) ?? d.tone
        uiScale = (try? c.decodeIfPresent(TextScale.self, forKey: .uiScale)) ?? d.uiScale
        chatScale = (try? c.decodeIfPresent(TextScale.self, forKey: .chatScale)) ?? d.chatScale
        replyFont = (try? c.decodeIfPresent(ReplyFont.self, forKey: .replyFont)) ?? d.replyFont
        lineSpacing = (try? c.decodeIfPresent(LineSpacing.self, forKey: .lineSpacing)) ?? d.lineSpacing
        condensedTitles = (try? c.decodeIfPresent(Bool.self, forKey: .condensedTitles)) ?? d.condensedTitles
        density = (try? c.decodeIfPresent(Density.self, forKey: .density)) ?? d.density
        userBubble = (try? c.decodeIfPresent(UserBubbleStyle.self, forKey: .userBubble)) ?? d.userBubble
        steps = (try? c.decodeIfPresent(StepsDisplay.self, forKey: .steps)) ?? d.steps
        showReasoning = (try? c.decodeIfPresent(Bool.self, forKey: .showReasoning)) ?? d.showReasoning
        spectrumEdge = (try? c.decodeIfPresent(Bool.self, forKey: .spectrumEdge)) ?? d.spectrumEdge
        suggestions = (try? c.decodeIfPresent(Bool.self, forKey: .suggestions)) ?? d.suggestions
        contextRing = (try? c.decodeIfPresent(Bool.self, forKey: .contextRing)) ?? d.contextRing
        statusRow = (try? c.decodeIfPresent(Bool.self, forKey: .statusRow)) ?? d.statusRow
        groupSidebar = (try? c.decodeIfPresent(Bool.self, forKey: .groupSidebar)) ?? d.groupSidebar
        sidebarCounts = (try? c.decodeIfPresent(Bool.self, forKey: .sidebarCounts)) ?? d.sidebarCounts
        haptics = (try? c.decodeIfPresent(Bool.self, forKey: .haptics)) ?? d.haptics
        animations = (try? c.decodeIfPresent(Bool.self, forKey: .animations)) ?? d.animations
        glass = (try? c.decodeIfPresent(Bool.self, forKey: .glass)) ?? d.glass
        scrollButton = (try? c.decodeIfPresent(Bool.self, forKey: .scrollButton)) ?? d.scrollButton
    }
}

private struct InterfacePrefsKey: EnvironmentKey {
    static let defaultValue = InterfacePrefs()
}

extension EnvironmentValues {
    var ui: InterfacePrefs {
        get { self[InterfacePrefsKey.self] }
        set { self[InterfacePrefsKey.self] = newValue }
    }
}

// MARK: - Applying the tone

/// The current canvas tone. Read by the dynamic colors in Theme.swift when they resolve.
enum Appearance {
    static var tone: InterfaceTone = .navy

    /// Switches the tone and makes every on-screen color resolve again, without rebuilding views
    /// (so open chats and the navigation stack stay as they are).
    @MainActor
    static func apply(_ newTone: InterfaceTone) {
        guard newTone != tone else { return }
        tone = newTone
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        // Dynamic colors only re-resolve when a trait changes: nudge one our colors ignore.
        for window in windows {
            let flipped: UIAccessibilityContrast = window.traitCollection.accessibilityContrast == .high ? .normal : .high
            window.traitOverrides.accessibilityContrast = flipped
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            for window in windows {
                window.traitOverrides.remove(UITraitAccessibilityContrast.self)
            }
        }
    }
}

extension View {
    /// Applies sizes, motion and haptics from the interface preferences.
    func interfacePrefs(_ prefs: InterfacePrefs) -> some View {
        environment(\.ui, prefs)
            .dynamicTypeSize(prefs.uiScale.size)
            .transaction { transaction in
                if !prefs.animations {
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
            }
    }
}
