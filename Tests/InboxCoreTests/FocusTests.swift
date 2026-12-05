import Foundation
import Testing
@testable import InboxCore

@Suite struct FocusTests {
    @Test func workShowsItsAccountsButCodesComeThrough() {
        var work = FocusProfile(id: "work", name: "Work")
        work.accounts = ["outlook"]
        #expect(work.shows(account: "outlook") && !work.shows(account: "icloud"))
        #expect(!work.notifies(account: "icloud", isVIP: true, isCode: false))
        #expect(work.notifies(account: "icloud", isVIP: false, isCode: true))
        work.codesAlways = false
        #expect(!work.notifies(account: "icloud", isVIP: false, isCode: true))
    }

    @Test func sleepLetsOnlyVIPsAndCodesThrough() {
        let sleep = FocusProfile.defaults.first { $0.id == "sleep" }!
        #expect(sleep.shows(account: "any"))
        #expect(!sleep.notifies(account: "any", isVIP: false, isCode: false))
        #expect(sleep.notifies(account: "any", isVIP: true, isCode: false))
        #expect(sleep.notifies(account: "any", isVIP: false, isCode: true))
        #expect(sleep.darkIsland)
    }

    @Test func readsFocusLinks() {
        #expect(FocusProfile.id(from: URL(string: "inbox://focus/Work")!) == "work")
        #expect(FocusProfile.id(from: URL(string: "inbox://focus/off")!) == "")
        #expect(FocusProfile.id(from: URL(string: "inbox://focus")!) == "")
        #expect(FocusProfile.id(from: URL(string: "mailto:a@b.de")!) == nil)
    }
}
