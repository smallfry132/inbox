import SwiftUI
import PDFKit
import InboxCore

/// A PDF attachment, for the viewer window.
struct PDFFile: Codable, Hashable {
    let url: URL
    let name: String
    let messageID: String
}

/// Inbox's own PDF window: drawn by PDFKit inside Inbox, so it opens at once, where Quick
/// Look starts a separate process. Zoom, pages, text to select and copy, Sign and Reply,
/// and Open in Preview for everything else.
struct PDFViewerView: View {
    let file: PDFFile
    @Environment(MailStore.self) private var store
    @State private var document: PDFDocument?
    @State private var page = 1
    @State private var zoom: (in: Int, out: Int, fit: Int) = (0, 0, 0)
    @State private var signing: SignRequest?
    /// Find (⌘F): every match highlighted, ↩ or ⌘G to the next.
    @State private var query = ""
    @State private var hits: [PDFSelection] = []
    @State private var hit = 0
    @FocusState private var finding: Bool
    /// The find bar under the toolbar, as in Safari and Preview. (A field in the toolbar
    /// itself can't be focused from ⌘F in SwiftUI on the Mac.)
    @State private var findShown = false

    var body: some View {
        VStack(spacing: 0) {
            if findShown { findBar }
            if let document {
                PDFReader(document: document, page: $page, zoom: zoom, hits: hits, hit: hit)
            } else {
                Text("This PDF can't be shown. It may be damaged or locked.".ui)
                    .font(size: 13).foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Palette.frame)
        .navigationTitle(file.name)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                if let document {
                    Text(String(format: "Page %d of %d".ui, page, document.pageCount))
                        .font(size: 12).foregroundStyle(Palette.muted).monospacedDigit()
                }
            }
            ToolbarItemGroup {
                // In sight: save, Preview, sign, share; find, print and zoom in the ⋯ menu (and on their keys, below).
                Button { save() } label: { Label("Save…", systemImage: "arrow.down.circle") }
                    .help(String(format: "Save %@ to your Mac".ui, file.name))
                    .keyboardShortcut("s", modifiers: .command)
                Button { openInPreview() } label: { Label("Open in Preview", systemImage: "arrow.up.forward.app") }
                    .help("Open in Preview".ui)
                if let m = store.message(file.messageID) {
                    Button { signing = SignRequest(name: file.name, file: file.url, message: m) } label: {
                        Label("Sign and Reply", systemImage: "signature")
                    }
                    .help(String(format: "Sign %@ and reply with the signed copy".ui, file.name))
                }
                ShareLink(item: file.url) { Label("Share", systemImage: "square.and.arrow.up") }
                Menu {
                    Button("Find…") { openFind() }.keyboardShortcut("f", modifiers: .command)
                    Button("Print…") { print() }.keyboardShortcut("p", modifiers: .command)
                    Divider()
                    Button("Zoom In") { zoom.in += 1 }.keyboardShortcut("+", modifiers: .command)
                    Button("Zoom Out") { zoom.out += 1 }.keyboardShortcut("-", modifiers: .command)
                    Button("Fit to the window") { zoom.fit += 1 }.keyboardShortcut("0", modifiers: .command)
                } label: { Label("More", systemImage: "ellipsis.circle") }
                .menuIndicator(.hidden)
                .help("Find, print and zoom".ui)
            }
        }
        .sheet(item: $signing) { SignPDFView(request: $0) }
        .frame(minWidth: 520, minHeight: 600)
        .onAppear { document = PDFDocument(url: file.url) }
        .onChange(of: query) { _, text in
            let words = text.trimmingCharacters(in: .whitespaces)
            hits = words.count < 2 ? [] : (document?.findString(words, withOptions: [.caseInsensitive, .diacriticInsensitive]) ?? [])
            for match in hits { match.color = .systemYellow }
            hit = 0
        }
        .background {
            // The menu's actions on their keys: shortcuts inside a toolbar menu don't fire on their own.
            Button("Find") { openFind() }.keyboardShortcut("f", modifiers: .command).hidden()
            Button("Print") { print() }.keyboardShortcut("p", modifiers: .command).hidden()
            Button("Zoom In") { zoom.in += 1 }.keyboardShortcut("+", modifiers: .command).hidden()
            Button("Zoom Out") { zoom.out += 1 }.keyboardShortcut("-", modifiers: .command).hidden()
            Button("Fit to the window") { zoom.fit += 1 }.keyboardShortcut("0", modifiers: .command).hidden()
            Button("Open in Preview") { openInPreview() }.keyboardShortcut("o", modifiers: [.command, .shift]).hidden()
            Button("Find Next") { step(1) }.keyboardShortcut("g", modifiers: .command).hidden()
            Button("Find Previous") { step(-1) }.keyboardShortcut("g", modifiers: [.command, .shift]).hidden()
        }
    }

    private var findBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted).accessibilityHidden(true)
            TextField("Find in PDF".ui, text: $query)
                .textFieldStyle(.plain)
                .focused($finding)
                .onSubmit { step(1) }
                .onExitCommand { closeFind() }
            if !query.isEmpty {
                Text(hits.isEmpty ? "None".ui : String(format: "%lld of %lld".ui, hit + 1, hits.count))
                    .font(size: 11.5).foregroundStyle(Palette.muted).monospacedDigit()
            }
            Button { step(-1) } label: { Image(systemName: "chevron.up") }
                .buttonStyle(.borderless).disabled(hits.isEmpty).accessibilityLabel("Previous match".ui)
            Button { step(1) } label: { Image(systemName: "chevron.down") }
                .buttonStyle(.borderless).disabled(hits.isEmpty).accessibilityLabel("Next match".ui)
            Button("Done") { closeFind() }.buttonStyle(.borderless)
        }
        .font(size: 13)
        .padding(.horizontal, 12).frame(minHeight: 36)
        .background(Palette.ground)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    private func openFind() {
        findShown = true
        // Focus once the bar exists.
        DispatchQueue.main.async { finding = true }
    }

    private func closeFind() {
        findShown = false
        query = ""
    }

    private func step(_ by: Int) {
        guard !hits.isEmpty else { return }
        hit = (hit + by + hits.count) % hits.count
    }

    /// The PDF as it is, to the printer (or, from the panel, to a PDF file).
    private func print() {
        guard let document, let op = document.printOperation(for: NSPrintInfo.shared, scalingMode: .pageScaleToFit, autoRotate: true) else { return }
        if let window = NSApp.keyWindow { op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil) } else { op.run() }
    }

    /// A copy where the person picks, Downloads first, as Save in Mail; the file in Inbox's cache stays.
    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.name
        panel.allowedContentTypes = [.pdf]
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let target = panel.url else { return }
        do {
            if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
            try FileManager.default.copyItem(at: file.url, to: target)
            NSWorkspace.shared.activateFileViewerSelecting([target])
        } catch {
            store.notice = String(format: "Couldn't save %@: %@".ui, file.name, error.localizedDescription)
        }
    }

    private func openInPreview() {
        if let preview = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Preview") {
            NSWorkspace.shared.open([file.url], withApplicationAt: preview, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(file.url)
        }
    }
}

