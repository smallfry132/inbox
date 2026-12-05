import CoreSpotlight
import UniformTypeIdentifiers
import InboxCore

/// Mail in the Mac's Spotlight index (⌘Space): subject, sender, recipients
/// and date, no text. Off until turned on in Settings › Privacy; nothing
/// leaves the Mac, but other apps and Siri may read the system index.
@MainActor enum Spotlight {
    static var on: Bool { UserDefaults.standard.bool(forKey: "spotlight") }
    /// Ids handed to the index this run, to add only what's new and take out what's gone.
    private static var indexed: Set<String> = []
    private static var started = false

    static func update(_ messages: [MessageSummary]) {
        guard on else { return }
        // First time this run: start the index over, so mail deleted while Inbox was closed leaves it too.
        if !started {
            started = true
            CSSearchableIndex.default().deleteAllSearchableItems { _ in Task { @MainActor in update(messages) } }
            return
        }
        let now = Set(messages.map(\.id))
        let gone = indexed.subtracting(now)
        let new = messages.filter { !indexed.contains($0.id) }
        indexed = now
        if !gone.isEmpty { CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: Array(gone)) }
        guard !new.isEmpty else { return }
        let items = new.map { m in
            let a = CSSearchableItemAttributeSet(contentType: .emailMessage)
            a.title = m.subject.isEmpty ? "(no subject)" : m.subject
            a.subject = m.subject
            a.authorNames = [m.from.display]
            a.authorEmailAddresses = [m.from.email]
            a.recipientEmailAddresses = m.to.map(\.email)
            a.contentCreationDate = m.date
            a.contentDescription = "\(m.from.display) · \(m.date.formatted(date: .abbreviated, time: .shortened))"
            return CSSearchableItem(uniqueIdentifier: m.id, domainIdentifier: m.accountID, attributeSet: a)
        }
        CSSearchableIndex.default().indexSearchableItems(items)
    }

    /// Switched off, or an account removed: out of the index.
    static func clear(account: String? = nil) {
        if let account {
            CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [account])
            indexed = indexed.filter { !$0.hasPrefix(account + "/") }
        } else {
            CSSearchableIndex.default().deleteAllSearchableItems()
            indexed = []
        }
    }

    /// A Spotlight result chosen: open that mail.
    static func url(for activity: NSUserActivity) -> URL? {
        guard activity.activityType == CSSearchableItemActionType,
              let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return nil }
        var c = URLComponents(string: "inbox://message")
        c?.queryItems = [URLQueryItem(name: "id", value: id)]
        return c?.url
    }
}
