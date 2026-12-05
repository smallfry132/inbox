import SwiftUI
import PDFKit
import InboxCore

/// Sign a PDF and answer with it: click where the signature goes, drag it into place,
/// then Reply opens a reply with the signed copy attached. The signature is drawn once
/// here and kept on this Mac.
struct SignPDFView: View {
    let request: SignRequest
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var signature: NSImage? = NSImage(contentsOf: MailStore.handwrittenSignature)
    @State private var drawing = false
    @State private var stamps: [PDFSigning.Stamp] = []
    @State private var width: Double = 150
    @State private var removeLast = 0
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(String(format: "Sign %@".ui, request.name)).font(size: 15, weight: .semibold).lineLimit(1)
                Text(signature == nil || drawing
                     ? "Draw your signature with the trackpad or mouse. It stays on this Mac.".ui
                     : "Click where your signature goes; drag it to move it.".ui)
                    .font(size: 12).foregroundStyle(Palette.muted)
            }

            if let signature, !drawing {
                SigningPDF(url: request.file, signature: signature, width: width, removeLast: removeLast, stamps: $stamps)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline))
            } else {
                SignaturePad { image in
                    do {
                        try FileManager.default.createDirectory(at: MailStore.handwrittenSignature.deletingLastPathComponent(), withIntermediateDirectories: true)
                        if let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                            try png.write(to: MailStore.handwrittenSignature, options: .atomic)
                        }
                    } catch {
                        self.error = String(format: "Couldn't keep the signature: %@".ui, error.localizedDescription)
                    }
                    signature = image
                    drawing = false
                } cancel: {
                    if signature == nil { dismiss() } else { drawing = false }
                }
            }

            if let error {
                Label(error, systemImage: "exclamationmark.triangle").font(size: 12).foregroundStyle(Palette.unsafe)
            }

            if signature != nil, !drawing {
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
            guard let signature, let ink = signature.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            let signed = try PDFSigning.signed(try Data(contentsOf: request.file), stamps: stamps, signature: ink)
            try store.reply(to: request.message, with: signed, named: request.name)
            dismiss()
        } catch {
            self.error = String(format: "Couldn't sign the PDF: %@".ui, error.localizedDescription)
        }
    }
}

/// Draw a signature: strokes on a white card, then Use keeps it as a transparent image.
private struct SignaturePad: View {
    var done: (NSImage) -> Void
    var cancel: () -> Void
    @State private var strokes: [[CGPoint]] = []
    private let size = CGSize(width: 520, height: 200)

