import SwiftUI
import AppKit

// Tokens lifted from Search's Design.swift (MIT, © 2026 Office Commun; see
// THIRD_PARTY_NOTICES.md). Every colour is a light/dark pair resolved against
// the window's appearance. One change: muted text is 0.42 instead of 0.55,
// so secondary text passes WCAG AA on white.
enum Palette {
    static let ground = pair(1.0, 0.11)
    static let ink = pair(0.09, 0.93)
    // With Increase Contrast on: quiet text darker, lines and fills you can see.
    static let muted = pair(0.42, 0.58, contrast: (0.28, 0.78))
    static let faint = pair(0.83, 0.32, contrast: (0.60, 0.50))
    static let hairline = pair(0.91, 0.20, contrast: (0.55, 0.55))
    static let wash = pair(0.937, 0.175, contrast: (0.86, 0.26))
    static let hover = pair(0.965, 0.15)
    static let frame = pair(0.955, 0.075)
    static let tile = pair(0.965, 0.14)
    static let safe = tint(light: (0.05, 0.44, 0.20), dark: (0.29, 0.87, 0.50))
    static let unsafe = tint(light: (0.71, 0.33, 0.04), dark: (0.98, 0.75, 0.14))

    private static func pair(_ light: CGFloat, _ dark: CGFloat, contrast: (CGFloat, CGFloat)? = nil) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            if let contrast, NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
                return NSColor(white: isDark ? contrast.1 : contrast.0, alpha: 1)
            }
            return NSColor(white: isDark ? dark : light, alpha: 1)
        })
    }

    private static func tint(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let c = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
}

enum Metrics {
    static let strip: CGFloat = 52
    static let side: CGFloat = 232
    /// Search's least and most for the column; narrower folds to icons.
    static let sideMin: Double = 176
    static let sideMax: Double = 440
    /// The icon strip, Search's iconColumn: the lights stacked fit in 52.
    static let iconColumn: Double = 52
    /// The band the three lights take stacked at its top (Search's iconLights).
    static let iconLights: CGFloat = 80
    static let cardGap: CGFloat = 8
    static let cardRadius: CGFloat = 10
    static let rowRadius: CGFloat = 9
    static let door: CGFloat = 26
    static let pin: CGFloat = 32  // Search's tab squares
}

enum Motion {
    /// Search's quick: hover, small state changes. Nil under Reduce Motion.
    static func quick(_ reduce: Bool) -> Animation? { reduce ? nil : .easeOut(duration: 0.14) }
    /// Search's glide: selecting a message.
    static func glide(_ reduce: Bool) -> Animation? { reduce ? nil : .spring(response: 0.34, dampingFraction: 0.82) }
}

/// Search's page card: round corners, hairline edge, a soft shadow.
struct Card: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
        content
            .background(Palette.ground, in: shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(0.08)))
            .shadow(color: .black.opacity(0.07), radius: 6, y: 1)
    }
}

extension View {
    func card() -> some View { modifier(Card()) }
}

/// A 26-point icon button, Search's "door".
struct Door: View {
    let icon: String
    let help: String
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .frame(width: Metrics.door, height: Metrics.door)
                .background(hovering ? Palette.wash : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .foregroundStyle(Palette.muted)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help.ui)
        .accessibilityLabel(help.ui)
        .onHover { hovering = $0 }
    }
}

/// The account's letter mark (i, G, O, Y!, Я) on a small tile.
struct Mark: View {
    let text: String
    var size: CGFloat = 15
    /// Settings › Look › Text size: the tile grows with the text beside it.
    @AppStorage("textScale") private var scale = 1.0

    var body: some View {
        let s = size * scale
        Text(text)
            .font(.system(size: s * 0.55, weight: .semibold))
            .foregroundStyle(Palette.muted)
            .frame(width: s, height: s)
            .background(Palette.wash, in: RoundedRectangle(cornerRadius: s * 0.27, style: .continuous))
    }
}

/// Settings › Look › Text size: every font in Inbox scales with it.
enum TextSize {
    static let choices: [(name: String, scale: Double)] = [
        ("Smaller", 0.9), ("Default", 1), ("Larger", 1.15), ("Even Larger", 1.3), ("Largest", 1.5),
    ]
}

/// The system font at a size from the design, times the chosen text size.
private struct ScaledFont: ViewModifier {
    @AppStorage("textScale") private var scale = 1.0
    let size: CGFloat
    var weight: Font.Weight = .regular
    var design: Font.Design = .default

    func body(content: Content) -> some View {
        content.font(.system(size: size * scale, weight: weight, design: design))
    }
}

extension View {
    /// `.font(.system(size:weight:design:))`, following Settings › Look › Text size.
    func font(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> some View {
        modifier(ScaledFont(size: size, weight: weight, design: design))
    }
}

extension Color {
    /// "#3B82F6" → that colour (sRGB); anything else → grey.
    init(hex: String) {
        let v = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "# ")), radix: 16) ?? 0x888888
        self.init(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    /// As "#RRGGBB", for keeping in settings.
    var hex: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        return String(format: "#%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }
}

extension String {
    /// This text in the Mac's language when Inbox has it (Resources/<lang>.lproj), else as written.
    /// For text handed to a view as a String, which SwiftUI shows verbatim.
    var ui: String { Bundle.main.localizedString(forKey: self, value: nil, table: nil) }
}
