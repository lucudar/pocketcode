import SwiftUI
import UIKit

/// Squared tile with an SF Symbol: a flat ink wash with a hairline, Hermes-style.
struct IconTile: View {
    let symbol: String
    var color: Color = .primary
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .medium))
            .foregroundStyle(Color.ink)
            .frame(width: size, height: size)
            .background(Color.subtleFill, in: RoundedRectangle(cornerRadius: Radius.card))
            .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(Color.hairline, lineWidth: 0.5))
    }
}

/// Tile with the first letter of a name (for projects).
struct LetterTile: View {
    let name: String
    var size: CGFloat = 44

    var body: some View {
        Text(String(name.prefix(1)).uppercased())
            .font(Typo.display(size * 0.62))
            .foregroundStyle(Color(uiColor: Color.hex(0xF2F2F2)))
            .frame(width: size, height: size)
            .background(Palette.color(for: name), in: RoundedRectangle(cornerRadius: Radius.card))
    }
}

struct StatusDot: View {
    let online: Bool?

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .overlay(Circle().stroke(color.opacity(0.25), lineWidth: 3))
    }

    private var color: Color {
        switch online {
        case .some(true): return .statusLive
        case .some(false): return .statusDanger
        case .none: return .inkTertiary
        }
    }
}

struct TypingIndicator: View {
    var body: some View {
        HStack(spacing: 8) {
            BrailleSpinner()
            BrandPixel()
        }
        .padding(.vertical, 6)
    }
}

/// A braille glyph spinner (⠋⠙⠹…), as Hermes draws busy states.
struct BrailleSpinner: View {
    var size: CGFloat = 14
    var color: Color? = nil
    @Environment(\.accentInk) private var accentInk

    private static let frames = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.08)) { context in
            let index = Int(context.date.timeIntervalSinceReferenceDate / 0.08) % Self.frames.count
            Text(Self.frames[index])
                .font(.system(size: size, weight: .regular, design: .monospaced))
                .foregroundStyle(color ?? accentInk)
                .frame(width: size, height: size)
        }
        .accessibilityLabel("Работает")
    }
}

/// The small brand square that marks live work. Drawn in the brand ink: the fill blue is too dark
/// to read as a 5-10 pt mark on the navy canvas.
struct BrandPixel: View {
    var size: CGFloat = 6
    var pulsing: Bool = true
    @Environment(\.accentInk) private var accentInk
    @State private var dim = false

    var body: some View {
        Rectangle()
            .fill(accentInk)
            .frame(width: size, height: size)
            .opacity(pulsing && dim ? 0.35 : 1)
            .onAppear {
                guard pulsing else { return }
                withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { dim = true }
            }
    }
}

struct CopyButton: View {
    let text: String
    var label: Bool = false
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = text
            Haptics.success()
            withAnimation(.snappy) { copied = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                withAnimation(.snappy) { copied = false }
            }
        } label: {
            if label {
                Label(copied ? "Скопировано" : "Копировать", systemImage: copied ? "checkmark" : "doc.on.doc")
            } else {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
            }
        }
        .buttonStyle(.plain)
        .contentTransition(.symbolEffect(.replace))
    }
}

struct EmptyRow: View {
    let icon: String
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(.tertiary)
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(subtitle).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

/// Big call-to-action tile used in project/server headers. Flat even with Liquid Glass on: the
/// tiles sit in the content, and a glass shadow there was clipped by the list cell into a grey band.
struct ActionTile: View {
    let icon: String
    let title: String
    var color: Color
    var prominent: Bool = false
    let action: () -> Void
    @Environment(\.accent) private var accent
    @Environment(\.onAccent) private var onAccent

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .foregroundStyle(prominent ? onAccent : Color.ink)
            .background(prominent ? accent : Color.subtleFill, in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
    }
}

/// A screen whose display header already shows its name: the bar stays empty until the header
/// scrolls away, then shows the name, so the title is never on screen twice.
extension View {
    func headerTitle(_ title: String, headerVisible: Bool) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(Color.ink)
                        .lineLimit(1)
                        .opacity(headerVisible ? 0 : 1)
                        .animation(.easeOut(duration: 0.15), value: headerVisible)
                        .accessibilityHidden(headerVisible)
                }
            }
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
    }
}

// MARK: - Navy grouped containers

/// A `Form` whose rows sit on the navy card color, over the stage.
struct NavyForm<Content: View>: View {
    @ViewBuilder let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        Form {
            Group { content() }
                .listRowBackground(Color.cardBackground)
        }
        .scrollContentBackground(.hidden)
        .background(Color.appBackground.ignoresSafeArea())
    }
}

/// A `List` whose rows sit on the navy card color, over the stage.
struct NavyList<Content: View>: View {
    @ViewBuilder let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        List {
            Group { content() }
                .listRowBackground(Color.cardBackground)
        }
        .scrollContentBackground(.hidden)
        .background(Color.appBackground.ignoresSafeArea())
    }
}

/// Rounds a list row's content up to whole points. With the app face, a row of two text lines
/// can be a fraction of a point tall; the cells below it then start between pixels and the page
/// shows through as a one-pixel line between two row backgrounds of a card. Put it on a row's own
/// content, never around a Section or a group of Sections: there it would turn the whole group
/// into a single row.
struct WholePointHeight: ViewModifier {
    @State private var height: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { value in
                height = value
            }
            .frame(minHeight: height > 0 ? (height - 0.001).rounded(.up) : nil)
    }
}

extension View {
    /// See `WholePointHeight`.
    func wholePointHeight() -> some View { modifier(WholePointHeight()) }
}

// MARK: - Project tile

/// A project's square tile: its color, and its icon or first letter.
struct ProjectTile: View {
    let project: Project
    var size: CGFloat = 38

    static let icons = [
        "folder", "chevron.left.forwardslash.chevron.right", "terminal", "globe", "iphone", "server.rack",
        "gamecontroller", "cpu", "doc.text", "paintbrush", "chart.bar", "book", "hammer", "ladybug",
        "sparkles", "cube", "cart", "music.note", "photo", "bolt",
    ]

    static func color(_ project: Project) -> Color {
        if let i = project.meta.colorIndex, Palette.tiles.indices.contains(i) { return Palette.tiles[i] }
        return Palette.color(for: project.name)
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: max(Radius.chip, size * 0.12))
                .fill(project.isGeneral ? Palette.tiles[0] : Self.color(project))
            if project.isGeneral {
                Image(systemName: "bubble.left")
                    .font(.system(size: size * 0.5, weight: .semibold))
            } else if let icon = project.meta.icon {
                Image(systemName: icon)
                    .font(.system(size: size * 0.46, weight: .medium))
            } else {
                Text(String(project.name.prefix(1)).uppercased())
                    .font(Typo.display(size * 0.62))
            }
        }
        .foregroundStyle(Color(uiColor: Color.hex(0xF2F2F2)))
        .frame(width: size, height: size)
    }
}
