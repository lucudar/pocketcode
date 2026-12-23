import SwiftUI

@main
struct PocketCodeApp: App {
    @StateObject private var settings = SettingsStore()
    @StateObject private var projects = ProjectStore()

    init() {
        AppTypeface.install()
    }

    var body: some Scene {
        WindowGroup {
            AppShell()
                .environmentObject(settings)
                .environmentObject(projects)
                .brand(settings.accent)
                .interfacePrefs(settings.ui)
                .foregroundStyle(Color.ink)
                // Text without its own font (form rows, toggles, buttons) takes the main face.
                .font(.body)
                .preferredColorScheme(settings.appearance.colorScheme)
        }
    }
}
