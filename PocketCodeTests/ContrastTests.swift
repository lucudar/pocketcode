import SwiftUI
import UIKit
import XCTest
@testable import PocketCode

/// Small grey text and the brand marks must stay readable on every canvas, in both themes and
/// every dark tone (WCAG: 4.5:1 for text, 3:1 for marks and icons).
@MainActor
final class ContrastTests: XCTestCase {
    private let styles: [UIUserInterfaceStyle] = [.light, .dark]
    private let canvases: [(String, Color)] = [
        ("appBackground", .appBackground),
        ("sidebarBackground", .sidebarBackground),
        ("groupedBackground", .groupedBackground),
        ("cardBackground", .cardBackground),
    ]

    override func tearDown() {
        Appearance.tone = .navy
        super.tearDown()
    }

    func testTertiaryInkIsReadableOnEveryCanvas() {
        for tone in InterfaceTone.allCases {
            Appearance.tone = tone
            for style in styles {
                for (name, canvas) in canvases {
                    let ratio = contrast(Color.inkTertiary, on: canvas, style)
                    XCTAssertGreaterThanOrEqual(ratio, 4.5, "inkTertiary on \(name), \(tone) \(style == .dark ? "dark" : "light"): \(ratio)")
                }
            }
        }
    }

    func testBrandInkIsVisibleOnTheStage() {
        for tone in InterfaceTone.allCases {
            Appearance.tone = tone
            for style in styles {
                for accent in AccentChoice.pickable {
                    let ratio = contrast(accent.ink, on: .appBackground, style)
                    XCTAssertGreaterThanOrEqual(ratio, 3, "\(accent.rawValue) ink, \(tone) \(style == .dark ? "dark" : "light"): \(ratio)")
                }
            }
        }
    }

    // MARK: - Helpers

    private func rgba(_ color: Color, _ style: UIUserInterfaceStyle) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        let resolved = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b, a)
    }

    private func luminance(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGFloat {
        func channel(_ c: CGFloat) -> CGFloat {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
    }

    /// Contrast of `color` (blended over the canvas when translucent) against the canvas.
    private func contrast(_ color: Color, on canvas: Color, _ style: UIUserInterfaceStyle) -> CGFloat {
        let fg = rgba(color, style)
        let bg = rgba(canvas, style)
        let r = fg.r * fg.a + bg.r * (1 - fg.a)
        let g = fg.g * fg.a + bg.g * (1 - fg.a)
        let b = fg.b * fg.a + bg.b * (1 - fg.a)
        let l1 = luminance(r, g, b)
        let l2 = luminance(bg.r, bg.g, bg.b)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }
}
