import SwiftUI
import PDFKit
import InboxCore

/// Sign a PDF and answer with it: click where the signature goes, drag it into place,
/// then Reply opens a reply with the signed copy attached. The signature is drawn once
/// here and kept on this Mac as its pen strokes, so it's sharp at any size.
struct SignPDFView: View {
    let request: SignRequest
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var ink: PDFSigning.Ink? = Self.kept()
    @State private var drawing = false
    @State private var stamps: [PDFSigning.Stamp] = []
    @State private var width: Double = 150
    @State private var removeLast = 0
    @State private var error: String?

    /// The kept signature. One kept as a picture by an earlier version is blurry, so it's dropped and drawn again.
    private static func kept() -> PDFSigning.Ink? {
        try? FileManager.default.removeItem(at: MailStore.handwrittenSignature.deletingLastPathComponent().appendingPathComponent("Handwritten signature.png"))
        guard let data = try? Data(contentsOf: MailStore.handwrittenSignature) else { return nil }
        return try? JSONDecoder().decode(PDFSigning.Ink.self, from: data)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(String(format: "Sign %@".ui, request.name)).font(size: 15, weight: .semibold).lineLimit(1)
                Text(ink == nil || drawing
                     ? "Draw your signature with the trackpad or mouse. It stays on this Mac.".ui
                     : "Click where your signature goes; drag it to move it.".ui)
                    .font(size: 12).foregroundStyle(Palette.muted)
            }

            if let ink, !drawing {
                SigningPDF(url: request.file, ink: ink, width: width, removeLast: removeLast, stamps: $stamps)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline))
            } else {
                SignaturePad { newInk in
                    do {
                        try FileManager.default.createDirectory(at: MailStore.handwrittenSignature.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try JSONEncoder().encode(newInk).write(to: MailStore.handwrittenSignature, options: .atomic)
                    } catch {
                        self.error = String(format: "Couldn't keep the signature: %@".ui, error.localizedDescription)
                    }
                    ink = newInk
                    drawing = false
                } cancel: {
                    if ink == nil { dismiss() } else { drawing = false }
                }
            }

            if let error {
                Label(error, systemImage: "exclamationmark.triangle").font(size: 12).foregroundStyle(Palette.unsafe)
            }

            if ink != nil, !drawing {
                HStack(spacing: 12) {
                    Button("Change signature") { drawing = true }
                    if !stamps.isEmpty {
                        Button("Remove last") { removeLast += 1 }
                        HStack(spacing: 6) {
                            Image(systemName: "textformat.size.smaller").foregroundStyle(Palette.muted)
                            Slider(value: $width, in: 60...320).frame(width: 120).accessibilityLabel("Signature size".ui)
                            Image(systemName: "textformat.size.larger").foregroundStyle(Palette.muted)
                        }
                    }
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Reply with signed PDF") { reply() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(stamps.isEmpty)
                }
                .font(size: 12.5)
            }
        }
        .padding(20)
        .frame(width: 760, height: 720)
        .background(Palette.ground)
    }

    private func reply() {
        do {
            guard let ink else { return }
            let signed = try PDFSigning.signed(try Data(contentsOf: request.file), stamps: stamps, ink: ink)
            try store.reply(to: request.message, with: signed, named: request.name)
            dismiss()
        } catch {
            self.error = String(format: "Couldn't sign the PDF: %@".ui, error.localizedDescription)
        }
    }
}

/// Draw a signature on a white card; Use keeps its strokes. With the mouse (drag), or as in
/// Preview: Sign on Trackpad, then one finger on the trackpad without pressing, any key to end.
private struct SignaturePad: View {
    var done: (PDFSigning.Ink) -> Void
    var cancel: () -> Void
    @State private var strokes: [[CGPoint]] = []
    @State private var onTrackpad = false
    /// Ink is on: the short start delay has passed.
    @State private var inking = false
    /// About a trackpad's shape, so a signature made on it isn't squashed.
    private let size = CGSize(width: 520, height: 320)

