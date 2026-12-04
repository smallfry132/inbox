import SwiftUI
import AppKit

/// Inbox's mark, after Search's: Search's pill, its 608 × 276 canvas and
/// its place on the plate, with an i cut out where Search has its S.
/// One drawing for the bundled icon (built by `Inbox --render-icon`) and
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

    /// The i's dot in colour: the green of a found code.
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

    /// `Inbox --render-icon <folder>`: the .iconset build.sh turns into Inbox.icns.
    @MainActor static func renderIconset(to folder: String) {
        let dir = URL(fileURLWithPath: folder)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for base in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let px = CGFloat(base * scale)
                guard let tiff = AppIcon.paper.image(size: px)?.tiffRepresentation,
                      let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { continue }
                let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
                try? png.write(to: dir.appendingPathComponent(name))
            }
        }
    }
}

/// The macOS icon grid: an 824-point plate on a 1024 canvas, Apple's
/// 22.37 % corners, the mark 75.4 % of the plate wide.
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
            Mark(icon: icon).frame(width: plate * 0.754, height: plate * 0.754 * 276 / 608)
        }
        .frame(width: size, height: size)
    }

    struct Mark: View {
        let icon: AppIcon
        var body: some View {
            Canvas { ctx, s in
                let k = s.width / 608
                func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x * k, y: y * k, width: w * k, height: h * k) }
                var path = Path(roundedRect: r(0, 0, 607.104, 275.321), cornerRadius: 137.66 * k, style: .circular)
                let dot = Path(ellipseIn: r(117, 53, 42, 42))
                let stem = Path(roundedRect: r(123, 110, 30, 112), cornerRadius: 15 * k, style: .circular)
                path.addPath(dot)
                path.addPath(stem)
                if icon == .outline {
                    ctx.stroke(path, with: .color(icon.mark), lineWidth: 14 * k)
                } else {
                    ctx.fill(path, with: .color(icon.mark), style: FillStyle(eoFill: true))
                }
                if let colour = icon.dot { ctx.fill(dot, with: .color(colour)) }
            }
        }
    }
}
