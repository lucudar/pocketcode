import Combine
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

    func testLocalServerWithoutKeyIsNotMissingOne() {
        var local = provider("ollama", "Ollama")
        for url in ["http://localhost:11434/v1", "http://192.168.1.5:11434/v1", " http://my-mac.local:1234/v1 ", "http://[::1]:8080/v1",
                    "http://100.101.102.103:11434/v1", "https://my-mac.tail1234.ts.net/v1"] {
            local.baseURL = url
            XCTAssertFalse(local.expectsKey, url)
            XCTAssertFalse(SettingsSummary.isKeyMissing(local, key: nil), url)
        }
        var hosted = provider("openai", "OpenAI")
        for url in ["https://api.openai.com/v1", "https://openrouter.ai/api/v1", "https://", ""] {
            hosted.baseURL = url
            XCTAssertTrue(SettingsSummary.isKeyMissing(hosted, key: nil), url)
            XCTAssertTrue(SettingsSummary.isKeyMissing(hosted, key: ""), url)
            XCTAssertFalse(SettingsSummary.isKeyMissing(hosted, key: "sk"), url)
        }
        XCTAssertEqual(SettingsSummary.missingKeys([local, hosted]) { _ in nil }, 1)
    }

    /// Only the key changes, the provider itself does not: the settings screens still have to redraw.
    @MainActor
    func testChangingOnlyTheKeyNotifiesTheSettingsScreens() {
        let store = SettingsStore()
        let id = "test-\(UUID().uuidString)"
        defer { store.setAPIKey("", for: id) }
        var updates = 0
        let observer = store.objectWillChange.sink { updates += 1 }
        defer { observer.cancel() }

        store.setAPIKey(" sk-1 ", for: id)
        XCTAssertEqual(updates, 1)
        XCTAssertEqual(store.apiKey(for: id), "sk-1")
        store.setAPIKey("sk-1", for: id)
        XCTAssertEqual(updates, 1, "The same key is not a change")
        store.setAPIKey("", for: id)
        XCTAssertEqual(updates, 2)
        XCTAssertNil(store.apiKey(for: id))
    }

    func testConnectionsCountTheGitHubToken() {
        func value(_ servers: Int, _ ssh: Int, _ mcp: Int, _ token: String) -> String {
            SettingsSummary.connections(servers: servers, sshHosts: ssh, mcpServers: mcp, githubToken: token)
        }
        XCTAssertEqual(value(0, 0, 0, ""), "Нет")
        XCTAssertEqual(value(0, 0, 0, " \n"), "Нет")
        XCTAssertEqual(value(0, 0, 0, "ghp_x"), "1")
        XCTAssertEqual(value(1, 2, 1, "ghp_x"), "5")
        XCTAssertEqual(value(1, 2, 1, ""), "4")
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
