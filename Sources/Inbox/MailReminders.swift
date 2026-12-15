import Foundation
import EventKit
import InboxCore

/// "Remind Me" on a mail: a reminder in Apple's Reminders (so it's on every device signed in to the
/// same iCloud), titled with the subject, with who sent it and a link back to the mail.
@MainActor
enum MailReminders {
    /// nil when it's saved; otherwise what went wrong, to show.
    static func add(_ m: MessageSummary, due: Date) async -> String? {
        if MailStore.demo { return nil } // made-up mail stays out of your Reminders
        let store = CalendarModel.shared.events
        if EKEventStore.authorizationStatus(for: .reminder) != .fullAccess {
            guard (try? await store.requestFullAccessToReminders()) == true else {
                return "Inbox needs access to Reminders for this. You can allow it in System Settings › Privacy & Security › Reminders.".ui
            }
        }
        guard let list = store.defaultCalendarForNewReminders() else { return "There's no Reminders list to add to.".ui }
        let r = EKReminder(eventStore: store)
        r.calendar = list
        r.title = m.subject.isEmpty ? "(no subject)".ui : m.subject
        r.notes = String(format: "From %@".ui, m.from.display + (m.from.email.isEmpty ? "" : " <\(m.from.email)>"))
        var link = URLComponents(string: "inbox://message")
        link?.queryItems = [URLQueryItem(name: "id", value: m.id)]
        r.url = link?.url
        r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
        r.addAlarm(EKAlarm(absoluteDate: due))
        do { try store.save(r, commit: true); return nil } catch { return error.localizedDescription }
    }
}
