// Formatting in compose, the same on the Mac (NSTextView) and the iPhone (UITextView): the iPhone
// project builds this file too (iOS/project.yml). It turns the text view's attributed text into
// InboxCore's RichParagraph, which makes the mail's HTML, and back for a draft.
import Observation
import SwiftUI
import InboxCore
#if os(macOS)
import AppKit
typealias PFont = NSFont
typealias PColor = NSColor
typealias PFontDescriptor = NSFontDescriptor
typealias PTextView = NSTextView
#else
import UIKit
typealias PFont = UIFont
typealias PColor = UIColor
typealias PFontDescriptor = UIFontDescriptor
typealias PTextView = UITextView
#endif

/// How the text at the cursor is styled, for the bar's buttons to show which are on.
@MainActor @Observable final class RichActive {
    var bold = false
    var italic = false
    var underline = false
    var strike = false
}

/// The text view's formatting commands, for the formatting bar and the keyboard.
@MainActor final class RichEditor {
    weak var view: PTextView?
    let active = RichActive()

    /// After the cursor moved or a style changed: the bar shows what's on there.
    func noteStyle() {
        let style = current, font = traits(style[.font] as? PFont)
        let underline = (style[.underlineStyle] as? Int ?? 0) != 0, strike = (style[.strikethroughStyle] as? Int ?? 0) != 0
        // Only when it differs: this runs at every move of the cursor.
        if active.bold != font.bold { active.bold = font.bold }
        if active.italic != font.italic { active.italic = font.italic }
        if active.underline != underline { active.underline = underline }
        if active.strike != strike { active.strike = strike }
    }
    /// Points on screen for the mail's normal 13.
    let scale: CGFloat
    /// After every change: publishes the text and its HTML.
    var changed: () -> Void = {}

    init(normal points: CGFloat) { scale = points / CGFloat(RichText.normalSize) }

    #if os(macOS)
    static let textColor = PColor.textColor
    private var storage: NSTextStorage? { view?.textStorage }
    #else
    static let textColor = PColor.label
    private var storage: NSTextStorage? { view?.textStorage }
    #endif

    var baseFont: PFont { .systemFont(ofSize: CGFloat(RichText.normalSize) * scale) }
    var base: [NSAttributedString.Key: Any] { [.font: baseFont, .foregroundColor: Self.textColor] }

    // MARK: Changing the text

    /// Edits as one undoable change, then publishes.
    private func edit(_ range: NSRange, _ change: (NSTextStorage) -> Void) {
        guard let view, let storage else { return }
        #if os(macOS)
        guard view.shouldChangeText(in: range, replacementString: nil) else { return }
        storage.beginEditing(); change(storage); storage.endEditing()
        view.didChangeText()
        #else
        storage.beginEditing(); change(storage); storage.endEditing()
        changed()
        #endif
    }

    /// The selection, or the typing attributes when nothing is selected.
    private func restyle(_ apply: (inout [NSAttributedString.Key: Any]) -> Void) {
        guard let view, let storage else { return }
        defer { noteStyle() }
        let range = view.selectedRange
        if range.length == 0 {
            var attrs = view.typingAttributes
            apply(&attrs)
            view.typingAttributes = attrs
            return
        }
        edit(range) { s in
            s.enumerateAttributes(in: range) { attrs, r, _ in
                var a = attrs
                if a[.font] == nil { a[.font] = baseFont }
                apply(&a)
                s.setAttributes(a, range: r)
            }
        }
        _ = storage
    }

    /// The style where the cursor is: what a toggle turns off.
    private var current: [NSAttributedString.Key: Any] {
        guard let view, let storage else { return base }
        let r = view.selectedRange
        if r.length == 0 || storage.length == 0 { return view.typingAttributes }
        return storage.attributes(at: min(r.location, storage.length - 1), effectiveRange: nil)
    }

    func toggleBold() { let on = !traits(current[.font] as? PFont).bold; restyle { $0[.font] = font($0[.font] as? PFont, bold: on) } }
    func toggleItalic() { let on = !traits(current[.font] as? PFont).italic; restyle { $0[.font] = font($0[.font] as? PFont, italic: on) } }
    func toggleUnderline() { toggle(.underlineStyle) }
    func toggleStrike() { toggle(.strikethroughStyle) }

