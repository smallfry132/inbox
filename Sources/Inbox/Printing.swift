import AppKit
import UniformTypeIdentifiers
import WebKit
import InboxCore

/// A mail or a whole conversation on paper or as a PDF: the subject, then each
/// message's sender, recipients and date over its text. Text only, so no
/// web image is loaded for it.
/// One HTML mail prints with its layout (HTMLPrint); a conversation of several prints as text.
@MainActor enum MailPrint {
    static func document(subject: String, _ items: [(message: MessageSummary, text: String)]) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let ink = NSColor.black, muted = NSColor(white: 0.4, alpha: 1)
        let para = NSMutableParagraphStyle()
        para.paragraphSpacing = 4
        out.append(NSAttributedString(string: (subject.isEmpty ? "(no subject)" : subject) + "\n",
                                      attributes: [.font: NSFont.systemFont(ofSize: 16, weight: .semibold), .foregroundColor: ink, .paragraphStyle: para]))
        for (i, item) in items.enumerated() {
            let m = item.message
            let to = m.to.map(\.display).joined(separator: ", ")
            let head = "\(i == 0 ? "" : "\n")\(m.from.display) <\(m.from.email)>\(to.isEmpty ? "" : " → \(to)") · \(m.date.formatted(date: .abbreviated, time: .shortened))\n"
            out.append(NSAttributedString(string: head, attributes: [.font: NSFont.systemFont(ofSize: 9.5), .foregroundColor: muted, .paragraphStyle: para]))
            out.append(NSAttributedString(string: item.text.trimmingCharacters(in: .whitespacesAndNewlines) + "\n",
                                          attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: ink]))
        }
        return out
    }

    /// Print panel (its PDF button saves too), or straight to `saveTo`.
    static func run(_ doc: NSAttributedString, saveTo url: URL? = nil) {
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isVerticallyCentered = false
        if let url {
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        }
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 10))
        view.textStorage?.setAttributedString(doc)
        view.textContainerInset = .zero
        if let layout = view.layoutManager, let container = view.textContainer {
            layout.ensureLayout(for: container)
            view.frame.size.height = layout.usedRect(for: container).height + 20
        }
        let op = NSPrintOperation(view: view, printInfo: info)
        op.showsPrintPanel = url == nil
        op.showsProgressPanel = url == nil
        op.run()
    }

    /// Asks where, then saves.
    static func savePDF(_ doc: NSAttributedString, name: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = MIME.safeFileName(name.isEmpty ? "Mail" : name) + ".pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        run(doc, saveTo: url)
    }
}

/// An HTML mail on paper as it looks on screen: drawn by WebKit under the same rules as the
/// reading pane (no scripts, nothing fetched from the web), a line of who and when on top.
@MainActor final class HTMLPrint: NSObject, WKNavigationDelegate {
    private static var running: HTMLPrint?
    private let web: WKWebView
    private let saveTo: URL?

    static func run(_ m: MessageSummary, html: String, saveTo: URL? = nil) {
        let job = HTMLPrint(saveTo: saveTo)
        running = job
        job.web.loadHTMLString(MailHTML.document(header(m) + html, allowRemote: false), baseURL: nil)
    }

    private init(saveTo: URL?) {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 700, height: 1000), configuration: config)
        self.saveTo = saveTo
        super.init()
        web.navigationDelegate = self
    }

    private static func header(_ m: MessageSummary) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        let to = m.to.map(\.display).joined(separator: ", ")
        return "<div style=\"font: 13px -apple-system, sans-serif; color: #111; margin: 0 0 4px\"><b>\(esc(m.subject.isEmpty ? "(no subject)" : m.subject))</b></div>"
            + "<div style=\"font: 10px -apple-system, sans-serif; color: #666; margin: 0 0 14px; padding-bottom: 8px; border-bottom: 1px solid #ddd\">"
            + "\(esc(m.from.display)) &lt;\(esc(m.from.email))&gt;\(to.isEmpty ? "" : " → " + esc(to)) · \(esc(m.date.formatted(date: .abbreviated, time: .shortened)))</div>"
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        MainActor.assumeIsolated { print() }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        MainActor.assumeIsolated { Self.running = nil }
    }

    private func print() {
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isVerticallyCentered = false
        if let saveTo {
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = saveTo
        }
        let op = web.printOperation(with: info)
        op.showsPrintPanel = saveTo == nil
        op.showsProgressPanel = saveTo == nil
        // WebKit prints blank from a view that was never laid out: give it the page's width.
        op.view?.frame = NSRect(x: 0, y: 0, width: info.paperSize.width - info.leftMargin - info.rightMargin, height: 1000)
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            op.run()
        }
        Self.running = nil
    }
}

extension MailStore {
    /// The message, or its whole conversation oldest first, with bodies fetched if needed.
    func printable(_ m: MessageSummary, whole: Bool) async -> NSAttributedString {
        let list = whole ? conversation(of: m).sorted { $0.date < $1.date } : [m]
        for item in list { await ensureBody(item) }
        return MailPrint.document(subject: m.subject, list.map { ($0, bodies[$0.id]?.text ?? "") })
    }

    /// One mail with HTML, to print with its layout; nil for text or a conversation of several.
    private func printableHTML(_ m: MessageSummary, whole: Bool) async -> String? {
        guard !whole || conversation(of: m).count == 1 else { return nil }
        await ensureBody(m)
        return bodies[m.id]?.html
    }

    func print(_ m: MessageSummary, whole: Bool = true) {
        Task {
            if let html = await printableHTML(m, whole: whole) { HTMLPrint.run(m, html: html) }
            else { MailPrint.run(await printable(m, whole: whole)) }
        }
    }

    func savePDF(_ m: MessageSummary, whole: Bool = true) {
        Task {
            if let html = await printableHTML(m, whole: whole) {
                let panel = NSSavePanel()
                panel.allowedContentTypes = [.pdf]
                panel.nameFieldStringValue = MIME.safeFileName(m.subject.isEmpty ? "Mail" : m.subject) + ".pdf"
                guard panel.runModal() == .OK, let url = panel.url else { return }
                HTMLPrint.run(m, html: html, saveTo: url)
            } else {
                MailPrint.savePDF(await printable(m, whole: whole), name: m.subject)
            }
        }
    }
}

extension Notification.Name {
    static let printMail = Notification.Name("InboxPrintMail")
    static let savePDF = Notification.Name("InboxSavePDF")
}
