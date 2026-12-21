import XCTest
@testable import PocketCode

final class GitBlobTests: XCTestCase {
    func testMatchesGitHashObject() {
        // `printf 'hello\n' | git hash-object --stdin` and the empty blob.
        XCTAssertEqual(GitBlob.sha(Data("hello\n".utf8)), "ce013625030ba8dba906f756967f9e9ca394464a")
        XCTAssertEqual(GitBlob.sha(Data()), "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391")
    }
}

final class GitIgnoreTests: XCTestCase {
    private let ignore = GitIgnore("""
    # comment
    *.log
    build/
    /secret.txt
    docs/**/*.tmp
    !keep.log
    node_modules
    """)

    func testBasenamePatternsMatchAnywhere() {
        XCTAssertTrue(ignore.isIgnored("app.log", isDirectory: false))
        XCTAssertTrue(ignore.isIgnored("src/deep/app.log", isDirectory: false))
        XCTAssertFalse(ignore.isIgnored("src/app.swift", isDirectory: false))
    }

    func testNegationReincludes() {
        XCTAssertFalse(ignore.isIgnored("keep.log", isDirectory: false))
    }

    func testDirectoryOnlyPatterns() {
        XCTAssertTrue(ignore.isIgnored("build", isDirectory: true))
        XCTAssertTrue(ignore.isIgnored("build/out.o", isDirectory: false))
        XCTAssertFalse(ignore.isIgnored("build", isDirectory: false))
        XCTAssertTrue(ignore.isIgnored("web/node_modules/x/index.js", isDirectory: false))
    }

    func testAnchoredPatterns() {
        XCTAssertTrue(ignore.isIgnored("secret.txt", isDirectory: false))
        XCTAssertFalse(ignore.isIgnored("sub/secret.txt", isDirectory: false))
        XCTAssertTrue(ignore.isIgnored("docs/a/b/c.tmp", isDirectory: false))
        XCTAssertTrue(ignore.isIgnored("docs/c.tmp", isDirectory: false))
        XCTAssertFalse(ignore.isIgnored("other/c.tmp", isDirectory: false))
    }

    func testAlwaysIgnored() {
        let empty = GitIgnore()
        XCTAssertTrue(empty.isIgnored(".pocketcode/sessions/a.json", isDirectory: false))
        XCTAssertTrue(empty.isIgnored(".git/HEAD", isDirectory: false))
        XCTAssertFalse(empty.isIgnored("README.md", isDirectory: false))
    }

    func testAlwaysIgnoredPaths() {
        XCTAssertTrue(GitIgnore.isAlwaysIgnored(".pocketcode/github.json"))
        XCTAssertTrue(GitIgnore.isAlwaysIgnored("sub/.git/config"))
        XCTAssertFalse(GitIgnore.isAlwaysIgnored("src/.gitignore"))
        XCTAssertFalse(GitIgnore.isAlwaysIgnored("pocketcode/readme.md"))
    }

    func testNestedGitignoreAppliesToItsFolder() {
        var nested = GitIgnore()
        nested.add("*.gen.swift", base: "App")
        XCTAssertTrue(nested.isIgnored("App/Model.gen.swift", isDirectory: false))
        XCTAssertFalse(nested.isIgnored("Model.gen.swift", isDirectory: false))
    }
}

final class SyncPlannerTests: XCTestCase {
    func testLocalChanges() {
        let changes = SyncPlanner.localChanges(
            base: ["a": "1", "b": "2", "c": "3"],
            local: ["a": "1", "b": "9", "d": "4"]
        )
        XCTAssertEqual(changes, [
            SyncPlanner.Change(path: "b", kind: .modified),
            SyncPlanner.Change(path: "c", kind: .deleted),
            SyncPlanner.Change(path: "d", kind: .added),
        ])
    }

    func testPullTakesRemoteForUntouchedFiles() {
        let plan = SyncPlanner.pull(
            base: ["a": "1", "gone": "5"],
            local: ["a": "1", "gone": "5"],
            remote: ["a": "2", "new": "7"]
        )
        XCTAssertEqual(plan.download.sorted(), ["a", "new"])
        XCTAssertEqual(plan.delete, ["gone"])
        XCTAssertEqual(plan.conflicts, [])
        XCTAssertEqual(plan.base, ["a": "2", "new": "7"])
    }

    func testPullKeepsLocalEdits() {
        let plan = SyncPlanner.pull(base: ["a": "1"], local: ["a": "9", "mine": "4"], remote: ["a": "1"])
        XCTAssertTrue(plan.download.isEmpty)
        XCTAssertTrue(plan.delete.isEmpty)
        XCTAssertEqual(plan.base, ["a": "1"])
        // The local edit and the new local file stay pending for the next push.
        XCTAssertEqual(SyncPlanner.localChanges(base: plan.base, local: ["a": "9", "mine": "4"]).map(\.path), ["a", "mine"])
    }

