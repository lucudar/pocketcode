import XCTest
@testable import PocketCode

@MainActor
final class ChatMoveLifecycleTests: XCTestCase {
    private var root: URL!
    private var source: Project!
    private var target: Project!
    private var session: ChatSession!
    private var live: LocalChatModel!
    private var shell: Shell!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let from = root.appendingPathComponent("source")
        let to = root.appendingPathComponent("target")
        try FileManager.default.createDirectory(at: from, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
        source = Project(name: "Source", url: from, sessionCount: 0, modified: Date())
        target = Project(name: "Target", url: to, sessionCount: 0, modified: Date())
        session = .new(model: nil)
        session.messages = [ChatMessage(role: .user, parts: [ChatPart(kind: .text("hello"))])]
        SessionStore.save(session, project: from)
        live = ChatControllerCache.shared.controller(for: ChatActions.key(source, session.id)) {
            LocalChatModel(project: source, session: session, settings: SettingsStore())
        }
        shell = Shell()
        shell.current = .local(source, session.id)
    }

    override func tearDown() async throws {
        ChatControllerCache.shared.discard(ChatActions.key(source, session.id))
        ChatControllerCache.shared.discard(ChatActions.key(target, session.id))
        try? FileManager.default.removeItem(at: root)
    }

    func testFailedMoveKeepsControllerAttachedAndLaterEditsPersist() async throws {
        var other = session!
        other.title = "Destination"
        SessionStore.save(other, project: target.url)

        XCTAssertThrowsError(try ChatActions.move(session.id, from: source, to: target, shell: shell))
        XCTAssertTrue(ChatControllerCache.shared.existing(ChatActions.key(source, session.id)) === live)
        live.rename("Edited after failed move")
        XCTAssertEqual(SessionStore.load(source.url, id: session.id)?.title, "Edited after failed move")
        XCTAssertEqual(SessionStore.load(target.url, id: session.id)?.title, "Destination")
        XCTAssertEqual(shell.current.project?.url, source.url)
    }

    func testSuccessfulMoveDetachesOldControllerAndDoesNotResurrectSource() async throws {
        try ChatActions.move(session.id, from: source, to: target, shell: shell)
        XCTAssertNil(ChatControllerCache.shared.existing(ChatActions.key(source, session.id)))
        live.rename("Stale screen")
        XCTAssertFalse(SessionStore.exists(source.url, id: session.id))
        XCTAssertEqual(SessionStore.load(target.url, id: session.id)?.title, session.title)
        XCTAssertEqual(shell.current.project?.url, target.url)
    }
}
