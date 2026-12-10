import SwiftUI
import QuickLook
import WebKit
import InboxCore

/// i2 · One mail: who and when, the verified badge, a code in its own card, then the text.
/// HTML as on the Mac: scripts off, nothing loaded from the web.
struct MessageView: View {
    let message: MessageSummary
    @Environment(PhoneStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    @State private var expanded: Set<String> = []
    @State private var webHeight: CGFloat = 200
    /// Settings › Opening mail; or "Load images" for this one mail.
    @AppStorage("loadRemoteImages") private var remoteAlways = false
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
                    .font(.system(size: 24, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                if thread.count > 1 {
                    Text(String(format: "%lld messages · %@".ui, thread.count, people))
                        .font(.system(size: 13)).foregroundStyle(Ink.muted)
                }
                HStack(spacing: 10) {
                    Avatar(initials: message.from.initials, email: message.from.email)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(message.from.display).font(.system(size: 15, weight: .semibold))
                        // Hide My Email: the real sender iCloud vouched for; replies still go through the relay.
                        let relayed = store.bodies[message.id]?.auth?.relayedFrom
                        Text([relayed ?? message.from.email, relayed != nil ? "via Hide My Email".ui : "",
                              store.account(message.accountID)?.provider.name ?? "",
                              MailRow.time(message.date)].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.system(size: 13)).foregroundStyle(Ink.muted).lineLimit(2)
                    }
                }
                // A pass only says which domain sent it: with signs of a fake, no green badge at all.
                let signs = store.phishing(message)
                if let auth = store.bodies[message.id]?.auth {
                    if auth.verdict == .verified, signs.isEmpty {
                        Label(String(format: "Verified · %@".ui, Leaks.site(auth.relayedFrom ?? message.from.email)), systemImage: "checkmark.shield")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.safe)
                            .padding(.horizontal, 12).frame(height: 28)
                            .background(Ink.chip, in: Capsule())
                    } else if auth.verdict == .suspicious {
                        Button { notVerified.toggle() } label: {
                            Label("Sender not verified".ui, systemImage: "exclamationmark.shield")
                                .font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.muted)
                                .padding(.horizontal, 12).frame(height: 28)
                                .background(Ink.chip, in: Capsule())
                                .padding(.vertical, 8).contentShape(Rectangle()).padding(.vertical, -8)
                        }
                        .buttonStyle(.plain)
                        if notVerified {
                            Text(auth.reasons.joined(separator: " ")).font(.system(size: 13)).foregroundStyle(Ink.muted)
                        }
                    }
                }
                if !signs.isEmpty { phishingCard(signs) }
                if let code = store.code(for: message) { codeCard(code) }
                if let body = store.bodies[message.id], let found = DateFinder.find(in: body.text, bulk: body.unsubscribe != nil).first {
                    dateCard(found)
                }
                if store.isDraft(message) {
                    PrimaryButton(title: "Continue Writing".ui, height: 48) { store.continueDraft(message) }
                }
                if let ics = store.bodies[message.id]?.calendar, let invite = Invitation(ics) {
                    InvitationCard(invite: invite, message: message) { adding = $0 }
                }
                if let body = store.bodies[message.id] {
                    // Mailing lists: leave in one tap, the way the mail itself says how.
                    if let how = body.unsubscribe, !how.isEmpty { unsubscribeRow }
                    TranslateBar(text: body.text, html: body.html, translated: $translated, showing: $showingTranslation)
                    if let html = (showingTranslation ? translated : nil).flatMap({ body.html != nil ? $0 : nil }) ?? body.html {
                        if !remoteAlways, !remoteHere, MailHTML.hasRemoteContent(html) {
                            HStack(spacing: 10) {
                                Image(systemName: "eye.slash").foregroundStyle(Ink.muted)
                                Text("Images from the web are off, so the sender can't see that you opened this.".ui)
                                    .font(.system(size: 13)).foregroundStyle(Ink.muted)
                                Spacer(minLength: 4)
                                Button("Load images".ui) { remoteHere = true }
                                    .font(.system(size: 13, weight: .semibold)).buttonStyle(.borderless)
                            }
                            .padding(12)
                            .background(Ink.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        MailWeb(html: html, allowRemote: remoteAlways || remoteHere, height: $webHeight)
                            .frame(height: webHeight)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    } else {
                        Text(showingTranslation ? translated ?? body.text : body.text)
                            .font(.system(size: 16)).lineSpacing(5).foregroundStyle(Ink.body).textSelection(.enabled)
                    }
                    // Tap: the file in Quick Look (share, save to Files, mark up a PDF).
                    ForEach(body.attachments, id: \.self) { name in
                        HStack(spacing: 8) {
                            Button { Task { await openAttachment(name) } } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "paperclip").foregroundStyle(Ink.muted)
                                    Text(name).font(.system(size: 15, weight: .medium)).foregroundStyle(Ink.ink).lineLimit(1)
                                    Spacer(minLength: 4)
                                    if loadingAttachment == name { ProgressView().controlSize(.small) }
                                }
                                .padding(.horizontal, 14).frame(minHeight: 44)
                                .background(Ink.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Opens the attachment".ui)
                            // A form to sign: signed and answered without leaving Inbox.
                            if name.lowercased().hasSuffix(".pdf") {
                                Button { Task { await startSigning(name) } } label: {
                                    Image(systemName: "signature").font(.system(size: 17)).foregroundStyle(Ink.ink)
                                        .frame(width: 44, height: 44)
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
                if store.canArchive(message) {
                    Button { store.archive(message); dismiss() } label: { Label("Archive".ui, systemImage: "archivebox") }
                }
                Button { store.delete(message); dismiss() } label: { Label("Move to Trash".ui, systemImage: "trash") }
                Spacer()
                Menu {
                    Button { store.reply(message, all: false) } label: { Label("Reply".ui, systemImage: "arrowshape.turn.up.left") }
                    Button { store.reply(message, all: true) } label: { Label("Reply All".ui, systemImage: "arrowshape.turn.up.left.2") }
                    Button { store.forward(message) } label: { Label("Forward".ui, systemImage: "arrowshape.turn.up.right") }
                    Divider()
                    Button { store.toggleSeen(message); dismiss() } label: { Label("Mark as Unread".ui, systemImage: "envelope.badge") }
                    Button { snoozing = message } label: { Label("Snooze…".ui, systemImage: "moon.zzz") }
                } label: {
                    Label("Reply".ui, systemImage: "arrowshape.turn.up.left")
                } primaryAction: {
                    store.reply(message, all: false)
                }
            }
        }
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
                Text("Earlier".ui).font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.muted)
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
                                Text(m.from.display).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                                Spacer()
                                Text(MailRow.time(m.date)).font(.system(size: 12)).foregroundStyle(Ink.muted)
                            }
                            let text = store.bodies[m.id]?.text ?? m.subject
                            Text(open ? Quotes.strip(text).text : text.replacingOccurrences(of: "\n", with: " "))
                                .font(.system(size: open ? 15 : 13)).foregroundStyle(open ? Ink.body : Ink.muted)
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
            Text(status(left)).font(.system(size: 13)).foregroundStyle(Ink.muted)
            Spacer(minLength: 6)
            if unsubscribing { ProgressView().controlSize(.small) }
            else if !left {
                Button("Unsubscribe".ui) {
                    unsubscribing = true
                    Task { leaving = await store.unsubscribe(message); unsubscribing = false }
                }
                .font(.system(size: 13, weight: .semibold))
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
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(.red)
            ForEach(signs, id: \.self) { Text("• " + $0).font(.system(size: 14)).foregroundStyle(Ink.body) }
            Text("Don't enter passwords or payment details from its links. If in doubt, open the site yourself.".ui)
                .font(.system(size: 13)).foregroundStyle(Ink.muted)
            Button("It's Genuine…".ui) { trusting = true }
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.ink)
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
    private func dateCard(_ found: FoundDate) -> some View {
        Button {
            let first = message.from.name.split(separator: " ").first.map(String.init) ?? message.from.email
            adding = AddEventSheet.Proposal(title: message.subject, start: found.start, allDay: found.allDay, zone: found.zone,
                                            sender: String(format: "%@'s mail".ui, first))
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "calendar.badge.plus").foregroundStyle(Ink.muted)
                Text("A date in this mail".ui).font(.system(size: 14)).foregroundStyle(Ink.muted).lineLimit(1)
                Spacer(minLength: 6)
                Text(found.allDay ? found.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
                     : found.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.ink)
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 12).frame(height: 30).background(Ink.ground, in: Capsule())
            }
            .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
            .background(Ink.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(format: "Add to Calendar: %@".ui, found.text))
    }

    private struct ProposalBox: Identifiable { let proposal: AddEventSheet.Proposal; var id: Date { proposal.start } }

    private func codeCard(_ code: String) -> some View {
        VStack(spacing: 12) {
            Text("Found in this message".ui).font(.system(size: 13)).foregroundStyle(Ink.muted)
            Text(MailRow.spaced(code)).font(.system(size: 40, weight: .semibold, design: .monospaced)).tracking(4)
                .textSelection(.enabled)
            PrimaryButton(title: copied ? "Copied".ui : "Copy code".ui) {
                store.copy(code)
                copied = true
            }
            Text("Leaves the clipboard after 90 seconds.".ui).font(.system(size: 12)).foregroundStyle(Ink.muted)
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
            if action.navigationType == .linkActivated, let url = action.request.url { await UIApplication.shared.open(url) }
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
