import Foundation
import WidgetKit
import WatchConnectivity
import InboxCore

/// Hands the widgets and the Watch what they show (`Glance`), and does what the Watch asks:
/// read, archive, delete, reply. The Watch has no account or password of its own; the
/// iPhone does the mail, so nothing about it reaches any server but the mail provider's.
@MainActor
final class GlanceLink: NSObject {
    static let shared = GlanceLink()
    weak var calendar: PhoneCalendar?
    private var last: Glance?

    /// At launch, before any scene: the Watch can wake Inbox in the background.
    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// After anything that changes the inbox: the widgets reload only when what they show changed.
    func publish() {
        guard let store = PhoneStore.live else { return }
        let glance = Self.make(store, calendar: calendar)
        guard glance != last else { return }
        last = glance
        if glance.withoutText.save() { WidgetCenter.shared.reloadAllTimelines() }
        sendToWatch(glance)
    }

    static func make(_ store: PhoneStore, calendar: PhoneCalendar?, now: Date = Date()) -> Glance {
        let unread = store.inboxUnread
        let mails = unread.prefix(Glance.keep).map { m in
            Glance.Mail(id: m.id, from: m.from.display, subject: m.subject.isEmpty ? "(no subject)".ui : m.subject,
                        date: m.date, text: store.cachedText(m).map { String($0.prefix(2_000)) })
        }
        // The newest code still fresh, read or not: the Watch's best use.
        let code = store.messages
            .filter { $0.mailbox == "INBOX" && now.timeIntervalSince($0.received ?? $0.date) < Glance.codeLife }
            .lazy.compactMap { m in store.code(for: m).map { Glance.Code(code: $0, from: m.from.display, date: m.received ?? m.date, mailID: m.id) } }
            .first
        let day = Calendar.current.startOfDay(for: now)
        let events = (calendar?.events(from: day, to: day.addingTimeInterval(86_400)) ?? []).map {
            Glance.Event(id: $0.id, title: $0.title, start: $0.start, end: $0.end, allDay: $0.allDay)
        }
        var glance = Glance(unread: unread.count, mails: Array(mails), code: code, events: events)
        if let calendar {
            let cal = Calendar.current
            let ahead = calendar.events(from: now, to: day.addingTimeInterval(15 * 86_400)).filter { $0.end > now }
            glance.upcoming = ahead.prefix(8).map { Glance.Event(id: $0.id, title: $0.title, start: $0.start, end: $0.end, allDay: $0.allDay) }
            // Every day an event touches, this month and next (a month's grid shows a few of the next).
            let month = cal.dateInterval(of: .month, for: now)!
            glance.zones = calendar.zones.compactMap { e in Zones.zone(e).map { Glance.Zone(short: Zones.short(e), id: $0.identifier) } }
            glance.busyDays = Glance.daysTouched(calendar.events(from: month.start, to: cal.date(byAdding: .month, value: 1, to: month.end)!)
                .map { ($0.start, $0.end) })
        }
        glance.accounts = store.accounts.map { a in
            Glance.Account(mark: a.provider.mark, color: store.accountColors[a.id].map(UInt32.init) ?? store.defaultColor(a.id),
                           unread: unread.filter { $0.accountID == a.id }.count)
        }
        glance.trip = nextTrip(store, now: now)
        return glance
    }

    /// The soonest flight, train or bus ahead, from the newest mails whose text is kept.
    /// shortcut: reads up to 120 recent mails at each publish; keep found trips in the store if it shows up slow.
    private static func nextTrip(_ store: PhoneStore, now: Date) -> Glance.Trip? {
        let recent = store.messages.filter { now.timeIntervalSince($0.date) < 90 * 86_400 }.prefix(120)
        var found: [Reservation] = []
        for m in recent {
            if let html = store.cachedHTML(m) { found += Reservations.find(inHTML: html) }
            if let text = store.cachedText(m) { found += Reservations.flights(inText: text) }
        }
        guard let t = found.filter({ [.flight, .train, .bus].contains($0.kind) && $0.start > now }).min(by: { $0.start < $1.start }) else { return nil }
        return Glance.Trip(kind: t.kind.rawValue, title: t.title, start: t.start, place: t.location)
    }

    private func sendToWatch(_ glance: Glance) {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              let data = try? JSONEncoder().encode(glance) else { return }
        try? session.updateApplicationContext(["glance": data])
    }

    /// What the Watch asked; an answer for "read" (the mail's text), else an empty one.
    fileprivate func handle(_ ask: [String: Any]) async -> [String: Any] {
        guard let store = PhoneStore.live else { return ["error": "Open Inbox on your iPhone once.".ui] }
        guard let id = ask["id"] as? String, let m = store.messages.first(where: { $0.id == id }) else {
            if ask["do"] as? String == "refresh" { publishFresh() }
            return [:]
        }
        switch ask["do"] as? String {
        case "read":
            await store.open(m)
            publish()
            return ["text": String((store.cachedText(m) ?? "").prefix(4_000))]
        // No undo on the wrist: straight to the server, as a notification's Delete.
        case "archive": store.archive(m); store.commitRemovalNow()
        case "delete": store.delete(m); store.commitRemovalNow()
        case "reply":
            guard let text = (ask["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
                  let account = store.account(m.accountID) else { return ["error": "Nothing to send.".ui] }
            var reply = OutgoingMessage.reply(to: m, body: store.cachedText(m) ?? "", from: store.me(account), all: false)
            reply.body = OutgoingMessage.signed(text + reply.body, store.signature(account.id))
            do { try store.queue(reply, account: account.id) } catch { return ["error": error.localizedDescription] }
        default: break
        }
        publish()
        return [:]
    }

    /// The Watch opened: whatever is newest, then send it.
    private func publishFresh() {
        last = nil
        Task { await PhoneStore.live?.refresh(); publish() }
    }
}

extension GlanceLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.last = nil; self.publish() }
    }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.last = nil; self.publish() }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        let ask = Carry(message), reply = Carry(replyHandler)
        Task { @MainActor in reply.value(await self.handle(ask.value)) }
    }

    /// Asked while the iPhone was out of reach: done when it arrives.
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        let ask = Carry(userInfo)
        Task { @MainActor in _ = await self.handle(ask.value) }
    }
}

/// WatchConnectivity's property lists (strings only) and its reply handler, which may be
/// called from any thread, carried across to the main actor.
private struct Carry<T>: @unchecked Sendable { let value: T; init(_ v: T) { value = v } }
