import Foundation
import CoreGraphics
import PDFKit

/// A signature placed on a PDF, burnt into a new copy: each page drawn as it was, the
/// signature image on top. The copy has no annotation anyone can lift the signature from.
public enum PDFSigning {
    public struct Stamp: Sendable {
        public var page: Int
        /// In the page's own coordinates (PDF points, origin bottom left, before rotation).
        public var rect: CGRect
        public init(page: Int, rect: CGRect) { self.page = page; self.rect = rect }
    }

    public enum Failure: Error { case unreadable, unwritable }

    /// The signed copy of `pdf`, or `.unreadable` for something that isn't a PDF (or is locked).
    public static func signed(_ pdf: Data, stamps: [Stamp], signature: CGImage) throws -> Data {
        guard let doc = PDFDocument(data: pdf), !doc.isLocked, doc.pageCount > 0 else { throw Failure.unreadable }
        let out = NSMutableData()
        guard let consumer = CGDataConsumer(data: out as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: nil, nil) else { throw Failure.unwritable }
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            let box = page.bounds(for: .cropBox)
            let turned = page.rotation % 180 != 0
            var shown = CGRect(x: 0, y: 0, width: turned ? box.height : box.width, height: turned ? box.width : box.height)
            ctx.beginPage(mediaBox: &shown)
            page.draw(with: .cropBox, to: ctx)
            ctx.saveGState()
            ctx.concatenate(page.transform(for: .cropBox))
            for stamp in stamps where stamp.page == i { ctx.draw(signature, in: stamp.rect) }
            ctx.restoreGState()
            ctx.endPage()
        }
        ctx.closePDF()
        return out as Data
    }
}
