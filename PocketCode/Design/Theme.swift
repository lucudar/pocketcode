import SwiftUI
import UIKit

// MARK: - Accent & appearance

/// The one brand color. Hermes-style: a saturated blue by default, or one of a few picks.
enum AccentChoice: String, CaseIterable, Codable, Identifiable {
    // Raw values of older builds stay so stored settings still decode.
    case blue, purple, pink, red, orange, yellow, green, teal, indigo

    var id: String { rawValue }

    static var pickable: [AccentChoice] { [.blue, .purple, .pink, .red, .orange, .yellow, .green, .teal] }

    /// The fill of primary actions, toggles and checked states.
    var color: Color {
        switch self {
        case .blue, .indigo: return Color(uiColor: Color.hex(0x0000F2))
        case .purple: return Color(uiColor: Color.hex(0x6D28D9))
        case .pink: return Color(uiColor: Color.hex(0xB0124F))
        case .red: return Color(uiColor: Color.hex(0xC40D0D))
        case .orange: return Color(uiColor: Color.hex(0xA33F00))
        case .yellow: return Color(uiColor: Color.hex(0xF2F200))
        case .green: return Color(uiColor: Color.hex(0x086B36))
        case .teal: return Color(uiColor: Color.hex(0x00F2F2))
        }
    }

    /// Thin marks (links, timers, rings, counts): lighter on dark canvases, as dark as the fill on light ones.
    var ink: Color {
        switch self {
        case .blue, .indigo: return Color.dynamic(light: Color.hex(0x0000F2), dark: Color.hex(0x8585FF))
        case .purple: return Color.dynamic(light: Color.hex(0x6D28D9), dark: Color.hex(0xB197FC))
        case .pink: return Color.dynamic(light: Color.hex(0xB0124F), dark: Color.hex(0xFF85B3))
        case .red: return Color.dynamic(light: Color.hex(0xC40D0D), dark: Color.hex(0xFF7373))
        case .orange: return Color.dynamic(light: Color.hex(0xA33F00), dark: Color.hex(0xFFA15C))
        case .yellow: return Color.dynamic(light: Color.hex(0x7A7A00), dark: Color.hex(0xF2F200))
        case .green: return Color.dynamic(light: Color.hex(0x086B36), dark: Color.hex(0x00F279))
        case .teal: return Color.dynamic(light: Color.hex(0x007A7A), dark: Color.hex(0x00F2F2))
        }
    }

    /// Text and glyphs drawn on `color`.
    var on: Color {
        switch self {
        case .yellow, .teal: return Color(uiColor: Color.hex(0x0B0B24))
        default: return Color(uiColor: Color.hex(0xF2F2F2))
        }
    }

    var title: String {
        switch self {
        case .blue, .indigo: return "Синий"
        case .purple: return "Фиолетовый"
        case .pink: return "Розовый"
        case .red: return "Красный"
        case .orange: return "Оранжевый"
        case .yellow: return "Жёлтый"
        case .green: return "Зелёный"
        case .teal: return "Циан"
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
    static let defaultValue: Color = AccentChoice.blue.color
}

private struct AccentInkKey: EnvironmentKey {
    static let defaultValue: Color = AccentChoice.blue.ink
}

private struct AccentOnKey: EnvironmentKey {
    static let defaultValue: Color = AccentChoice.blue.on
}

private struct SerifTextKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// The brand fill (primary buttons, toggles, selection).
    var accent: Color {
        get { self[AccentKey.self] }
        set { self[AccentKey.self] = newValue }
    }

    /// The brand as thin ink on the current canvas.
    var accentInk: Color {
        get { self[AccentInkKey.self] }
        set { self[AccentInkKey.self] = newValue }
    }

    /// Glyphs on top of the brand fill.
    var onAccent: Color {
        get { self[AccentOnKey.self] }
        set { self[AccentOnKey.self] = newValue }
    }

    /// Whether assistant replies are set in a serif face (a calmer reading style).
    var serifText: Bool {
        get { self[SerifTextKey.self] }
        set { self[SerifTextKey.self] = newValue }
    }
}

extension View {
    /// Installs the brand color everywhere below.
    func brand(_ choice: AccentChoice) -> some View {
        environment(\.accent, choice.color)
            .environment(\.accentInk, choice.ink)
            .environment(\.onAccent, choice.on)
            .tint(choice.ink)
    }
}

// MARK: - Colors

// One color family, layered: canvas → sidebar → stage → cards → floating surfaces.
// Depth comes from small ink steps and hairlines, not from shadows. The dark family follows
// the chosen tone (navy by default, as in Hermes; graphite or OLED black on request).
extension Color {
    /// The window canvas behind grouped screens.
    static let groupedBackground = toned(light: 0xF3F3F6, neutral: 0xF2F2F2, navy: 0x0B0B1A, graphite: 0x101012, black: 0x000000)
    /// Rows grouped into one card.
    static let cardBackground = toned(light: 0xFFFFFF, neutral: 0xFFFFFF, navy: 0x14142A, graphite: 0x1C1C1F, black: 0x121212)
    static let softFill = toned(light: 0xECECF1, neutral: 0xEDEDED, navy: 0x13132A, graphite: 0x1A1A1D, black: 0x111111)

