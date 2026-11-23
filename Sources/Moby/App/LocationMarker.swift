import SwiftUI

/// The filled map marker used for locations, the same as the Android app's
/// (Material's "Location On" icon, Apache License 2.0). SF Symbols has only a
/// thin pin, which is hard to recognize at small sizes.
struct LocationMarker: View {
    var body: some View {
        MarkerShape()
            .fill(style: FillStyle(eoFill: true))
            .aspectRatio(14 / 20, contentMode: .fit)
            .frame(height: UIFontMetrics.default.scaledValue(for: 15))
            .accessibilityHidden(true)
    }
}

/// The marker's outline in a 24-point grid: a teardrop from (5, 2) to (19, 22)
/// with a round hole.
private struct MarkerShape: Shape {
    func path(in rect: CGRect) -> Path {
        // Fit the 14 × 20 drawing (x 5–19, y 2–22) into the rect.
        let scale = min(rect.width / 14, rect.height / 20)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + (x - 5) * scale, y: rect.minY + (y - 2) * scale)
        }
        var path = Path()
        // M12 2C8.13 2 5 5.13 5 9c0 5.25 7 13 7 13s7-7.75 7-13c0-3.87-3.13-7-7-7z
        path.move(to: p(12, 2))
        path.addCurve(to: p(5, 9), control1: p(8.13, 2), control2: p(5, 5.13))
        path.addCurve(to: p(12, 22), control1: p(5, 14.25), control2: p(12, 22))
        path.addCurve(to: p(19, 9), control1: p(12, 22), control2: p(19, 14.25))
        path.addCurve(to: p(12, 2), control1: p(19, 5.13), control2: p(15.87, 2))
        path.closeSubpath()
        // The hole: a circle of radius 2.5 at (12, 9).
        path.addEllipse(in: CGRect(origin: p(9.5, 6.5), size: CGSize(width: 5 * scale, height: 5 * scale)))
        return path
    }
}
