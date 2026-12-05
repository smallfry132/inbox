import Foundation
import Testing

/// "Find a setting" searches a list made from SettingsView.swift; a setting added without
/// re-running scripts/settings_index.py would be unfindable.
@Suite struct SettingsIndexTests {
    @Test func everySettingIsFindable() throws {
        let app = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Sources/Inbox")
        let view = try String(contentsOf: app.appending(path: "SettingsView.swift"), encoding: .utf8)
        let index = try String(contentsOf: app.appending(path: "SettingsIndex.swift"), encoding: .utf8)
        let titles = view.matches(of: /title: "((?:[^"\\]|\\.)*)"/).map { String($0.1) }.filter { !$0.contains("\\(") }
        #expect(titles.count > 50)
        let missing = titles.filter { !index.contains("\"\($0)\"") }
        #expect(missing.isEmpty, "Run scripts/settings_index.py: \(missing)")
    }
}
