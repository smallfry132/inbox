import Testing
import Foundation
@testable import InboxCore

@Suite struct LinksTests {
    @Test func cleansTrackingKeepsTheRest() {
        let url = URL(string: "https://shop.example/item?id=7&utm_source=news&utm_medium=mail&fbclid=abc&color=red#top")!
        #expect(LinkCleaner.clean(url).absoluteString == "https://shop.example/item?id=7&color=red#top")
        #expect(LinkCleaner.clean(URL(string: "https://x.example/?utm_campaign=a")!).absoluteString == "https://x.example/")
        let plain = URL(string: "https://x.example/a?q=1")!
        #expect(LinkCleaner.clean(plain) == plain)
        let mail = URL(string: "mailto:a@b.example?utm_source=x")!
        #expect(LinkCleaner.clean(mail) == mail)
    }

    @Test func mailtoFields() throws {
        let m = try #require(Mailto(URL(string: "mailto:mara@example.com,kenji@example.com?cc=ops@example.com&subject=Hello%20there%0D%0ABcc:%20x@evil.example&body=Line%201%0ALine%202+plus")!))
        #expect(m.to.map(\.email) == ["mara@example.com", "kenji@example.com"])
        #expect(m.cc.map(\.email) == ["ops@example.com"])
        #expect(m.subject == "Hello there Bcc: x@evil.example")      // no new header from a line break
        #expect(m.bcc.isEmpty)
        #expect(m.body == "Line 1\nLine 2+plus")
        #expect(Mailto(URL(string: "https://example.com")!) == nil)
        #expect(Mailto(URL(string: "mailto:?subject=Hi")!)?.to.isEmpty == true)
    }

    /// Signed links stay whole; what's kept keeps its encoding.
    @Test func signedLinksAndEncodingSurvive() {
        let signed = URL(string: "https://bucket.s3.amazonaws.com/f.pdf?X-Amz-Signature=ab12&utm_source=x")!
        #expect(LinkCleaner.clean(signed) == signed)
        let encoded = URL(string: "https://x.example/p?q=a%2Bb%20c&next=%2Fhome&utm_medium=mail")!
        #expect(LinkCleaner.clean(encoded).absoluteString == "https://x.example/p?q=a%2Bb%20c&next=%2Fhome")
    }
}
