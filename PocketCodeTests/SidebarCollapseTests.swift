import XCTest
@testable import PocketCode

final class SidebarCollapseTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suite = "sidebar-collapse-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
    }

    func testChatsCollapseAndExpandSurviveRecreatingState() {
        let state = SidebarCollapseState(store: defaults)
        XCTAssertFalse(state.isCollapsed(projectName: nil))
        state.toggle(projectName: nil)
        XCTAssertTrue(SidebarCollapseState(store: defaults).isCollapsed(projectName: nil))
        SidebarCollapseState(store: defaults).toggle(projectName: nil)
        XCTAssertFalse(SidebarCollapseState(store: defaults).isCollapsed(projectName: nil))
    }

    func testUpgradePreservesPreviouslyCollapsedProjects() {
        // A leading newline may have been saved by the old, broken Chats toggle.
        let oldRaw = "\nWeather App\nБот"
        defaults.set(oldRaw, forKey: "pocketcode.sidebar.collapsed")
        let state = SidebarCollapseState(store: defaults)
        XCTAssertTrue(state.isCollapsed(projectName: "Weather App"))
        XCTAssertTrue(state.isCollapsed(projectName: "Бот"))
        XCTAssertFalse(state.isCollapsed(projectName: nil))
        state.toggle(projectName: nil)
        XCTAssertEqual(defaults.string(forKey: "pocketcode.sidebar.collapsed"), oldRaw)
        let reloaded = SidebarCollapseState(store: defaults)
        XCTAssertTrue(reloaded.isCollapsed(projectName: nil))
        XCTAssertTrue(reloaded.isCollapsed(projectName: "Weather App"))
        XCTAssertTrue(reloaded.isCollapsed(projectName: "Бот"))
    }

    func testProjectBulkActionDoesNotChangeChats() {
        let state = SidebarCollapseState(store: defaults)
        for chatsCollapsed in [false, true] {
            state.chatsCollapsed = chatsCollapsed
            for collapseProjects in [true, false] {
                state.setProjectsCollapsed(collapseProjects, names: ["Weather App", "Бот"])
                let reloaded = SidebarCollapseState(store: defaults)
                XCTAssertEqual(reloaded.isCollapsed(projectName: nil), chatsCollapsed)
                XCTAssertEqual(reloaded.isCollapsed(projectName: "Weather App"), collapseProjects)
                XCTAssertEqual(reloaded.isCollapsed(projectName: "Бот"), collapseProjects)
            }
        }
    }

    func testIndividualProjectToggleKeepsOtherSections() {
        defaults.set("Weather App\nБот", forKey: "pocketcode.sidebar.collapsed")
        let state = SidebarCollapseState(store: defaults)
        state.chatsCollapsed = true
        state.toggle(projectName: "Weather App")
        let reloaded = SidebarCollapseState(store: defaults)
        XCTAssertFalse(reloaded.isCollapsed(projectName: "Weather App"))
        XCTAssertTrue(reloaded.isCollapsed(projectName: "Бот"))
        XCTAssertTrue(reloaded.isCollapsed(projectName: nil))
        reloaded.toggle(projectName: "Weather App")
        XCTAssertTrue(SidebarCollapseState(store: defaults).isCollapsed(projectName: "Weather App"))
    }
}
