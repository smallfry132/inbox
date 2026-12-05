import AppKit
import UniformTypeIdentifiers
import InboxCore

/// A mail or a whole conversation on paper or as a PDF: the subject, then each
/// message's sender, recipients and date over its text. Text only, so no
/// web image is loaded for it.
/// shortcut: HTML mail prints as its text; render the HTML when someone misses the layout.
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

extension MailStore {
    /// The message, or its whole conversation oldest first, with bodies fetched if needed.
    func printable(_ m: MessageSummary, whole: Bool) async -> NSAttributedString {
        let list = whole ? conversation(of: m).sorted { $0.date < $1.date } : [m]
        for item in list { await ensureBody(item) }
        return MailPrint.document(subject: m.subject, list.map { ($0, bodies[$0.id]?.text ?? "") })
    }

    func print(_ m: MessageSummary, whole: Bool = true) {
        Task { MailPrint.run(await printable(m, whole: whole)) }
    }

    func savePDF(_ m: MessageSummary, whole: Bool = true) {
        Task { MailPrint.savePDF(await printable(m, whole: whole), name: m.subject) }
    }
}

extension Notification.Name {
    static let printMail = Notification.Name("InboxPrintMail")
    static let savePDF = Notification.Name("InboxSavePDF")
}
