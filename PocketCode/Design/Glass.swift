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
                content.glassEffect(glass, in: shape)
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
