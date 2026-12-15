import Foundation
import UIKit
import UserNotifications
import InboxCore

/// i3 · New mail and sign-in codes on the Lock Screen. A code is Time Sensitive, so it breaks
/// through a Focus, with Copy Code and Delete; any other mail is a plain notification.
enum PhoneNotifier {
    static let codeCategory = "code"
    static let mailCategory = "mail"

    static func setUp(delegate: UNUserNotificationCenterDelegate) {
        let center = UNUserNotificationCenter.current()
        center.delegate = delegate
        let copy = UNNotificationAction(identifier: "copy", title: "Copy Code".ui, options: [], icon: UNNotificationActionIcon(systemImageName: "doc.on.doc"))
        let delete = UNNotificationAction(identifier: "delete", title: "Delete".ui, options: [.destructive], icon: UNNotificationActionIcon(systemImageName: "trash"))
        center.setNotificationCategories([
            UNNotificationCategory(identifier: codeCategory, actions: [copy, delete], intentIdentifiers: []),
            UNNotificationCategory(identifier: mailCategory, actions: [], intentIdentifiers: []),
        ])
    }

    /// Asked once there's mail to tell about (after the first account), not at first launch.
    static func ask() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }

    static func code(_ code: String, in m: MessageSummary, account: String) {
        let content = UNMutableNotificationContent()
        content.title = m.from.display
        content.subtitle = String(format: "Sign-in code · %@".ui, account)
        // Settings › Codes: the code itself can stay off the Lock Screen.
        let shown = UserDefaults.standard.object(forKey: "codeInNotification") as? Bool ?? true
        content.body = shown ? code : "Open Inbox or copy it from here.".ui
        content.categoryIdentifier = codeCategory
        content.userInfo = ["id": m.id, "code": code]
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        post(content, id: m.id)
    }

    static func mail(_ m: MessageSummary, account: String) {
        let content = UNMutableNotificationContent()
        // One line for who and which account (iOS cuts it with "…"); at most about three for what.
        content.title = account.isEmpty ? m.from.display : m.from.display + " · " + account
        content.body = m.subject.isEmpty ? "(no subject)".ui : MailPreview.text(m.subject, limit: 100)
        content.categoryIdentifier = mailCategory
        content.userInfo = ["id": m.id]
        content.sound = .default
        content.threadIdentifier = m.accountID
        post(content, id: m.id)
    }

    /// Fires a minute after the time set; taken back once the mail has gone, so it only shows
    /// when iOS didn't let Inbox send in the background.
    static func scheduled(_ item: OutboxItem) {
        let content = UNMutableNotificationContent()
        content.title = "Scheduled mail is waiting".ui
        content.body = String(format: "Open Inbox to send “%@”.".ui, item.message.subject.isEmpty ? "(no subject)".ui : item.message.subject)
        content.sound = .default
        content.userInfo = ["scheduled": item.id]
        let wait = max(60, item.sendAfter.timeIntervalSinceNow + 60)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "scheduled-" + item.id, content: content,
                                                                     trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)))
    }

    /// "Back from snooze" at the time chosen, even with Inbox closed; tapping opens the mail.
    static func snoozed(_ m: MessageSummary, until: Date, account: String) {
        let content = UNMutableNotificationContent()
        content.title = m.from.display
        content.subtitle = "Back from snooze".ui
        content.body = m.subject.isEmpty ? "(no subject)".ui : m.subject
        content.categoryIdentifier = mailCategory
        content.userInfo = ["id": m.id]
        content.sound = .default
        content.threadIdentifier = m.accountID
        let wait = max(1, until.timeIntervalSinceNow)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "snooze-" + m.id, content: content,
                                                                     trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)))
    }

    /// "No reply yet from Mara": set when the mail is sent, for the day chosen.
    static func followUp(_ messageID: String, subject: String, to: String, at due: Date) {
        let content = UNMutableNotificationContent()
        content.title = String(format: "No reply yet from %@".ui, to)
        content.body = subject.isEmpty ? "(no subject)".ui : subject
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "followup-" + messageID, content: content,
                                                                     trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(60, due.timeIntervalSinceNow), repeats: false)))
    }

    static func unschedule(followUp messageID: String) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["followup-" + messageID])
    }

    static func unschedule(snooze id: String) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["snooze-" + id])
    }

    static func unschedule(_ id: String) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["scheduled-" + id])
        center.removeDeliveredNotifications(withIdentifiers: ["scheduled-" + id])
    }

    private static func post(_ content: UNNotificationContent, id: String) {
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }
}

/// Notifications' buttons and taps: Copy Code puts it on the clipboard (gone after 90 s),
/// Delete moves the mail to the Trash, a tap opens it.
final class PhoneAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        PhoneNotifier.setUp(delegate: self)
        GlanceLink.shared.activate()
        return true
    }

    /// In the app already: a banner all the same, the list shows the mail too.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let action = response.actionIdentifier
        let id = info["id"] as? String
        let code = info["code"] as? String
        await MainActor.run {
            guard let store = PhoneStore.live else { return }
            switch action {
            case "copy": if let code { store.copy(code) }
            case "delete": if let id, let m = store.messages.first(where: { $0.id == id }) { store.delete(m); store.commitRemovalNow() }
            case UNNotificationDefaultActionIdentifier: store.opening = id
            default: break
            }
        }
    }
}
