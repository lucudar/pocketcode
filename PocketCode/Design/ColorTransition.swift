import SwiftUI
import UIKit

// MARK: - Colour change animation

/// Plays every colour change of the app (accent, dark tone, light / dark theme) as a circle of
/// the new colours spreading across the whole screen from the control that was tapped.
///
/// How it works: a snapshot of the screen as it was is laid over the app in a pass-through
/// window, the change is applied underneath at once, and a growing hole in the snapshot reveals
/// the live app. The app itself is never rebuilt, so open chats, scroll positions, sheets and the
/// navigation stack stay exactly as they were, and an agent reply keeps streaming underneath.
///
/// Quick taps stack: each new change snapshots the app (not the overlay) and slides that snapshot
/// under the ones still animating, so every circle keeps growing from where it started.
/// With Reduce Motion on, the old screen fades out instead; with the app's own
/// "Анимации" switch off, the change is instant.
@MainActor
enum ColorTransition {
    /// Time for the circle to cover the screen.
    static let revealDuration: CFTimeInterval = 0.6
    /// Time of the Reduce Motion crossfade.
    static let fadeDuration: TimeInterval = 0.3

    private static var overlay: OverlayWindow?

    /// Applies `change` and animates it from `point` (window coordinates; `nil` means the centre).
    static func run(from point: CGPoint?, animated: Bool = true, _ change: () -> Void) {
        guard animated,
              let window = appWindow(),
              let snapshot = window.snapshotView(afterScreenUpdates: false)
        else {
            change()
            return
        }

        let overlay = overlayWindow(over: window)
        let layer = UIView(frame: overlay.bounds)
        layer.isUserInteractionEnabled = false
        layer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        snapshot.frame = layer.bounds
        snapshot.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        layer.addSubview(snapshot)
        // Under the snapshots still animating: their circles keep growing over this one.
        overlay.root.insertSubview(layer, at: 0)

        // The new colours appear underneath in one step; the circle is the only motion.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { change() }

        if reduceMotion {
            fade(layer)
        } else {
            reveal(layer, from: origin(point, in: layer.bounds))
        }
    }

    // MARK: Geometry (pure, tested)

    /// The radius that covers `bounds` entirely from `point`: the distance to the farthest corner.
    nonisolated static func coverRadius(from point: CGPoint, in bounds: CGRect) -> CGFloat {
        let corners = [
            CGPoint(x: bounds.minX, y: bounds.minY), CGPoint(x: bounds.maxX, y: bounds.minY),
            CGPoint(x: bounds.minX, y: bounds.maxY), CGPoint(x: bounds.maxX, y: bounds.maxY),
        ]
        return corners.map { hypot($0.x - point.x, $0.y - point.y) }.max() ?? 0
    }

    /// Where the circle starts: the tapped point kept inside the screen, or the centre.
    nonisolated static func origin(_ point: CGPoint?, in bounds: CGRect) -> CGPoint {
        guard let point, point.x.isFinite, point.y.isFinite, !bounds.isEmpty else {
            return CGPoint(x: bounds.midX, y: bounds.midY)
        }
        return CGPoint(
            x: min(max(point.x, bounds.minX), bounds.maxX),
            y: min(max(point.y, bounds.minY), bounds.maxY)
        )
    }

    /// The centre of segment `index` of `count` equal segments laid out in `frame`.
    nonisolated static func segmentCenter(in frame: CGRect?, index: Int, count: Int) -> CGPoint? {
        guard let frame, !frame.isEmpty, count > 0, (0..<count).contains(index) else { return frame.map { CGPoint(x: $0.midX, y: $0.midY) } }
        let width = frame.width / CGFloat(count)
        return CGPoint(x: frame.minX + width * (CGFloat(index) + 0.5), y: frame.midY)
    }

    /// `bounds` with a round hole of `radius` at `center` (even-odd), the mask of the old screen.
    nonisolated static func holePath(_ bounds: CGRect, center: CGPoint, radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addRect(bounds)
        path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        return path
    }

    // MARK: Animations

