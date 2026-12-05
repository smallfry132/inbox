import SwiftUI
import WebKit
import InboxCore

/// One mail: who, when, then the text; HTML as on the Mac, scripts off and nothing loaded from the web.
struct MessageView: View {
    let message: MessageSummary
    @Environment(PhoneStore.self) private var store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(message.subject.isEmpty ? "(no subject)".ui : message.subject).font(.title3.bold())
                VStack(alignment: .leading, spacing: 2) {
                    Text(message.from.display).font(.body.weight(.semibold))
                    Text("\(message.from.email) · \(message.date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let body = store.bodies[message.id] {
                    if let html = body.html {
                        MailWeb(html: html).frame(minHeight: 400)
                    } else {
                        Text(body.text).font(.body).textSelection(.enabled)
                    }
                    if !body.attachments.isEmpty {
                        ForEach(body.attachments, id: \.self) { Label($0, systemImage: "paperclip").font(.footnote) }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                }
            }
            .padding()
        }
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.open(message) }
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
