import SwiftUI
import AppKit
import InboxCore

/// Compose's text: an NSTextView that keeps formatting. `text` is the plain text (snippets,
/// signatures, templates work on it as before); `html` the formatted version, nil when plain.
struct RichTextEditor: NSViewRepresentable {
    @Binding var text: String
    @Binding var html: String?
    let editor: RichEditor
    var focused: Bool
    var onFocus: () -> Void
    /// ⇥: true when it was used (a snippet taken).
    var onTab: () -> Bool

    final class TextView: NSTextView {
        var onFocus: () -> Void = {}
        override func becomeFirstResponder() -> Bool {
            let ok = super.becomeFirstResponder()
            if ok { onFocus() }
            return ok
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: RichTextEditor
        init(_ parent: RichTextEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) { parent.editor.changed() }
        func textViewDidChangeSelection(_ notification: Notification) { parent.editor.noteStyle() }

        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.insertTab(_:)) { return parent.onTab() }
            if selector == #selector(NSResponder.insertNewline(_:)) { return continueList(view) }
            return false
        }

        /// Return in a list item: the next item's marker; in an empty one, the list ends.
        private func continueList(_ view: NSTextView) -> Bool {
            let ns = view.string as NSString
            let at = view.selectedRange
            let line = ns.paragraphRange(for: NSRange(location: at.location, length: 0))
            var lineRange = line
            if lineRange.length > 0, ns.substring(with: lineRange).hasSuffix("\n") { lineRange.length -= 1 }
            guard at.length == 0, at.location == NSMaxRange(lineRange),
                  let next = RichText.continueList(ns.substring(with: lineRange)) else { return false }
            if next.isEmpty {
                let marker = RichText.quoteLevel(Substring(ns.substring(with: lineRange))).rest
                let keep = lineRange.length - (marker as Substring).utf16.count
                view.insertText("", replacementRange: NSRange(location: lineRange.location + keep, length: lineRange.length - keep))
            } else {
                view.insertText("\n" + next, replacementRange: at)
            }
            return true
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let view = TextView(frame: .zero)
        view.isRichText = true
        view.allowsUndo = true
        view.importsGraphics = false
        view.drawsBackground = false
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.textContainerInset = NSSize(width: 15, height: 12)
        view.delegate = context.coordinator
        view.setAccessibilityLabel("Message".ui)
        view.onFocus = onFocus
        scroll.documentView = view
        editor.view = view
        editor.changed = { [weak view] in
            guard let view else { return }
            let coordinator = context.coordinator
            coordinator.parent.text = view.string
            coordinator.parent.html = coordinator.parent.editor.html()
        }
        view.textStorage?.setAttributedString(editor.pending ?? editor.attributed(text: text, html: html))
        editor.pending = nil
        view.typingAttributes = editor.base
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? TextView else { return }
        view.onFocus = onFocus
        if view.string != text {
            // Published after this update: SwiftUI doesn't take state changes during one.
            let changed = editor.changed
            editor.changed = {}
            editor.replaceText(with: text)
            editor.changed = changed
            DispatchQueue.main.async { changed() }
        }
        if focused, let window = view.window, window.firstResponder !== view {
            DispatchQueue.main.async { window.makeFirstResponder(view) }
        }
    }
}

/// Fonts, sizes, styles, colour, lists, alignment, quote level, link: Apple Mail's format bar, compact.
struct FormatBar: View {
    let editor: RichEditor
    /// Hidden ("Aa"), only its keyboard shortcuts stay.
    var shown = true
    @State private var linking = false
    @State private var linkText = ""
    @State private var linkURL = ""

    private static let sizeNames = ["Small", "Normal", "Large", "Huge"]

    var body: some View {
        HStack(spacing: 2) {
            if shown { buttons }
            // Keyboard only: the buttons say which keys.
            Group {
                Button("") { editor.toggleBold() }.keyboardShortcut("b")
                Button("") { editor.toggleItalic() }.keyboardShortcut("i")
                Button("") { editor.toggleUnderline() }.keyboardShortcut("u")
                Button("") { editor.stepSize(1) }.keyboardShortcut("+")
                Button("") { editor.stepSize(1) }.keyboardShortcut("=")
                Button("") { editor.stepSize(-1) }.keyboardShortcut("-")
                Button("") { linkText = ""; linkURL = ""; linking = true }.keyboardShortcut("k")
            }
            .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
        }
        .foregroundStyle(Palette.muted)
        .padding(.horizontal, shown ? 16 : 0).padding(.vertical, shown ? 4 : 0)
        .popover(isPresented: $linking) { linkSheet }
    }