    var body: some View {
        VStack(spacing: 12) {
            Canvas { ctx, _ in
                // The same smoothing the signed PDF gets.
                let path = PDFSigning.Ink(strokes: strokes, size: size).path(in: CGRect(origin: .zero, size: size))
                ctx.stroke(Path(path), with: .color(Color(red: 0.05, green: 0.07, blue: 0.2)),
                           style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
            }
            .frame(width: size.width, height: size.height)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.black.opacity(0.15)).frame(height: 1).padding(.horizontal, 30).padding(.bottom, 70)
            }
            .overlay {
                TrackpadSigning(active: $onTrackpad, size: size, ready: { inking = $0 }) { strokes.append([$0]) } moved: { point in
                    if !strokes.isEmpty { strokes[strokes.count - 1].append(point) }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.accentColor, lineWidth: onTrackpad ? 2 : 0))
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                guard !onTrackpad else { return }
                if v.translation == .zero || strokes.isEmpty { strokes.append([v.location]) } else { strokes[strokes.count - 1].append(v.location) }
            })
            .accessibilityLabel("Signature pad".ui)
            Text(!onTrackpad ? "Drag with the mouse, or click Sign on Trackpad and sign with your finger, as in Preview.".ui
                 : inking ? "Sign with one finger on the trackpad, without pressing. It finishes 3 seconds after you stop, or press any key.".ui
                 : "Get ready…".ui)
                .font(size: 12).foregroundStyle(onTrackpad ? Palette.ink : Palette.muted)
                .frame(width: size.width, alignment: .leading)
            HStack {
                Button("Clear") { strokes = [] }.disabled(strokes.isEmpty)
                Button(onTrackpad ? "Done" : "Sign on Trackpad") { onTrackpad.toggle() }
                Spacer()
                Button("Cancel") { onTrackpad = false; cancel() }
                Button("Use this signature") { onTrackpad = false; if let ink = PDFSigning.Ink(padStrokes: strokes) { done(ink) } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(strokes.isEmpty)
            }
            .font(size: 12.5)
            .frame(width: size.width)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The trackpad as a drawing surface: where one finger rests on it, mapped onto the pad.
/// While on, the pointer is held still and hidden, so the finger moves only the pen.
private struct TrackpadSigning: NSViewRepresentable {
    @Binding var active: Bool
    let size: CGSize
    var ready: (Bool) -> Void
    var began: (CGPoint) -> Void
    var moved: (CGPoint) -> Void

    func makeNSView(context: Context) -> FingerCatcher { FingerCatcher() }

    func updateNSView(_ view: FingerCatcher, context: Context) {
        view.size = size
        view.began = began
        view.moved = moved
        view.finished = { active = false }
        view.ready = ready
        view.active = active
    }

    static func dismantleNSView(_ view: FingerCatcher, coordinator: ()) { view.active = false }
}

final class FingerCatcher: NSView {
    var size: CGSize = .zero
    var began: (CGPoint) -> Void = { _ in }
    var moved: (CGPoint) -> Void = { _ in }
    var finished: () -> Void = {}
    var ready: (Bool) -> Void = { _ in }
    private var finger: (any NSCopying & NSObjectProtocol)?
    private var returnTo: CGPoint?
    /// Ink starts a moment after Sign on Trackpad, so the finger that clicked it doesn't draw.
    private var armed = false
    private var drew = false
    private var arming: DispatchWorkItem?
    private var idle: DispatchWorkItem?
    static let startDelay = 0.75, finishAfter = 3.0

    var active = false {
        didSet {
            guard active != oldValue else { return }
            arming?.cancel(); idle?.cancel()
            armed = false; drew = false
            if active {
                let arm = DispatchWorkItem { [weak self] in
                    guard let self, self.active else { return }
                    self.armed = true
                    self.ready(true)
                }
                arming = arm
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.startDelay, execute: arm)
                allowedTouchTypes = [.indirect]
                window?.makeFirstResponder(self)
                // Touches go to the view under the pointer: park it on the pad, and keep it there.
                returnTo = CGEvent(source: nil)?.location
                if let window, let screen = NSScreen.screens.first {
                    let centre = window.convertToScreen(convert(bounds, to: nil))
                    CGWarpMouseCursorPosition(CGPoint(x: centre.midX, y: screen.frame.maxY - centre.midY))
                }
                CGAssociateMouseAndMouseCursorPosition(0)
                NSCursor.hide()
            } else {
                ready(false)
                allowedTouchTypes = []
                finger = nil
                CGAssociateMouseAndMouseCursorPosition(1)
                if let returnTo { CGWarpMouseCursorPosition(returnTo) }
                NSCursor.unhide()
                if window?.firstResponder === self { window?.makeFirstResponder(nil) }
            }
        }
    }

    override var acceptsFirstResponder: Bool { active }
    override func hitTest(_ point: NSPoint) -> NSView? { active ? super.hitTest(point) : nil }
    override func viewWillMove(toWindow newWindow: NSWindow?) { if newWindow == nil { active = false } }

    /// Any key ends it; a press on the trackpad does nothing.
    override func keyDown(with event: NSEvent) { if active { finished() } }
    override func mouseDown(with event: NSEvent) {}

    private func point(_ touch: NSTouch) -> CGPoint {
        // The trackpad's y runs up; the pad's runs down.
        CGPoint(x: touch.normalizedPosition.x * size.width, y: (1 - touch.normalizedPosition.y) * size.height)
    }

    private func start(_ touch: NSTouch) {
        finger = touch.identity
        drew = true
        idle?.cancel()
        began(point(touch))
    }

    override func touchesBegan(with event: NSEvent) {
        guard active, armed, finger == nil, let touch = event.touches(matching: .began, in: self).first else { return }
        start(touch)
    }

    override func touchesMoved(with event: NSEvent) {
        guard active, armed else { return }
        // A finger already on the trackpad when ink started: its stroke begins now.
        guard let finger else {
            if let touch = event.touches(matching: .moved, in: self).first { start(touch) }
            return
        }
        for touch in event.touches(matching: .moved, in: self) where touch.identity.isEqual(finger) { moved(point(touch)) }
    }

    override func touchesEnded(with event: NSEvent) { lift(event, .ended) }
    override func touchesCancelled(with event: NSEvent) { lift(event, .cancelled) }

    /// The finger lifted: after a few seconds with no new stroke, the signature is done.
    private func lift(_ event: NSEvent, _ phase: NSTouch.Phase) {
        guard let finger, event.touches(matching: phase, in: self).contains(where: { $0.identity.isEqual(finger) }) else { return }
        self.finger = nil
        guard drew else { return }
        let done = DispatchWorkItem { [weak self] in
            guard let self, self.active, self.finger == nil else { return }
            self.finished()
        }
        idle = done
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.finishAfter, execute: done)
    }
}

