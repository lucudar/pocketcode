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
                .environment(\.accent, Color.mono)
                .tint(Color.mono)
                .preferredColorScheme(settings.appearance.colorScheme)
        }
    }
}
