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
    /// Settings › Look › Text size: mail zooms with the rest of Inbox.
    @AppStorage("textScale") private var textScale = 1.0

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
        // Mail is shown on white: a light page, so a mail's own dark-mode CSS
        // (white text) doesn't switch on and vanish into the white card.
        view.appearance = NSAppearance(named: .aqua)
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        if view.pageZoom != textScale {
            view.pageZoom = textScale
            context.coordinator.measure(view)
        }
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
            // Only a click opens anything: a <meta refresh> or form can't send the reader off on its own.
            if action.navigationType == .linkActivated, let url = action.request.url { LinkOpener.open(url) }
            return .cancel
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            measure(webView)
        }

        /// A mail laid out wider than the card (fixed 600–800 px tables) is
        /// scaled down to fit, as Apple Mail does, instead of being cut off
        /// at the right. Then the height: where an empty marker after the mail
        /// sits, plus the page's bottom margin. (body.scrollHeight left out the
        /// margins of the mail's last element, cutting off its last lines.)
        /// Scripts injected by the app still run with the mail's own scripts off.
        static let fit = """
        (function () {
          var b = document.body; b.style.zoom = '';
          var view = document.documentElement.clientWidth, wide = b.scrollWidth;
          var z = wide > view + 1 ? view / wide : 1;
          b.style.zoom = z;
          var end = document.getElementById('inbox-end');
          if (!end) {
            end = document.createElement('div');
            end.id = 'inbox-end';
            end.style.cssText = 'clear:both;height:0;margin:0;padding:0';
            b.appendChild(end);
          }
          var margin = parseFloat(getComputedStyle(b).marginBottom) || 0;
          return Math.ceil(end.getBoundingClientRect().bottom + window.scrollY + margin * z) + 2;
        })()
        """

        func measure(_ webView: WKWebView) {
            webView.evaluateJavaScript(Self.fit) { [weak self, weak webView] value, _ in
                // The page's CSS pixels, enlarged by Settings › Look › Text size (pageZoom).
                guard let css = (value as? NSNumber).map({ CGFloat(truncating: $0) }), css > 0 else { return }
                self?.height = ceil(css * (webView?.pageZoom ?? 1))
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
