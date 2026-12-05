import Foundation

/// What Inbox shows and lets through during a Focus: Work, Personal, Sleep.
/// Switched in Inbox (menu bar, Settings) or by an inbox://focus/<id> link,
/// which a Shortcuts automation can open when a macOS Focus turns on.
public struct FocusProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// Account ids shown; empty shows them all.
    public var accounts: Set<String> = []
    /// Codes notify from every account, shown or not.
    public var codesAlways = true
    /// Of other mail, only VIPs notify.
    public var onlyVIPs = false
    /// No unread count in the menu bar.
    public var hideBadge = false
    /// Codes don't open at the notch; notifications still carry them.
    public var darkIsland = false

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    public func shows(account: String) -> Bool { accounts.isEmpty || accounts.contains(account) }

    /// Whether a new mail may notify.
    public func notifies(account: String, isVIP: Bool, isCode: Bool) -> Bool {
        if isCode { return codesAlways || shows(account: account) }
        return shows(account: account) && (!onlyVIPs || isVIP)
    }

    public static let defaults: [FocusProfile] = {
        var work = FocusProfile(id: "work", name: "Work")
        work.codesAlways = true
        var personal = FocusProfile(id: "personal", name: "Personal")
        personal.hideBadge = true
        var sleep = FocusProfile(id: "sleep", name: "Sleep")
        sleep.onlyVIPs = true
        sleep.darkIsland = true
        return [work, personal, sleep]
    }()

    /// inbox://focus/work → "work"; inbox://focus/off → "" (no Focus). nil: not a Focus link.
    public static func id(from url: URL) -> String? {
        guard url.scheme?.lowercased() == "inbox", url.host?.lowercased() == "focus" else { return nil }
        let id = url.pathComponents.dropFirst().first?.lowercased() ?? "off"
        return id == "off" ? "" : id
    }
}
