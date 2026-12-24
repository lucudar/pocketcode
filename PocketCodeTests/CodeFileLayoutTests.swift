#if canImport(UIKit)
import XCTest
import SwiftUI
import UIKit
@testable import PocketCode

/// Exercise the real SwiftUI view on the simulator, not a copy of its layout math.
final class CodeFileLayoutTests: XCTestCase {
    @MainActor
    func testShortFileStartsAtTopLeadingInBothThemesAndOrientations() async throws {
        for style in [UIUserInterfaceStyle.light, .dark] {
            for size in [CGSize(width: 320, height: 480), CGSize(width: 640, height: 240)] {
                let (window, host) = try await host(text: "hello", size: size, style: style)
                defer { window.isHidden = true }
                let scroll = try XCTUnwrap(findScroll(in: host.view))
                XCTAssertEqual(scroll.bounds.width, size.width, accuracy: 1)
                XCTAssertEqual(scroll.bounds.height, size.height, accuracy: 1)

                // Rasterize the actual view at 1x. All glyphs must be near the
                // top-left, not in the middle of an otherwise empty viewport.
                let ink = try inkBounds(of: host.view, size: size)
                XCTAssertLessThan(ink.minX, 45, "\(style), \(size)")
                XCTAssertLessThan(ink.minY, 30, "\(style), \(size)")
                XCTAssertLessThan(ink.maxY, 60, "\(style), \(size)")
            }
        }
    }

    @MainActor
    func testLongWideFileKeepsBothScrollAxes() async throws {
        let text = Array(repeating: String(repeating: "W", count: 160), count: 100).joined(separator: "\n")
        let (window, host) = try await host(text: text, size: CGSize(width: 320, height: 480), style: .light)
        defer { window.isHidden = true }
        let scroll = try XCTUnwrap(findScroll(in: host.view))
        XCTAssertGreaterThan(scroll.contentSize.width, scroll.bounds.width * 2)
        XCTAssertGreaterThan(scroll.contentSize.height, scroll.bounds.height * 2)
        let end = CGPoint(x: scroll.contentSize.width - scroll.bounds.width,
                          y: scroll.contentSize.height - scroll.bounds.height)
        scroll.setContentOffset(end, animated: false)
        XCTAssertEqual(scroll.contentOffset.x, end.x, accuracy: 1)
        XCTAssertEqual(scroll.contentOffset.y, end.y, accuracy: 1)
    }

    @MainActor
    private func host(text: String, size: CGSize, style: UIUserInterfaceStyle) async throws
        -> (UIWindow, UIHostingController<AnyView>) {
        let host = UIHostingController(rootView: AnyView(
            CodeFileView(text: text, language: "text").ignoresSafeArea()
        ))
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.overrideUserInterfaceStyle = style
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        // Allow SwiftUI's scroll host and async highlighting to finish a frame.
        try await Task.sleep(nanoseconds: 200_000_000)
        host.view.layoutIfNeeded()
        return (window, host)
    }

    @MainActor
    private func findScroll(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView { return scroll }
        for subview in view.subviews {
            if let scroll = findScroll(in: subview) { return scroll }
        }
        return nil
    }

    @MainActor
    private func inkBounds(of view: UIView, size: CGSize) throws -> CGRect {
        let width = Int(size.width), height = Int(size.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        return try pixels.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            view.layer.render(in: context)
            let data = bytes.bindMemory(to: UInt8.self)
            let sample = ((height - 4) * width + width - 4) * 4
            var left = width, top = height, right = -1, bottom = -1
            for y in 0..<height {
                for x in 0..<width {
                    let i = (y * width + x) * 4
                    let contrast = (0..<3).map { abs(Int(data[i + $0]) - Int(data[sample + $0])) }.max() ?? 0
                    if contrast > 35 {
                        left = min(left, x); right = max(right, x)
                        top = min(top, y); bottom = max(bottom, y)
                    }
                }
            }
            XCTAssertGreaterThanOrEqual(right, left, "Expected rendered code glyphs")
            return CGRect(x: left, y: top, width: max(0, right - left + 1), height: max(0, bottom - top + 1))
        }
    }
}
#endif
