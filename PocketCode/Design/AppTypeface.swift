import CoreText
import SwiftUI
import UIKit

// MARK: - The main typeface

/// The app's type pair, after Hermes: Golos Text for everything that used to be SF Pro (chat text,
/// lists, buttons, forms, navigation titles), Oswald Light for the display titles. Code stays SF Mono.
/// As in Hermes, ordinary text is set one step heavier (Medium) so it holds up on the dark canvas.
///
/// How it reaches every screen without touching the views: the `Font` extension below declares
/// `.body`, `.footnote`, … and `.system(size:weight:design:)` again in this module. Swift prefers a
/// module's own declarations over the identical ones it imports, so every `.font(.body)` in the app
/// resolves here. Monospaced, rounded and serif requests still get the system faces.
///
/// To swap a family: put its static faces (`<Family>-Regular/Medium/SemiBold/Bold.ttf`, or
/// `<Family>-Light.ttf` for the display face) and licence (`<Family>-OFL.txt`) into `Resources/Fonts`
/// and change `family` / `displayFamily`. Nothing else names the fonts.
enum AppTypeface {
    /// PostScript prefix of the faces (Golos Text). Files are named the same way.
    static let family = "GolosText"
    /// The display face: H1s, panel titles, the wordmark and the letter tiles.
    static let displayFamily = "Oswald"
    /// Oswald is taller and wider than SF Compressed at the same size; this keeps cap height and
    /// line length close to the titles' old space.
    static let displayScale: CGFloat = 0.86

