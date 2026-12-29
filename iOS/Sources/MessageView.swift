import SwiftUI
import QuickLook
import WebKit
import InboxCore

/// i2 · One mail: who and when, the verified badge, a code in its own card, then the text.
/// HTML as on the Mac: scripts off, nothing loaded from the web.
struct MessageView: View {
    let message: MessageSummary
    /// The mail below this one in the list: pulling past the end opens it.
    var next: MessageSummary? = nil
    var openNext: () -> Void = {}
    /// How far past the end the page is pulled (points), and whether that's far enough.
    /// How far the mail's end is pulled up. In an object of its own: as plain state, every frame of a pull
    /// (and of the bounce at a mail's end) redrew the whole mail view, cards and date search included.
    @State private var pulling = PullState()
    @State private var holding: Task<Void, Never>?
    private static let pullToNext: CGFloat = 110
    /// The hint's height plus a little air above it.
    private static let hintHeight: CGFloat = 82
    /// HTML mail from edge to edge in light mode. In dark mode it stays light (MailWeb), so it gets the
    /// rounded card with the 20-pt margins: a card on the dark page, not a glaring white band.
    private var edgeToEdge: Bool { scheme == .light }
    @Environment(\.colorScheme) private var scheme
    @Environment(PhoneStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    @State private var expanded: Set<String> = []
    @State private var webHeight: CGFloat = 200
    /// Settings › Opening mail; or "Load images" for this one mail.
    @AppStorage("loadRemoteImages") private var remoteAlways = false
    @AppStorage("findDates") private var findDates = true
    @AppStorage("answerInvites") private var answerInvites = true
    @State private var remoteHere = false
    /// i8 · A date found in the mail, being added to the calendar.
    @State private var adding: AddEventSheet.Proposal?
    @State private var snoozing: MessageSummary?
    @State private var notVerified = false
    @State private var translated: String?
    @State private var showingTranslation = false
    @State private var leaving: PhoneStore.Left?
    @State private var unsubscribing = false
    @State private var previewing: URL?
    @State private var signing: SignBox?
    @State private var signedCopy: (Data, String)?
    @State private var loadingAttachment: String?
    @State private var attachmentError: String?
    @State private var trusting = false

    private var thread: [MessageSummary] { store.conversation(of: message) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(message.subject.isEmpty ? "(no subject)".ui : message.subject)
                    .font(.ui(size: 24, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                if thread.count > 1 {
                    Text(String(format: "%lld messages · %@".ui, thread.count, people))
                        .font(.ui(size: 13)).foregroundStyle(Ink.muted)
                }
                // The sender: a tap shows all their mail, as in Gmail.
                NavigationLink { SenderMailView(sender: message.from) } label: {
                HStack(spacing: 10) {
                    Avatar(initials: message.from.initials, email: message.from.email)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(message.from.display).font(.ui(size: 15, weight: .semibold)).foregroundStyle(Ink.ink)
                        // Hide My Email: the real sender iCloud vouched for; replies still go through the relay.
                        let relayed = store.bodies[message.id]?.auth?.relayedFrom
                        Text([relayed ?? message.from.email, relayed != nil ? "via Hide My Email".ui : "",
                              store.account(message.accountID)?.provider.name ?? "",
                              MailRow.time(message.date)].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.ui(size: 13)).foregroundStyle(Ink.muted).lineLimit(2)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.ui(size: 13, weight: .semibold)).foregroundStyle(Ink.muted)
                }
                .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows all mail from this sender".ui)
                // A pass only says which domain sent it: with signs of a fake, no green badge at all.
                let signs = store.phishing(message)
                let body = store.bodies[message.id]
                let shown = body.flatMap { b in (showingTranslation ? translated : nil).flatMap { b.html != nil ? $0 : nil } ?? b.html }
                // One row: Verified on the left; Translate and Load images as icons on the right.
                HStack(spacing: 8) {
                    if let auth = body?.auth {
                        if auth.verdict == .verified, signs.isEmpty {
                            Label("Verified".ui, systemImage: "checkmark.shield")
                                .font(.ui(size: 13, weight: .medium)).foregroundStyle(Ink.safe)
                                .padding(.horizontal, 12).frame(height: 34)
                                .background(Ink.chip, in: Capsule())
                                .accessibilityLabel(String(format: "Verified · %@".ui, Leaks.site(auth.relayedFrom ?? message.from.email)))
                        } else if auth.verdict == .suspicious {
                            Button { notVerified.toggle() } label: {
                                Label("Sender not verified".ui, systemImage: "exclamationmark.shield")
                                    .font(.ui(size: 13, weight: .medium)).foregroundStyle(Ink.muted)
                                    .padding(.horizontal, 12).frame(height: 34)
                                    .background(Ink.chip, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    // S/MIME: recognised here; iOS gives apps no way to check or open it, the Mac does.
                    if let smime = body?.smime {
                        // A seal, not the squiggle: that one is Sign this PDF.
                        Label(smime.kind == .encrypted ? "Encrypted".ui : "Signed".ui, systemImage: smime.kind == .encrypted ? "lock.fill" : "checkmark.seal")
                            .font(.ui(size: 13, weight: .medium)).foregroundStyle(Ink.muted)
                            .padding(.horizontal, 12).frame(height: 34)
                            .background(Ink.chip, in: Capsule())
                            .accessibilityHint(smime.kind == .encrypted ? "Encrypted with S/MIME. Open it in Inbox on your Mac, with your certificate.".ui
                                                                        : "Signed with S/MIME. Inbox on the Mac checks the signature.".ui)
                    }
                    Spacer(minLength: 0)
                    // The mail's own actions together on the right: Load images, then Translate.
                    if let shown, !remoteAlways, MailHTML.hasRemoteContent(shown) {
                        let always = store.imagesFrom(message)
                        // This once, or for this sender from now on; a sender always loaded can be stopped here.
                        Menu {
                            if !always, !remoteHere {
                                Button("Load images".ui, systemImage: "photo") {
                                    remoteHere = true
                                    let kept = Trackers.remove(from: shown).removed
                                    if kept > 0 { store.notice = String(format: kept == 1 ? "Images loaded. 1 tracker kept out.".ui : "Images loaded. %lld trackers kept out.".ui, kept) }
                                }
                            }
                            if always {
                                Button("Stop Loading from This Sender".ui, systemImage: "photo.badge.minus") { store.loadImages(from: message, false) }
                            } else {
                                Button("Always Load from This Sender".ui, systemImage: "photo.badge.checkmark") { store.loadImages(from: message) }
                            }
                        } label: { Image(systemName: always || remoteHere ? "photo.fill" : "photo").modifier(IconChip()) }
                            .accessibilityLabel("Load images".ui)
                            .accessibilityHint("Images from the web are off, so the sender can't see that you opened this.".ui)
                    }
                    if let body {
                        TranslateBar(text: body.text, html: body.html, translated: $translated, showing: $showingTranslation)
                    }
                }
                if notVerified, let auth = body?.auth, auth.verdict == .suspicious {
                    Text(auth.reasons.joined(separator: " ")).font(.ui(size: 13)).foregroundStyle(Ink.muted)
                }
                if !signs.isEmpty { phishingCard(signs) }
                if let code = store.code(for: message) { codeCard(code) }
                let renewal = store.bodies[message.id].flatMap { b in store.scan("renewal", message.id, b.text) { Renewals.find(in: b.text) } }
                if let renewal { renewalCard(renewal) }
                // The same day as the renewal: its card says it already.
                if findDates, let body = store.bodies[message.id],
                   let found = store.scan("date", message.id, body.text, {
                       DateFinder.find(in: body.text, bulk: body.unsubscribe != nil, forwarded: DateFinder.forwarded(message.subject)).first }),
                   renewal.map({ !Calendar.current.isDate($0.date, inSameDayAs: found.start) }) ?? true {
                    dateCard(found, in: body.text)
                }
                if store.isDraft(message) {
                    PrimaryButton(title: "Continue Writing".ui, height: 48) { store.continueDraft(message) }
                }
                let invite = answerInvites ? store.bodies[message.id]?.calendar.flatMap { ics in store.scan("invite", message.id, ics) { Invitation(ics) } } : nil
                if let invite {
                    InvitationCard(invite: invite, message: message) { adding = $0 }
                } else if let text = store.bodies[message.id]?.text, let join = store.scan("join", message.id, text, { MeetingLink.find(in: text) }) {
                    // A call link in an ordinary mail: Join, as on an invitation.
                    JoinButton(url: join)
                }
                if let body = store.bodies[message.id] {
                    // Mailing lists: leave in one tap, the way the mail itself says how.
                    // Not on a booking, order or sign-in mail, which often carries the header too.
                    if let how = body.unsubscribe, !how.isEmpty, !Transactional.check(subject: message.subject) { unsubscribeRow }
                    if let html = shown {
                        MailWeb(html: html, allowRemote: remoteAlways || remoteHere || store.imagesFrom(message), height: $webHeight)
                            .frame(height: webHeight)
                            .clipShape(RoundedRectangle(cornerRadius: edgeToEdge ? 0 : 16, style: .continuous))
                            // Out over the page's 20-pt margins: the whole width for the mail.
                            .padding(.horizontal, edgeToEdge ? -20 : 0)
                    } else if body.smime?.kind == .encrypted, body.text.isEmpty {
                        Label("Encrypted with S/MIME. Open it in Inbox on your Mac, with your certificate.".ui, systemImage: "lock.fill")
                            .font(.ui(size: 15)).foregroundStyle(Ink.muted)
                    } else {
                        Text(showingTranslation ? translated ?? body.text : body.text)
                            .font(.ui(size: 16)).lineSpacing(5).foregroundStyle(Ink.body).textSelection(.enabled)
                    }
                    // Tap: the file in Quick Look (share, save to Files, mark up a PDF).
                    ForEach(body.attachments, id: \.self) { name in
                        HStack(spacing: 8) {
                            Button { Task { await openAttachment(name) } } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "paperclip").foregroundStyle(Ink.muted)
                                    // Two lines: next to Sign, a long name wraps rather than being cut.
                                    Text(name).font(.ui(size: 15, weight: .medium)).foregroundStyle(Ink.ink).lineLimit(2)
                                    Spacer(minLength: 4)
                                    if loadingAttachment == name { ProgressView().controlSize(.small) }
                                }
                                .padding(.horizontal, 14).frame(minHeight: 44)
                                .background(Ink.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(format: "Attachment: %@".ui, name))
                            .accessibilityHint("Opens the attachment".ui)
                            // A form to sign: signed and answered without leaving Inbox.
                            if name.lowercased().hasSuffix(".pdf") {
                                Button { Task { await startSigning(name) } } label: {
                                    Label("Sign".ui, systemImage: "signature").font(.ui(size: 15, weight: .medium)).foregroundStyle(Ink.ink)
                                        .padding(.horizontal, 14).frame(minHeight: 44)
                                        .background(Ink.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(String(format: "Sign %@ and reply".ui, name))
                            }
                        }
                    }
                    if let attachmentError { Text(attachmentError).font(.footnote).foregroundStyle(.red) }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                }
                if thread.count > 1 { earlier }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
        }
        // The mail ends where it ends; pulled past it, the next one shows in the space that opens,
        // and holding there (or letting go) opens it.
        .overlay(alignment: .bottom) {
            // Only in the space the pull opens: it hangs just under the mail's end and follows it.
            if let next { PullHint(state: pulling, subject: next.subject, hintHeight: Self.hintHeight) }
        }
        .accessibilityAction(named: "Next mail".ui) { if next != nil { openNext() } }
        .onScrollGeometryChange(for: CGFloat.self) { g in
            // How far the bottom is pulled past the end (a short mail's end is the screen's).
            g.contentOffset.y + g.containerSize.height - max(g.contentSize.height, g.containerSize.height) + g.contentInsets.bottom
        } action: { _, now in pulling.set(max(0, now), line: Self.pullToNext) }
        .onScrollPhaseChange { old, new in
            if old == .interacting, new != .interacting, next != nil, pulling.past { openNext() }
        }
        // Held past the line for a moment: the next mail, without letting go.
        .onChange(of: pulling.past) { _, past in
            holding?.cancel()
            guard past, next != nil else { return }
            holding = Task {
                try? await Task.sleep(for: .milliseconds(450))
                if !Task.isCancelled, pulling.past { openNext() }
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: pulling.past) { _, now in now && next != nil }
        // No band behind the bottom bar (a milky strip across the mail): the glass buttons float over the mail.
        .scrollEdgeEffectHidden(true, for: .bottom)
        .background(Ink.ground.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        // The mail's own Archive, Trash and Reply take the bottom; the tabs step aside, as in Mail.
        .toolbar(.hidden, for: .tabBar)
        .snoozeChooser($snoozing)
        // Add to Calendar, from a date in the mail or an invitation.
        .sheet(item: Binding(get: { adding.map(ProposalBox.init) }, set: { adding = $0?.proposal })) { AddEventSheet(proposal: $0.proposal) }
        .quickLookPreview($previewing)
        // The reply with the signed copy opens once the signing screen is gone (one screen at a time).
        // `-demo -open 1 -sign`: straight to signing its PDF, for screenshots.
        .task {
            if ProcessInfo.processInfo.arguments.contains("-sign"), let pdf = store.bodies[message.id]?.attachments.first(where: { $0.hasSuffix(".pdf") }) {
                await startSigning(pdf)
            }
        }
        .fullScreenCover(item: $signing, onDismiss: {
            guard let (data, name) = signedCopy else { return }
            signedCopy = nil
            do { try store.reply(to: message, with: data, named: name) } catch { attachmentError = error.localizedDescription }
        }) { box in SignPDFView(name: box.name, file: box.file, message: message) { signedCopy = ($0, box.name) } }
        // Snoozed from here: back to the list, where it's gone until then.
        .onChange(of: store.snoozed[message.id]) { _, until in if until != nil { dismiss() } }
        .task { await store.open(message) }
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                // Settings › Left-handed: the same bar mirrored, Reply under the left thumb.
                if leftHanded { replyAndMore; Spacer(); removeButtons } else { removeButtons; Spacer(); replyAndMore }
            }
        }
    }

    @AppStorage("leftHanded") private var leftHanded = false

    @ViewBuilder private var removeButtons: some View {
        if leftHanded { trashButton }
        if store.canArchive(message) {
            Button { store.archive(message); dismiss() } label: { Label("Archive".ui, systemImage: "archivebox") }
        }
        if !leftHanded { trashButton }
    }

    private var trashButton: some View {
        Button { store.delete(message); dismiss() } label: { Label("Trash".ui, systemImage: "trash") }
    }

    @ViewBuilder private var replyAndMore: some View {
        if leftHanded { replyButton }
        // The rest in plain sight, not behind a hold on Reply.
        Menu {
            Button { store.reply(message, all: true) } label: { Label("Reply All".ui, systemImage: "arrowshape.turn.up.left.2") }
            Button { store.forward(message) } label: { Label("Forward".ui, systemImage: "arrowshape.turn.up.right") }
            Divider()
            Button { store.toggleSeen(message); dismiss() } label: { Label("Mark as Unread".ui, systemImage: "envelope.badge") }
            Button { snoozing = message } label: { Label("Snooze…".ui, systemImage: "moon.zzz") }
            RemindMenu(message: message)
        } label: {
            Label("More".ui, systemImage: "ellipsis.circle")
        }
        if !leftHanded { replyButton }
    }

    private var replyButton: some View {
        Button { store.reply(message, all: false) } label: { Label("Reply".ui, systemImage: "arrowshape.turn.up.left") }
    }

    /// "Jo and you", "Mara, Jo and you".
    private var people: String {
        var names: [String] = []
        for m in thread {
            let name = store.accounts.contains(where: { $0.email == m.from.email.lowercased() }) ? "you".ui : m.from.display.components(separatedBy: " ").first ?? m.from.display
            if !names.contains(name) { names.append(name) }
        }
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " " + "and".ui + " " + names.last!
    }

    /// i11 · The rest of the conversation, newest first: a line each, the whole mail on a tap.
    private var earlier: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Rectangle().fill(Ink.hairline).frame(height: 1)
                Text("Earlier".ui).font(.ui(size: 12, weight: .semibold)).foregroundStyle(Ink.muted)
                Rectangle().fill(Ink.hairline).frame(height: 1)
            }
            .padding(.vertical, 12)
            ForEach(thread.filter { $0.id != message.id }) { m in
                let open = expanded.contains(m.id)
                Button {
                    if open { expanded.remove(m.id) } else {
                        expanded.insert(m.id)
                        Task { await store.open(m) }
                    }
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Avatar(initials: m.from.initials, email: m.from.email, size: open ? 28 : 24)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(m.from.display).font(.ui(size: 14, weight: .semibold)).lineLimit(1)
                                Spacer()
                                Text(MailRow.time(m.date)).font(.ui(size: 12)).foregroundStyle(Ink.muted)
                            }
                            let text = store.bodies[m.id]?.text ?? m.subject
                            Text(open ? Quotes.strip(text).text : text.replacingOccurrences(of: "\n", with: " "))
                                .font(.ui(size: open ? 15 : 13)).foregroundStyle(open ? Ink.body : Ink.muted)
                                .lineLimit(open ? nil : 1).multilineTextAlignment(.leading)
                        }
                    }
                    .padding(.vertical, 8).frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(open ? "" : "Shows the whole mail".ui)
            }
        }
    }

    /// "Unsubscribe", then what happened: left, a mail in the Outbox, or their page to finish on.
    private var unsubscribeRow: some View {
        let left = store.unsubscribed[message.from.email.lowercased()] != nil
        return HStack(spacing: 10) {
            Image(systemName: "envelope.badge.minus").foregroundStyle(Ink.muted)
            Text(status(left)).font(.ui(size: 13)).foregroundStyle(Ink.muted)
            Spacer(minLength: 6)
            if unsubscribing { ProgressView().controlSize(.small) }
            else if !left {
                Button {
                    unsubscribing = true
                    Task { leaving = await store.unsubscribe(message); unsubscribing = false }
                } label: {
                    // 44 points to tap, the word as it looks.
                    Text("Unsubscribe".ui).font(.ui(size: 13, weight: .semibold))
                        .padding(.horizontal, 8).frame(minHeight: 44).contentShape(Rectangle())
                        .padding(.horizontal, -8).padding(.vertical, -12)
                }
            }
        }
        .padding(12)
        .background(Ink.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func status(_ left: Bool) -> String {
        switch leaving {
        case .outbox: return "The unsubscribe mail is in the Outbox.".ui
        case .page: return String(format: "Finish on %@'s page; Inbox can't tell from here whether it worked.".ui, Leaks.site(message.from.email))
        case .failed(let why) where !why.isEmpty: return why
        default: return left ? "You left this list.".ui : "A mailing list.".ui
        }
    }

    struct SignBox: Identifiable { let name: String; let file: URL; var id: URL { file } }

    private func startSigning(_ name: String) async {
        loadingAttachment = name
        attachmentError = nil
        defer { loadingAttachment = nil }
        do { signing = SignBox(name: name, file: try await store.attachment(name, of: message)) } catch {
            attachmentError = String(format: "Couldn't open %@: %@".ui, name, error.localizedDescription)
        }
    }

    private func openAttachment(_ name: String) async {
        loadingAttachment = name
        attachmentError = nil
        defer { loadingAttachment = nil }
        do { previewing = try await store.attachment(name, of: message) } catch {
            attachmentError = String(format: "Couldn't open %@: %@".ui, name, error.localizedDescription)
        }
    }

    /// i2 · Signs the mail pretends to be someone else: the same words as on the Mac.
    private func phishingCard(_ signs: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("This mail may not be from who it says".ui, systemImage: "exclamationmark.triangle.fill")
                .font(.ui(size: 15, weight: .semibold)).foregroundStyle(.red)
            ForEach(signs, id: \.self) { Text("• " + $0).font(.ui(size: 14)).foregroundStyle(Ink.body) }
            Text("Don't enter passwords or payment details from its links. If in doubt, open the site yourself.".ui)
                .font(.ui(size: 13)).foregroundStyle(Ink.muted)
            Button("It's Genuine…".ui) { trusting = true }
                .font(.ui(size: 14, weight: .semibold)).foregroundStyle(Ink.ink)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.07), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.red.opacity(0.25)))
        .accessibilityElement(children: .combine)
        .confirmationDialog(String(format: "Trust mail from %@?".ui, message.from.email), isPresented: $trusting, titleVisibility: .visible) {
            Button("Trust This Sender".ui) { store.trust(message.from.email) }
            Button("Cancel".ui, role: .cancel) {}
        } message: {
            Text("Inbox won't warn about this address again. Only do this if you know the sender really writes from it.".ui)
        }
    }

