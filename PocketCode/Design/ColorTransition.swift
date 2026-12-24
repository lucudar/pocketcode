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
    /// With Reduce Motion, how long the old screen stays on a light / dark switch before it fades:
    /// the navigation bar's back button and title take this long to take the new look.
    static let systemSettle: TimeInterval = 0.4
    /// How long glass stays covered by its flat colour after the old screen is gone (`GlassVeil`),
    /// and how long the cover then takes to fade.
    static let glassSettle: TimeInterval = 0.3
    static let glassFade: TimeInterval = 0.35

    private static var overlay: OverlayWindow?

    /// Applies `change` and animates it from `point` (window coordinates; `nil` means the centre).
    /// `style` is the light / dark look the change switches to (`.unspecified` for the system's),
    /// or `nil` when the change keeps the current one.
    static func run(from point: CGPoint?, style: UIUserInterfaceStyle? = nil, animated: Bool = true, _ change: () -> Void) {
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
        let center = origin(point, in: layer.bounds)

        guard let style else {
            // The new colours appear underneath in one step; the circle is the only motion.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { change() }
            start(layer, from: center, statusBar: nil)
            return
        }

        // Light <-> dark: the system's own views (glass fields and buttons, the navigation bar and
        // its title) would fade to the new look on their own over about 0.4 s, inside a circle
        // that already shows the new colours. So the switch happens with UIKit animations off, the
        // fades the system still starts are settled at once, and the circle starts only once the
        // app below has the new look everywhere. The status bar flips as the circle reaches it.
        // Liquid Glass animates its switch in the system renderer, out of the app's reach: it is
        // covered by its flat new colour until it has settled (GlassVeil).
        let target = resolved(style, in: window)
        let wasEnabled = UIView.areAnimationsEnabled
        UIView.setAnimationsEnabled(false)
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            GlassVeil.shared.hold()
            change()
        }
        AppearanceSettler(window: window, target: target, restoreAnimations: wasEnabled) {
            start(layer, from: center, statusBar: target)
        }.begin()
    }

    /// The light / dark look `style` gives in `window`'s screen (`.unspecified` follows the system).
    private static func resolved(_ style: UIUserInterfaceStyle, in window: UIWindow) -> UIUserInterfaceStyle {
        if style != .unspecified { return style }
        let system = (window.windowScene?.screen ?? UIScreen.main).traitCollection.userInterfaceStyle
        return system == .unspecified ? .light : system
    }

    private static func start(_ layer: UIView, from center: CGPoint, statusBar style: UIUserInterfaceStyle?) {
        if reduceMotion {
            let hold = style == nil ? 0 : systemSettle
            fade(layer, after: hold)
            if let style {
                flipStatusBar(to: style, after: hold + fadeDuration / 2)
                GlassVeil.shared.release(after: hold + fadeDuration + glassSettle, fade: glassFade)
            }
        } else {
            reveal(layer, from: center)
            if style != nil {
                GlassVeil.shared.release(after: revealDuration + glassSettle, fade: glassFade)
            }
            if let style, let window = layer.window {
                let bar = window.windowScene?.statusBarManager?.statusBarFrame ?? .zero
                let point = CGPoint(x: bar.isEmpty ? layer.bounds.midX : bar.midX, y: bar.isEmpty ? 0 : bar.midY)
                let progress = hypot(point.x - center.x, point.y - center.y) / (coverRadius(from: center, in: layer.bounds) + 2)
                flipStatusBar(to: style, after: revealDuration * easedTime(forProgress: progress))
            }
        }
    }

    /// Shows the status bar in `style` after `delay`, without the system's fade.
    private static func flipStatusBar(to style: UIUserInterfaceStyle, after delay: TimeInterval) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(delay, 0) * 1_000_000_000))
            guard let overlay else { return }
            UIView.performWithoutAnimation {
                overlay.overrideUserInterfaceStyle = style
                overlay.controller.statusBarStyle = style == .dark ? .lightContent : .darkContent
                overlay.controller.setNeedsStatusBarAppearanceUpdate()
            }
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

    /// The share of the reveal's time at which the circle has covered `progress` of its radius,
    /// following the reveal's timing curve.
    nonisolated static func easedTime(forProgress progress: CGFloat) -> Double {
        let p = Double(min(max(progress, 0), 1))
        let (x1, y1, x2, y2) = timing
        func bezier(_ s: Double, _ a: Double, _ b: Double) -> Double {
            3 * (1 - s) * (1 - s) * s * a + 3 * (1 - s) * s * s * b + s * s * s
        }
        var low = 0.0, high = 1.0
        for _ in 0..<40 {
            let mid = (low + high) / 2
            if bezier(mid, y1, y2) < p { low = mid } else { high = mid }
        }
        return bezier((low + high) / 2, x1, x2)
    }

    /// The reveal's timing curve: starts briskly at the finger and settles softly at the edges.
    nonisolated static let timing: (Double, Double, Double, Double) = (0.32, 0.0, 0.18, 1.0)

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
        grow.timingFunction = CAMediaTimingFunction(
            controlPoints: Float(timing.0), Float(timing.1), Float(timing.2), Float(timing.3)
        )

        CATransaction.begin()
        CATransaction.setCompletionBlock { finish(view) }
        mask.add(grow, forKey: "reveal")
        CATransaction.commit()
    }

    private static func fade(_ view: UIView, after delay: TimeInterval) {
        UIView.animate(withDuration: fadeDuration, delay: delay, options: [.curveEaseInOut, .allowUserInteraction]) {
            view.alpha = 0
        } completion: { _ in
            finish(view)
        }
    }

    private static func finish(_ view: UIView) {
        view.removeFromSuperview()
        guard let overlay, overlay.root.subviews.isEmpty else { return }
        UIView.performWithoutAnimation { overlay.isHidden = true }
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

/// Holds a light / dark switch until the app shows the new look everywhere: waits, frame by
/// frame, for the window to take the new style (at most a few frames), settles the fades the
/// system starts for it, then calls `ready`, and keeps settling briefly after.
@MainActor
private final class AppearanceSettler: NSObject {
    private weak var window: UIWindow?
    private let target: UIUserInterfaceStyle
    private let restoreAnimations: Bool
    private var ready: (() -> Void)?
    private var link: CADisplayLink?
    private var retained: AppearanceSettler?
    private var began: CFTimeInterval = 0
    private var switchedAt: CFTimeInterval?

    /// Longest wait for the switch before the circle starts anyway.
    private static let maxWait: CFTimeInterval = 0.25
    /// How long fades started by the switch keep being settled.
    private static let settleFor: CFTimeInterval = 0.45

    init(window: UIWindow, target: UIUserInterfaceStyle, restoreAnimations: Bool, ready: @escaping () -> Void) {
        self.window = window
        self.target = target
        self.restoreAnimations = restoreAnimations
        self.ready = ready
        super.init()
    }

    func begin() {
        retained = self
        began = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        guard let window else { return end() }
        window.layoutIfNeeded()
        Self.settle(window.layer)

        guard let switchedAt else {
            if window.traitCollection.userInterfaceStyle == target || now - began > Self.maxWait {
                // One more frame with UIKit animations off, so every view catches up, then go.
                switchedAt = now
            }
            return
        }
        if let ready {
            if restoreAnimations { UIView.setAnimationsEnabled(true) }
            self.ready = nil
            ready()
        }
        if now - switchedAt > Self.settleFor { end() }
    }

    private func end() {
        link?.invalidate()
        link = nil
        if let ready {
            if restoreAnimations { UIView.setAnimationsEnabled(true) }
            self.ready = nil
            ready()
        }
        retained = nil
    }

    /// Jumps the one-off appearance animations in `layer`'s tree to their end. Movement (position,
    /// size, transforms) and repeating animations such as spinners are left alone.
    private static func settle(_ layer: CALayer) {
        for key in layer.animationKeys() ?? [] {
            if let animation = layer.animation(forKey: key), isAppearance(animation) {
                layer.removeAnimation(forKey: key)
            }
        }
        layer.sublayers?.forEach(settle)
    }

    private static func isAppearance(_ animation: CAAnimation) -> Bool {
        if animation.repeatCount > 1 || animation.repeatCount == .infinity || animation.repeatDuration > 0 || animation.autoreverses {
            return false
        }
        if animation is CATransition { return true }
        if let group = animation as? CAAnimationGroup {
            return (group.animations ?? []).allSatisfy(isAppearance)
        }
        guard let path = (animation as? CAPropertyAnimation)?.keyPath else { return false }
        let geometry = ["position", "bounds", "transform", "anchorPoint", "frame", "sublayerTransform", "zPosition", "cornerRadius"]
        return !geometry.contains { path.hasPrefix($0) }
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
