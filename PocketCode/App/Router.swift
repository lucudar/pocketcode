import SwiftUI

enum Route: Hashable {
    case project(Project)
    case localChat(Project, String)
    case files(Project, URL)
    case fileEditor(Project, URL)
    case server(ServerConfig)
    case remoteChat(ServerConfig, OCSession)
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
        case .project(let project):
            ProjectView(project: project)
        case .localChat(let project, let sessionID):
            LocalChatScreen(project: project, sessionID: sessionID)
        case .files(let project, let dir):
            FileBrowserView(project: project, dir: dir)
        case .fileEditor(let project, let url):
            FileEditorView(project: project, url: url)
        case .server(let server):
            ServerView(server: server)
        case .remoteChat(let server, let session):
            RemoteChatScreen(server: server, session: session)
        case .remoteFiles(let server, let path):
            RemoteFilesView(server: server, path: path)
        case .remoteFile(let server, let path):
            RemoteFileView(server: server, path: path)
        }
    }
}
