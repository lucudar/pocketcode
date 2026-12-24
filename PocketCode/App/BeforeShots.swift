import SwiftUI

/// Screenshot branch only, never merged: scrolls the old long settings to PC_SCROLL.
enum BeforeShots {
    @MainActor
    static func scroll(_ proxy: ScrollViewProxy) async {
        guard let id = ProcessInfo.processInfo.environment["PC_SCROLL"], !id.isEmpty else { return }
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: 0.2))
    }
}
