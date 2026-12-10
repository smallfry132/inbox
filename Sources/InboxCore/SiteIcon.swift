import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A company's own icon for its senders (Qatar Airways, Preply): apple-touch-icon, then favicon.ico,
/// straight from the site, no cookies, no third party. Kept as PNG in a folder; a miss is
/// remembered for 30 days. On the Mac and the iPhone.
public enum SiteIcon {
    public static func fetch(_ site: String, folder: URL) async -> Data? {
        let fm = FileManager.default
        let file = folder.appendingPathComponent(site + ".png"), miss = folder.appendingPathComponent(site + ".none")
        if let data = try? Data(contentsOf: file) { return data }
        if let date = (try? fm.attributesOfItem(atPath: miss.path))?[.modificationDate] as? Date, date > Date().addingTimeInterval(-30 * 86_400) { return nil }
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)

        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 6
        config.httpAdditionalHeaders = ["User-Agent": "Inbox"]
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        for path in ["/apple-touch-icon.png", "/favicon.ico"] {
            guard let url = URL(string: "https://\(site)\(path)"),
                  let (data, response) = try? await session.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200, data.count < 300_000,
                  response.url?.scheme == "https",
                  let png = png(data)
            else { continue }
            try? png.write(to: file)
            return png
        }
        fm.createFile(atPath: miss.path, contents: nil)
        return nil
    }

    /// The largest picture in the file as PNG, if it's a real image at least 16 px wide.
    static func png(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { return nil }
        let best = (0..<CGImageSourceGetCount(source)).compactMap { CGImageSourceCreateImageAtIndex(source, $0, nil) }.max { $0.width < $1.width }
        guard let image = best, image.width >= 16 else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}