    func testPullReportsConflictsAndKeepsLocal() {
        let plan = SyncPlanner.pull(base: ["a": "1"], local: ["a": "2"], remote: ["a": "3"])
        XCTAssertEqual(plan.conflicts, ["a"])
        XCTAssertTrue(plan.download.isEmpty)
        // Base moves to the remote version, so the next push overwrites it with the local one.
        XCTAssertEqual(plan.base, ["a": "3"])
    }

    func testPullRestoresFileDeletedLocallyButChangedRemotely() {
        let plan = SyncPlanner.pull(base: ["a": "1"], local: [:], remote: ["a": "2"])
        XCTAssertEqual(plan.download, ["a"])
        XCTAssertEqual(plan.base, ["a": "2"])
    }

    func testPullSkipsUnwantedNewRemoteFiles() {
        let plan = SyncPlanner.pull(base: [:], local: [:], remote: ["logo.png": "1", "a.txt": "2"], skip: { $0.hasSuffix(".png") })
        XCTAssertEqual(plan.download, ["a.txt"])
        XCTAssertNil(plan.base["logo.png"])
    }

    func testPullLeavesUnsyncedLocalFilesAlone() {
        // The phone ignores `.env`, so it isn't in `local`, but GitHub has one: the phone's copy stays and isn't tracked.
        let plan = SyncPlanner.pull(base: [:], local: [:], remote: [".env": "1", "a.txt": "2"], occupied: { $0 == ".env" })
        XCTAssertEqual(plan.download, ["a.txt"])
        XCTAssertNil(plan.base[".env"])
    }

    func testPullStillUpdatesTrackedFiles() {
        let plan = SyncPlanner.pull(base: ["a": "1"], local: ["a": "1"], remote: ["a": "2"], occupied: { _ in true })
        XCTAssertEqual(plan.download, ["a"])
        XCTAssertEqual(plan.base, ["a": "2"])
    }

    func testIdenticalFilesAreInSync() {
        let plan = SyncPlanner.pull(base: [:], local: ["a": "1"], remote: ["a": "1"])
        XCTAssertEqual(plan, SyncPlanner.PullPlan(download: [], delete: [], conflicts: [], base: ["a": "1"]))
    }
}

final class GitHubLocalFilesTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("src"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".pocketcode/sessions"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("build"), withIntermediateDirectories: true)
        try "build/\n*.log\n".write(to: root.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        try "print(1)\n".write(to: root.appendingPathComponent("src/main.py"), atomically: true, encoding: .utf8)
        try "x".write(to: root.appendingPathComponent("debug.log"), atomically: true, encoding: .utf8)
        try "{}".write(to: root.appendingPathComponent(".pocketcode/sessions/a.json"), atomically: true, encoding: .utf8)
        try "bin".write(to: root.appendingPathComponent("build/out.bin"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testRespectsIgnoreRules() {
        let files = GitHubSync.localFiles(root: root, tracked: [])
        XCTAssertEqual(Set(files.keys), [".gitignore", "src/main.py"])
        XCTAssertEqual(files["src/main.py"], GitBlob.sha(Data("print(1)\n".utf8)))
    }

    func testTrackedFilesAreKeptEvenWhenIgnored() {
        let files = GitHubSync.localFiles(root: root, tracked: ["build/out.bin"])
        XCTAssertNotNil(files["build/out.bin"])
        XCTAssertNil(files["debug.log"])
    }

    func testLinkRoundTrip() throws {
        let link = GitHubLink(owner: "o", repo: "r", branch: "main", commit: "abc",
                              files: ["src/main.py": .init(sha: "1", mode: "100644")], syncedAt: Date())
        try link.save(root)
        let loaded = GitHubLink.load(root)
        XCTAssertEqual(loaded?.fullName, "o/r")
        XCTAssertEqual(loaded?.files["src/main.py"]?.sha, "1")
        GitHubLink.remove(root)
        XCTAssertNil(GitHubLink.load(root))
    }
}

final class GitHubImporterParseTests: XCTestCase {
    func testParsesCommonForms() {
        let a = GitHubImporter.parse("https://github.com/lucudar/pocketcode")
        XCTAssertEqual(a?.owner, "lucudar")
        XCTAssertEqual(a?.name, "pocketcode")
        XCTAssertNil(a?.branch)

        let b = GitHubImporter.parse("git@github.com:owner/repo.git")
        XCTAssertEqual(b?.owner, "owner")
        XCTAssertEqual(b?.name, "repo")

        let c = GitHubImporter.parse("github.com/owner/repo/tree/feature/x")
        XCTAssertEqual(c?.branch, "feature/x")

        XCTAssertNil(GitHubImporter.parse("justone"))
    }
}
