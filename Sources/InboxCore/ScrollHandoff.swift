import Foundation

/// A long mail scrolls inside a view as tall as the reader, the reader around it: this decides
/// who moves for one step of the wheel, so the two read as a single page.
/// Down: the reader until the mail fills it, then the mail to its end, then the reader again.
/// Up: the same in reverse.
public enum ScrollHandoff {
    /// - Parameters:
    ///   - deltaY: the wheel step; negative goes towards the end.
    ///   - topBelow: how far the mail's top is below the reader's top (≤ 0 once it reached it).
    ///   - bottomAbove: how far the mail's bottom is above the reader's bottom (≤ 0 while it fills it).
    ///   - innerY: how far the mail is scrolled inside; `innerMax` how far it can be.
    public static func mailTakes(deltaY: Double, topBelow: Double, bottomAbove: Double, innerY: Double, innerMax: Double) -> Bool {
        guard innerMax > 0.5, deltaY != 0 else { return false }
        let fills = topBelow <= 0.5 && bottomAbove <= 0.5
        return deltaY < 0 ? fills && innerY < innerMax - 0.5 : fills && innerY > 0.5
    }
}
