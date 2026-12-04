import SwiftUI
import AppKit

// The traffic lights placed by hand, adapted from Search's Lights.swift (MIT,
// © 2026 Office Commun). In a row centred in the 52 pt strip, beside the
// column's doors; with the column folded to icons, one above the other down
// the strip. AppKit lays its title bar out again whenever it sees fit (resize,
// key, full screen), so each time it does, the buttons are put back.
@MainActor
final class Lights: NSObject {
    /// The close button's centre from the top-left, in a row.
    static let rowCentre = CGPoint(x: 26, y: Metrics.strip / 2)
    /// The close button's centre from the top, stacked.
    static let stackTop: CGFloat = 22
    /// How tall the title bar is with the three stacked: the strip's
    /// content starts below this.
    static var stackedHeight: CGFloat { stackTop + 2 * 20 + 22 }

    private weak var window: NSWindow?
    var vertical = false { didSet { if vertical != oldValue { place() } } }
    /// Where the stack's centre goes across, for the strip's width.
    var stackX: CGFloat = 38
    private let spacing: CGFloat
    private var placing = false

    init(_ window: NSWindow) {
        self.window = window
        let row = [NSWindow.ButtonType.closeButton, .miniaturizeButton].compactMap { window.standardWindowButton($0) }
        let measured = row.count == 2 ? row[1].frame.minX - row[0].frame.minX : 0
        spacing = (16...32).contains(measured) ? measured : 20
        super.init()
        let centre = NotificationCenter.default
        for name in [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification,
                     NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                     NSWindow.didExitFullScreenNotification] {
            centre.addObserver(self, selector: #selector(place), name: name, object: window)
        }
        if let bar = buttons.first?.superview, let container = bar.superview {
            for view in [container, bar] + buttons {
                view.postsFrameChangedNotifications = true
                centre.addObserver(self, selector: #selector(place), name: NSView.frameDidChangeNotification, object: view)
            }
        }
        place()
    }

    private var buttons: [NSButton] {
        [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window?.standardWindowButton($0) }
    }

    @objc func place() {
        // Moving them posts frame changes, which call back here.
        guard !placing, let window, !window.styleMask.contains(.fullScreen) else { return }
        let buttons = self.buttons
        guard buttons.count == 3, let bar = buttons[0].superview, let container = bar.superview else { return }
        placing = true
        defer { placing = false }

        // A title bar tall enough for where the buttons go, so they stay clickable.
        let height = vertical ? Self.stackedHeight : Metrics.strip
        var frame = container.frame
        if frame.height != height || frame.maxY != window.frame.height {
            frame.size.height = height
            frame.origin.y = window.frame.height - height
            container.frame = frame
        }
        for (i, button) in buttons.enumerated() {
            let size = button.frame.size
            let origin = vertical
                ? NSPoint(x: stackX - size.width / 2,
                          y: bar.bounds.height - (Self.stackTop + CGFloat(i) * spacing) - size.height / 2)
                : NSPoint(x: Self.rowCentre.x - size.width / 2 + CGFloat(i) * spacing,
                          y: bar.bounds.height - Self.rowCentre.y - size.height / 2)
            if button.frame.origin != origin { button.setFrameOrigin(origin) }
        }
    }
}

/// Finds the SwiftUI window and keeps its lights, row or stacked.
struct LightsAnchor: NSViewRepresentable {
    var vertical: Bool
    var stackX: CGFloat

    final class Anchor: NSView {
        var lights: Lights?
        var vertical = false
        var stackX: CGFloat = 38

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, lights == nil else { return }
            let lights = Lights(window)
            lights.stackX = stackX
            lights.vertical = vertical
            lights.place()
            self.lights = lights
        }
    }

    func makeNSView(context: Context) -> Anchor {
        let view = Anchor()
        view.vertical = vertical
        view.stackX = stackX
        return view
    }

    func updateNSView(_ view: Anchor, context: Context) {
        view.vertical = vertical
        view.stackX = stackX
        view.lights?.stackX = stackX
        view.lights?.vertical = vertical
    }
}
