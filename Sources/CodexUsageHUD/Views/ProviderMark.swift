import SwiftUI

/// Single-colour artwork in a 24-point square. The inner terminal strokes
/// are cut out of the silhouette, so the same mark works over the live field.
struct ProviderMark: Shape {
    let provider: UsageProvider

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        let transform = CGAffineTransform(
            translationX: rect.midX - 12 * scale,
            y: rect.midY - 12 * scale).scaledBy(x: scale, y: scale)
        return Self.codex.applying(transform)
    }

    private static let codex: Path = {
        var silhouette = Path()
        silhouette.move(to: CGPoint(x: 4.55, y: 4.12))
        silhouette.addCurve(to: CGPoint(x: 14.55, y: 1.92),
                            control1: CGPoint(x: 6.04, y: -0.20), control2: CGPoint(x: 11.45, y: -1.17))
        silhouette.addCurve(to: CGPoint(x: 22.33, y: 9.64),
                            control1: CGPoint(x: 19.28, y: 0.76), control2: CGPoint(x: 23.51, y: 4.93))
        silhouette.addCurve(to: CGPoint(x: 19.59, y: 19.91),
                            control1: CGPoint(x: 25.31, y: 13.02), control2: CGPoint(x: 24.06, y: 18.34))
        silhouette.addCurve(to: CGPoint(x: 9.65, y: 22.1),
                            control1: CGPoint(x: 17.98, y: 24.17), control2: CGPoint(x: 12.61, y: 25.2))
        silhouette.addCurve(to: CGPoint(x: 1.72, y: 14.33),
                            control1: CGPoint(x: 4.68, y: 23.35), control2: CGPoint(x: 0.53, y: 18.90))
        silhouette.addCurve(to: CGPoint(x: 4.55, y: 4.12),
                            control1: CGPoint(x: -1.35, y: 10.94), control2: CGPoint(x: -0.04, y: 5.75))
        silhouette.closeSubpath()

        var terminal = Path()
        terminal.move(to: CGPoint(x: 7.0, y: 8.32))
        terminal.addLine(to: CGPoint(x: 9.65, y: 12.05))
        terminal.addLine(to: CGPoint(x: 7.0, y: 15.78))
        terminal.move(to: CGPoint(x: 12.68, y: 15.78))
        terminal.addLine(to: CGPoint(x: 17.22, y: 15.78))
        silhouette.addPath(terminal.strokedPath(StrokeStyle(lineWidth: 2.28, lineCap: .round, lineJoin: .round)))
        return silhouette
    }()
}