    /// Registers the bundled faces and styles the UIKit bars. Call once at launch, before any view.
    /// If a file is missing, `Font.custom` falls back to the system face, so text never disappears.
    static func install() {
        let urls = ["ttf", "otf"].flatMap { Bundle.main.urls(forResourcesWithExtension: $0, subdirectory: nil) ?? [] }
        for url in urls where [family, displayFamily].contains(where: { url.lastPathComponent.hasPrefix($0 + "-") }) {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        styleUIKit()
    }

    static var isAvailable: Bool { UIFont(name: faceName(.regular), size: 12) != nil }

    /// PostScript name of the face for a requested weight. Regular and lighter get Medium (the Hermes
    /// rule for text on dark); heavier weights get their own face.
    static func faceName(_ weight: Font.Weight) -> String {
        let order: [Font.Weight] = [.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black]
        let rank = order.firstIndex(of: weight) ?? 3
        let face: String
        switch rank {
        case ...3: face = "Medium"
        case 4: face = "Medium"
        case 5: face = "SemiBold"
        default: face = "Bold"
        }
        return "\(family)-\(face)"
    }

    /// A text style in the main face: same size as the system style, scales with Dynamic Type
    /// and with Settings → Interface → Размер текста.
    static func font(_ style: Font.TextStyle) -> Font {
        let (size, weight) = metrics(style)
        return .custom(faceName(weight), size: size, relativeTo: style)
    }

    /// A fixed point size, like `.system(size:)`: does not scale. Other designs stay system faces.
    static func fixed(_ size: CGFloat, weight: Font.Weight, design: Font.Design) -> Font {
        if design == .default {
            return .custom(faceName(weight), fixedSize: size)
        }
        return Font(systemUIFont(size, weight: weight, design: design) as CTFont)
    }

    /// The display face (Oswald Light) at a nominal SF Compressed size. Fixed size, like before.
    static func display(_ size: CGFloat) -> Font {
        .custom("\(displayFamily)-Light", fixedSize: (size * displayScale).rounded())
    }

    /// The UIKit font for a text style, scaled with the system text size.
    static func uiFont(_ style: UIFont.TextStyle, size: CGFloat, weight: Font.Weight) -> UIFont {
        let base = UIFont(name: faceName(weight), size: size) ?? .systemFont(ofSize: size, weight: uiWeight(weight))
        return UIFontMetrics(forTextStyle: style).scaledFont(for: base)
    }

    /// SF at a given size, weight and design: for the few places that must stay in the system face.
    static func systemUIFont(_ size: CGFloat, weight: Font.Weight, design: Font.Design = .default, width: UIFont.Width? = nil) -> UIFont {
        var font = width.map { UIFont.systemFont(ofSize: size, weight: uiWeight(weight), width: $0) }
            ?? UIFont.systemFont(ofSize: size, weight: uiWeight(weight))
        var systemDesign: UIFontDescriptor.SystemDesign?
        switch design {
        case .monospaced: systemDesign = .monospaced
        case .rounded: systemDesign = .rounded
        case .serif: systemDesign = .serif
        default: systemDesign = nil
        }
        if let systemDesign, let descriptor = font.fontDescriptor.withDesign(systemDesign) {
            font = UIFont(descriptor: descriptor, size: size)
        }
        return font
    }

    private static func uiWeight(_ weight: Font.Weight) -> UIFont.Weight {
        switch weight {
        case .ultraLight: return .ultraLight
        case .thin: return .thin
        case .light: return .light
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        case .black: return .black
        default: return .regular
        }
    }

    /// Sizes of the system text styles at the default text size.
    private static func metrics(_ style: Font.TextStyle) -> (CGFloat, Font.Weight) {
        switch style {
        case .largeTitle: return (34, .regular)
        case .title: return (28, .regular)
        case .title2: return (22, .regular)
        case .title3: return (20, .regular)
        case .headline: return (17, .semibold)
        case .subheadline: return (15, .regular)
        case .callout: return (16, .regular)
        case .footnote: return (13, .regular)
        case .caption: return (12, .regular)
        case .caption2: return (11, .regular)
        default: return (17, .regular)
        }
    }

    /// Navigation titles, bar buttons, segmented pickers and search fields are UIKit views.
    private static func styleUIKit() {
        guard isAvailable else { return }
        let nav = UINavigationBar.appearance()
        nav.titleTextAttributes = [.font: uiFont(.headline, size: 17, weight: .semibold)]
        nav.largeTitleTextAttributes = [.font: uiFont(.largeTitle, size: 34, weight: .bold)]
        for state in [UIControl.State.normal, .highlighted, .disabled] {
            UIBarButtonItem.appearance().setTitleTextAttributes([.font: uiFont(.body, size: 17, weight: .regular)], for: state)
        }
        let segmented = UISegmentedControl.appearance()
        segmented.setTitleTextAttributes([.font: uiFont(.footnote, size: 13, weight: .medium)], for: .normal)
        segmented.setTitleTextAttributes([.font: uiFont(.footnote, size: 13, weight: .semibold)], for: .selected)
        UITextField.appearance(whenContainedInInstancesOf: [UISearchBar.self]).font = uiFont(.body, size: 17, weight: .regular)
    }
}

// MARK: - Routing the system names to the main face

// These shadow SwiftUI's declarations of the same name inside this module (see AppTypeface).
extension Font {
    static var largeTitle: Font { AppTypeface.font(.largeTitle) }
    static var title: Font { AppTypeface.font(.title) }
    static var title2: Font { AppTypeface.font(.title2) }
    static var title3: Font { AppTypeface.font(.title3) }
    static var headline: Font { AppTypeface.font(.headline) }
    static var subheadline: Font { AppTypeface.font(.subheadline) }
    static var body: Font { AppTypeface.font(.body) }
    static var callout: Font { AppTypeface.font(.callout) }
    static var footnote: Font { AppTypeface.font(.footnote) }
    static var caption: Font { AppTypeface.font(.caption) }
    static var caption2: Font { AppTypeface.font(.caption2) }

    static func system(size: CGFloat, weight: Font.Weight? = nil, design: Font.Design? = nil) -> Font {
        AppTypeface.fixed(size, weight: weight ?? .regular, design: design ?? .default)
    }

    // SwiftUI has both forms; keeping both here (one disfavored) makes every call resolve to this module.
    @_disfavoredOverload
    static func system(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        AppTypeface.fixed(size, weight: weight, design: design)
    }
}
