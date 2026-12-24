import SwiftUI

/// The app's `Section`. It shadows SwiftUI's in this module, so every `Section` in the views
/// comes through here without touching them.
///
/// Why: the root view sets `.font(.body)` so that text without its own font is set in the app
/// face (`AppTypeface`). Lists only style section headers and footers when no font is set
/// around them, so with the root font they would render at body size. Here headers get
/// `.headline` and footers `.footnote` back, in the app face; the system still colours them.
/// Fonts set inside a header or footer win, as before.
///
/// Headers and footers are also rounded up to whole points (`wholePointHeight`). With the app
/// face their natural height is fractional (40.67 pt for a one-line header), and the list then
/// places a section's first row a third of a point higher than the next one expects: between the
/// first and second row a one-pixel strip of the page showed through the card. Rounding the
/// headers keeps the rows contiguous; the extra is at most a third of a point.
struct Section<Content: View, Header: View, Footer: View>: View {
    private let content: Content
    private let header: Header
    private let footer: Footer

    var body: some View {
        if Header.self == EmptyView.self && Footer.self == EmptyView.self {
            SwiftUI.Section { content }
        } else if Header.self == EmptyView.self {
            SwiftUI.Section { content } footer: { footer.font(.footnote).wholePointHeight() }
        } else if let title = header as? Text {
            // `Text.font` keeps it a `Text`; menus that need a plain `Text` title use `SwiftUI.Section`
            // directly (see ChatView), because the rounding below makes it a view.
            if Footer.self == EmptyView.self {
                SwiftUI.Section { content } header: { title.font(.headline).wholePointHeight() }
            } else {
                SwiftUI.Section { content } header: { title.font(.headline).wholePointHeight() } footer: { footer.font(.footnote).wholePointHeight() }
            }
        } else if Footer.self == EmptyView.self {
            SwiftUI.Section { content } header: { header.font(.headline).wholePointHeight() }
        } else {
            SwiftUI.Section { content } header: { header.font(.headline).wholePointHeight() } footer: { footer.font(.footnote).wholePointHeight() }
        }
    }

    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer) {
        self.content = content()
        self.header = header()
        self.footer = footer()
    }
}

extension Section where Footer == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header) {
        self.init(content: content, header: header, footer: { EmptyView() })
    }
}

extension Section where Header == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.init(content: content, header: { EmptyView() }, footer: footer)
    }
}

extension Section where Header == EmptyView, Footer == EmptyView {
    init(@ViewBuilder content: () -> Content) {
        self.init(content: content, header: { EmptyView() }, footer: { EmptyView() })
    }
}

extension Section where Header == Text, Footer == EmptyView {
    init(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { Text(titleKey) }, footer: { EmptyView() })
    }

    @_disfavoredOverload
    init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { Text(title) }, footer: { EmptyView() })
    }
}

/// Rounds a header or footer up to the next whole point. It measures the content's own height,
/// so it follows Dynamic Type both ways and never grows on its own.
private struct WholePointHeight: ViewModifier {
    @State private var height: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .frame(minHeight: height > 0 ? (height - 0.001).rounded(.up) : nil)
    }
}

private extension View {
    func wholePointHeight() -> some View { modifier(WholePointHeight()) }
}