/// Opens the viewer window when the store asks for a PDF.
struct PDFOpener: View {
    @Environment(MailStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .onChange(of: store.viewingPDF) { _, file in
                if let file { openWindow(id: "pdf", value: file); store.viewingPDF = nil }
            }
    }
}

/// PDFKit's view: continuous pages, fitted to the window, reporting the page in sight.
private struct PDFReader: NSViewRepresentable {
    let document: PDFDocument
    @Binding var page: Int
    let zoom: (in: Int, out: Int, fit: Int)
    let hits: [PDFSelection]
    let hit: Int

    final class Coordinator {
        var zoom: (in: Int, out: Int, fit: Int) = (0, 0, 0)
        var observer: NSObjectProtocol?
        var shown: (hits: [PDFSelection], hit: Int) = ([], -1)
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = document
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.pageShadowsEnabled = true
        view.backgroundColor = NSColor(Palette.frame)
        context.coordinator.observer = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak view] _ in
            guard let view, let current = view.currentPage, let doc = view.document else { return }
            let number = doc.index(for: current) + 1
            MainActor.assumeIsolated { page = number }
        }
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        let last = context.coordinator.zoom
        if zoom.in != last.in { view.zoomIn(nil) }
        if zoom.out != last.out { view.zoomOut(nil) }
        if zoom.fit != last.fit { view.autoScales = true }
        context.coordinator.zoom = zoom
        // Matches: all highlighted, the current one selected and scrolled to; only when they change.
        let shown = context.coordinator.shown
        if shown.hits.count != hits.count || !zip(shown.hits, hits).allSatisfy({ $0 === $1 }) || shown.hit != hit {
            // The current match in orange, the others yellow.
            for (i, match) in hits.enumerated() { match.color = i == hit ? .systemOrange : .systemYellow }
            view.highlightedSelections = hits.isEmpty ? nil : hits
            if hits.indices.contains(hit) {
                view.setCurrentSelection(hits[hit], animate: true)
                view.go(to: hits[hit])
            } else {
                view.clearSelection()
            }
            context.coordinator.shown = (hits, hit)
        }
    }

    static func dismantleNSView(_ view: PDFView, coordinator: Coordinator) {
        if let observer = coordinator.observer { NotificationCenter.default.removeObserver(observer) }
    }
}
