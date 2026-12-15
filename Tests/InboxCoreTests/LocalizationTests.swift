import Foundation
import Testing
@testable import InboxCore

/// Resources/<lang>.lproj/Localizable.strings: each loads, all have the same
/// keys, and each value keeps its key's %@ and %lld (a lost or extra one
/// shows garbage or crashes when the text is formatted).
@Suite struct LocalizationTests {
    static let resources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources")
    static let languages = ["de", "ru", "vi", "zh-Hans"]

    static func table(_ lang: String) throws -> [String: String] {
        let url = resources.appendingPathComponent("\(lang).lproj/Localizable.strings")
        let data = try Data(contentsOf: url)
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
    }

    /// "%1$@ of %2$lld" → ["@", "lld"], order of the English key's placeholders.
    static func placeholders(_ s: String) -> [String] {
        let re = try! NSRegularExpression(pattern: #"%(?:(\d+)\$)?(@|lld|ld|d|lf|f)"#)
        let ns = s as NSString
        let found = re.matches(in: s, range: NSRange(location: 0, length: ns.length)).enumerated().map { i, m -> (Int, String) in
            let pos = m.range(at: 1).location == NSNotFound ? i + 1 : Int(ns.substring(with: m.range(at: 1)))!
            return (pos, ns.substring(with: m.range(at: 2)))
        }
        return found.sorted { $0.0 < $1.0 }.map(\.1)
    }

    @Test(arguments: languages) func loadsWithMatchingPlaceholders(_ lang: String) throws {
        let t = try Self.table(lang)
        #expect(t.count > 500)
        for (key, value) in t {
            #expect(Self.placeholders(value) == Self.placeholders(key), "\(lang): \(key)")
            #expect(!value.isEmpty, "\(lang): \(key)")
        }
    }

    /// Account warnings are shown through the table, so the fixed ones need a line in it.
    @Test(arguments: languages) func accountWarningsAreTranslated(_ lang: String) throws {
        let t = try Self.table(lang)
        let fixed = [IMAPError.closed, .timedOut, .rejected("NO [AUTHENTICATIONFAILED] x"), .rejected("NO User is authenticated but not connected.")]
        for text in fixed.map(\.localizedDescription) + ["This sign-in has run out or was withdrawn. Sign in again to go on.", "That was a different address. Sign in again with this account's address.", "Sign in again", "No app password in the keychain."] {
            #expect(t[text] != nil, "\(lang): \(text)")
        }
    }

    @Test func everyLanguageHasTheSameKeys() throws {
        let keys = try Self.languages.map { Set(try Self.table($0).keys) }
        for (lang, k) in zip(Self.languages, keys) {
            #expect(k == keys[0], "\(lang) differs from de: \(k.symmetricDifference(keys[0]).prefix(5))")
        }
    }
}
