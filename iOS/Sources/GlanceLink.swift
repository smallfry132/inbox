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
    /// The trips found in each mail (by id), scanned once off the main thread. Scanning 120 mails' text and
    /// HTML at every publish, on the main thread, was a third of the work while the list scrolled.
    private var trips: [String: [Reservation]] = [:]
    private var scanning = false
    private var pending: Task<Void, Never>?

    /// At launch, before any scene: the Watch can wake Inbox in the background.
    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// After anything that changes the inbox. Changes come in bursts (a refresh, marking read while scrolling):
    /// one publish a moment after the last of them, not one each.
    func publish() {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { self?.publishNow() }
        }
    }

    /// At once: going to the background, or woken there, there is no "a moment later".
    /// The widgets reload only when what they show changed.
    func publishNow() {
        pending?.cancel()
        guard let store = PhoneStore.live else { return }
        scanTrips(store)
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
        glance.trip = shared.nextTrip(store, now: now)
        return glance
    }

    private static func recent(_ store: PhoneStore, now: Date) -> [MessageSummary] {
        Array(store.messages.filter { now.timeIntervalSince($0.date) < 90 * 86_400 }.prefix(120))
    }

    /// The soonest flight, train or bus ahead, from the newest mails already scanned (scanTrips).
    private func nextTrip(_ store: PhoneStore, now: Date) -> Glance.Trip? {
        let found = Self.recent(store, now: now).flatMap { trips[$0.id] ?? [] }
        guard let t = found.filter({ [.flight, .train, .bus].contains($0.kind) && $0.start > now }).min(by: { $0.start < $1.start }) else { return nil }
        return Glance.Trip(kind: t.kind.rawValue, title: t.title, start: t.start, place: t.location)
    }

    /// Reads the recent mails not scanned yet over a read-only connection, off the main thread, then
    /// publishes again with what it found.
    private func scanTrips(_ store: PhoneStore) {
        guard !scanning, let path = store.storePath else { return }
        let fresh = Self.recent(store, now: Date()).filter { trips[$0.id] == nil }
        guard !fresh.isEmpty else { return }
        scanning = true
        Task {
            let found = await Task.detached(priority: .utility) { () -> [String: [Reservation]] in
                guard let reader = MailDB.reader(path: path) else { return [:] }
                var out: [String: [Reservation]] = [:]
                for m in fresh {
                    // A mail without its text yet isn't recorded: it's scanned once the text is here.
                    guard let body = reader.body(of: m) else { continue }
                    out[m.id] = (body.html.map(Reservations.find(inHTML:)) ?? []) + Reservations.flights(inText: body.text)
                }
                return out
            }.value
            trips.merge(found) { _, new in new }
            scanning = false
            if found.values.contains(where: { !$0.isEmpty }) { publishNow() }
        }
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
            publishNow()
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
        publishNow()
        return [:]
    }

    /// The Watch opened: whatever is newest, then send it.
    private func publishFresh() {
        last = nil
        Task { await PhoneStore.live?.refresh(); publishNow() }
    }
}

extension GlanceLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.last = nil; self.publishNow() }
    }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.last = nil; self.publishNow() }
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
