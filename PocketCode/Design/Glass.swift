import SwiftUI

// MARK: - Liquid Glass

/// Background for floating surfaces (composer, chips, banners, buttons).
///
/// - iOS 26 with glass on: Apple's Liquid Glass, which refracts the content under it and reacts to touch.
/// - Older systems with glass on: a frosted material with a hairline edge.
/// - Glass off: the flat Hermes surface color.
private struct GlassSurface<S: Shape>: ViewModifier {
    let shape: S
    var tint: Color?
    var interactive: Bool
    var fallback: Color
    var stroke: Bool
    @Environment(\.ui) private var ui

    @ViewBuilder
    func body(content: Content) -> some View {
        if ui.glass {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                if interactive {
                    // Touch response needs the glass to wrap the control. Only the chat's
                    // "down" button is interactive, and it is not on screen during a colour change.
                    content.glassEffect(glass, in: shape)
                } else {
                    // The glass is a sibling behind the content, not a wrapper: the text and icons
                    // on it switch colour at once, and the flat cover (GlassVeil) above the glass
                    // hides the glass's own slow light / dark change.
                    content.background {
                        ZStack {
                            Color.clear.glassEffect(glass, in: shape)
                            if tint == nil { GlassVeilFill(shape: shape, color: fallback) }
                        }
                    }
                }
            } else {
                frosted(content)
            }
            #else
            frosted(content)
            #endif
        } else {
            content
                .background(fallback, in: shape)
                .overlay {
                    if stroke { shape.stroke(Color.hairline, lineWidth: 1) }
                }
        }
    }

    private func frosted(_ content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: shape)
            .background(fallback.opacity(0.35), in: shape)
            .overlay(shape.stroke(Color.hairline, lineWidth: 1))
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private var glass: Glass {
        var value = Glass.regular
        if let tint { value = value.tint(tint) }
        if interactive { value = value.interactive() }
        return value
    }
    #endif
}

/// Covers Liquid Glass with its flat final colour while a light / dark switch plays.
///
/// The system draws glass and animates its light / dark change on its own, after the app has
/// switched, over about half a second: inside the colour circle (ColorTransition) a field would
/// still look grey or dark. Under the content and over the glass, this fill already has the new
/// colour; once the glass has settled, it fades out and the glass shows again. The views
/// themselves are never replaced, so a field keeps its text, focus and keyboard.
@MainActor
@Observable
final class GlassVeil {
    static let shared = GlassVeil()

    /// How much of the flat colour covers the glass: 1 during a switch, 0 otherwise.
    private(set) var opacity: Double = 0
    private var holds = 0

    /// Covers the glass at once. Each `hold` is undone by one `release`; quick switches stack.
    func hold() {
        holds += 1
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { opacity = 1 }
    }

    /// Undoes one `hold`; the last one fades the cover out over `fade` seconds.
    func release(fade: TimeInterval = 0) {
        guard holds > 0 else { return }
        holds -= 1
        guard holds == 0 else { return }
        if fade > 0 {
            withAnimation(.easeOut(duration: fade)) { opacity = 0 }
        } else {
            opacity = 0
        }
    }

    /// Undoes one `hold` after `delay` seconds.
    func release(after delay: TimeInterval, fade: TimeInterval) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(delay, 0) * 1_000_000_000))
            release(fade: fade)
        }
    }
}

/// The flat cover of one glass shape (see `GlassVeil`). Its own view, so only these redraw.
private struct GlassVeilFill<S: Shape>: View {
    let shape: S
    let color: Color

    var body: some View {
        let opacity = GlassVeil.shared.opacity
        if opacity > 0 {
            shape.fill(color).opacity(opacity).allowsHitTesting(false)
        }
    }
}

extension View {
    /// A Liquid Glass (or fallback) background in `shape`. See `GlassSurface`.
    func glassSurface<S: Shape>(
        _ shape: S,
        tint: Color? = nil,
        interactive: Bool = false,
        fallback: Color = .surface,
        stroke: Bool = true
    ) -> some View {
        modifier(GlassSurface(shape: shape, tint: tint, interactive: interactive, fallback: fallback, stroke: stroke))
    }

    /// The navigation bar background: left to the system on iOS 26 with glass (so it draws its own
    /// glass and scroll-edge blur), the app background otherwise.
    func navBarBackground() -> some View {
        modifier(NavBarBackground())
    }
}

private struct NavBarBackground: ViewModifier {
    @Environment(\.ui) private var ui

    @ViewBuilder
    func body(content: Content) -> some View {
        if ui.glassActive {
            content
        } else {
            content.toolbarBackground(Color.appBackground, for: .navigationBar)
        }
    }
}

/// Groups glass shapes so they blend into each other when close (iOS 26); a plain container elsewhere.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder let content: () -> Content
    @Environment(\.ui) private var ui

    var body: some View {
        #if compiler(>=6.2)
        if ui.glass {
            if #available(iOS 26.0, *) {
                GlassEffectContainer(spacing: spacing) { content() }
            } else {
                content()
            }
        } else {
            content()
        }
        #else
        content()
        #endif
    }
}

/// A round icon button on glass, like the system's floating controls.
struct GlassIconButton: View {
    let icon: String
    var size: CGFloat = 36
    var label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(Color.ink)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .glassSurface(Circle(), interactive: true, fallback: .surface)
        .accessibilityLabel(label)
    }
}

/// Corner radii that grow a little when Liquid Glass is drawn: glass reads best with soft shapes.
extension InterfacePrefs {
    var composerRadius: CGFloat { glassActive ? 26 : Radius.composer }
    var floatingRadius: CGFloat { glassActive ? 20 : Radius.floating }
    var chipRadius: CGFloat { glassActive ? 16 : Radius.surface }
}
