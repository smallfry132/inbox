// Writes the logo: swift Icon/envelope.swift > Icon/Inbox.icon/Assets/envelope.svg
import CoreGraphics
import Foundation

// The envelope in its own 520 × 360 box: body, and the flap band to cut.
let body = CGPath(roundedRect: CGRect(x: 0, y: 0, width: 520, height: 360), cornerWidth: 88, cornerHeight: 88, transform: nil)
let flap = CGMutablePath()
flap.addLines(between: [CGPoint(x: 78, y: 76), CGPoint(x: 260, y: 210), CGPoint(x: 442, y: 76)])
let band = flap.copy(strokingWithWidth: 34, lineCap: .round, lineJoin: .round, miterLimit: 10)

func svg(_ p: CGPath) -> String {
    var out = ""
    func f(_ v: CGFloat) -> String { String(format: "%.2f", v) }
    p.applyWithBlock { e in
        let pts = e.pointee.points
        switch e.pointee.type {
        case .moveToPoint: out += "M\(f(pts[0].x)) \(f(pts[0].y))"
        case .addLineToPoint: out += "L\(f(pts[0].x)) \(f(pts[0].y))"
        case .addQuadCurveToPoint: out += "Q\(f(pts[0].x)) \(f(pts[0].y)) \(f(pts[1].x)) \(f(pts[1].y))"
        case .addCurveToPoint: out += "C\(f(pts[0].x)) \(f(pts[0].y)) \(f(pts[1].x)) \(f(pts[1].y)) \(f(pts[2].x)) \(f(pts[2].y))"
        case .closeSubpath: out += "Z"
        @unknown default: break
        }
    }
    return out
}
print("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"520\" height=\"360\" viewBox=\"0 0 520 360\"><path fill=\"#171717\" d=\"\(svg(body.subtracting(band)))\"/></svg>")
