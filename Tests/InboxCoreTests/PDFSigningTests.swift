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

    /// A solid black 40×20 "signature".
    private func ink() -> CGImage {
        let ctx = CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        return ctx.makeImage()!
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
        let out = try PDFSigning.signed(sample(), stamps: [stamp], signature: ink())
        let doc = try #require(PDFDocument(data: out))
        #expect(doc.pageCount == 2)
        let signedPage = try #require(doc.page(at: 1)), otherPage = try #require(doc.page(at: 0))
        #expect(pixel(signedPage, 360, 130) < 20)        // inside the signature: black
        #expect(pixel(otherPage, 360, 130) > 235)         // same spot on page 1: still white
        #expect(pixel(signedPage, 100, 710) < 200)        // the page's own content kept
        #expect(signedPage.annotations.isEmpty)           // nothing to lift the signature from
    }

    @Test func notAPDFIsRefused() {
        #expect(throws: PDFSigning.Failure.self) { try PDFSigning.signed(Data("hello".utf8), stamps: [], signature: ink()) }
    }
}
