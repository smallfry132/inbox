import Foundation

/// The colour themes, each in light and dark: Graphite is Inbox's own greyscale with green.
public enum AppTheme: String, CaseIterable, Identifiable, Sendable {
    case graphite, midnight, sand, forest
    public var id: String { rawValue }

    public struct Pair: Sendable {
        public let light: UInt32, dark: UInt32
        public init(light: UInt32, dark: UInt32) { self.light = light; self.dark = dark }
    }
    public struct Palette: Sendable {
        public let ground, frame, ink, onInk, body, muted, hairline, chip, card, accent: Pair
    }

    /// English; the views translate it.
    public var name: String {
        switch self {
        case .graphite: "Graphite"
        case .midnight: "Midnight"
        case .sand: "Sand"
        case .forest: "Forest"
        }
    }

    public var palette: Palette {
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
