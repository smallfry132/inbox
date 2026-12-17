import SwiftUI
import InboxCore

/// "Sending to Mara in 8 s · Undo", for the mail most recently queued,
/// while it can still be taken back.
struct UndoToast: View {
    @Environment(MailStore.self) private var store

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let item = store.outbox.last(where: { $0.attempts == 0 && !$0.failed && $0.sendAfter > context.date
                && $0.sendAfter.timeIntervalSince(context.date) <= store.undoSeconds + 1 && !store.sending.contains($0.id) }) {
                let left = max(1, Int(item.sendAfter.timeIntervalSince(context.date).rounded(.up)))
                HStack(spacing: 12) {
                    Text("Sending to \(item.message.to.first?.display ?? item.message.recipients.first ?? "") in \(left) s")
                        .font(size: 13)
                        .monospacedDigit()
                        .lineLimit(1)
                    Button("Undo") {
                        if let back = store.undo(item.id) { store.composing = ComposeRequest(account: back.account, message: back.message, sign: false) }
                    }
                    .keyboardShortcut("z", modifiers: .command)
                    .fixedSize()
                    .buttonStyle(.plain)
                    .font(size: 12.5, weight: .semibold)
                    .padding(.horizontal, 12).frame(height: 28)
                    .background(Palette.ground.opacity(0.18), in: Capsule())
                }
                .foregroundStyle(Palette.ground)
                .padding(.leading, 16).padding(.trailing, 6)
                .frame(minHeight: 40)
                .background(Palette.ink, in: Capsule())
                .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
                .padding(.bottom, 24)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityElement(children: .combine)
                // Said once when it appears: the countdown is only on screen.
                .task(id: item.id) {
                    AccessibilityNotification.Announcement(String(format: "Sending to %@. Command-Z to undo.".ui,
                        item.message.to.first?.display ?? item.message.recipients.first ?? "")).post()
                }
            }
        }
    }
}

/// "Archived · Undo" for the seconds before the server hears of it; ⌘Z while it shows.
struct RemovalToast: View {
    @Environment(MailStore.self) private var store

    var body: some View {
        if let r = store.removal {
            HStack(spacing: 12) {
                Text(r.what).font(size: 13).lineLimit(1)
                Button("Undo") { store.undoRemoval() }
                    .keyboardShortcut("z", modifiers: .command)
                    .buttonStyle(.plain)
                    .font(size: 12.5, weight: .semibold)
                    .padding(.horizontal, 12).frame(height: 28)
                    .background(Palette.ground.opacity(0.18), in: Capsule())
            }
            // Its own width: squeezed by the reader, "Undo" became "Un…".
            .fixedSize()
            .foregroundStyle(Palette.ground)
            .padding(.leading, 16).padding(.trailing, 6)
            .frame(minHeight: 40)
            .background(Palette.ink, in: Capsule())
            .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
            .padding(.bottom, 24)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .combine)
            .task(id: r.id) { AccessibilityNotification.Announcement(String(format: "%@. Command-Z to undo.".ui, r.what)).post() }
        }
    }
}

/// Everything not sent yet: waiting, going, to be retried, or stopped.
struct OutboxSheet: View {
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Outbox").font(size: 18, weight: .semibold)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if store.outbox.isEmpty {
                Text("Everything has been sent.").font(size: 13).foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(store.outbox) { item in row(item) }
                }
            }
            Text("Mail waits here until your provider accepts it, and goes on trying after a restart. Inbox has no server, so it can only send while this Mac is awake and online.")
                .font(size: 11.5).foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(width: 560, height: 420)
        .background(Palette.ground)
    }

    private func row(_ item: OutboxItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.message.subject.isEmpty ? "(no subject)" : item.message.subject).font(size: 13, weight: .semibold)
                Text("To \(item.message.recipients.joined(separator: ", "))").font(size: 12).foregroundStyle(Palette.muted).lineLimit(1)
                Text(status(item)).font(size: 11.5).foregroundStyle(item.lastError == nil ? Palette.muted : Palette.unsafe)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if !store.sending.contains(item.id) {
                if item.lastError != nil { Button("Try now") { store.retry(item.id) } }
                else if item.sendAfter.timeIntervalSinceNow > store.undoSeconds + 1 { Button("Send Now") { store.retry(item.id) } }
                Button("Edit") {
                    if let back = store.undo(item.id) {
                        dismiss()
                        store.composing = ComposeRequest(account: back.account, message: back.message, sign: false)
                    }
                }
                Button("Delete") { store.discard(item.id) }
            }
        }
        .controlSize(.small)
        .padding(12)
        .background(Palette.tile, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func status(_ item: OutboxItem) -> String {
        if store.sending.contains(item.id) { return "Sending…" }
        if item.failed { return "Stopped: \(item.lastError ?? "")" }
        if let error = item.lastError {
            return "\(error) Trying again \(item.sendAfter.formatted(.relative(presentation: .named)))."
        }
        if store.offline { return "Waiting for the network." }
        return "Going \(item.sendAfter.formatted(.relative(presentation: .named)))."
    }
}