    static let codeBackground = toned(light: 0xEDEDF2, neutral: 0xF0F0F0, navy: 0x090918, graphite: 0x0E0E10, black: 0x0A0A0A)

    /// The stage: chat and main screens.
    static let appBackground = toned(light: 0xF7F7F9, neutral: 0xF8F8F8, navy: 0x0D0D1C, graphite: 0x141416, black: 0x000000)
    static let sidebarBackground = toned(light: 0xEEEEF3, neutral: 0xEFEFEF, navy: 0x0A0A17, graphite: 0x0F0F11, black: 0x080808)
    /// Floating surfaces: the composer, banners, cards over the transcript.
    static let surface = toned(light: 0xFFFFFF, neutral: 0xFFFFFF, navy: 0x171635, graphite: 0x232327, black: 0x1A1A1A)
    /// The user's prompt: a 5% ink wash, no border.
    static let userBubble = inkAlpha(light: 0.06, dark: 0.06)
    static let subtleFill = inkAlpha(light: 0.06, dark: 0.07)
    /// Dividers and quiet strokes (ink 10%).
    static let hairline = inkAlpha(light: 0.10, dark: 0.10)
    /// Strokes of controls (ink 18%).
    static let strokeControl = inkAlpha(light: 0.18, dark: 0.18)

    /// Primary ink: navy (or near-black) on light, off-white on dark.
    static let ink = inkAlpha(light: 1, dark: 1)
    static let inkSecondary = inkAlpha(light: 0.72, dark: 0.70)
    static let inkTertiary = inkAlpha(light: 0.56, dark: 0.50)

    /// The high-contrast call to action (send/stop): ink 90% with the card color as its glyph.
    static let mono = inkAlpha(light: 0.92, dark: 0.92)
    /// Text and icons drawn on top of `mono`.
    static let onMono = surfaceOnInk
    /// Switches take the brand fill.
    static let toggleTint = Color(uiColor: hex(0x0000F2))

    /// Live / online / done.
    static let statusLive = dynamic(light: hex(0x0F6D4A), dark: hex(0x00F279))
    /// Pending / warning.
    static let statusPending = dynamic(light: hex(0xA34F00), dark: hex(0xF27900))
    /// Explicit failures only.
    static let statusDanger = dynamic(light: hex(0xA22A20), dark: hex(0xFF7373))

    private static let surfaceOnInk = toned(light: 0xFFFFFF, neutral: 0xFFFFFF, navy: 0x171635, graphite: 0x1C1C1F, black: 0x000000)

    /// A color per tone; `light` is the navy-tinted light gray, `neutral` the plain one for graphite and black.
    static func toned(light: UInt32, neutral: UInt32, navy: UInt32, graphite: UInt32, black: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let tone = Appearance.tone
            if traits.userInterfaceStyle == .dark {
                switch tone {
                case .navy: return hex(navy)
                case .graphite: return hex(graphite)
                case .black: return hex(black)
                }
            }
            return hex(tone == .navy ? light : neutral)
        })
    }

    /// The ink at some opacity: navy (or near-black) on light, off-white on dark.
    static func inkAlpha(light: CGFloat, dark: CGFloat) -> Color {
        Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark {
                return UIColor(red: 0.95, green: 0.95, blue: 0.95, alpha: dark)
            }
            return Appearance.tone == .navy
                ? UIColor(red: 11 / 255, green: 11 / 255, blue: 36 / 255, alpha: light)
                : UIColor(red: 17 / 255, green: 17 / 255, blue: 20 / 255, alpha: light)
        })
    }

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

