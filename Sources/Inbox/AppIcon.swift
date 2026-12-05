import SwiftUI
import AppKit

/// Inbox's mark: an envelope with its flap cut in, drawn in Search's way
/// (one ink shape on a white plate, Apple's corners).
/// The bundled icon is Icon/Inbox.icon (Icon Composer); this drawing makes
/// the choices in Settings › Look.
enum AppIcon: String, CaseIterable, Identifiable {
    case paper, ink, graphite, signal, night, frame, outline, canary, searchPair
    var id: String { rawValue }

    var name: String {
        switch self {
        case .paper: "Paper"; case .ink: "Ink"; case .graphite: "Graphite"; case .signal: "Signal"; case .night: "Night"
        case .frame: "Frame"; case .outline: "Outline"; case .canary: "Canary"; case .searchPair: "Search pair"
        }
    }

    private static func hex(_ v: UInt32) -> Color {
        Color(red: Double(v >> 16 & 0xFF) / 255, green: Double(v >> 8 & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    var plate: Color {
        switch self {
        case .paper, .signal, .outline: Self.hex(0xFFFFFF)
        case .ink, .searchPair: Self.hex(0x171717)
        case .graphite: Self.hex(0x3A3A3A)
        case .night: Self.hex(0x000000)
        case .frame: Self.hex(0xF3F3F3)
        case .canary: Self.hex(0xFFCC33)
        }
    }

    var mark: Color {
        switch self {
        case .paper, .signal, .outline, .canary: Self.hex(0x171717)
        case .ink: Self.hex(0xFFFFFF)
        case .graphite, .night: Self.hex(0xEDEDED)
        case .frame: Self.hex(0x6B6B6B)
        case .searchPair: Self.hex(0xFFCC33)
        }
    }

    /// The flap in colour: the green of a found code.
    var dot: Color? {
        switch self {
        case .signal: Self.hex(0x14803D)
        case .night: Self.hex(0x4ADE80)
        default: nil
        }
    }

    /// Chosen in Settings; Paper is the one in the bundle.
    static var chosen: AppIcon { AppIcon(rawValue: UserDefaults.standard.string(forKey: "appIcon") ?? "") ?? .paper }

    /// The Dock icon while Inbox runs. macOS shows the bundled one when it's
    /// closed: changing the app's own file would break its signature.
    @MainActor static func apply(_ icon: AppIcon) {
        NSApp.applicationIconImage = icon == .paper ? nil : icon.image(size: 1024)
    }

    @MainActor func image(size: CGFloat) -> NSImage? {
        let renderer = ImageRenderer(content: AppIconView(icon: self, size: size))
        renderer.scale = 1
        return renderer.nsImage
    }

}

/// The macOS icon grid: an 824-point plate on a 1024 canvas, Apple's
/// 22.37 % corners, the envelope 61 % of the plate wide.
struct AppIconView: View {
    let icon: AppIcon
    let size: CGFloat
    /// The picker shows the plate alone; the Dock icon has the grid's margin and shadow.
    var margin = true

    var body: some View {
        let plate = margin ? size * 824 / 1024 : size
        ZStack {
            RoundedRectangle(cornerRadius: plate * 0.2237, style: .continuous)
                .fill(icon.plate)
                .overlay(RoundedRectangle(cornerRadius: plate * 0.2237, style: .continuous).strokeBorder(Color.black.opacity(0.06), lineWidth: max(1, plate / 400)))
                .shadow(color: .black.opacity(margin ? 0.22 : 0), radius: size * 0.012, y: size * 0.01)
                .frame(width: plate, height: plate)
            Envelope(icon: icon).frame(width: plate * 0.607, height: plate * 0.607 * 360 / 520)
        }
        .frame(width: size, height: size)
    }

    /// The same drawing as Icon/Inbox.icon/Assets/envelope.svg: a 520 × 360
    /// envelope, its flap cut as a band.
    struct Envelope: View {
        let icon: AppIcon
        var body: some View {
            Canvas { ctx, s in
                let k = s.width / 520
                let body = Path(roundedRect: CGRect(x: 0, y: 0, width: 520 * k, height: 360 * k), cornerRadius: 88 * k, style: .continuous)
                var flap = Path()
                flap.addLines([CGPoint(x: 78 * k, y: 76 * k), CGPoint(x: 260 * k, y: 210 * k), CGPoint(x: 442 * k, y: 76 * k)])
                let band = flap.strokedPath(StrokeStyle(lineWidth: 34 * k, lineCap: .round, lineJoin: .round))
                ctx.drawLayer { c in
                    if icon == .outline {
                        c.stroke(body, with: .color(icon.mark), lineWidth: 24 * k)
                        c.stroke(flap, with: .color(icon.mark), style: StrokeStyle(lineWidth: 24 * k, lineCap: .round, lineJoin: .round))
                    } else {
                        c.fill(body, with: .color(icon.mark))
                        c.blendMode = .destinationOut
                        c.fill(band, with: .color(.black))
                    }
                }
                // Signal and Night: the flap in the green of a found code.
                if let dot = icon.dot { ctx.fill(band, with: .color(dot)) }
            }
        }
    }
}
