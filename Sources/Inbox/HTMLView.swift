import SwiftUI
import WebKit
import InboxCore

/// A mail's HTML in WebKit. A mail shorter than the reader is sized to its content; a longer one
/// is as tall as the reader and scrolls inside, handing the scroll to the reader at either end
/// (PassThroughWebView), so header and mail still scroll as one. Sized to the full height, WebKit
/// painted the whole mail: a long newsletter took 700 MB instead of 60.
/// JavaScript off; what may load is set by MailHTML's policy.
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
        // Where the mail is scrolled, from Inbox's own script in its own world (the mail's scripts stay off),
        // and no bounce at its edges, so the reader can take over there.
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
        let document = MailHTML.document(html, allowRemote: allowRemote)
        guard context.coordinator.loaded != document else { return }
        context.coordinator.loaded = document
        view.loadHTMLString(document, baseURL: nil)
    }

    /// Where the mail is scrolled and how far it can go, whenever either changes. A page that grows
    /// after it loaded (web images arriving, the fit's zoom) also asks to be measured again (a third
    /// value), or the mail's view and the wheel's handoff would keep the old, shorter height and the
    /// scroll would stop partway down.
    static let scrollReport = """
    (function () {
      document.documentElement.style.overscrollBehavior = 'none';
      function post(grew) {
        var max = document.documentElement.scrollHeight - window.innerHeight;
        var pair = [window.scrollY, Math.max(0, max)];
        if (grew) pair.push(1);
        window.webkit.messageHandlers.inboxScroll.postMessage(pair);
      }
      window.addEventListener('scroll', function () { post(false); }, { passive: true });
      window.addEventListener('resize', function () { post(false); });
      var last = 0, waiting = false;
      function changed() {
        if (waiting) return;
        waiting = true;
        requestAnimationFrame(function () {
          waiting = false;
          var h = document.documentElement.scrollHeight;
          if (Math.abs(h - last) > 1) { last = h; post(true); } else { post(false); }
        });
      }
      if (window.ResizeObserver) {
        var watch = new ResizeObserver(changed);
        watch.observe(document.documentElement);
        if (document.body) watch.observe(document.body);
      }
      window.addEventListener('load', changed);
      last = document.documentElement.scrollHeight;
      post(false);
    })()
    """

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        @Binding var height: CGFloat
        var loaded: String?
        weak var view: PassThroughWebView?

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let pair = message.body as? [NSNumber], pair.count >= 2 else { return }
            view?.inner = (CGFloat(truncating: pair[0]), CGFloat(truncating: pair[1]))
            // The page grew or shrank (images, zoom): its view's height follows.
            if pair.count == 3, let view { measure(view) }
        }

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

/// Shares the scroll wheel with the reader's ScrollView: the reader moves until the mail's top
/// reaches the top, then the mail scrolls inside to its end, then the reader again (attachments,
/// the conversation); upwards the same in reverse. A mail that fits has nothing of its own to scroll.
final class PassThroughWebView: WKWebView {
    /// Text reflows when the window is resized, and the height with it.
    var onWidthChange: (() -> Void)?
    /// The mail's own scroll position and how far it can go, as its page reports them.
    var inner: (y: CGFloat, max: CGFloat) = (0, 0)

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = newSize.width != frame.width
        super.setFrameSize(newSize)
        if widthChanged { onWidthChange?() }
    }

    /// Which side the current trackpad gesture began on; it scrolls itself, smoothly, with its bounce.
    private var gestureOn: Bool?   // true: the mail, false: the reader

    override func scrollWheel(with event: NSEvent) {
        let mail = mailTakes(event)
        // A new gesture, or a mouse wheel's step (no phases): whoever it reaches scrolls itself.
        if event.phase == .began || event.phase == .mayBegin || (event.phase.isEmpty && event.momentumPhase.isEmpty) {
            gestureOn = mail
        }
        if gestureOn == nil || gestureOn == mail {
            if mail { super.scrollWheel(with: event) } else { nextResponder?.scrollWheel(with: event) }
            return
        }
        // The gesture crossed over (the mail reached its end, or its top came back): the other side never
        // saw it begin and would ignore the rest of it, which hung the scroll at both ends. Inbox moves
        // that side itself for the rest of this gesture, momentum included.
        let points = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 10)
        if mail { scrollMail(by: points) } else { scrollReader(by: points) }
    }

    /// The mail by `points` (positive: towards its top), in the page's CSS pixels.
    private func scrollMail(by points: CGFloat) {
        let css = points / max(pageZoom, 0.01)
        inner.y = min(max(inner.y - css, 0), inner.max)
        evaluateJavaScript("window.scrollTo(0, \(Double(inner.y)))", completionHandler: nil)
    }

    /// The reader around the mail by `points` (positive: towards its top).
    private func scrollReader(by points: CGFloat) {
        guard let scroll = enclosingScrollView, let document = scroll.documentView else { return }
        let clip = scroll.contentView
        var origin = clip.bounds.origin
        let end = max(document.frame.height - clip.bounds.height, 0)
        origin.y = min(max(clip.isFlipped ? origin.y - points : origin.y + points, 0), end)
        clip.scroll(to: origin)
        scroll.reflectScrolledClipView(clip)
    }

    /// Whether this step of the scroll belongs to the mail rather than the reader (ScrollHandoff).
    private func mailTakes(_ event: NSEvent) -> Bool {
        guard let clip = enclosingScrollView?.contentView else { return false }
        let r = convert(bounds, to: clip), seen = clip.bounds, flipped = clip.isFlipped
        return ScrollHandoff.mailTakes(deltaY: event.scrollingDeltaY,
                                       topBelow: flipped ? r.minY - seen.minY : seen.maxY - r.maxY,
                                       innerY: inner.y, innerMax: inner.max)
    }
}

extension EnvironmentValues {
    /// The reader's visible height, for MailHTMLBody (0 until known).
    @Entry var readerHeight: CGFloat = 0
}
