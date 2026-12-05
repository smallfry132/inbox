import Foundation
import CoreGraphics
import PDFKit
import Testing
@testable import InboxCore

@Suite struct PDFSigningTests {
    /// A two-page PDF with a line of text on each page.
    private func sample() -> Data {
        let data = NSMutableData()
        let consumer = CGDataConsumer(data: data as CFMutableData)!
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        let ctx = CGContext(consumer: consumer, mediaBox: &box, nil)!
        for _ in 0..<2 {
            ctx.beginPage(mediaBox: &box)
            ctx.setFillColor(gray: 0.5, alpha: 1)
            ctx.fill(CGRect(x: 50, y: 700, width: 200, height: 20))
            ctx.endPage()
        }
        ctx.closePDF()
        return data as Data
    }

    /// A "signature": one thick stroke across the middle of a 40×20 box.
    private func ink() -> PDFSigning.Ink {
        PDFSigning.Ink(strokes: [[CGPoint(x: 2, y: 10), CGPoint(x: 20, y: 10), CGPoint(x: 38, y: 10)]], size: CGSize(width: 40, height: 20), lineWidth: 4)
    }

    /// The colour of one point of a page, drawn at 1 px per point.
    private func pixel(_ page: PDFPage, _ x: Int, _ y: Int) -> UInt8 {
        let ctx = CGContext(data: nil, width: 595, height: 842, bitsPerComponent: 8, bytesPerRow: 595,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 595, height: 842))
        page.draw(with: .cropBox, to: ctx)
        let bytes = ctx.data!.assumingMemoryBound(to: UInt8.self)
        return bytes[(841 - y) * 595 + x]
    }

    @Test func signatureIsBurntIntoItsPageOnly() throws {
        let stamp = PDFSigning.Stamp(page: 1, rect: CGRect(x: 300, y: 100, width: 120, height: 60))
        let out = try PDFSigning.signed(sample(), stamps: [stamp], ink: ink())
        let doc = try #require(PDFDocument(data: out))
        #expect(doc.pageCount == 2)
        let signedPage = try #require(doc.page(at: 1)), otherPage = try #require(doc.page(at: 0))
        #expect(pixel(signedPage, 360, 130) < 80)        // on the stroke: dark ink
        #expect(pixel(otherPage, 360, 130) > 235)         // same spot on page 1: still white
        #expect(pixel(signedPage, 100, 710) < 200)        // the page's own content kept
        #expect(signedPage.annotations.isEmpty)           // nothing to lift the signature from
        #expect(!String(decoding: out, as: UTF8.self).contains("/Image"))   // lines, not a picture: sharp at any zoom
    }

    /// Pad strokes (y down) become a signature cropped to the ink, y up, with room for the pen.
    @Test func padStrokesAreCroppedAndTurnedUpright() throws {
        let ink = try #require(PDFSigning.Ink(padStrokes: [[CGPoint(x: 100, y: 50), CGPoint(x: 200, y: 80)]], lineWidth: 2))
        #expect(ink.size == CGSize(width: 108, height: 38))
        #expect(ink.strokes[0][0] == CGPoint(x: 4, y: 34))   // the top of the pad is the top of the signature
        #expect(ink.strokes[0][1] == CGPoint(x: 104, y: 4))
        #expect(PDFSigning.Ink(padStrokes: []) == nil)
        // Kept as JSON and read back the same.
        let back = try JSONDecoder().decode(PDFSigning.Ink.self, from: JSONEncoder().encode(ink))
        #expect(back == ink)
    }

    @Test func notAPDFIsRefused() {
        #expect(throws: PDFSigning.Failure.self) { try PDFSigning.signed(Data("hello".utf8), stamps: [], ink: ink()) }
    }
}
