import XCTest
@testable import PocketCode

final class JSONValueTests: XCTestCase {
    func testIntIsNilOutsideIntRange() {
        XCTAssertNil(JSONValue.number(1e100).int)
        XCTAssertNil(JSONValue.number(-1e100).int)
        XCTAssertNil(JSONValue.number(.infinity).int)
        XCTAssertNil(JSONValue.string("abc").int)
    }

    func testIntTruncatesTowardZero() {
        XCTAssertEqual(JSONValue.number(42.9).int, 42)
        XCTAssertEqual(JSONValue.number(-3.5).int, -3)
        XCTAssertEqual(JSONValue.string("128000").int, 128000)
    }
}

final class MarkdownParserTests: XCTestCase {
    func testPlainFences() {
        XCTAssertEqual(MarkdownParser.parse("```\ncode\n```\nafter"), [.code("", "code"), .paragraph("after")])
        XCTAssertEqual(MarkdownParser.parse("~~~py\nprint(1)"), [.code("py", "print(1)")])
    }

    func testFenceWithTextAfterItDoesNotCloseTheBlock() {
        let text = ["```sh", "```not-a-fence", "echo done", "```", "tail"].joined(separator: "\n")
        XCTAssertEqual(MarkdownParser.parse(text), [.code("sh", "```not-a-fence\necho done"), .paragraph("tail")])
    }

    func testShorterFenceInsideLongerOne() {
        let text = ["````markdown", "```swift", "let a = 1", "```", "````", "after"].joined(separator: "\n")
        XCTAssertEqual(MarkdownParser.parse(text), [.code("markdown", "```swift\nlet a = 1\n```"), .paragraph("after")])
    }
}
