import SwiftUI
import UIKit
import InboxCore
import Contacts

/// The palette: the chosen theme's (Settings › Theme), each colour with its light and dark value.
/// Read through ThemeStore, so every view that uses a colour redraws when the theme changes.
@MainActor
enum Ink {
    static var ground: Color { tone(\.ground) }
    static var frame: Color { tone(\.frame) }
    static var ink: Color { tone(\.ink) }
    static var onInk: Color { tone(\.onInk) }
    static var body: Color { tone(\.body) }
    static var muted: Color { tone(\.muted) }
    static var hairline: Color { tone(\.hairline) }
    static var chip: Color { tone(\.chip) }
    static var card: Color { tone(\.card) }
    /// The theme's accent: codes, switches, today, what's chosen.
    static var accent: Color { tone(\.accent) }
    /// Verified, no leak: green in every theme, because there it means safe.
    static let safe = Color(light: 0x14803D, dark: 0x4ADE80)

    private static func tone(_ k: KeyPath<AppTheme.Palette, AppTheme.Pair>) -> Color {
        let p = ThemeStore.shared.theme.palette[keyPath: k]
        return Color(light: p.light, dark: p.dark)
    }
    /// Swipe buttons carry white text in both modes, so they need a dark fill in both:
    /// ink would be white on white in dark mode.
    static let swipe = Color(light: 0x5C5C5C, dark: 0x636366)
    static let swipeGreen = Color(light: 0x14803D, dark: 0x15803D)
}


/// The colour themes, each in light and dark: Graphite is Inbox's own greyscale with green.
enum AppTheme: String, CaseIterable, Identifiable {
    case graphite, midnight, sand, forest
    var id: String { rawValue }

    struct Pair { let light: UInt32; let dark: UInt32 }
    struct Palette {
        let ground, frame, ink, onInk, body, muted, hairline, chip, card, accent: Pair
    }

    /// English; the views translate it.
    var name: String {
        switch self {
        case .graphite: "Graphite"
        case .midnight: "Midnight"
        case .sand: "Sand"
        case .forest: "Forest"
        }
    }

    var palette: Palette {
        func p(_ l: UInt32, _ d: UInt32) -> Pair { Pair(light: l, dark: d) }
        switch self {
        case .graphite:
            return Palette(ground: p(0xFFFFFF, 0x000000), frame: p(0xF3F3F3, 0x000000), ink: p(0x171717, 0xEDEDED), onInk: p(0xFFFFFF, 0x171717),
                           body: p(0x4A4A4A, 0xBDBDBD), muted: p(0x6B6B6B, 0x949494), hairline: p(0xEFEFEF, 0x1F1F1F),
                           chip: p(0xEFEFEF, 0x2D2D2D), card: p(0xF6F6F6, 0x1C1C1C), accent: p(0x117835, 0x4ADE80))
        case .midnight:
            return Palette(ground: p(0xF3F6FB, 0x0A1020), frame: p(0xE8EEF6, 0x0A1020), ink: p(0x0F172A, 0xE6EDF7), onInk: p(0xFFFFFF, 0x0A1020),
                           body: p(0x334155, 0xB4C0D3), muted: p(0x52627A, 0x8E9CB2), hairline: p(0xE2E8F0, 0x18223A),
                           chip: p(0xE2E9F3, 0x1E2A44), card: p(0xFFFFFF, 0x121B30), accent: p(0x0B6A85, 0x22D3EE))
        case .sand:
            return Palette(ground: p(0xFAF6EF, 0x17130F), frame: p(0xF2EBDF, 0x17130F), ink: p(0x2B2118, 0xF3EADF), onInk: p(0xFFFDF8, 0x17130F),
                           body: p(0x5A4A3A, 0xCDBFAE), muted: p(0x6B5946, 0xA89885), hairline: p(0xEBE2D2, 0x2A231C),
                           chip: p(0xEDE3D3, 0x342C23), card: p(0xFFFDF8, 0x221D17), accent: p(0xA83A0B, 0xFB923C))
        case .forest:
            return Palette(ground: p(0xF3F7F2, 0x0B130E), frame: p(0xE7EFE5, 0x0B130E), ink: p(0x14231A, 0xE4EEE6), onInk: p(0xFFFFFF, 0x0B130E),
                           body: p(0x3B5243, 0xB5C7BA), muted: p(0x52675A, 0x85988A), hairline: p(0xDCE6D9, 0x18251D),
                           chip: p(0xE0EADC, 0x1D2C22), card: p(0xFFFFFF, 0x132019), accent: p(0x416B0C, 0xA3E635))
        }
    }
}

/// The text size: iOS's own (Settings › Display & Brightness › Text Size, or Accessibility) times Inbox's
/// Settings › Text size. Observed, so views redraw at once when either changes.
@Observable @MainActor
final class TextSize {
    static let shared = TextSize()
    var category = UIApplication.shared.preferredContentSizeCategory
    var scale: Double = UserDefaults.standard.object(forKey: "textScale") as? Double ?? 1 {
        didSet { UserDefaults.standard.set(scale, forKey: "textScale") }
    }
    private init() {
        NotificationCenter.default.addObserver(forName: UIContentSizeCategory.didChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { TextSize.shared.category = UIApplication.shared.preferredContentSizeCategory }
        }
    }

