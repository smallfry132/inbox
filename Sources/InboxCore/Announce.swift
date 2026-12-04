import Foundation
import CoreGraphics

/// Which mail is news: arrived since the last look, not read, and recent.
/// A first sync (nothing known yet) announces nothing, so adding an account
/// doesn't ring for 500 old mails.
public enum Announce {
    public static func news(known: Set<String>, now list: [MessageSummary], at time: Date = Date(),
                            within window: TimeInterval = 15 * 60) -> [MessageSummary] {
        guard !known.isEmpty else { return [] }
        return list.filter { !known.contains($0.id) && !$0.seen && time.timeIntervalSince($0.date) < window }
    }
}

/// Where the island goes on a screen, in screen coordinates (origin bottom-left).
public struct IslandGeometry: Equatable, Sendable {
    /// The camera housing, or where a drawn one stands on a Mac without.
    public var notch: CGRect
    public var hasNotch: Bool

    /// - Parameters: the screen's frame, its top safe-area inset, and the
    ///   widths of the menu bar's two halves beside the notch
    ///   (NSScreen.auxiliaryTopLeftArea / auxiliaryTopRightArea).
    public init(screen: CGRect, safeTop: CGFloat, leftArea: CGFloat?, rightArea: CGFloat?) {
        if safeTop > 0, let left = leftArea, let right = rightArea, screen.width - left - right > 40 {
            hasNotch = true
            notch = CGRect(x: screen.minX + left, y: screen.maxY - safeTop, width: screen.width - left - right, height: safeTop)
        } else {
            // No notch: a pill of the usual size in the middle of the menu bar.
            hasNotch = false
            let width: CGFloat = 190, height: CGFloat = 32
            notch = CGRect(x: screen.midX - width / 2, y: screen.maxY - height, width: width, height: height)
        }
    }

    /// Folded: the notch and 75 points either side, as tall as the notch:
    /// the account's mark in the left ear, the code in the right one,
    /// clear of the camera between them.
    public static let ear: CGFloat = 75
    public var folded: CGRect { notch.insetBy(dx: -Self.ear, dy: 0) }

    /// Open: 340 points wide (at least the folded width), hanging `height` below the notch.
    public func open(height: CGFloat) -> CGRect {
        let width = max(340, folded.width)
        return CGRect(x: notch.midX - width / 2, y: notch.minY - height, width: width, height: notch.height + height)
    }
}
