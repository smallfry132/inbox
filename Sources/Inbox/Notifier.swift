import Foundation
import UserNotifications
import InboxCore

/// macOS notifications for new mail and sign-in codes. Codes come with
/// Copy and Delete buttons; clicking any notification opens the mail.
enum Notifier {
    static let codeCategory = "code"
    static let mailCategory = "mail"

    static func setUp(delegate: UNUserNotificationCenterDelegate) {
        let center = UNUserNotificationCenter.current()
        center.delegate = delegate
        let copy = UNNotificationAction(identifier: "copy", title: "Copy Code".ui)
        let delete = UNNotificationAction(identifier: "delete", title: "Delete".ui, options: [.destructive])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: codeCategory, actions: [copy, delete], intentIdentifiers: []),
            UNNotificationCategory(identifier: mailCategory, actions: [], intentIdentifiers: []),
        ])
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            log.info("notifications \(granted ? "allowed" : "not allowed", privacy: .public)")
        }
    }

    /// `showCode` off: the notification says a code came, not what it is.
    static func code(_ code: String, in m: MessageSummary, account: String, showCode: Bool) {
        let content = UNMutableNotificationContent()
        content.title = m.from.display
        content.subtitle = String(format: "Sign-in code · %@".ui, account)
        content.body = showCode ? code : "Open Inbox or copy it from here.".ui
        content.categoryIdentifier = codeCategory
        content.userInfo = ["id": m.id, "code": code]
        content.sound = .default
        post(content, id: m.id)
    }

    static func mail(_ m: MessageSummary, account: String, title: String? = nil) {
        let content = UNMutableNotificationContent()
        content.title = title.map { "\($0): \(m.from.display)" } ?? m.from.display
        content.subtitle = account
        content.body = m.subject.isEmpty ? "(no subject)".ui : m.subject
        content.categoryIdentifier = mailCategory
        content.userInfo = ["id": m.id]
        content.sound = .default
        // One thread per account in Notification Center.
        content.threadIdentifier = m.accountID
        post(content, id: m.id)
    }

    static func reminder(_ title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = mailCategory
        content.sound = .default
        post(content, id: UUID().uuidString)
    }

    static func withdraw(_ id: String) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
    }

    private static func post(_ content: UNNotificationContent, id: String) {
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }
}
