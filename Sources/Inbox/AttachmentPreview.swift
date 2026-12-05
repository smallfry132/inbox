import AppKit
import Quartz

/// Attachments open in Quick Look, the Finder's Space preview: PDFs, Office files, images,
/// video. macOS draws it in its own locked-down process, and its window has Open with, Markup
/// and Share. It finds its controller through the responder chain, so this sits in the window's.
@MainActor
final class AttachmentPreview: NSResponder {
    static let shared = AttachmentPreview()
    private var items: [URL] = []
    private weak var window: NSWindow?

    func show(_ url: URL) { show([url]) }

    /// Several at once: the arrow keys go from one to the next.
    func show(_ urls: [URL]) {
        guard let first = urls.first else { return }
        items = urls
        guard let panel = QLPreviewPanel.shared() else { NSWorkspace.shared.open(first); return }
        attach(to: NSApp.keyWindow ?? NSApp.mainWindow)
        if panel.isVisible {
            panel.reloadData()
        } else {
            panel.updateController()
            panel.makeKeyAndOrderFront(nil)
        }
    }

    private func attach(to newWindow: NSWindow?) {
        guard let newWindow, newWindow !== window, !(newWindow is QLPreviewPanel) else { return }
        if let old = window, old.nextResponder === self { old.nextResponder = nextResponder }
        nextResponder = newWindow.nextResponder
        newWindow.nextResponder = self
        window = newWindow
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = self }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = nil }
}

extension AttachmentPreview: @preconcurrency QLPreviewPanelDataSource {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { items.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { items[index] as NSURL }
}