    var body: some View {
        VStack(spacing: 12) {
            Canvas { ctx, _ in
                for stroke in strokes { ctx.stroke(path(stroke), with: .color(.black), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round)) }
            }
            .frame(width: size.width, height: size.height)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.black.opacity(0.15)).frame(height: 1).padding(.horizontal, 30).padding(.bottom, 46)
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                if v.translation == .zero { strokes.append([v.location]) } else { strokes[strokes.count - 1].append(v.location) }
            })
            .accessibilityLabel("Signature pad".ui)
            HStack {
                Button("Clear") { strokes = [] }.disabled(strokes.isEmpty)
                Spacer()
                Button("Cancel", action: cancel)
                Button("Use this signature") { if let image = rendered() { done(image) } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(strokes.isEmpty)
            }
            .font(size: 12.5)
            .frame(width: size.width)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func path(_ points: [CGPoint]) -> Path {
        var p = Path()
        guard let first = points.first else { return p }
        p.move(to: first)
        if points.count == 1 { p.addLine(to: CGPoint(x: first.x + 0.5, y: first.y)) }
        for point in points.dropFirst() { p.addLine(to: point) }
        return p
    }

    /// Only the ink, cropped to it, on a transparent ground, at 3× for print.
    private func rendered() -> NSImage? {
        let all = strokes.flatMap { $0 }
        guard let minX = all.map(\.x).min(), let maxX = all.map(\.x).max(),
              let minY = all.map(\.y).min(), let maxY = all.map(\.y).max() else { return nil }
        let pad: CGFloat = 4
        let box = CGRect(x: minX - pad, y: minY - pad, width: maxX - minX + pad * 2, height: maxY - minY + pad * 2)
        let scale: CGFloat = 3
        guard let ctx = CGContext(data: nil, width: Int(box.width * scale), height: Int(box.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // The pad's y runs down; the image's runs up.
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: -box.minX, y: -box.maxY)
        ctx.setStrokeColor(red: 0.05, green: 0.07, blue: 0.2, alpha: 1)
        ctx.setLineWidth(2.4); ctx.setLineCap(.round); ctx.setLineJoin(.round)
        for stroke in strokes {
            guard let first = stroke.first else { continue }
            ctx.move(to: first)
            if stroke.count == 1 { ctx.addLine(to: CGPoint(x: first.x + 0.5, y: first.y)) }
            for point in stroke.dropFirst() { ctx.addLine(to: point) }
            ctx.strokePath()
        }
        guard let image = ctx.makeImage() else { return nil }
        return NSImage(cgImage: image, size: box.size)
    }
}

/// The PDF, where a click places the signature and a drag moves it.
private struct SigningPDF: NSViewRepresentable {
    let url: URL
    let signature: NSImage
    let width: Double
    let removeLast: Int
    @Binding var stamps: [PDFSigning.Stamp]

    func makeNSView(context: Context) -> StampingPDFView {
        let view = StampingPDFView()
        view.document = PDFDocument(url: url)
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = NSColor(Palette.frame)
        view.changed = { stamps = $0 }
        return view
    }

    func updateNSView(_ view: StampingPDFView, context: Context) {
        view.signature = signature
        view.changed = { stamps = $0 }
        view.resize(to: CGFloat(width))
        if removeLast != view.removed { view.removed = removeLast; view.removeLast() }
    }
}

/// The signature drawn as an annotation while placing it; the sent copy has it burnt in.
private final class SignatureStamp: PDFAnnotation {
    var image: CGImage?
    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        guard let image else { return }
        context.draw(image, in: bounds)
    }
}

final class StampingPDFView: PDFView {
    var signature: NSImage?
    var changed: ([PDFSigning.Stamp]) -> Void = { _ in }
    var removed = 0
    private var width: CGFloat = 150
    private var placed: [SignatureStamp] = []
    private var dragging: (stamp: SignatureStamp, offset: CGPoint)?

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let page = page(for: point, nearest: true), let ink = signature?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let p = convert(point, to: page)
        if let hit = placed.last(where: { $0.page === page && $0.bounds.contains(p) }) {
            dragging = (hit, CGPoint(x: p.x - hit.bounds.minX, y: p.y - hit.bounds.minY))
            return
        }
        let height = width * CGFloat(ink.height) / CGFloat(max(ink.width, 1))
        let stamp = SignatureStamp(bounds: CGRect(x: p.x - width / 2, y: p.y - height / 2, width: width, height: height), forType: .stamp, withProperties: nil)
        stamp.image = ink
        page.addAnnotation(stamp)
        placed.append(stamp)
        dragging = (stamp, CGPoint(x: width / 2, y: height / 2))
        report()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let (stamp, offset) = dragging, let page = stamp.page else { return }
        let p = convert(convert(event.locationInWindow, from: nil), to: page)
        stamp.bounds.origin = CGPoint(x: p.x - offset.x, y: p.y - offset.y)
        annotationsChanged(on: page)
    }

    override func mouseUp(with event: NSEvent) {
        dragging = nil
        report()
    }

    /// The slider sizes the last signature placed, about its centre.
    func resize(to newWidth: CGFloat) {
        guard newWidth != width else { return }
        width = newWidth
        guard let stamp = placed.last, let page = stamp.page else { return }
        let b = stamp.bounds, height = newWidth * b.height / max(b.width, 1)
        stamp.bounds = CGRect(x: b.midX - newWidth / 2, y: b.midY - height / 2, width: newWidth, height: height)
        annotationsChanged(on: page)
        report()
    }

    func removeLast() {
        guard let stamp = placed.popLast(), let page = stamp.page else { return }
        page.removeAnnotation(stamp)
        report()
    }

    private func report() {
        guard let document else { return }
        let stamps = placed.compactMap { s in s.page.map { PDFSigning.Stamp(page: document.index(for: $0), rect: s.bounds) } }
        DispatchQueue.main.async { [changed] in changed(stamps) }
    }
}