    /// `size` at the default text size, grown with the reader's. Capped at 1.6×: past that the rows and bars
    /// built around these sizes break, and iOS's own text (lists, menus) keeps growing anyway.
    func points(_ size: CGFloat) -> CGFloat {
        let grown = UIFontMetrics.default.scaledValue(for: size, compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
        return min(grown, size * 1.6) * CGFloat(scale)
    }
}

extension Font {
    /// The system font at a size that follows the reader's text size (TextSize).
    @MainActor static func ui(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        .system(size: TextSize.shared.points(size), weight: weight, design: design)
    }
}

/// The chosen theme; views that read a colour (through Ink) redraw when it changes.
@Observable @MainActor
final class ThemeStore {
    static let shared = ThemeStore()
    var theme: AppTheme = AppTheme(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .graphite {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: "theme") }
    }
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(UIColor { traits in
            let v = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
        })
    }
}

/// A sender's initials on a round tile, or their photo from Contacts or their company's icon when those are on;
/// the account's mark on its corner when there are several.
struct Avatar: View {
    let initials: String
    /// The sender's address: their photo in Contacts, or their company's icon.
    var email: String? = nil
    var mark: String?
    /// The account's colour for its letter.
    var markColor: Color? = nil
    /// Choosing: the corner shows a tick box instead of the letter (nil: not choosing).
    var ticked: Bool? = nil
    var size: CGFloat = 40
    @AppStorage("photosFromContacts") private var fromContacts = false
    @AppStorage("websiteIcons") private var websiteIcons = false

    var body: some View {
        Text(initials)
            .font(.system(size: size * 0.35, weight: .semibold))
            .foregroundStyle(Ink.body)
            .frame(width: size, height: size)
            .background(Ink.chip, in: Circle())
            .overlay {
                if websiteIcons, let site = email.flatMap(SenderSite.of), let icon = SiteIcons.shared.images[site] {
                    // 8 % larger: a round logo's own rim (refurbed's) would peek out at the circle's four edges.
                    Image(uiImage: icon).resizable().scaledToFill().scaleEffect(1.08).frame(width: size, height: size)
                        .background(Color.white).clipShape(Circle())
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.08)))
                }
            }
            .overlay {
                // A photo you have of them in Contacts comes first; it never leaves the iPhone.
                if fromContacts, let email, let photo = ContactPhotos.shared.images[email.lowercased()] {
                    Image(uiImage: photo).resizable().scaledToFill().frame(width: size, height: size).clipShape(Circle())
                }
            }
            .onAppear { load() }
            .onChange(of: websiteIcons) { load() }
            .onChange(of: fromContacts) { load() }
            .overlay(alignment: .bottomTrailing) {
                if let ticked {
                    Image(systemName: "checkmark").font(.ui(size: 11, weight: .heavy))
                        .foregroundStyle(.white).opacity(ticked ? 1 : 0)
                        .frame(width: 20, height: 20)
                        .background(ticked ? Ink.accent : Ink.ground, in: Circle())
                        .overlay(Circle().strokeBorder(ticked ? Ink.ground : Ink.muted, lineWidth: 1.5))
                        .offset(x: 3, y: 3)
                        .animation(.snappy(duration: 0.18), value: ticked)
                } else if let mark {
                    Text(mark)
                        .font(.ui(size: 9, weight: .bold))
                        .foregroundStyle(markColor == nil ? Ink.muted : .white)
                        .frame(width: 17, height: 17)
                        .background(markColor ?? Ink.chip, in: Circle())
                        .overlay(Circle().stroke(Ink.ground, lineWidth: 2))
                        .offset(x: 3, y: 3)
                }
            }
            .accessibilityHidden(true)
    }

    private func load() {
        if websiteIcons, let site = email.flatMap(SenderSite.of) { SiteIcons.shared.load(site) }
        if fromContacts, let email { ContactPhotos.shared.load(email) }
    }
}

/// Photos of the people who write, from Contacts on this iPhone (Settings › Sender pictures):
/// looked up once per address, kept in memory, never sent anywhere.
@MainActor @Observable
final class ContactPhotos {
    static let shared = ContactPhotos()
    private(set) var images: [String: UIImage] = [:]
    @ObservationIgnored private var asked: Set<String> = []

    func load(_ email: String) {
        let key = email.lowercased()
        guard CNContactStore.authorizationStatus(for: .contacts) == .authorized, asked.insert(key).inserted else { return }
        Task.detached(priority: .utility) {
            let keys = [CNContactThumbnailImageDataKey as CNKeyDescriptor]
            let found = try? CNContactStore().unifiedContacts(matching: CNContact.predicateForContacts(matchingEmailAddress: key), keysToFetch: keys)
            guard let data = found?.lazy.compactMap(\.thumbnailImageData).first, let image = UIImage(data: data) else { return }
            await MainActor.run { ContactPhotos.shared.images[key] = image }
        }
    }

    /// Asks for Contacts the first time the switch goes on; off again if the answer is no.
    static func allow() async -> Bool {
        if CNContactStore.authorizationStatus(for: .contacts) == .authorized { return true }
        return (try? await CNContactStore().requestAccess(for: .contacts)) ?? false
    }

    /// Settings changed: look again.
    func reset() { images = [:]; asked = [] }
}

/// Companies' own icons (SiteIcon), fetched once per site and kept in Caches; the view redraws when one comes.
@MainActor @Observable
final class SiteIcons {
    static let shared = SiteIcons()
    private(set) var images: [String: UIImage] = [:]
    @ObservationIgnored private var asked: Set<String> = []
    static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Icons", isDirectory: true)

    func load(_ site: String) {
        guard asked.insert(site).inserted else { return }
        Task {
            if let data = await SiteIcon.fetch(site, folder: Self.folder), let image = UIImage(data: data) { images[site] = image }
        }
    }
}

/// The black capsule: the one main action on a screen.
struct PrimaryButton: View {
    let title: String
    var height: CGFloat = 50
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.ui(size: 17, weight: .semibold))
                .foregroundStyle(Ink.onInk)
                .frame(maxWidth: .infinity).frame(height: height)
                .background(Ink.ink, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
