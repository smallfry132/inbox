import Testing
@testable import InboxCore

@Suite struct GravatarTests {
    @Test func hashesTheTrimmedLowercasedAddress() {
        let url = Gravatar.url(for: "  Test@Example.com ", size: 96)?.absoluteString
        #expect(url == "https://gravatar.com/avatar/973dfe463ec85785f5f95af5ba3906eedb2d931c24e69824a89ea65dba4e813b?s=96&d=404")
    }

    @Test func noAddressNoRequest() {
        #expect(Gravatar.url(for: "", size: 96) == nil)
        #expect(Gravatar.url(for: "not an address", size: 96) == nil)
    }
}