    /// "A date in this mail · Wed 17 Dec, 15:00" → Add to Calendar.
    private func dateCard(_ found: FoundDate, in text: String) -> some View {
        Button {
            let first = message.from.name.split(separator: " ").first.map(String.init) ?? message.from.email
            // The call in the mail, if any: its link on the event, its dial-in numbers in the notes.
            adding = AddEventSheet.Proposal(title: message.subject, start: found.start, allDay: found.allDay, zone: found.zone,
                                            sender: String(format: "%@'s mail".ui, first), end: found.end,
                                            notes: MeetingLink.dialIn(in: text), url: MeetingLink.find(in: text))
        } label: {
            // The action on its own line above the date, so neither gives way at any text size.
            HStack(spacing: 10) {
                Image(systemName: "calendar.badge.plus").foregroundStyle(Ink.muted)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add to Calendar".ui).font(.ui(size: 14, weight: .semibold)).foregroundStyle(Ink.ink)
                    Text(found.allDay ? found.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
                         : found.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
                        .font(.ui(size: 14)).foregroundStyle(Ink.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Ink.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(format: "Add to Calendar: %@".ui, found.text))
    }

    private struct ProposalBox: Identifiable { let proposal: AddEventSheet.Proposal; var id: Date { proposal.start } }

    /// A subscription renewing or ending, or the last day to cancel: a reminder a week before.
    private func renewalCard(_ r: Renewal) -> some View {
        let day = r.date.formatted(.dateTime.day().month(.abbreviated).year())
        let (icon, words): (String, String) = switch r.kind {
        case .renews: ("arrow.triangle.2.circlepath", String(format: "Renews on %@".ui, day))
        case .ends: ("calendar.badge.clock", String(format: "Ends on %@".ui, day))
        case .cancelBy: ("calendar.badge.exclamationmark", String(format: "Cancel by %@".ui, day))
        }
        return Button {
            adding = AddEventSheet.Proposal(title: String(format: "%@ · %@".ui, message.from.display, words), start: r.remindOn(),
                                            allDay: true, zone: nil, sender: String(format: "%@'s mail".ui, message.from.display))
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(Ink.muted)
                Text(words).font(.ui(size: 14, weight: .semibold)).foregroundStyle(Ink.ink).lineLimit(1)
                Spacer(minLength: 6)
                Text("Remind Me".ui).font(.ui(size: 14, weight: .semibold)).foregroundStyle(Ink.ink)
                    .padding(.horizontal, 12).frame(height: 30).background(Ink.ground, in: Capsule())
            }
            .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
            .background(Ink.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Adds a reminder a week before, while there's time to cancel".ui)
    }

    private func codeCard(_ code: String) -> some View {
        VStack(spacing: 12) {
            Text("Found in this message".ui).font(.ui(size: 13)).foregroundStyle(Ink.muted)
            Text(MailRow.spaced(code)).font(.ui(size: 40, weight: .semibold, design: .monospaced)).tracking(4)
                .textSelection(.enabled)
            PrimaryButton(title: copied ? "Copied".ui : "Copy code".ui) {
                store.copyCode(code, from: message)
                copied = true
            }
            .sensoryFeedback(.success, trigger: copied) { _, now in now }
            // Back to "Copy code" after a moment, as in the list and on Codes.
            .task(id: copied) {
                guard copied else { return }
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { copied = false }
            }
            Text("Leaves the clipboard after 90 seconds.".ui).font(.ui(size: 12)).foregroundStyle(Ink.muted)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(Ink.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

/// The mail's HTML in WebKit: no scripts; web images only when allowed (the CSP in MailHTML);
/// links to Safari. Sized to its content, measured as on the Mac (to an end marker, zoom included).
struct MailWeb: UIViewRepresentable {
    let html: String
    var allowRemote = false
    @Binding var height: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(height: $height) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        // Mail sits on white (MailHTML): its dark-mode CSS would paint white text on it, as on the Mac.
        view.overrideUserInterfaceStyle = .light
        view.scrollView.isScrollEnabled = false
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        let document = MailHTML.document(html, allowRemote: allowRemote)
        guard context.coordinator.loaded != document else { return }
        context.coordinator.loaded = document
        view.loadHTMLString(document, baseURL: nil)
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        @Binding var height: CGFloat
        var loaded: String?
        init(height: Binding<CGFloat>) { _height = height }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            if action.navigationType == .other, action.request.url?.scheme == "about" { return .allow }
            if action.navigationType == .linkActivated, let url = action.request.url {
                // Off with utm_, fbclid and the like, as on the Mac (Settings there: Clean links).
                let clean = UserDefaults.standard.object(forKey: "cleanLinks") as? Bool ?? true
                let web = ["http", "https"].contains(url.scheme?.lowercased() ?? "")
                await UIApplication.shared.open(clean && web ? LinkCleaner.clean(url) : url)
            }
            return .cancel
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            // Wide newsletters scaled to fit, then the height to where the mail ends.
            let fit = """
            (function () {
              var b = document.body; b.style.zoom = '';
              var view = document.documentElement.clientWidth, wide = b.scrollWidth;
              var z = wide > view + 1 ? view / wide : 1;
              b.style.zoom = z;
              var end = document.getElementById('inbox-end');
              if (!end) { end = document.createElement('div'); end.id = 'inbox-end';
                end.style.cssText = 'clear:both;height:0;margin:0;padding:0'; b.appendChild(end); }
              var margin = parseFloat(getComputedStyle(b).marginBottom) || 0;
              return Math.ceil(end.getBoundingClientRect().bottom + window.scrollY + margin * z) + 2;
            })()
            """
            webView.evaluateJavaScript(fit) { [weak self] value, _ in
                if let h = (value as? NSNumber).map({ CGFloat(truncating: $0) }), h > 0 { self?.height = h }
            }
        }
    }
}

/// A round icon button above a mail, centred in its circle: Translate, Load images.
struct IconChip: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.ui(size: 15, weight: .medium)).foregroundStyle(Ink.ink)
            .frame(width: 34, height: 34)
            .background(Ink.chip, in: Circle())
            // 44 points to tap, the 34-pt circle as it looks.
            .padding(5).contentShape(Rectangle()).padding(-5)
            .buttonStyle(.plain)
    }
}

/// A mail from the list, and the ones around it: pulling past a mail's end opens the next in place,
/// a sideways swipe the next (to the left) or the previous (to the right).
struct MessagePager: View {
    @Environment(PhoneStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State var current: MessageSummary
    /// Where the coming mail slides in from: below after the pull, the side the swipe went.
    @State private var edge: Edge = .bottom
    /// How far a sideways swipe has moved the mail while the finger is down.
    @State private var drag: CGFloat = 0

    var body: some View {
        let list = store.visible
        let i = list.firstIndex { $0.id == current.id }
        let next = i.flatMap { list.indices.contains($0 + 1) ? list[$0 + 1] : nil }
        let previous = i.flatMap { list.indices.contains($0 - 1) ? list[$0 - 1] : nil }
        MessageView(message: current, next: next) {
            if let next { go(next, from: .bottom) }
        }
        // Inside the page's identity: the page leaving keeps where the finger left it as it fades (no swing back).
        .offset(x: drag)
        .id(current.id)
        .gesture(MailSwipe(canGo: { $0 < 0 ? next != nil : previous != nil }) { dx in
            // A little of the finger's way, so it's clear something will happen; none with Reduce Motion.
            if !reduceMotion { drag = dx * 0.3 }
        } ended: { dx, speed in
            let far = abs(dx) > 90 || abs(speed) > 700
            if far, dx < 0, let next { go(next, from: .trailing) }
            else if far, dx > 0, let previous { go(previous, from: .leading) }
            else { withAnimation(Motion.quick) { drag = 0 } }
        })
        // The swipe's way for VoiceOver (Next mail is MessageView's own).
        .accessibilityAction(named: "Previous mail".ui) { if let previous { go(previous, from: .leading) } }
        // Which mail is open: with Unread Only on, a mail read here stays listed until it's left.
        .onAppear { store.reading = current.id }
        .onChange(of: current.id) { _, id in store.reading = id }
        .onDisappear { if store.reading == current.id { store.reading = nil } }
        // The page left behind fades at once: read to its end, it's a web view as tall as the whole mail,
        // and sliding that away is what made the jump stutter. Only the next one slides in. (Removal
        // .identity kept the old page fully drawn under the new one for the whole slide.)
        .transition(.asymmetric(insertion: reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity),
                                removal: AnyTransition.opacity.animation(Motion.fade)))
    }

    private func go(_ m: MessageSummary, from edge: Edge) {
        self.edge = edge
        if edge != .bottom { store.buzz(.selection) }   // the pull has its own tap at the line
        // The new page starts from its edge with no offset; the old one keeps its own (see .offset above).
        withAnimation(Motion.or(Motion.nav)) { current = m; drag = 0 }
    }
}

/// A sideways pan anywhere on an open mail but its leading edge, which stays the system's back swipe.
/// The mail's HTML never scrolls sideways (MailWeb fits it to the width), so there is no scrolling to fight.
/// UIKit's pan rather than SwiftUI's drag: it starts only when sideways, and the page keeps scrolling beside it.
struct MailSwipe: UIGestureRecognizerRepresentable {
    /// Whether there's a mail that way (negative: to the left, the next). If not, the swipe isn't taken,
    /// so iOS's back swipe from inside the page still works.
    var canGo: (CGFloat) -> Bool
    var changed: (CGFloat) -> Void
    var ended: (_ distance: CGFloat, _ speed: CGFloat) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) { context.coordinator.canGo = canGo }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(canGo: canGo) }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let dx = pan.translation(in: pan.view).x
        switch pan.state {
        case .changed: changed(dx)
        case .ended: ended(dx, pan.velocity(in: pan.view).x)
        case .cancelled, .failed: ended(0, 0)
        default: break
        }
    }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var canGo: (CGFloat) -> Bool
        init(canGo: @escaping (CGFloat) -> Bool) { self.canGo = canGo }

