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


/// The app's motion in one place: springs with little bounce, and what they become with Reduce Motion
/// (a short fade: nothing slides, bounces or scales across the screen, but a change is still seen).
@MainActor
enum Motion {
    /// Navigation-scale changes: another account, place, week or mail.
    static let nav = Animation.spring(duration: 0.4, bounce: 0.08)
    /// Small controls: a label, a pill, a row of buttons.
    static let quick = Animation.spring(duration: 0.28, bounce: 0.05)
    /// After fingers let go of a pinch or a pull: slower and softer than a tap's change.
    static let settle = Animation.spring(duration: 0.55, bounce: 0.06)
    /// Reduce Motion's stand-in for all of them.
    static let fade = Animation.easeInOut(duration: 0.2)

    static var reduced: Bool { UIAccessibility.isReduceMotionEnabled }
    /// `animation`, or the fade with Reduce Motion.
    static func or(_ animation: Animation) -> Animation { reduced ? fade : animation }
    /// In from `edge` (the old one out the other side), or a cross-fade with Reduce Motion.
    static func push(from edge: Edge) -> AnyTransition { reduced ? .opacity : .push(from: edge) }

    // Settings › Animation (to try out): variants to pick from on the device; the losers go once one is chosen.
    static var switchStyle: Int { UserDefaults.standard.integer(forKey: "labSwitch") }
    static var pinchStyle: Int { UserDefaults.standard.integer(forKey: "labPinch") }

    /// Another account's inbox coming in (`step` +1: from the trailing side).
    static var switching: Animation {
        switch switchStyle {
        case 1: .spring(duration: 0.5, bounce: 0.12)
        case 2: .spring(duration: 0.6, bounce: 0.1)
        case 3: .spring(duration: 0.45, bounce: 0.18)
        default: nav
        }
    }
    static func switchTransition(step: Int) -> AnyTransition {
        let d: CGFloat = step > 0 ? 1 : -1
        func fx(_ x: CGFloat, scale: CGFloat = 1, opacity: Double = 1, angle: Double = 0, anchor: UnitPoint = .center) -> SwitchFX {
            SwitchFX(x: x, scale: scale, opacity: opacity, angle: angle, anchor: anchor)
        }
        func pair(_ coming: SwitchFX, _ going: SwitchFX) -> AnyTransition {
            .asymmetric(insertion: .modifier(active: coming, identity: fx(0)), removal: .modifier(active: going, identity: fx(0)))
        }
        if reduced { return .opacity }
        switch switchStyle {
        // Depth: the old inbox sinks back and dims, the new one slides over it.
        case 1: return pair(fx(d), fx(-d * 0.3, scale: 0.88, opacity: 0))
        // Cube: the two inboxes as faces of a box turning.
        case 2: return pair(fx(d, angle: d * 80, anchor: d > 0 ? .leading : .trailing), fx(-d, angle: -d * 80, anchor: d > 0 ? .trailing : .leading))
        // Zoom: the old one grows past you and fades, the new one comes up from behind.
        case 3: return pair(fx(d * 0.12, scale: 0.86, opacity: 0), fx(-d * 0.12, scale: 1.12, opacity: 0))
        default: return pair(fx(d), fx(-d))
        }
    }

    /// The calendar's pinch: how far the fingers go for a whole step (out, in), and the spring after letting go.
    static var pinchOpen: Double { [0.16, 0.3, 0.45][min(2, pinchStyle)] }
    static var pinchClose: Double { [0.12, 0.22, 0.32][min(2, pinchStyle)] }
    static var pinchSettle: Animation {
        [settle, .spring(duration: 0.7, bounce: 0.12), .spring(duration: 0.9, bounce: 0.22)][min(2, pinchStyle)]
    }
}

struct SwitchFX: ViewModifier {
    var x: CGFloat, scale: CGFloat, opacity: Double, angle: Double, anchor: UnitPoint
    func body(content: Content) -> some View {
        content
            .scaleEffect(scale)
            .rotation3DEffect(.degrees(angle), axis: (0, 1, 0), anchor: anchor, perspective: 0.4)
            .visualEffect { [x] c, g in c.offset(x: x * g.size.width) }
            .opacity(opacity)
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
        // Grows a little with the text size (the initials more), so large text doesn't sit in a small circle.
        let size = min(TextSize.shared.points(size), size * 1.3)
        Text(initials)
            .font(.ui(size: self.size * 0.35, weight: .semibold))
            .lineLimit(1).minimumScaleFactor(0.6)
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
                        // Smaller on the denser list's smaller pictures (Settings › Mail list).
                        .frame(width: min(17, self.size * 0.5), height: min(17, self.size * 0.5))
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
