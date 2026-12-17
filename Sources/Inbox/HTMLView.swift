import SwiftUI
import WebKit
import InboxCore

/// A mail's HTML in WebKit, filling the reader under its header and scrolling itself: WebKit paints
/// only what shows (sized to a long mail's full height, it painted all of it: 700 MB instead of 60).
/// JavaScript off; what may load is set by MailHTML's policy.
/// Clicked links open in the default browser, never inside Inbox.
struct HTMLView: NSViewRepresentable {
    let html: String
    let allowRemote: Bool
    @Binding var height: CGFloat
    /// The page's scroll position in points, for the reader's folding header.
    var scrollY: Binding<CGFloat>? = nil
    /// How much further it could scroll from the top (points): whether the header is worth folding.
    var scrollRoom: Binding<CGFloat>? = nil
    /// Settings › Look › Text size: mail zooms with the rest of Inbox.
    @AppStorage("textScale") private var textScale = 1.0

    func makeCoordinator() -> Coordinator { Coordinator(height: $height, scrollY: scrollY, scrollRoom: scrollRoom) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        // Where the mail is scrolled, from Inbox's own script in its own world (the mail's scripts stay off).
        config.userContentController.addUserScript(WKUserScript(source: Self.scrollReport, injectionTime: .atDocumentEnd,
                                                                forMainFrameOnly: true, in: .defaultClient))
        config.userContentController.add(context.coordinator, contentWorld: .defaultClient, name: "inboxScroll")
        // No cookies or caches shared between mails or kept after quitting.
        config.websiteDataStore = .nonPersistent()
        let view = PassThroughWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        context.coordinator.view = view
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
        // Cleaned only when the mail or the image setting changed: the reader redraws often (its header
        // folding, cards landing), and cleaning the whole mail each time held up the main thread.
        let source = Coordinator.Source(html: html, allowRemote: allowRemote)
        guard context.coordinator.source != source else { return }
        context.coordinator.source = source
        let document = MailHTML.document(html, allowRemote: allowRemote)
        guard context.coordinator.loaded != document else { return }
        context.coordinator.loaded = document
        view.loadHTMLString(document, baseURL: nil)
    }

    /// Where the mail is scrolled, as it scrolls (the reader folds its header with it).
    static let scrollReport = """
    (function () {
      function post() {
        var room = document.documentElement.scrollHeight - window.innerHeight;
        window.webkit.messageHandlers.inboxScroll.postMessage([window.scrollY, Math.max(0, room)]);
      }
      window.addEventListener('scroll', post, { passive: true });
      window.addEventListener('resize', post);
      window.addEventListener('load', post);
      post();
    })()
    """

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        @Binding var height: CGFloat
        var loaded: String?
        struct Source: Equatable { let html: String; let allowRemote: Bool }
        var source: Source?
        weak var view: PassThroughWebView?

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let pair = message.body as? [NSNumber], pair.count >= 1 else { return }
            let zoom = view?.pageZoom ?? 1
            // The reader only asks "at the top, in between, or scrolled away" (it folds its header at 24 pt and
            // opens it under 8): handing it every pixel re-rendered the whole reader on each frame of a scroll.
            let y = CGFloat(truncating: pair[0]) * zoom
            let step: CGFloat = y < 8 ? 0 : y > 24 ? 25 : 16
            if let scrollY, scrollY.wrappedValue != step { scrollY.wrappedValue = step }
            if pair.count >= 2, let scrollRoom {
                let room = (CGFloat(truncating: pair[1]) * zoom).rounded()
                if scrollRoom.wrappedValue != room { scrollRoom.wrappedValue = room }
            }
        }

        var scrollY: Binding<CGFloat>?
        var scrollRoom: Binding<CGFloat>?
        init(height: Binding<CGFloat>, scrollY: Binding<CGFloat>?, scrollRoom: Binding<CGFloat>?) {
            _height = height; self.scrollY = scrollY; self.scrollRoom = scrollRoom
        }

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

/// The mail's web view: it scrolls itself (the reader no longer scrolls around it), and reflows
/// with the window's width.
final class PassThroughWebView: WKWebView {
    /// Text reflows when the window is resized, and the height with it.
    var onWidthChange: (() -> Void)?

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = newSize.width != frame.width
        super.setFrameSize(newSize)
        if widthChanged { onWidthChange?() }
    }
}

