import SwiftUI
import InboxCore

/// Every attachment in mail kept on the Mac, newest first; filter by
/// name or sender; open, or show the mail it came in.
struct AttachmentsSheet: View {
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    /// Logos and icons a mail's own layout brings along: out of the list unless asked for.
    @AppStorage("attachmentsInline") private var showInline = false

    var body: some View {
        let all = store.allAttachments().filter { entry in
            guard showInline || !entry.inline else { return false }
            let t = typed.trimmingCharacters(in: .whitespaces).lowercased()
            return t.isEmpty || entry.name.lowercased().contains(t) || entry.message.from.display.lowercased().contains(t)
        }
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Attachments").font(size: 18, weight: .semibold)
                Spacer()
                Toggle("Pictures inside mails", isOn: $showInline).toggleStyle(.checkbox)
                    .help("Logos and icons that a mail's own layout brings along")
                TextField("Name or sender", text: $typed).textFieldStyle(.roundedBorder).frame(width: 200)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(all.enumerated()), id: \.offset) { _, entry in
                        HStack(spacing: 12) {
                            Image(systemName: Self.icon(entry.name)).frame(width: 22).foregroundStyle(Palette.muted)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(entry.name).font(size: 13).lineLimit(1)
                                    if let bytes = entry.bytes {
                                        Text(Int64(bytes).formatted(.byteCount(style: .file))).font(size: 11.5).foregroundStyle(Palette.muted)
                                    }
                                }
                                Text("\(entry.message.from.display) · \(MessageRow.time(entry.message.date)) · \(entry.message.subject)")
                                    .font(size: 11.5).foregroundStyle(Palette.muted).lineLimit(1)
                            }
                            Spacer()
                            Button("Show Mail") { dismiss(); store.reveal(entry.message.id) }
                                .accessibilityLabel(String(format: "Show the mail with %@".ui, entry.name))
                            Button("Save…") { store.saveAttachment(entry.name, of: entry.message) }
                                .help(String(format: "Save %@ to your Mac".ui, entry.name))
                                .accessibilityLabel(String(format: "Save %@ to your Mac".ui, entry.name))
                            Button("Preview") { store.openAttachment(entry.name, of: entry.message) }
                                .accessibilityLabel(String(format: "Preview %@".ui, entry.name))
                        }
                        .controlSize(.small)
                        .contextMenu {
                            Button("Save…") { store.saveAttachment(entry.name, of: entry.message) }
                            Button("Quick Look") { store.openAttachment(entry.name, of: entry.message) }
                            Button("Show in Finder") { store.openAttachment(entry.name, of: entry.message, .reveal) }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(Palette.tile, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                }
            }
            .overlay {
                if all.isEmpty {
                    Text(typed.isEmpty ? "Attachments of mails you've opened show here." : "Nothing matches.")
                        .font(size: 13).foregroundStyle(Palette.muted)
                }
            }
            Text("Opened files are marked as downloads, so macOS checks them before they run.")
                .font(size: 11.5).foregroundStyle(Palette.muted)
        }
        .padding(24)
        .frame(width: 640, height: 520)
        .background(Palette.ground)
    }

    static func icon(_ name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "pdf": "doc.richtext"
        case "jpg", "jpeg", "png", "heic", "gif", "webp": "photo"
        case "zip", "gz", "7z", "rar": "doc.zipper"
        case "ics": "calendar"
        case "mp3", "m4a", "wav": "waveform"
        case "mov", "mp4": "film"
        default: "doc"
        }
    }
}

/// Who a mail is from: their addresses, how much you've had from them,
/// recent subjects and files, and a quick way to write or see it all.
struct SenderCard: View {
    @Environment(MailStore.self) private var store
    let person: Address
    let account: String
    @Binding var shown: Bool

    var body: some View {
        let theirs = store.messages.filter { $0.from.email.lowercased() == person.email.lowercased() }
        let files = store.allAttachments().filter { $0.message.from.email.lowercased() == person.email.lowercased() }.prefix(4)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Avatar(person: person, size: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(person.display).font(size: 15, weight: .semibold)
                    Text(person.email).font(size: 12).foregroundStyle(Palette.muted).textSelection(.enabled)
                }
            }
            HStack(spacing: 8) {
                Button("Write") {
                    shown = false
                    if let a = store.account(account) {
                        store.composing = ComposeRequest(account: a.id, message: OutgoingMessage(from: store.me(a), to: [person], subject: "", body: ""))
                    }
                }
                .keyboardShortcut(.defaultAction)
                Button("All their mail") { shown = false; store.filter = "from:\(person.email)" }
            }
            Text(theirs.count == 1 ? "1 mail kept" : "\(theirs.count) mails kept")
                .font(size: 11.5).foregroundStyle(Palette.muted)
            if !theirs.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Recent").font(size: 11.5).foregroundStyle(Palette.muted)
                    ForEach(theirs.prefix(4)) { m in
                        Button { shown = false; store.reveal(m.id) } label: {
                            HStack {
                                Text(m.subject.isEmpty ? "(no subject)" : m.subject).lineLimit(1)
                                Spacer()
                                Text(MessageRow.time(m.date)).foregroundStyle(Palette.muted)
                            }
                            .font(size: 12.5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if !files.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Files").font(size: 11.5).foregroundStyle(Palette.muted)
                    ForEach(Array(files.enumerated()), id: \.offset) { _, f in
                        Button { store.openAttachment(f.name, of: f.message) } label: {
                            Label(f.name, systemImage: AttachmentsSheet.icon(f.name)).font(size: 12.5).lineLimit(1)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 320)
    }
}
