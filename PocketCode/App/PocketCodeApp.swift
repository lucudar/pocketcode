import SwiftUI

@main
struct PocketCodeApp: App {
    @StateObject private var settings = SettingsStore()
    @StateObject private var projects = ProjectStore()

    var body: some Scene {
        WindowGroup {
            AppShell()
                .environmentObject(settings)
                .environmentObject(projects)
                .brand(settings.accent)
                .foregroundStyle(Color.ink)
                .preferredColorScheme(settings.appearance.colorScheme)
        }
    }
}
