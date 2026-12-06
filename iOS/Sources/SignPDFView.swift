import SwiftUI
import PDFKit
import InboxCore

/// Sign a PDF from a mail and answer with the signed copy, as on the Mac: the signature drawn
/// once (finger or Pencil, kept only on this iPhone), tapped onto the page where it goes.
struct SignPDFView: View {
    @Environment(PhoneStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let name: String
    let file: URL
    let message: MessageSummary
    /// The signed copy, handed back; the reply opens once this screen has gone.
    var signed: (Data) -> Void

    @State private var ink: PDFSigning.Ink? = SignPDFView.savedInk()
    @State private var drawing = false
    @State private var stamps: [PDFSigning.Stamp] = []
    @State private var shown: Data?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let shown {
                    SignablePDF(data: shown) { page, point in place(page, point) }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                VStack(spacing: 8) {
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                    Text(ink == nil ? "Draw your signature first.".ui
                         : stamps.isEmpty ? "Tap where the signature goes.".ui : "Tap again to sign in another place too.".ui)
                        .font(.system(size: 14)).foregroundStyle(Ink.muted)
                    HStack(spacing: 10) {
                        Button(ink == nil ? "Draw Signature".ui : "Redraw".ui) { drawing = true }
                            .buttonStyle(.bordered)
                        if !stamps.isEmpty { Button("Undo".ui) { stamps.removeLast(); render() }.buttonStyle(.bordered) }
                        Spacer()
                        Button("Sign and Reply".ui) { reply() }
                            .buttonStyle(.borderedProminent).disabled(stamps.isEmpty || ink == nil)
                    }
                    .tint(Ink.ink)
                }
                .padding(16)
                .background(.bar)
            }
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel".ui) { dismiss() } } }
            .onAppear { render(); if ink == nil { drawing = true } }
            .sheet(isPresented: $drawing) {
                SignaturePad { new in
                    ink = new
                    Self.save(new)
                    drawing = false
                    render()
                } cancel: { drawing = false }
                .presentationDetents([.medium])
            }
        }
    }

    /// A tap on the page: the signature centred there, 150 points wide in the page's own units.
    private func place(_ page: Int, _ point: CGPoint) {
        guard let ink else { drawing = true; return }
        let width: CGFloat = 150, height = width * ink.size.height / max(ink.size.width, 1)
        stamps.append(PDFSigning.Stamp(page: page, rect: CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height)))
        render()
    }

    /// The PDF with the signatures so far, as it will be sent.
    private func render() {
        do {
            let original = try Data(contentsOf: file)
            shown = stamps.isEmpty || ink == nil ? original : try PDFSigning.signed(original, stamps: stamps, ink: ink!)
            error = nil
        } catch {
            self.error = String(format: "Couldn't sign the PDF: %@".ui, error.localizedDescription)
        }
    }

    private func reply() {
        guard let ink else { return }
        do {
            signed(try PDFSigning.signed(try Data(contentsOf: file), stamps: stamps, ink: ink))
            dismiss()
        } catch {
            self.error = String(format: "Couldn't sign the PDF: %@".ui, error.localizedDescription)
        }
    }

    // The handwritten signature, kept only on this iPhone (Application Support, not backed up elsewhere by Inbox).
    static let saved = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Inbox/Handwritten signature.json")
    static func savedInk() -> PDFSigning.Ink? { (try? Data(contentsOf: saved)).flatMap { try? JSONDecoder().decode(PDFSigning.Ink.self, from: $0) } }
    static func save(_ ink: PDFSigning.Ink) { try? JSONEncoder().encode(ink).write(to: saved, options: [.atomic, .completeFileProtection]) }
}

/// The PDF, scrolling and zooming as usual; a tap reports the page and the point on it (PDF points).
private struct SignablePDF: UIViewRepresentable {
    let data: Data
    var tapped: (Int, CGPoint) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(tapped: tapped) }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.backgroundColor = .secondarySystemBackground
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:)))
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.tapped = tapped
        guard context.coordinator.shown != data else { return }
        context.coordinator.shown = data
        // Stay where the person was: the page and spot in view before the new copy.
        let place = view.currentDestination
        view.document = PDFDocument(data: data)
        if let place, let page = place.page, let doc = view.document, let same = doc.page(at: page.document?.index(for: page) ?? 0) {
            view.go(to: PDFDestination(page: same, at: place.point))
        }
    }

    @MainActor final class Coordinator: NSObject {
        var tapped: (Int, CGPoint) -> Void
        var shown: Data?
        init(tapped: @escaping (Int, CGPoint) -> Void) { self.tapped = tapped }

        @objc func tap(_ g: UITapGestureRecognizer) {
            guard let view = g.view as? PDFView, let doc = view.document else { return }
            let at = g.location(in: view)
            guard let page = view.page(for: at, nearest: false) else { return }
            tapped(doc.index(for: page), view.convert(at, to: page))
        }
    }
}

/// Draw the signature with a finger or Pencil on a white card; Use keeps its strokes.
private struct SignaturePad: View {
    var done: (PDFSigning.Ink) -> Void
    var cancel: () -> Void
    @State private var strokes: [[CGPoint]] = []

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Canvas { ctx, _ in
                    for stroke in strokes {
                        var path = Path()
                        guard let first = stroke.first else { continue }
                        path.move(to: first)
                        for p in stroke.dropFirst() { path.addLine(to: p) }
                        ctx.stroke(path, with: .color(Color(red: 0.05, green: 0.07, blue: 0.2)), style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                    }
                }
                .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Color.black.opacity(0.15)).frame(height: 1).padding(.horizontal, 24).padding(.bottom, 40)
                }
                .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                    if g.translation == .zero || strokes.isEmpty { strokes.append([g.location]) } else { strokes[strokes.count - 1].append(g.location) }
                }.onEnded { _ in strokes.append([]) })
                .accessibilityLabel("Signature pad".ui)
                Text("Sign with your finger or Apple Pencil.".ui).font(.footnote).foregroundStyle(Ink.muted)
            }
            .padding(16)
            .navigationTitle("Your Signature".ui)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel".ui, action: cancel) }
                ToolbarItem(placement: .principal) { Button("Clear".ui) { strokes = [] }.disabled(strokes.isEmpty) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use".ui) { if let ink = PDFSigning.Ink(padStrokes: strokes.filter { !$0.isEmpty }) { done(ink) } }
                        .disabled(strokes.allSatisfy(\.isEmpty))
                }
            }
        }
    }
}