    private func toggle(_ key: NSAttributedString.Key) {
        let on = (current[key] as? Int ?? 0) == 0
        restyle { $0[key] = on ? NSUnderlineStyle.single.rawValue : nil }
    }

    /// nil: the system font.
    func setFamily(_ family: String?) { restyle { $0[.font] = font($0[.font] as? PFont, family: .some(family)) } }
    func setSize(_ size: Int) { restyle { $0[.font] = font($0[.font] as? PFont, size: CGFloat(size) * scale) } }

    /// ⌘+ and ⌘-: the next size up or down.
    func stepSize(_ by: Int) {
        let now = mailSize(current[.font] as? PFont ?? baseFont)
        let sizes = RichText.sizes
        let next = by > 0 ? sizes.first { $0 > now } : sizes.last { $0 < now }
        if let next { setSize(next) }
    }

    func setColor(_ hex: String?) { restyle { $0[.foregroundColor] = hex.flatMap(Self.color) ?? Self.textColor } }

    func align(_ a: RichParagraph.Alignment) {
        guard let view, let storage else { return }
        let range = (storage.string as NSString).paragraphRange(for: view.selectedRange)
        let style = NSMutableParagraphStyle()
        style.alignment = a == .center ? .center : a == .right ? .right : .natural
        if range.length == 0 {
            view.typingAttributes[.paragraphStyle] = style
            return
        }
        edit(range) { $0.addAttribute(.paragraphStyle, value: style, range: range) }
    }

    /// The selected lines into a list, or out of it when they all are.
    func list(_ kind: RichText.ListKind) { lines { RichText.listEdits($0, kind) } }
    /// One quote level more (1) or less (-1).
    func quote(_ by: Int) { lines { $0.map { RichText.quoteEdit($0, by: by) } } }

    /// Applies per-line edits (UTF-16 offsets within each line), last line first so offsets hold.
    private func lines(_ edits: ([String]) -> [(at: Int, length: Int, insert: String)?]) {
        guard let view, let storage else { return }
        let ns = storage.string as NSString
        var range = ns.paragraphRange(for: view.selectedRange)
        if range.length > 0, ns.substring(with: range).hasSuffix("\n") { range.length -= 1 }
        let text = ns.substring(with: range).components(separatedBy: "\n")
        var starts: [Int] = []
        var at = range.location
        for line in text { starts.append(at); at += (line as NSString).length + 1 }
        let changes = edits(text)
        edit(range) { s in
            for (i, change) in changes.enumerated().reversed() {
                guard let c = change else { continue }
                let r = NSRange(location: starts[i] + c.at, length: c.length)
                let attrs = s.length > 0 ? s.attributes(at: min(r.location, s.length - 1), effectiveRange: nil) : base
                s.replaceCharacters(in: r, with: NSAttributedString(string: c.insert, attributes: attrs.filter { $0.key != .link }))
            }
        }
        if view.selectedRange.length == 0, let end = changes.last, let c = end {
            // The cursor after the marker it was at, as typing goes on there.
            let line = starts[starts.count - 1]
            if view.selectedRange.location <= line + c.at + c.length { view.selectedRange = NSRange(location: line + c.at + (c.insert as NSString).length, length: 0) }
        }
    }

    /// A link on the selection, or `text` inserted with it.
    func link(text: String, url: String) {
        guard let view, let storage, let safe = RichText.safeLink(url.contains(":") ? url : "https://" + url), let u = URL(string: safe) else { return }
        let range = view.selectedRange
        let shown = text.isEmpty ? (range.length > 0 ? (storage.string as NSString).substring(with: range) : safe) : text
        var attrs = range.length > 0 ? storage.attributes(at: range.location, effectiveRange: nil) : view.typingAttributes
        attrs[.link] = u
        edit(range) { $0.replaceCharacters(in: range, with: NSAttributedString(string: shown, attributes: attrs)) }
        view.selectedRange = NSRange(location: range.location + (shown as NSString).length, length: 0)
        attrs[.link] = nil
        view.typingAttributes = attrs
    }

