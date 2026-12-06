import SwiftUI
import WatchConnectivity
import WidgetKit

/// Inbox on the wrist: the newest code, today's events and unread mail, read, archived,
/// deleted or answered. The iPhone does the mail (GlanceLink there); the Watch keeps no
/// account and no password, only the last `Glance` the iPhone sent.
@main
struct InboxWatchApp: App {
    @State private var store = WatchStore()

    var body: some Scene {
        WindowGroup { WatchRoot().environment(store) }
    }
}

extension String {
    var ui: String { Bundle.main.localizedString(forKey: self, value: nil, table: nil) }
}

/// Green for codes, as on the iPhone.
let codeGreen = Color(red: 0.29, green: 0.87, blue: 0.50)

@Observable @MainActor
final class WatchStore: NSObject {
    private(set) var glance: Glance
    /// Texts fetched from the iPhone while the app is open.
    private(set) var texts: [String: String] = [:]
    private(set) var problem: String?
    let demo = ProcessInfo.processInfo.arguments.contains("-demo")

    override init() {
        glance = demo ? .watchDemo : Glance.load() ?? .empty
        super.init()
        guard !demo, WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    fileprivate func received(_ new: Glance) {
        glance = new
        // Complications read the same file; they get no mail text.
        if new.withoutText.save() { WidgetCenter.shared.reloadAllTimelines() }
    }

    /// The newest from the iPhone; it checks the mail first if it can.
    func refresh() { ask(["do": "refresh"], quiet: true) }

    func text(of m: Glance.Mail) -> String? { texts[m.id] ?? m.text }

    func read(_ m: Glance.Mail) {
        guard !demo else { return }
        ask(["do": "read", "id": m.id]) { [weak self] answer in
            if let text = answer["text"] as? String { self?.texts[m.id] = text }
        }
    }

    func archive(_ m: Glance.Mail) { drop(m); ask(["do": "archive", "id": m.id], queue: true) }
    func delete(_ m: Glance.Mail) { drop(m); ask(["do": "delete", "id": m.id], queue: true) }
    func reply(_ m: Glance.Mail, _ text: String) { ask(["do": "reply", "id": m.id, "text": text], queue: true) }

    /// Gone from the list now; the iPhone's next glance agrees.
    private func drop(_ m: Glance.Mail) {
        var g = glance
        g.mails.removeAll { $0.id == m.id }
        g.unread = max(0, g.unread - 1)
        received(g)
    }

    /// Now if the iPhone is in reach; otherwise, for what must happen, as soon as it is.
    /// `quiet`: the open-time refresh; out of reach, the last glance simply stays.
    private func ask(_ message: [String: Any], queue: Bool = false, quiet: Bool = false, answer: (@MainActor @Sendable ([String: Any]) -> Void)? = nil) {
        guard !demo, WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        problem = nil
        if session.isReachable {
            // WatchConnectivity answers on its own queue: hop to the main actor.
            let carried = Reply(message)
            session.sendMessage(message, replyHandler: { @Sendable reply in
                let r = Reply(reply)
                Task { @MainActor in
                    if let error = r.value["error"] as? String { self.problem = error }
                    answer?(r.value)
                }
            }, errorHandler: { @Sendable _ in
                Task { @MainActor in
                    if queue { WCSession.default.transferUserInfo(carried.value) } else if !quiet { self.problem = "iPhone not in reach.".ui }
                }
            })
        } else if queue {
            session.transferUserInfo(message)
        } else if !quiet {
            problem = "iPhone not in reach.".ui
        }
    }
}

private struct Reply: @unchecked Sendable { let value: [String: Any]; init(_ v: [String: Any]) { value = v } }

extension WatchStore: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let data = session.receivedApplicationContext["glance"] as? Data
        Task { @MainActor in
            if let data, let g = try? JSONDecoder().decode(Glance.self, from: data) { self.received(g) }
            self.refresh()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        guard let data = context["glance"] as? Data, let g = try? JSONDecoder().decode(Glance.self, from: data) else { return }
        Task { @MainActor in self.received(g) }
    }
}

extension Glance {
    /// Made-up, for screenshots (`-demo`).
    static var watchDemo: Glance {
        let now = Date()
        return Glance(unread: 4, mails: [
            Mail(id: "1", from: "Mara Lindqvist", subject: "Studio floor plan", date: now.addingTimeInterval(-600),
                 text: "Hi! Attached is the floor plan for the studio. Could you sign it and send it back by Friday? Thanks, Mara"),
            Mail(id: "2", from: "Train Tickets", subject: "Your booking for Friday", date: now.addingTimeInterval(-3600),
                 text: "Your seat 42 in coach 7 is booked. Departure 08:12."),
            Mail(id: "3", from: "Jonas Weber", subject: "Dinner on Saturday?", date: now.addingTimeInterval(-7200),
                 text: "We're thinking 7 pm at the Italian place. Are you in?"),
            Mail(id: "4", from: "Library", subject: "Books due next week", date: now.addingTimeInterval(-86_000),
                 text: "Two books are due on Tuesday."),
        ], code: Code(code: "482913", from: "Bank", date: now.addingTimeInterval(-60), mailID: "5"),
        events: [
            Event(id: "a", title: "Design review", start: now.addingTimeInterval(3600), end: now.addingTimeInterval(5400), allDay: false),
            Event(id: "b", title: "Call with Mara", start: now.addingTimeInterval(14_400), end: now.addingTimeInterval(16_200), allDay: false),
        ])
    }
}

