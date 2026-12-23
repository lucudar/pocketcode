import XCTest
@testable import PocketCode

final class SSHScriptTests: XCTestCase {
    private let marker = "__PC_TEST__"

    func testMissingDirectoryGuardStopsBeforeCommand() {
        let script = SSHTerminal.makeScript("touch marker", cwd: "/gone", marker: marker)
        let guardText = """
        if ! cd '/gone' 2>/dev/null; then
        printf '%s\\n' 'Не удалось перейти в папку /gone. Команда не выполнена. Текущая папка сброшена на:' "$(pwd)"
        printf '\\n__PC_TEST__%s|%s\\n' '1' "$(pwd)"
        exit 1
        fi

        """
        XCTAssertTrue(script.hasPrefix(guardText), "A failed cd must report the folder, emit the result marker, and exit before the command")
        XCTAssertTrue(script.hasSuffix("{\ntouch marker\n} 2>&1 </dev/null\n__pc=$?\nprintf '\\n__PC_TEST__%s|%s\\n' \"$__pc\" \"$(pwd)\"\n"))
    }

    func testDirectoryAndErrorAreShellQuoted() {
        let script = SSHTerminal.makeScript("touch marker", cwd: "/work/a 'b' \"c\"", marker: marker)
        XCTAssertTrue(script.hasPrefix("if ! cd '/work/a '\\''b'\\'' \"c\"' 2>/dev/null; then\n"))
        XCTAssertTrue(script.contains("'Не удалось перейти в папку /work/a '\\''b'\\'' \"c\". Команда не выполнена. Текущая папка сброшена на:'"))
    }

    func testNoSavedDirectoryKeepsLoginDirectory() {
        let script = SSHTerminal.makeScript("pwd", cwd: nil, marker: marker)
        XCTAssertEqual(script, "{\npwd\n} 2>&1 </dev/null\n__pc=$?\nprintf '\\n__PC_TEST__%s|%s\\n' \"$__pc\" \"$(pwd)\"\n")
    }

    func testFailureMarkerResetsDirectoryForNextCommand() {
        let error = "Не удалось перейти в папку /gone. Команда не выполнена. Текущая папка сброшена на:\n/home/test\n"
        let result = SSHTerminal.parseResult(error + "\n\(marker)1|/home/test\n", marker: marker, cwd: "/gone")
        XCTAssertEqual(result.output, error)
        XCTAssertEqual(result.exitCode, 1)
        XCTAssertEqual(result.cwd, "/home/test")
        let retry = SSHTerminal.makeScript("cd /work", cwd: result.cwd, marker: marker)
        XCTAssertTrue(retry.contains("cd '/home/test'"))
        XCTAssertFalse(retry.contains("/gone"))
    }

    func testSuccessMarkerPreservesCommandStatusAndQuotedDirectory() {
        let result = SSHTerminal.parseResult("command output\n\(marker)7|/work/a 'b' \"c\"|d\n", marker: marker, cwd: "/old")
        XCTAssertEqual(result.output, "command output")
        XCTAssertEqual(result.exitCode, 7)
        XCTAssertEqual(result.cwd, "/work/a 'b' \"c\"|d")
    }

    func testLastMarkerWinsWithoutChangingMarkerlessBehavior() {
        let result = SSHTerminal.parseResult("first\n\(marker)0|/old\nlast\n\(marker)0|/new\n", marker: marker, cwd: "/old")
        XCTAssertEqual(result.output, "first\n\(marker)0|/old\nlast")
        XCTAssertEqual(result.cwd, "/new")
        let markerless = SSHTerminal.parseResult("bye", marker: marker, cwd: "/old")
        XCTAssertEqual(markerless.output, "bye")
        XCTAssertEqual(markerless.exitCode, 0)
        XCTAssertEqual(markerless.cwd, "/old")
    }
}