    /// The selection back to plain text (the whole mail when nothing is selected).
    func clear() {
        guard let view, let storage else { return }
        var range = view.selectedRange
        if range.length == 0 { range = NSRange(location: 0, length: storage.length) }
        edit(range) { $0.setAttributes(base, range: range) }
        view.typingAttributes = base
    }

    /// Text set from outside (a snippet, a template, a signature, free times): only what differs is
    /// replaced, so the formatting around it stays.
    func replaceText(with new: String) {
        guard let view, let storage, storage.string != new else { return }
        let old = storage.string
        let prefix = zip(old, new).prefix { $0 == $1 }.count
        let suffix = zip(old.dropFirst(prefix).reversed(), new.dropFirst(prefix).reversed()).prefix { $0 == $1 }.count
        let from = old.index(old.startIndex, offsetBy: prefix), to = old.index(old.endIndex, offsetBy: -suffix)
        let range = NSRange(from..<to, in: old)
        let middle = String(new[new.index(new.startIndex, offsetBy: prefix)..<new.index(new.endIndex, offsetBy: -suffix)])
        var attrs = range.location > 0 ? storage.attributes(at: range.location - 1, effectiveRange: nil) : (storage.length > 0 ? storage.attributes(at: 0, effectiveRange: nil) : base)
        attrs[.link] = nil
        let cursor = view.selectedRange.location
        edit(range) { $0.replaceCharacters(in: range, with: NSAttributedString(string: middle, attributes: attrs)) }
        let length = (middle as NSString).length
        if cursor >= range.location, cursor <= range.location + range.length {
            view.selectedRange = NSRange(location: range.location + length, length: 0)
        }
    }

    /// Before the text view exists, what it starts with.
    var pending: NSAttributedString?

    /// The mail's text as the window opens (a draft keeps its formatting).
    func load(text: String, html: String?) {
        let a = attributed(text: text, html: html)
        if let view, let storage {
            storage.setAttributedString(a)
            view.typingAttributes = base
            view.selectedRange = NSRange(location: 0, length: 0)
        } else { pending = a }
    }

    /// The text to start with: a draft's formatting when it has Inbox's own HTML.
    func attributed(text: String, html: String?) -> NSAttributedString {
        guard let html, let paragraphs = RichText.parse(html), paragraphs.map(\.text).joined(separator: "\n") == text else {
            return NSAttributedString(string: text, attributes: base)
        }
        let out = NSMutableAttributedString()
        for (i, p) in paragraphs.enumerated() {
            let start = out.length
            for run in p.runs { out.append(NSAttributedString(string: run.text, attributes: attributes(run.style))) }
            if i < paragraphs.count - 1 { out.append(NSAttributedString(string: "\n", attributes: base)) }
            if p.alignment != .left {
                let style = NSMutableParagraphStyle()
                style.alignment = p.alignment == .center ? .center : .right
                out.addAttribute(.paragraphStyle, value: style, range: NSRange(location: start, length: out.length - start))
            }
        }
        return out
    }

    // MARK: To the mail

    /// The HTML part, or nil when nothing is formatted.
    func html() -> String? {
        guard let storage else { return nil }
        let p = paragraphs(storage)
        return RichText.hasFormatting(p) ? RichText.html(p) : nil
    }

    func paragraphs(_ text: NSAttributedString) -> [RichParagraph] {
        let ns = text.string as NSString
        var out: [RichParagraph] = []
        var location = 0
        for line in text.string.components(separatedBy: "\n") {
            let range = NSRange(location: location, length: (line as NSString).length)
            location += range.length + 1
            var runs: [RichRun] = []
            text.enumerateAttributes(in: range) { attrs, r, _ in runs.append(RichRun(ns.substring(with: r), style(attrs))) }
            var alignment = RichParagraph.Alignment.left
            if location - 1 <= text.length, text.length > 0,
               let ps = text.attribute(.paragraphStyle, at: min(range.location, text.length - 1), effectiveRange: nil) as? NSParagraphStyle {
                alignment = ps.alignment == .center ? .center : ps.alignment == .right ? .right : .left
            }
            out.append(RichParagraph(runs, alignment: alignment))
        }
        return out
    }

