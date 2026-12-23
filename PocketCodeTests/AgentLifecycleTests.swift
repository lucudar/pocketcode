import XCTest
@testable import PocketCode

@MainActor
final class AgentLifecycleTests: XCTestCase {
    private var root: URL!
    private var model: LocalChatModel!
    private var settings: SettingsStore!
    private var savedSettings: Data?

    override func setUp() async throws {
        savedSettings = UserDefaults.standard.data(forKey: "pocketcode.settings.v1")
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        settings = SettingsStore()
        var provider = ProviderConfig.custom()
        provider.baseURL = "http://127.0.0.1:9"
        provider.models = ["test-model"]
        settings.providers = [provider]
        settings.defaultModel = ModelRef(providerID: provider.id, modelID: "test-model")
        let project = Project(name: "Lifecycle test", url: root, sessionCount: 0, modified: Date())
        model = LocalChatModel(project: project, session: .new(model: settings.defaultModel), settings: settings)
    }

    override func tearDown() async throws {
        model.stop()
        // No real provider calls: any queued pre-fix task loses its resolved provider before yielding.
        settings.providers = []
        await Task.yield()
        model = nil
        settings = nil
        UserDefaults.standard.set(savedSettings, forKey: "pocketcode.settings.v1")
        try? FileManager.default.removeItem(at: root)
    }

    func testSendReservesRunningStateBeforeReturning() async {
        model.send("Первый запрос")
        XCTAssertTrue(model.isRunning, "A second send must be blocked before the agent Task gets a turn")
    }

    func testBackToBackSendsCreateOnlyOneUserTurn() async {
        model.send("Первый запрос")
        model.send("Повторное нажатие")
        XCTAssertEqual(model.messages.filter { $0.role == .user }.count, 1)
        XCTAssertEqual(model.messages.first?.plainText, "Первый запрос")
    }

    func testImmediateStopRecordsCancellation() async {
        model.send("Первый запрос")
        model.stop()
        XCTAssertTrue(model.stopRequested, "Stop must recognize a run even before its Task starts")
    }
}
