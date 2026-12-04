import SwiftUI
import WebKit
import InboxCore

/// A mail's HTML in WebKit, sized to its content so the whole message
/// scrolls as one. JavaScript off; what may load is set by MailHTML's policy.
/// Clicked links open in the default browser, never inside Inbox.
struct HTMLView: NSViewRepresentable {
    let html: String
    let allowRemote: Bool
    @Binding var height: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(height: $height) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        // No cookies or caches shared between mails or kept after quitting.
        config.websiteDataStore = .nonPersistent()
        let view = PassThroughWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.onWidthChange = { [weak coordinator = context.coordinator, weak view] in
            if let view { coordinator?.measure(view) }
        }
        view.setAccessibilityLabel("Message")
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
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
            // The document itself loads; anything the reader clicks goes to the browser.
            if action.navigationType == .other, action.request.url?.scheme == "about" { return .allow }
            if let url = action.request.url, ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
                NSWorkspace.shared.open(url)
            }
            return .cancel
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            measure(webView)
        }

        /// Scripts injected by the app still run with page scripts off.
        func measure(_ webView: WKWebView) {
            webView.evaluateJavaScript("document.body.scrollHeight") { [weak self] value, _ in
                if let h = value as? CGFloat, h > 0 { self?.height = h }
            }
        }
    }
}

/// Lets the scroll wheel reach the SwiftUI ScrollView around the message,
/// since the web view is sized to fit and has nothing of its own to scroll.
final class PassThroughWebView: WKWebView {
    /// Text reflows when the window is resized, and the height with it.
    var onWidthChange: (() -> Void)?

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = newSize.width != frame.width
        super.setFrameSize(newSize)
        if widthChanged { onWidthChange?() }
    }

    override func scrollWheel(with event: NSEvent) {
        nextResponder?.scrollWheel(with: event)
    }
}