    @ViewBuilder private var buttons: some View {
            Menu {
                Button("System Font".ui) { editor.setFamily(nil) }
                ForEach(RichText.families, id: \.self) { f in
                    Button { editor.setFamily(f) } label: { Text(f).font(.custom(f, size: 13)) }
                }
            } label: { Image(systemName: "f.cursive").accessibilityLabel("Font".ui) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Font".ui)
            Menu {
                ForEach(Array(zip(RichText.sizes, Self.sizeNames)), id: \.0) { size, name in
                    Button(name.ui) { editor.setSize(size) }
                }
            } label: { Image(systemName: "textformat.size").accessibilityLabel("Text Size".ui) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Text Size (⌘+, ⌘-)".ui)
            gap
            // Filled while the style is on where the cursor is.
            Door(icon: "bold", help: "Bold (⌘B)") { editor.toggleBold() }.modifier(Lit(on: editor.active.bold))
            Door(icon: "italic", help: "Italic (⌘I)") { editor.toggleItalic() }.modifier(Lit(on: editor.active.italic))
            Door(icon: "underline", help: "Underline (⌘U)") { editor.toggleUnderline() }.modifier(Lit(on: editor.active.underline))
            Door(icon: "strikethrough", help: "Strikethrough") { editor.toggleStrike() }.modifier(Lit(on: editor.active.strike))
            Menu {
                Button("Default Colour".ui) { editor.setColor(nil) }
                ForEach(Array(zip(RichText.swatches, ["Red", "Orange", "Green", "Blue", "Purple", "Grey"])), id: \.0) { hex, name in
                    Button { editor.setColor(hex) } label: {
                        Label { Text(name.ui) } icon: { Image(systemName: "circle.fill").foregroundStyle(Color(hex: hex)) }
                    }
                }
            } label: { Image(systemName: "paintpalette").accessibilityLabel("Text Colour".ui) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Text Colour".ui)
            gap
            Door(icon: "list.bullet", help: "Bulleted List") { editor.list(.bullet) }
            Door(icon: "list.number", help: "Numbered List") { editor.list(.number) }
            Door(icon: "text.alignleft", help: "Align Left") { editor.align(.left) }
            Door(icon: "text.aligncenter", help: "Center") { editor.align(.center) }
            Door(icon: "text.alignright", help: "Align Right") { editor.align(.right) }
            Door(icon: "decrease.quotelevel", help: "Decrease Quote Level") { editor.quote(-1) }
            Door(icon: "increase.quotelevel", help: "Increase Quote Level") { editor.quote(1) }
            gap
            Door(icon: "link", help: "Add Link (⌘K)") { linkText = ""; linkURL = ""; linking = true }
            Door(icon: "eraser", help: "Clear Formatting") { editor.clear() }
            Spacer(minLength: 0)
    }

    private var gap: some View { Divider().frame(height: 16).padding(.horizontal, 4) }

    private struct Lit: ViewModifier {
        let on: Bool
        func body(content: Content) -> some View {
            content
                .background(on ? Palette.hairline : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .accessibilityAddTraits(on ? .isSelected : [])
        }
    }

    private var linkSheet: some View {
        VStack(alignment: .trailing, spacing: 10) {
            Form {
                TextField("Text".ui, text: $linkText, prompt: Text("The selected text".ui))
                TextField("Address".ui, text: $linkURL, prompt: Text(verbatim: "https://"))
            }
            .frame(width: 280)
            HStack {
                Button("Cancel".ui) { linking = false }.keyboardShortcut(.cancelAction)
                Button("Add Link".ui) { linking = false; editor.link(text: linkText, url: linkURL) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(RichText.safeLink(linkURL.contains(":") ? linkURL : "https://" + linkURL) == nil)
            }
        }
        .padding(14)
    }
}
