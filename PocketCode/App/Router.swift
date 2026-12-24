import SwiftUI

enum Route: Hashable {
    case projects
    case servers
    case settings
    case interface
    case settingsPage(SettingsPage)
    case project(Project)
    case projectSettings(Project)
    case projectInstructions(Project)
    case github(Project)
    case files(Project, URL)
    case fileEditor(Project, URL)
    case server(ServerConfig)
    case remoteFiles(ServerConfig, String)
    case remoteFile(ServerConfig, String)
}

@MainActor
final class Router: ObservableObject {
    @Published var path = NavigationPath()

    func push(_ route: Route) {
        path.append(route)
    }

    func popToRoot() {
        path = NavigationPath()
    }
}

struct RouteView: View {
    let route: Route

    var body: some View {
        switch route {
        case .projects:
            ProjectsListView()
        case .servers:
            ServersListView()
        case .settings:
            SettingsView()
        case .interface:
            InterfaceSettingsView()
        case .settingsPage(let page):
            SettingsPageView(page: page)
        case .project(let project):
            ProjectView(project: project)
        case .projectSettings(let project):
            ProjectSettingsView(project: project)
        case .projectInstructions(let project):
            ProjectInstructionsView(project: project)
        case .github(let project):
            GitHubSyncView(project: project)
        case .files(let project, let dir):
            FileBrowserView(project: project, dir: dir)
        case .fileEditor(let project, let url):
            FileEditorView(project: project, url: url)
        case .server(let server):
            ServerView(server: server)
        case .remoteFiles(let server, let path):
            RemoteFilesView(server: server, path: path)
        case .remoteFile(let server, let path):
            RemoteFileView(server: server, path: path)
        }
    }
}