// MARK: Screens

struct WatchRoot: View {
    @Environment(WatchStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @State private var path: [Glance.Mail] = []

    var body: some View {
        NavigationStack(path: $path) {
            TimelineView(.everyMinute) { time in
                let g = store.glance
                List {
                    if let code = g.code(at: time.date) {
                        Section { CodeCard(code: code) }
                    }
                    let events = g.events(after: time.date).prefix(3)
                    if !events.isEmpty {
                        Section("Today".ui) {
                            ForEach(events) { e in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(e.title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                                    Text(e.allDay ? "All day".ui : e.start.formatted(date: .omitted, time: .shortened))
                                        .font(.system(size: 13).monospacedDigit()).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    Section {
                        if g.mails.isEmpty {
                            Text("All read".ui).foregroundStyle(.secondary)
                        }
                        ForEach(g.mails) { m in
                            NavigationLink(value: m) { MailRow(mail: m) }
                                // Delete is red, everywhere.
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) { store.delete(m) } label: { Label("Delete".ui, systemImage: "trash") }
                                        .tint(.red)
                                    Button { store.archive(m) } label: { Label("Archive".ui, systemImage: "archivebox") }
                                        .tint(.gray)
                                }
                        }
                    } header: {
                        Text(g.unread == 0 ? "Mail".ui : String(format: "%lld unread".ui, g.unread))
                    }
                    if let problem = store.problem {
                        Text(problem).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Inbox")
            // The mail itself: once read it leaves the unread list, but stays open.
            .navigationDestination(for: Glance.Mail.self) { WatchMail(mail: $0) }
        }
        .onChange(of: phase) { _, now in if now == .active { store.refresh() } }
        // `-open 1`: the second mail, for screenshots and tests.
        .task {
            let args = ProcessInfo.processInfo.arguments
            guard let i = args.firstIndex(of: "-open") else { return }
            try? await Task.sleep(for: .seconds(2))
            let n = args.indices.contains(i + 1) ? Int(args[i + 1]) ?? 0 : 0
            if store.glance.mails.indices.contains(n) { path = [store.glance.mails[n]] }
        }
    }
}

struct CodeCard: View {
    let code: Glance.Code

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(code.from).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
            Text(code.code).font(.system(size: 30, weight: .bold, design: .monospaced)).foregroundStyle(codeGreen)
                .minimumScaleFactor(0.5).lineLimit(1)
            Text(code.date.formatted(.relative(presentation: .named))).font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(format: "Sign-in code from %@: %@".ui, code.from, code.code.map(String.init).joined(separator: " ")))
    }
}

struct MailRow: View {
    let mail: Glance.Mail

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(mail.from).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 2)
                Text(mail.date, format: .dateTime.hour().minute()).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
            }
            Text(mail.subject).font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(2)
        }
        .padding(.vertical, 2)
    }
}

struct WatchMail: View {
    @Environment(WatchStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let mail: Glance.Mail
    @State private var asking = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(mail.from).font(.system(size: 16, weight: .semibold))
                Text(mail.subject).font(.system(size: 15))
                Text(mail.date.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 12)).foregroundStyle(.secondary)
                Divider()
                if let text = store.text(of: mail) {
                    Text(text.trimmingCharacters(in: .whitespacesAndNewlines)).font(.system(size: 15))
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
                TextFieldLink(prompt: Text("Reply".ui)) {
                    Label("Reply".ui, systemImage: "arrowshape.turn.up.left")
                } onSubmit: { text in
                    store.reply(mail, text)
                    dismiss()
                }
                .padding(.top, 6)
                Button { store.archive(mail); dismiss() } label: { Label("Archive".ui, systemImage: "archivebox") }
                Button(role: .destructive) { asking = true } label: { Label("Delete".ui, systemImage: "trash") }
                    .tint(.red).foregroundStyle(.red)
            }
        }
        .onAppear { store.read(mail) }
        .confirmationDialog("Delete this mail?".ui, isPresented: $asking) {
            Button("Delete".ui, role: .destructive) { store.delete(mail); dismiss() }
        }
    }
}
