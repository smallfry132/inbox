import SwiftUI
import UIKit
import InboxCore

/// Compose's text: a UITextView that keeps formatting. `text` is the plain text (signatures,
/// free times work on it as before); `html` the formatted version, nil when plain.
struct RichTextEditor: UIViewRepresentable {
    @Binding var text: String
    @Binding var html: String?
    let editor: RichEditor
    /// Puts the cursor in the text once (a reply), then turns itself off.
    @Binding var focused: Bool

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: RichTextEditor
        init(_ parent: RichTextEditor) { self.parent = parent }

        func textViewDidChange(_ view: UITextView) { parent.editor.changed() }

        /// Return in a list item: the next item's marker; in an empty one, the list ends.
        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText typed: String) -> Bool {
            guard typed == "\n", range.length == 0 else { return true }
            let ns = view.text as NSString
            var line = ns.paragraphRange(for: NSRange(location: range.location, length: 0))
            if line.length > 0, ns.substring(with: line).hasSuffix("\n") { line.length -= 1 }
            guard range.location == NSMaxRange(line), let next = RichText.continueList(ns.substring(with: line)) else { return true }
            let attrs = view.typingAttributes
            if next.isEmpty {
                let rest = RichText.quoteLevel(Substring(ns.substring(with: line))).rest
                let keep = line.length - rest.utf16.count
                view.textStorage.replaceCharacters(in: NSRange(location: line.location + keep, length: line.length - keep), with: "")
                view.selectedRange = NSRange(location: line.location + keep, length: 0)
            } else {
                view.textStorage.replaceCharacters(in: range, with: NSAttributedString(string: "\n" + next, attributes: attrs))
                view.selectedRange = NSRange(location: range.location + ("\n" + next as NSString).length, length: 0)
            }
            view.typingAttributes = attrs
            parent.editor.changed()
            return false
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.backgroundColor = .clear
        view.allowsEditingTextAttributes = true
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.delegate = context.coordinator
        view.accessibilityLabel = "Message".ui
        editor.view = view
        editor.changed = { [weak view] in
            guard let view else { return }
            let parent = context.coordinator.parent
            parent.text = view.text
            parent.html = parent.editor.html()
        }
        view.attributedText = editor.pending ?? editor.attributed(text: text, html: html)
        editor.pending = nil
        view.typingAttributes = editor.base
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        if view.text != text {
            // Published after this update: SwiftUI doesn't take state changes during one.
            let changed = editor.changed
            editor.changed = {}
            editor.replaceText(with: text)
            editor.changed = changed
            DispatchQueue.main.async { changed() }
        }
        if focused {
            DispatchQueue.main.async {
                view.becomeFirstResponder()
                view.selectedRange = NSRange(location: 0, length: 0)
                focused = false
            }
        }
    }
}

/// "Aa": fonts, sizes, styles, colour, lists, alignment, quote level and link, in one scrolling row.
struct FormatBar: View {
    let editor: RichEditor
    @AppStorage("composeFormatBar") private var shown = false
    @State private var linking = false
    @State private var linkText = ""
    @State private var linkURL = ""

    private static let sizeNames = ["Small", "Normal", "Large", "Huge"]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                // Next turn of the run loop: inside the Form row's own tap handling the change had no animation.
                Button { DispatchQueue.main.async { withAnimation(Motion.quick) { shown.toggle() } } } label: {
                    Text(verbatim: "Aa").font(.ui(size: 16, weight: .semibold)).frame(minWidth: 36, minHeight: 36)
                        .background(shown ? Ink.chip : .clear, in: Capsule())
                }
                .accessibilityLabel(shown ? "Hide Formatting".ui : "Show Formatting".ui)
                if shown { buttons }
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Ink.ink)
        }
        .alert("Add Link".ui, isPresented: $linking) {
            TextField("Text".ui, text: $linkText)
            TextField(text: $linkURL, prompt: Text(verbatim: "https://")) { Text("Address".ui) }
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Cancel".ui, role: .cancel) {}
            Button("Add Link".ui) { editor.link(text: linkText, url: linkURL) }
        }
    }

    @ViewBuilder private var buttons: some View {
        Menu {
            Button("System Font".ui) { editor.setFamily(nil) }
            ForEach(RichText.families, id: \.self) { f in Button(f) { editor.setFamily(f) } }
        } label: { icon("f.cursive", "Font") }
        Menu {
            ForEach(Array(zip(RichText.sizes, Self.sizeNames)), id: \.0) { size, name in Button(name.ui) { editor.setSize(size) } }
        } label: { icon("textformat.size", "Text Size") }
        Button { editor.toggleBold() } label: { icon("bold", "Bold") }
        Button { editor.toggleItalic() } label: { icon("italic", "Italic") }
        Button { editor.toggleUnderline() } label: { icon("underline", "Underline") }
        Button { editor.toggleStrike() } label: { icon("strikethrough", "Strikethrough") }
        Menu {
            Button("Default Colour".ui) { editor.setColor(nil) }
            ForEach(Array(zip(RichText.swatches, ["Red", "Orange", "Green", "Blue", "Purple", "Grey"])), id: \.0) { hex, name in
                Button { editor.setColor(hex) } label: {
                    Label { Text(name.ui) } icon: { Image(systemName: "circle.fill").foregroundStyle(Color(uiColor: RichEditor.color(hex) ?? .label)) }
                }
            }
        } label: { icon("paintpalette", "Text Colour") }
        Button { editor.list(.bullet) } label: { icon("list.bullet", "Bulleted List") }
        Button { editor.list(.number) } label: { icon("list.number", "Numbered List") }
        Menu {
            Button("Align Left".ui, systemImage: "text.alignleft") { editor.align(.left) }
            Button("Center".ui, systemImage: "text.aligncenter") { editor.align(.center) }
            Button("Align Right".ui, systemImage: "text.alignright") { editor.align(.right) }
        } label: { icon("text.aligncenter", "Alignment") }
        Button { editor.quote(-1) } label: { icon("decrease.quotelevel", "Decrease Quote Level") }
        Button { editor.quote(1) } label: { icon("increase.quotelevel", "Increase Quote Level") }
        Button { linkText = ""; linkURL = ""; linking = true } label: { icon("link", "Add Link") }
        Button { editor.clear() } label: { icon("eraser", "Clear Formatting") }
    }

    private func icon(_ name: String, _ label: String) -> some View {
        Image(systemName: name).font(.ui(size: 16)).frame(width: 36, height: 36).accessibilityLabel(label.ui)
    }
}
