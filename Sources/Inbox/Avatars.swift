import SwiftUI
import AppKit
import Contacts
import InboxCore

/// Sender pictures, each source off until you turn it on (Settings › Look):
/// photos from your Contacts, which never leave the Mac, and the icon of a
/// company's website, fetched once from that site and kept here.
@MainActor @Observable
final class Avatars {
    static let shared = Avatars()

    private var images: [String: NSImage] = [:]
    private var asked: Set<String> = []
    private let contacts = CNContactStore()

    static var useContacts: Bool { UserDefaults.standard.bool(forKey: "photosFromContacts") }
    static var useIcons: Bool { UserDefaults.standard.bool(forKey: "websiteIcons") }
    static var onlyKnown: Bool { UserDefaults.standard.object(forKey: "iconsOnlyKnown") as? Bool ?? true }

    nonisolated static var iconFolder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Inbox/Icons", isDirectory: true)
    }

    func image(for email: String) -> NSImage? { images[email.lowercased()] }

    /// Looks once per address and session; the view redraws when it's found.
    func load(_ email: String, known: @autoclosure () -> Set<String>) {
        let key = email.lowercased()
        guard !key.isEmpty, asked.insert(key).inserted else { return }
        if Self.useContacts, CNContactStore.authorizationStatus(for: .contacts) == .authorized,
           let photo = contactPhoto(key) { images[key] = photo; return }
        guard Self.useIcons, let site = SenderSite.of(key), !Self.onlyKnown || known().contains(site) else { return }
        Task {
            if let icon = await Self.siteIcon(site) { images[key] = icon }
        }
    }

    /// Settings changed: look again with the new choices.
    func reset() { images = [:]; asked = [] }

    private func contactPhoto(_ email: String) -> NSImage? {
        let keys = [CNContactThumbnailImageDataKey as CNKeyDescriptor]
        let found = try? contacts.unifiedContacts(matching: CNContact.predicateForContacts(matchingEmailAddress: email), keysToFetch: keys)
        return found?.lazy.compactMap { $0.thumbnailImageData.flatMap(NSImage.init(data:)) }.first
    }

    /// The site's own icon: apple-touch-icon, then favicon.ico, straight from
    /// the site, no cookies, no third party. A miss is remembered for 30 days.
    nonisolated static func siteIcon(_ site: String) async -> NSImage? {
        let fm = FileManager.default
        let file = iconFolder.appendingPathComponent(site + ".png"), miss = iconFolder.appendingPathComponent(site + ".none")
        if let data = try? Data(contentsOf: file), let image = NSImage(data: data) { return image }
        if let date = (try? fm.attributesOfItem(atPath: miss.path))?[.modificationDate] as? Date, date > Date().addingTimeInterval(-30 * 86_400) { return nil }
        try? fm.createDirectory(at: iconFolder, withIntermediateDirectories: true)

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
                  let image = NSImage(data: data), image.size.width >= 16,
                  let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
            else { continue }
            try? png.write(to: file)
            return image
        }
        fm.createFile(atPath: miss.path, contents: nil)
        return nil
    }
}

/// A sender's picture, or their initials when there's none (or it's off).
struct Avatar: View {
    @Environment(MailStore.self) private var store
    let person: Address
    var size: CGFloat = 34

    @AppStorage("textScale") private var scale = 1.0

    var body: some View {
        let avatars = Avatars.shared
        Group {
            if let image = avatars.image(for: person.email) {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .background(Color.white)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.08)))
            } else {
                Text(person.initials)
                    // Larger with Text size, as far as the circle allows.
                    .font(.system(size: min(size * 0.36 * scale, size * 0.5), weight: .semibold))
                    .foregroundStyle(Palette.muted)
                    .frame(width: size, height: size)
                    .background(Palette.wash, in: Circle())
            }
        }
        .accessibilityHidden(true)
        .onAppear { avatars.load(person.email, known: store.writtenToSites) }
    }
}