/// The PDF, where a click places the signature and a drag moves it.
private struct SigningPDF: NSViewRepresentable {
    let url: URL
    let ink: PDFSigning.Ink
    let width: Double
    let removeLast: Int
    @Binding var stamps: [PDFSigning.Stamp]

    func makeNSView(context: Context) -> StampingPDFView {
        let view = StampingPDFView()
        view.pageOverlayViewProvider = view
        view.document = PDFDocument(url: url)
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = NSColor(Palette.frame)
        view.changed = { stamps = $0 }
        return view
    }

    func updateNSView(_ view: StampingPDFView, context: Context) {
        view.ink = ink
        view.changed = { stamps = $0 }
        view.resize(to: CGFloat(width))
        if removeLast != view.removed { view.removed = removeLast; view.removeLast() }
    }
}

/// A page's layer above the PDF, where the placed signatures are drawn at screen resolution.
/// (Drawn as a PDF annotation, PDFKit renders it into its low-resolution page tiles: blurry.)
private final class StampOverlay: NSView {
    weak var host: StampingPDFView?
    weak var page: PDFPage?
    override var isFlipped: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // clicks go to the PDF view
    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        guard let host, let page, let ink = host.ink, let ctx = NSGraphicsContext.current?.cgContext else { return }
        for stamp in host.placed where stamp.page === page {
            ink.draw(in: convert(host.convert(stamp.rect, from: page), from: host), of: ctx)
        }
    }
}

final class StampingPDFView: PDFView, @preconcurrency PDFPageOverlayViewProvider {
    struct Placed { let page: PDFPage; var rect: CGRect }

    var ink: PDFSigning.Ink?
    var changed: ([PDFSigning.Stamp]) -> Void = { _ in }
    var removed = 0
    private(set) var placed: [Placed] = []
    private var width: CGFloat = 150
    private var dragging: (index: Int, offset: CGPoint)?
    private var overlays: [ObjectIdentifier: StampOverlay] = [:]

    func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> NSView? {
        let overlay = StampOverlay()
        overlay.host = self
        overlay.page = page
        overlays[ObjectIdentifier(page)] = overlay
        return overlay
    }

    func pdfView(_ pdfView: PDFView, willEndDisplayingOverlayView overlayView: NSView, for page: PDFPage) {
        overlays[ObjectIdentifier(page)] = nil
    }

    private func redraw(_ page: PDFPage) { overlays[ObjectIdentifier(page)]?.needsDisplay = true }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let page = page(for: point, nearest: true), let ink else { return }
        let p = convert(point, to: page)
        if let i = placed.lastIndex(where: { $0.page === page && $0.rect.contains(p) }) {
            dragging = (i, CGPoint(x: p.x - placed[i].rect.minX, y: p.y - placed[i].rect.minY))
            return
        }
        let height = width * ink.size.height / max(ink.size.width, 1)
        placed.append(Placed(page: page, rect: CGRect(x: p.x - width / 2, y: p.y - height / 2, width: width, height: height)))
        dragging = (placed.count - 1, CGPoint(x: width / 2, y: height / 2))
        redraw(page)
        report()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let (i, offset) = dragging, placed.indices.contains(i) else { return }
        let page = placed[i].page
        let p = convert(convert(event.locationInWindow, from: nil), to: page)
        placed[i].rect.origin = CGPoint(x: p.x - offset.x, y: p.y - offset.y)
        redraw(page)
    }

    override func mouseUp(with event: NSEvent) {
        dragging = nil
        report()
    }

    /// The slider sizes the last signature placed, about its centre.
    func resize(to newWidth: CGFloat) {
        guard newWidth != width else { return }
        width = newWidth
        guard let last = placed.indices.last else { return }
        let b = placed[last].rect, height = newWidth * b.height / max(b.width, 1)
        placed[last].rect = CGRect(x: b.midX - newWidth / 2, y: b.midY - height / 2, width: newWidth, height: height)
        redraw(placed[last].page)
        report()
    }

    func removeLast() {
        guard let stamp = placed.popLast() else { return }
        redraw(stamp.page)
        report()
    }

    private func report() {
        guard let document else { return }
        let stamps = placed.map { PDFSigning.Stamp(page: document.index(for: $0.page), rect: $0.rect) }
        DispatchQueue.main.async { [changed] in changed(stamps) }
    }
}
