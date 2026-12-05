import Foundation
import CoreGraphics
import PDFKit

/// A signature placed on a PDF, burnt into a new copy: each page drawn as it was, the
/// signature's pen strokes on top as lines, so it stays sharp at any zoom and in print.
/// The copy has no annotation anyone can lift the signature from.
public enum PDFSigning {
    /// A handwritten signature as its pen strokes: points with the origin at the bottom
    /// left of a `size` box (y up, as in PDF), drawn `lineWidth` thick at that size.
    public struct Ink: Codable, Sendable, Equatable {
        public var strokes: [[CGPoint]]
        public var size: CGSize
        public var lineWidth: CGFloat

        public init(strokes: [[CGPoint]], size: CGSize, lineWidth: CGFloat = 2.4) {
            self.strokes = strokes; self.size = size; self.lineWidth = lineWidth
        }

        /// From strokes drawn on a pad whose y runs down: cropped to the ink with a little room, y turned up.
        public init?(padStrokes: [[CGPoint]], lineWidth: CGFloat = 2.4) {
            let all = padStrokes.flatMap { $0 }
            guard let minX = all.map(\.x).min(), let maxX = all.map(\.x).max(),
                  let minY = all.map(\.y).min(), let maxY = all.map(\.y).max() else { return nil }
            let pad = lineWidth * 2
            self.init(strokes: padStrokes.map { $0.map { CGPoint(x: $0.x - minX + pad, y: maxY - $0.y + pad) } },
                      size: CGSize(width: maxX - minX + pad * 2, height: maxY - minY + pad * 2), lineWidth: lineWidth)
        }

        /// The strokes fitted into `rect`, smoothed: each run of points becomes curves through their midpoints.
        public func path(in rect: CGRect) -> CGPath {
            let sx = rect.width / max(size.width, 1), sy = rect.height / max(size.height, 1)
            let path = CGMutablePath()
            for stroke in strokes {
                let p = stroke.map { CGPoint(x: rect.minX + $0.x * sx, y: rect.minY + $0.y * sy) }
                guard let first = p.first else { continue }
                path.move(to: first)
                if p.count == 1 { path.addLine(to: CGPoint(x: first.x + 0.3, y: first.y)); continue }
                for i in 1..<p.count {
                    let mid = CGPoint(x: (p[i - 1].x + p[i].x) / 2, y: (p[i - 1].y + p[i].y) / 2)
                    path.addQuadCurve(to: mid, control: p[i - 1])
                }
                path.addLine(to: p[p.count - 1])
            }
            return path
        }

        /// Draws the signature into `rect` of a context whose y runs up.
        public func draw(in rect: CGRect, of ctx: CGContext) {
            ctx.saveGState()
            ctx.addPath(path(in: rect))
            ctx.setStrokeColor(red: 0.05, green: 0.07, blue: 0.2, alpha: 1)
            ctx.setLineWidth(lineWidth * rect.width / max(size.width, 1))
            ctx.setLineCap(.round); ctx.setLineJoin(.round)
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    public struct Stamp: Sendable {
        public var page: Int
        /// In the page's own coordinates (PDF points, origin bottom left, before rotation).
        public var rect: CGRect
        public init(page: Int, rect: CGRect) { self.page = page; self.rect = rect }
    }

    public enum Failure: Error { case unreadable, unwritable }

    /// The signed copy of `pdf`, or `.unreadable` for something that isn't a PDF (or is locked).
    public static func signed(_ pdf: Data, stamps: [Stamp], ink: Ink) throws -> Data {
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
            for stamp in stamps where stamp.page == i { ink.draw(in: stamp.rect, of: ctx) }
            ctx.restoreGState()
            ctx.endPage()
        }
        ctx.closePDF()
        return out as Data
    }
}
