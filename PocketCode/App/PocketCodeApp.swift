import SwiftUI

@main
struct PocketCodeApp: App {
    @StateObject private var settings = SettingsStore()
    @StateObject private var projects = ProjectStore()

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(settings)
                .environmentObject(projects)
                .environment(\.accent, settings.accent.color)
                .tint(settings.accent.color)
                .preferredColorScheme(settings.appearance.colorScheme)
        }
    }
}
