import Foundation
import Testing
@testable import InboxCore

@Suite struct AccountIconsTests {
    @Test func keepsAndRemovesAPicture() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(AccountIcons.data("you@icloud.com", in: folder) == nil)
        try AccountIcons.set(Data([1, 2, 3]), for: "you@icloud.com", in: folder)
        #expect(AccountIcons.data("you@icloud.com", in: folder) == Data([1, 2, 3]))
        try AccountIcons.set(nil, for: "you@icloud.com", in: folder)
        #expect(AccountIcons.data("you@icloud.com", in: folder) == nil)
    }

    @Test func anIdCannotLeaveTheFolder() {
        let folder = URL(fileURLWithPath: "/tmp/icons")
        #expect(AccountIcons.file("../../etc/passwd", in: folder).deletingLastPathComponent().path == folder.path)
        #expect(AccountIcons.file("..", in: folder).lastPathComponent == "_.png")
    }
}
