import SwiftUI
import UIKit

// MARK: - Accent & appearance

enum AccentChoice: String, CaseIterable, Codable, Identifiable {
    case orange, pink, purple, indigo, blue, teal, green

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .orange: return Color(red: 1.0, green: 0.42, blue: 0.16)
        case .pink: return .pink
        case .purple: return .purple
        case .indigo: return .indigo
        case .blue: return .blue
        case .teal: return .teal
        case .green: return .green
        }
    }

    var title: String {
        switch self {
        case .orange: return "Оранжевый"
        case .pink: return "Розовый"
        case .purple: return "Фиолетовый"
        case .indigo: return "Индиго"
        case .blue: return "Синий"
        case .teal: return "Бирюзовый"
        case .green: return "Зелёный"
        }
    }
}

enum AppearanceChoice: String, CaseIterable, Codable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var title: String {
        switch self {
        case .system: return "Системная"
        case .light: return "Светлая"
        case .dark: return "Тёмная"
        }
    }
}

private struct AccentKey: EnvironmentKey {
    static let defaultValue: Color = Color.mono
}

private struct SerifTextKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var accent: Color {
        get { self[AccentKey.self] }
        set { self[AccentKey.self] = newValue }
    }

    /// Whether assistant replies are set in a serif face (a calmer reading style).
    var serifText: Bool {
        get { self[SerifTextKey.self] }
        set { self[SerifTextKey.self] = newValue }
    }
}

// MARK: - Colors

extension Color {
    static let groupedBackground = dynamic(light: hex(0xF4F4F4), dark: hex(0x000000))
    static let cardBackground = dynamic(light: hex(0xFFFFFF), dark: hex(0x111111))
    static let softFill = dynamic(light: hex(0xF2F2F2), dark: hex(0x141414))

    static let codeBackground = dynamic(light: hex(0xF5F5F5), dark: hex(0x0C0C0C))

    // Strictly black and white: neutral grays only, no tinted surfaces.
    static let appBackground = dynamic(light: hex(0xFFFFFF), dark: hex(0x000000))
    static let sidebarBackground = dynamic(light: hex(0xF6F6F6), dark: hex(0x0A0A0A))
    static let surface = dynamic(light: hex(0xFFFFFF), dark: hex(0x141414))
    static let userBubble = dynamic(light: hex(0xF0F0F0), dark: hex(0x1C1C1C))
    static let subtleFill = dynamic(light: hex(0xF0F0F0), dark: hex(0x1A1A1A))
    static let hairline = dynamic(light: UIColor(white: 0, alpha: 0.10), dark: UIColor(white: 1, alpha: 0.12))

    /// The one accent of the app: black in light mode, white in dark mode.
    static let mono = dynamic(light: hex(0x000000), dark: hex(0xFFFFFF))
    /// Text and icons drawn on top of `mono`.
    static let onMono = dynamic(light: hex(0xFFFFFF), dark: hex(0x000000))
    /// Switches: a white track would hide the white knob in dark mode.
    static let toggleTint = dynamic(light: hex(0x000000), dark: hex(0x8E8E93))

    static func dynamic(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }

    static func hex(_ value: UInt32) -> UIColor {
        UIColor(
            red: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }
}

enum Palette {
    static let tiles: [Color] = [Color.mono]

    static func color(for name: String) -> Color {
        let sum = name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return tiles[abs(sum) % tiles.count]
    }

    // Syntax colors (Xcode-like)
    static let keyword = Color.dynamic(light: Color.hex(0xAD3DA4), dark: Color.hex(0xFF7AB2))
    static let string = Color.dynamic(light: Color.hex(0xC41A16), dark: Color.hex(0xFF8170))
    static let comment = Color.dynamic(light: Color.hex(0x707F8C), dark: Color.hex(0x7F8C98))
    static let number = Color.dynamic(light: Color.hex(0x1C00CF), dark: Color.hex(0xD9C97C))
    static let type = Color.dynamic(light: Color.hex(0x0B4F79), dark: Color.hex(0x5DD8FF))
    static let attribute = Color.dynamic(light: Color.hex(0x815F03), dark: Color.hex(0xFFA14F))
}

// MARK: - Tool styling

struct ToolStyle {
    let icon: String
    let color: Color
    let label: String

