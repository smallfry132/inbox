import Foundation

/// A long mail scrolls inside a view as tall as the reader, the reader around it: this decides
/// who moves for one step of the wheel, so the two read as a single page.
/// Down: the reader until the mail's top reaches the reader's top, then the mail to its end, then
/// the reader again. Up: the reader until the mail's top is back at the top, then the mail to its
/// start, then the reader. Only the mail's top counts: the mail view is a little shorter than the
/// reader, so it never fills it edge to edge (waiting for that left long mails cut off).
public enum ScrollHandoff {
    /// - Parameters:
    ///   - deltaY: the wheel step; negative goes towards the end.
    ///   - topBelow: how far the mail's top is below the reader's top (negative once scrolled past it).
    ///   - innerY: how far the mail is scrolled inside; `innerMax` how far it can be.
    public static func mailTakes(deltaY: Double, topBelow: Double, innerY: Double, innerMax: Double) -> Bool {
        guard innerMax > 0.5, deltaY != 0 else { return false }
        if deltaY < 0 { return topBelow <= 0.5 && innerY < innerMax - 0.5 }
        return topBelow >= -0.5 && innerY > 0.5
    }
}
