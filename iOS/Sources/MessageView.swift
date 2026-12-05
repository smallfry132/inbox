import SwiftUI
import WebKit
import InboxCore

/// i2 · One mail: who and when, the verified badge, a code in its own card, then the text.
/// HTML as on the Mac: scripts off, nothing loaded from the web.
struct MessageView: View {
    let message: MessageSummary
    @Environment(PhoneStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(message.subject.isEmpty ? "(no subject)".ui : message.subject)
                    .font(.system(size: 24, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Avatar(initials: message.from.initials)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(message.from.display).font(.system(size: 15, weight: .semibold))
                        Text([message.from.email, store.account(message.accountID)?.provider.name ?? "",
                              MailRow.time(message.date)].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.system(size: 13)).foregroundStyle(Ink.muted).lineLimit(2)
                    }
                }
                if store.bodies[message.id]?.auth?.verdict == .verified {
                    Label("Verified sender".ui, systemImage: "checkmark.shield")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.safe)
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(Ink.chip, in: Capsule())
                }
                if let code = store.code(for: message) { codeCard(code) }
                if let body = store.bodies[message.id] {
                    if let html = body.html {
                        MailWeb(html: html).frame(minHeight: 400)
                    } else {
                        Text(body.text).font(.system(size: 16)).lineSpacing(5).foregroundStyle(Ink.body).textSelection(.enabled)
                    }
                    ForEach(body.attachments, id: \.self) { Label($0, systemImage: "paperclip").font(.footnote) }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
        }
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.open(message) }
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                if store.canArchive(message) {
                    Button { store.archive(message); dismiss() } label: { Label("Archive".ui, systemImage: "archivebox") }
                }
                Button { store.delete(message); dismiss() } label: { Label("Move to Trash".ui, systemImage: "trash") }
                Spacer()
                Button { store.toggleSeen(message); dismiss() } label: { Label("Mark as Unread".ui, systemImage: "envelope.badge") }
            }
        }
    }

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

/// The mail's HTML in WebKit: no scripts, no web images (the CSP in MailHTML), links to Safari.
struct MailWeb: UIViewRepresentable {
    let html: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.loadHTMLString(MailHTML.document(html, allowRemote: false), baseURL: nil)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.navigationType == .linkActivated, let url = action.request.url else { return .allow }
            await UIApplication.shared.open(url)
            return .cancel
        }
    }
}