    static func of(_ name: String) -> ToolStyle {
        switch name.lowercased() {
        case "read": return ToolStyle(icon: "doc.text.magnifyingglass", color: .secondary, label: "Чтение")
        case "write": return ToolStyle(icon: "square.and.pencil", color: .secondary, label: "Запись")
        case "edit", "multiedit", "patch": return ToolStyle(icon: "pencil.line", color: .secondary, label: "Правка")
        case "list", "ls": return ToolStyle(icon: "folder", color: .secondary, label: "Список")
        case "glob": return ToolStyle(icon: "doc.on.doc", color: .secondary, label: "Поиск файлов")
        case "grep": return ToolStyle(icon: "magnifyingglass", color: .secondary, label: "Поиск")
        case "bash", "shell": return ToolStyle(icon: "terminal", color: .secondary, label: "Терминал")
        case "webfetch", "fetch": return ToolStyle(icon: "globe", color: .secondary, label: "Веб")
        case "delete": return ToolStyle(icon: "trash", color: .secondary, label: "Удаление")
        case "move": return ToolStyle(icon: "arrow.right.doc.on.clipboard", color: .secondary, label: "Перемещение")
        case "todowrite", "todoread": return ToolStyle(icon: "checklist", color: .secondary, label: "Задачи")
        case "task": return ToolStyle(icon: "person.2", color: .secondary, label: "Агент")
        default:
            if name.hasPrefix("mcp__") { return ToolStyle(icon: "puzzlepiece.extension", color: .secondary, label: "MCP") }
            return ToolStyle(icon: "wrench.and.screwdriver", color: .secondary, label: name)
        }
    }
}

enum FileIcons {
    static func icon(for name: String, isDir: Bool) -> (symbol: String, color: Color) {
        if isDir { return ("folder.fill", .primary) }
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "swift": return ("swift", .secondary)
        case "py": return ("chevron.left.forwardslash.chevron.right", .secondary)
        case "js", "mjs", "cjs", "jsx": return ("curlybraces", .secondary)
        case "ts", "tsx": return ("curlybraces", .secondary)
        case "json": return ("curlybraces.square", .secondary)
        case "html", "htm": return ("globe", .secondary)
        case "css", "scss", "sass": return ("paintbrush", .secondary)
        case "md", "markdown", "txt": return ("doc.plaintext", .secondary)
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "svg": return ("photo", .secondary)
        case "sh", "bash", "zsh": return ("terminal", .secondary)
        case "yml", "yaml", "toml", "ini", "conf": return ("gearshape", .secondary)
        case "go": return ("chevron.left.forwardslash.chevron.right", .secondary)
        case "rs": return ("gearshape.2", .secondary)
        case "java", "kt", "kts": return ("cup.and.saucer", .secondary)
        case "c", "h", "cpp", "hpp", "cc", "m", "mm": return ("c.square", .secondary)
        case "rb": return ("diamond", .secondary)
        case "php": return ("p.square", .secondary)
        case "lock": return ("lock", .secondary)
        default: return ("doc", .secondary)
        }
    }
}

// MARK: - Haptics

enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func soft() { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
    static func selection() { UISelectionFeedbackGenerator().selectionChanged() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}

// MARK: - Glass / material background

struct GlassBackground<S: Shape>: ViewModifier {
    let shape: S
    var interactive: Bool = false

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.glassEffect(interactive ? Glass.regular.interactive() : Glass.regular, in: shape)
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content
            .background(.regularMaterial, in: shape)
            .overlay(shape.stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
    }
}

extension View {
    func glass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        modifier(GlassBackground(shape: shape, interactive: interactive))
    }

    func card(cornerRadius: CGFloat = 16) -> some View {
        background(Color.cardBackground, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

// MARK: - Formatting

enum Fmt {
    static func relative(_ date: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.unitsStyle = .short
        if abs(date.timeIntervalSinceNow) < 45 { return "только что" }
        return f.localizedString(for: date, relativeTo: Date())
    }

    static func tokens(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000) }
        if n >= 1000 { return String(format: "%.1fK", Double(n) / 1000) }
        return "\(n)"
    }

    static func bytes(_ n: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
    }

    static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let n10 = n % 10, n100 = n % 100
        if n10 == 1 && n100 != 11 { return "\(n) \(one)" }
        if (2...4).contains(n10) && !(12...14).contains(n100) { return "\(n) \(few)" }
        return "\(n) \(many)"
    }
}

// MARK: - Typography

enum Typo {
    static func reading(_ style: Font.TextStyle, serif: Bool) -> Font {
        .system(style, design: serif ? .serif : .default)
    }

    static let greeting = Font.system(size: 30, weight: .regular, design: .serif)
    static let screenTitle = Font.system(size: 28, weight: .semibold, design: .serif)
}

extension View {
    /// Warm background for lists and forms instead of the default grouped gray.
    func warmBackground() -> some View {
        scrollContentBackground(.hidden)
            .background(Color.appBackground.ignoresSafeArea())
    }
}
