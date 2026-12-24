import SwiftUI

/// Keep the existing project-name format so previously collapsed projects stay collapsed.
/// Chats have their own boolean: an empty name cannot round-trip through newline splitting.
struct SidebarCollapseState: DynamicProperty {
    @AppStorage("pocketcode.sidebar.collapsed") private var projectsRaw = ""
    @AppStorage("pocketcode.sidebar.chatsCollapsed") var chatsCollapsed = false

    init(store: UserDefaults? = nil) {
        _projectsRaw = AppStorage(wrappedValue: "", "pocketcode.sidebar.collapsed", store: store)
        _chatsCollapsed = AppStorage(wrappedValue: false, "pocketcode.sidebar.chatsCollapsed", store: store)
    }

    private var projectNames: Set<String> {
        Set(projectsRaw.split(separator: "\n").map(String.init))
    }

    /// nil denotes the Chats section, both with and without project grouping.
    func isCollapsed(projectName: String?) -> Bool {
        projectName.map { projectNames.contains($0) } ?? chatsCollapsed
    }

    func toggle(projectName: String?) {
        guard let projectName else {
            chatsCollapsed.toggle()
            return
        }
        var names = projectNames
        if names.contains(projectName) { names.remove(projectName) } else { names.insert(projectName) }
        projectsRaw = names.sorted().joined(separator: "\n")
    }

    /// The button beside Projects deliberately never changes the Chats section.
    func setProjectsCollapsed(_ value: Bool, names: [String]) {
        var collapsed = projectNames
        for name in names {
            if value { collapsed.insert(name) } else { collapsed.remove(name) }
        }
        projectsRaw = collapsed.sorted().joined(separator: "\n")
    }
}
