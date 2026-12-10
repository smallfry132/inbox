import Foundation
import ImageIO
import UniformTypeIdentifiers
import Testing
@testable import InboxCore

@Suite struct SiteIconTests {
    /// A width×width PNG, made here.
    func image(_ width: Int) -> Data {
        let ctx = CGContext(data: nil, width: width, height: width, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: 0.5, green: 0, blue: 0.2, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: width))
        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        CGImageDestinationFinalize(dest)
        return out as Data
    }

    @Test func keepsRealIconsAsPNG() {
        #expect(SiteIcon.png(image(180)) != nil)
    }

    @Test func rejectsTinyAndNonImages() {
        #expect(SiteIcon.png(image(8)) == nil)
        #expect(SiteIcon.png(Data("<html>not found</html>".utf8)) == nil)
    }

    @Test func aKeptIconIsReadWithoutTheNetwork() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let png = image(64)
        try png.write(to: folder.appendingPathComponent("shop.example.png"))
        #expect(await SiteIcon.fetch("shop.example", folder: folder) == png)
    }
}
