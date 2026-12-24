import XCTest
@testable import PocketCode

/// The short values on the main settings screen, which now stands for the groups below it.
final class SettingsSummaryTests: XCTestCase {
    private func provider(_ id: String, _ name: String) -> ProviderConfig {
        var p = ProviderConfig.custom()
        p.id = id
        p.name = name
        return p
    }

    func testMissingKeyIsCountedPerProvider() {
        let providers = [provider("a", "Anthropic"), provider("b", "OpenAI"), provider("c", "Groq")]
        let keys = ["a": "sk-1", "b": "", "c": nil] as [String: String?]
        XCTAssertEqual(SettingsSummary.missingKeys(providers) { keys[$0] ?? nil }, 2)
        XCTAssertEqual(SettingsSummary.missingKeys(providers) { _ in "sk" }, 0)
        XCTAssertEqual(SettingsSummary.missingKeys([]) { _ in nil }, 0)
    }

    func testProvidersValue() {
        XCTAssertEqual(SettingsSummary.providers([]), "Нет")
        XCTAssertEqual(SettingsSummary.providers([provider("a", "Anthropic")]), "Anthropic")
        XCTAssertEqual(SettingsSummary.providers([provider("a", "A"), provider("b", "B")]), "2")
    }

    func testContextWindowTitles() {
        XCTAssertEqual(SettingsSummary.contextWindow(0), "Авто")
        XCTAssertEqual(SettingsSummary.contextWindow(128_000), "128K")
        XCTAssertEqual(SettingsSummary.contextWindow(1_000_000), "1M")
        // The agent screen offers the same sizes as before.
        XCTAssertEqual(SettingsSummary.contextWindows, [32_000, 64_000, 128_000, 200_000, 256_000, 400_000, 1_000_000])
    }

    func testCountsAndSwitches() {
        XCTAssertEqual(SettingsSummary.count(0), "Нет")
        XCTAssertEqual(SettingsSummary.count(3), "3")
        XCTAssertEqual(SettingsSummary.onOff(true), "Вкл")
        XCTAssertEqual(SettingsSummary.onOff(false), "Выкл")
    }
}