/// Corner radii: small and squared, as in Hermes.
enum Radius {
    static let chip: CGFloat = 2
    static let control: CGFloat = 3
    static let card: CGFloat = 4
    static let surface: CGFloat = 6
    static let floating: CGFloat = 8
    static let panel: CGFloat = 9
    static let composer: CGFloat = 12
    static let tile: CGFloat = 12
}

enum Palette {
    /// Agent/project tiles: the brand picks as flat squares.
    private static let tileHexes: [UInt32] = [0x0000F2, 0x6D28D9, 0xB0124F, 0xC40D0D, 0xA33F00, 0x086B36, 0x007A8A]
    static let tiles: [Color] = tileHexes.map { Color(uiColor: Color.hex($0)) }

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
    /// Turned off in Settings → Interface.
    static var enabled = true

    static func tap() { if enabled { UIImpactFeedbackGenerator(style: .light).impactOccurred() } }
    static func soft() { if enabled { UIImpactFeedbackGenerator(style: .soft).impactOccurred() } }
    static func selection() { if enabled { UISelectionFeedbackGenerator().selectionChanged() } }
    static func success() { if enabled { UINotificationFeedbackGenerator().notificationOccurred(.success) } }
    static func error() { if enabled { UINotificationFeedbackGenerator().notificationOccurred(.error) } }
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
            .background(Color.surface, in: shape)
            .overlay(shape.stroke(Color.hairline, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
    }
}

extension View {
    func glass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        modifier(GlassBackground(shape: shape, interactive: interactive))
    }

    func card(cornerRadius: CGFloat = Radius.panel) -> some View {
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

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let weekdayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "EE"
        return f
    }()

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMM"
        return f
    }()

    /// Compact time for lists: "14:32" today, "пн" this week, "3 мар." before.
    static func short(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return timeFormatter.string(from: date) }
        if let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: Date())).day,
           days < 7 {
            return weekdayFormatter.string(from: date)
        }
        return dayFormatter.string(from: date)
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

    static func reading(_ style: Font.TextStyle, font: ReplyFont) -> Font {
        .system(style, design: font.design)
    }

    /// The condensed light display face: only for H1s, panel titles and the wordmark.
    static func display(_ size: CGFloat) -> Font {
        .system(size: size, weight: .light).width(.compressed)
    }

    static let greeting = display(40)
    static let screenTitle = display(34)
    /// Uppercase status chips and section captions.
    static let caption = Font.system(size: 11, weight: .medium)
}

extension View {
    /// Navy stage behind lists and forms instead of the default grouped gray.
    func warmBackground() -> some View {
        scrollContentBackground(.hidden)
            .background(Color.appBackground.ignoresSafeArea())
    }

    /// A display title: condensed and tight like Hermes, or the plain system face if turned off.
    func displayTitle(_ size: CGFloat = 34) -> some View {
        modifier(DisplayTitle(size: size))
    }
}

private struct DisplayTitle: ViewModifier {
    let size: CGFloat
    @Environment(\.ui) private var ui

    func body(content: Content) -> some View {
        if ui.condensedTitles {
            content.font(Typo.display(size)).tracking(-0.5)
        } else {
            content.font(.system(size: size * 0.72, weight: .semibold))
        }
    }
}

/// Uppercase label chip, like DEFAULT / RUNNING.
struct StatusChip: View {
    let text: String
    var tint: Color? = nil
    @Environment(\.accent) private var accent

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(tint ?? Color.inkSecondary)
            .padding(.horizontal, 5)
            .frame(height: 18)
            .background((tint ?? accent).opacity(tint == nil ? 0.22 : 0.14), in: RoundedRectangle(cornerRadius: Radius.chip))
    }
}

/// Section caption in small uppercase, tracked out.
struct SectionCaption: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(Typo.caption)
            .tracking(0.8)
            .foregroundStyle(Color.inkTertiary)
    }
}