        // shortcut: assumes left-to-right (all of Inbox's languages are); mirror the edge and directions if an RTL one comes.
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer, let window = pan.view?.window else { return false }
            let v = pan.velocity(in: window)
            let start = pan.location(in: window).x - pan.translation(in: window).x
            return start > 30 && abs(v.x) > abs(v.y) * 1.5 && canGo(v.x)
        }

        // The page scrolls up and down beside it.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView
        }

        // iOS's back swipe from inside the page (not only the edge) waits until this one has said no.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard let view = g.view else { return false }
            let nav = sequence(first: view as UIResponder, next: \.next).lazy.compactMap { $0 as? UINavigationController }.first
            return other === nav?.interactiveContentPopGestureRecognizer
        }
    }
}

/// How far a mail's end is pulled up, and whether that is past the line that opens the next mail.
/// The mail view reads only `past` (it changes twice a pull); the hint alone follows `amount` frame by frame.
@MainActor @Observable
final class PullState {
    private(set) var amount: CGFloat = 0
    private(set) var past = false

    func set(_ value: CGFloat, line: CGFloat) {
        if value != amount { amount = value }
        if (value >= line) != past { past = value >= line }
    }
}

/// "Pull for the next mail", in the space the pull opens under the mail's end.
private struct PullHint: View {
    let state: PullState
    let subject: String
    let hintHeight: CGFloat

    var body: some View {
        let pull = state.amount
        if pull > hintHeight {
            VStack(spacing: 4) {
                Image(systemName: state.past ? "arrow.up.circle.fill" : "arrow.up.circle").font(.ui(size: 22))
                Text(state.past ? "Hold or let go for the next mail".ui : "Pull for the next mail".ui).font(.ui(size: 13, weight: .semibold))
                Text(subject.isEmpty ? "(no subject)".ui : subject).font(.ui(size: 13)).lineLimit(1)
            }
            .foregroundStyle(Ink.muted)
            .frame(maxWidth: .infinity).padding(.horizontal, 20)
            .frame(height: hintHeight - 12)
            .padding(.bottom, pull - hintHeight)
            .opacity(min(1, (pull - hintHeight) / 30))
            .allowsHitTesting(false)
        }
    }
}