    private func style(_ attrs: [NSAttributedString.Key: Any]) -> RichStyle {
        var s = RichStyle()
        let f = attrs[.font] as? PFont ?? baseFont
        (s.bold, s.italic) = traits(f)
        if !isSystem(f) { s.font = f.familyName }
        let size = mailSize(f)
        if size != RichText.normalSize { s.size = size }
        s.underline = (attrs[.underlineStyle] as? Int ?? 0) != 0
        s.strike = (attrs[.strikethroughStyle] as? Int ?? 0) != 0
        if let c = attrs[.foregroundColor] as? PColor, c != Self.textColor { s.color = Self.hex(c) }
        if let u = attrs[.link] as? URL { s.link = u.absoluteString } else if let u = attrs[.link] as? String { s.link = u }
        return s
    }

    private func attributes(_ s: RichStyle) -> [NSAttributedString.Key: Any] {
        var a = base
        a[.font] = font(baseFont, family: .some(s.font), size: CGFloat(s.size ?? RichText.normalSize) * scale, bold: s.bold, italic: s.italic)
        if s.underline { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if s.strike { a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if let c = s.color.flatMap(Self.color) { a[.foregroundColor] = c }
        if let l = s.link.flatMap(RichText.safeLink).flatMap(URL.init(string:)) { a[.link] = l }
        return a
    }

    // MARK: Fonts and colours

    private func mailSize(_ f: PFont) -> Int { Int((f.pointSize / scale).rounded()) }

    private func isSystem(_ f: PFont) -> Bool { (f.familyName as String?)?.hasPrefix(".") ?? true }  // optional on the Mac only

    private func traits(_ f: PFont?) -> (bold: Bool, italic: Bool) {
        guard let t = f?.fontDescriptor.symbolicTraits else { return (false, false) }
        #if os(macOS)
        return (t.contains(.bold), t.contains(.italic))
        #else
        return (t.contains(.traitBold), t.contains(.traitItalic))
        #endif
    }

    /// `f` with what's given changed; `family` .some(nil) is the system font.
    func font(_ f: PFont?, family: String?? = nil, size: CGFloat? = nil, bold: Bool? = nil, italic: Bool? = nil) -> PFont {
        let f = f ?? baseFont
        let size = size ?? f.pointSize
        let (b, i) = traits(f)
        let name: String? = family ?? (isSystem(f) ? nil : f.familyName)
        let plain = name.map { PFontDescriptor(fontAttributes: [.family: $0]) } ?? PFont.systemFont(ofSize: size).fontDescriptor
        #if os(macOS)
        var t = NSFontDescriptor.SymbolicTraits()
        if bold ?? b { t.insert(.bold) }
        if italic ?? i { t.insert(.italic) }
        return PFont(descriptor: plain.withSymbolicTraits(t), size: size) ?? PFont(descriptor: plain, size: size) ?? baseFont
        #else
        var t = UIFontDescriptor.SymbolicTraits()
        if bold ?? b { t.insert(.traitBold) }
        if italic ?? i { t.insert(.traitItalic) }
        return PFont(descriptor: plain.withSymbolicTraits(t) ?? plain, size: size)
        #endif
    }

    static func color(_ hex: String) -> PColor? {
        guard hex.count == 7, let v = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        let (r, g, b) = (CGFloat((v >> 16) & 0xFF) / 255, CGFloat((v >> 8) & 0xFF) / 255, CGFloat(v & 0xFF) / 255)
        #if os(macOS)
        return PColor(srgbRed: r, green: g, blue: b, alpha: 1)
        #else
        return PColor(red: r, green: g, blue: b, alpha: 1)
        #endif
    }

    static func hex(_ c: PColor) -> String? {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        #if os(macOS)
        guard let s = c.usingColorSpace(.sRGB) else { return nil }
        s.getRed(&r, green: &g, blue: &b, alpha: &a)
        #else
        guard c.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        #endif
        let v = { (x: CGFloat) in Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", v(r), v(g), v(b))
    }
}
