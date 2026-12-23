import XCTest
@testable import PocketCode

final class PersistenceAuditTests: XCTestCase {
    private var root: URL!
    private var source: URL!
    private var target: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("persistence-audit-\(UUID().uuidString)")
        source = root.appendingPathComponent("source")
        target = root.appendingPathComponent("target")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func chat(title: String = "Source", attachment: Attachment? = nil) -> ChatSession {
        var session = ChatSession.new(id: "shared-chat-id", model: nil)
        session.title = title
        if let attachment {
            session.messages = [ChatMessage(role: .user, parts: [
                ChatPart(kind: .attachment(attachment)),
                ChatPart(kind: .attachment(attachment)),
            ])]
        }
        return session
    }

    private func attachment() -> Attachment {
        Attachment(name: "note.txt", mime: "text/plain",
                   path: ".pocketcode/attachments/abcdef-note.txt", size: 6, isImage: false)
    }

    private func writeAttachment(_ attachment: Attachment, project: URL, text: String) throws {
        let url = AttachmentStore.url(attachment, root: project)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func sessionData(_ project: URL, id: String) throws -> Data {
        try Data(contentsOf: SessionStore.dir(project).appendingPathComponent("\(id).json"))
    }

    func testMoveRefusesExistingDestinationChatWithoutChangingEitherCopy() throws {
        // Reimporting a project folder preserves session IDs. The two copies can then diverge.
        let original = chat()
        let destination = chat(title: "Independent destination history")
        SessionStore.save(original, project: source)
        SessionStore.save(destination, project: target)
        let beforeSource = try sessionData(source, id: original.id)
        let beforeTarget = try sessionData(target, id: destination.id)

        XCTAssertThrowsError(try SessionStore.move(original.id, from: source, to: target))

        XCTAssertEqual(try sessionData(source, id: original.id), beforeSource)
        XCTAssertEqual(try sessionData(target, id: destination.id), beforeTarget)
    }

    func testMoveRefusesDifferentAttachmentAtDestinationWithoutLosingSourceChat() throws {
        let file = attachment()
        let session = chat(attachment: file)
        SessionStore.save(session, project: source)
        try writeAttachment(file, project: source, text: "source")
        try writeAttachment(file, project: target, text: "target")
        let before = try sessionData(source, id: session.id)

        XCTAssertThrowsError(try SessionStore.move(session.id, from: source, to: target))

        XCTAssertEqual(try sessionData(source, id: session.id), before)
        XCTAssertFalse(SessionStore.exists(target, id: session.id))
        XCTAssertEqual(try Data(contentsOf: AttachmentStore.url(file, root: source)), Data("source".utf8))
        XCTAssertEqual(try Data(contentsOf: AttachmentStore.url(file, root: target)), Data("target".utf8))
    }

    func testMissingAttachmentDoesNotBlockMovingTheChat() throws {
        let session = chat(attachment: attachment())
        SessionStore.save(session, project: source)

        try SessionStore.move(session.id, from: source, to: target)

        XCTAssertFalse(SessionStore.exists(source, id: session.id))
        XCTAssertEqual(SessionStore.load(target, id: session.id), session)
        XCTAssertFalse(FileManager.default.fileExists(atPath: AttachmentStore.url(attachment(), root: target).path))
    }

    func testMissingSourceAttachmentDoesNotConflictWithExistingDestinationFile() throws {
        let file = attachment()
        let session = chat(attachment: file)
        SessionStore.save(session, project: source)
        try writeAttachment(file, project: target, text: "unrelated destination file")

        try SessionStore.move(session.id, from: source, to: target)

        XCTAssertFalse(SessionStore.exists(source, id: session.id))
        XCTAssertEqual(SessionStore.load(target, id: session.id), session)
        XCTAssertEqual(try Data(contentsOf: AttachmentStore.url(file, root: target)), Data("unrelated destination file".utf8))
    }

    func testExistingAttachmentCopyFailureKeepsSourceChatAndFile() throws {
        let file = attachment()
        let session = chat(attachment: file)
        SessionStore.save(session, project: source)
        try writeAttachment(file, project: source, text: "source")
        // A regular file where the target attachments directory must be blocks the copy,
        // on both iOS and a root Linux test worker (unlike permission-bit fixtures).
        let blockedDirectory = AttachmentStore.url(file, root: target).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: blockedDirectory.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data("blocker".utf8).write(to: blockedDirectory)
        let before = try sessionData(source, id: session.id)

        XCTAssertThrowsError(try SessionStore.move(session.id, from: source, to: target))

        XCTAssertEqual(try sessionData(source, id: session.id), before)
        XCTAssertFalse(SessionStore.exists(target, id: session.id))
        XCTAssertEqual(try Data(contentsOf: AttachmentStore.url(file, root: source)), Data("source".utf8))
        XCTAssertEqual(try Data(contentsOf: blockedDirectory), Data("blocker".utf8))
    }

    func testNormalMoveCopiesRepeatedAttachmentAndPreservesUnrelatedChat() throws {
        let file = attachment()
        let session = chat(attachment: file)
        var other = chat(title: "Unrelated")
        other.id = "other-chat"
        SessionStore.save(session, project: source)
        SessionStore.save(other, project: target)
        try writeAttachment(file, project: source, text: "source")

        try SessionStore.move(session.id, from: source, to: target)

        XCTAssertFalse(SessionStore.exists(source, id: session.id))
        XCTAssertEqual(SessionStore.load(target, id: session.id), session)
        XCTAssertEqual(SessionStore.load(target, id: other.id), other)
        XCTAssertEqual(try Data(contentsOf: AttachmentStore.url(file, root: target)), Data("source".utf8))
    }

    func testMoveCanReuseIdenticalAttachmentAlreadyAtDestination() throws {
        let file = attachment()
        let session = chat(attachment: file)
        SessionStore.save(session, project: source)
        try writeAttachment(file, project: source, text: "source")
        try writeAttachment(file, project: target, text: "source")

        try SessionStore.move(session.id, from: source, to: target)

        XCTAssertFalse(SessionStore.exists(source, id: session.id))
        XCTAssertEqual(SessionStore.load(target, id: session.id), session)
        XCTAssertEqual(try Data(contentsOf: AttachmentStore.url(file, root: target)), Data("source".utf8))
    }

    func testMoveCopiesAttachmentsFromEarlierMessageBranches() throws {
        let file = attachment()
        var session = chat()
        let earlier = ChatMessage(role: .user, parts: [ChatPart(kind: .attachment(file))])
        var edited = ChatMessage(role: .user, parts: [ChatPart(kind: .text("Edited message"))])
        edited.branches = [[earlier]]
        // Branches can themselves contain edited messages with earlier versions.
        var current = ChatMessage(role: .user, parts: [ChatPart(kind: .text("Latest message"))])
        current.branches = [[edited]]
        session.messages = [current]
        SessionStore.save(session, project: source)
        try writeAttachment(file, project: source, text: "source")

        try SessionStore.move(session.id, from: source, to: target)

        XCTAssertFalse(SessionStore.exists(source, id: session.id))
        XCTAssertEqual(SessionStore.load(target, id: session.id), session)
        XCTAssertEqual(try Data(contentsOf: AttachmentStore.url(file, root: target)), Data("source".utf8))
    }
}