    private static func reveal(_ view: UIView, from center: CGPoint) {
        let bounds = view.bounds
        // A little past the farthest corner, so the eased tail ends off screen.
        let radius = coverRadius(from: center, in: bounds) + 2
        let mask = CAShapeLayer()
        mask.frame = bounds
        mask.fillRule = .evenOdd
        mask.path = holePath(bounds, center: center, radius: radius)
        view.layer.mask = mask

        let grow = CABasicAnimation(keyPath: "path")
        grow.fromValue = holePath(bounds, center: center, radius: 0.5)
        grow.toValue = mask.path
        grow.duration = revealDuration
        // Starts briskly at the finger and settles softly at the edges.
        grow.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.0, 0.18, 1.0)

        CATransaction.begin()
        CATransaction.setCompletionBlock { finish(view) }
        mask.add(grow, forKey: "reveal")
        CATransaction.commit()
    }

    private static func fade(_ view: UIView) {
        UIView.animate(withDuration: fadeDuration, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
            view.alpha = 0
        } completion: { _ in
            finish(view)
        }
    }

    private static func finish(_ view: UIView) {
        view.removeFromSuperview()
        guard let overlay, overlay.root.subviews.isEmpty else { return }
        overlay.isHidden = true
        self.overlay = nil
    }

    // MARK: Windows

    private static var reduceMotion: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["PC_REDUCE_MOTION"] == "1" { return true }
        #endif
        return UIAccessibility.isReduceMotionEnabled
    }

    /// The window the person is looking at.
    private static func appWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active = scenes.filter { $0.activationState == .foregroundActive }
        let windows = (active.isEmpty ? scenes : active).flatMap(\.windows).filter { !($0 is OverlayWindow) && !$0.isHidden }
        return windows.first(where: \.isKeyWindow) ?? windows.first
    }

    private static func overlayWindow(over window: UIWindow) -> OverlayWindow {
        if let overlay, overlay.windowScene === window.windowScene {
            return overlay
        }
        overlay?.isHidden = true
        let made: OverlayWindow
        if let scene = window.windowScene {
            made = OverlayWindow(windowScene: scene)
        } else {
            made = OverlayWindow(frame: window.frame)
        }
        made.frame = window.frame
        // Just above the app, below the keyboard, which stays live.
        made.windowLevel = window.windowLevel + 1
        // The status bar keeps the old look until the old screen is gone.
        made.overrideUserInterfaceStyle = window.traitCollection.userInterfaceStyle
        made.controller.statusBarStyle = window.traitCollection.userInterfaceStyle == .dark ? .lightContent : .darkContent
        made.controller.statusBarHidden = window.windowScene?.statusBarManager?.isStatusBarHidden ?? false
        made.isHidden = false
        overlay = made
        return made
    }
}

/// A window that only shows pictures: every touch goes through to the app below it.
private final class OverlayWindow: UIWindow {
    let controller = OverlayController()
    var root: UIView { controller.view }

    override init(windowScene: UIWindowScene) {
        super.init(windowScene: windowScene)
        setUp()
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setUp()
    }

    required init?(coder: NSCoder) { nil }

    private func setUp() {
        backgroundColor = .clear
        isUserInteractionEnabled = false
        rootViewController = controller
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
}

private final class OverlayController: UIViewController {
    var statusBarStyle: UIStatusBarStyle = .default
    var statusBarHidden = false

    override func loadView() {
        let view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        self.view = view
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { statusBarStyle }
    override var prefersStatusBarHidden: Bool { statusBarHidden }
}

// MARK: - Where colour controls sit

/// Frames of the controls that change colours, so a change starts at the one that was tapped.
/// A plain reference: following them as the list scrolls never redraws the screen.
final class ColorOrigins {
    var frames: [String: CGRect] = [:]

    func center(_ key: String) -> CGPoint? {
        frames[key].map { CGPoint(x: $0.midX, y: $0.midY) }
    }
}

extension View {
    /// Records this control's frame on screen under `key`.
    func colorOrigin(_ key: String, in origins: ColorOrigins) -> some View {
        onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { frame in
            origins.frames[key] = frame
        }
    }
}
