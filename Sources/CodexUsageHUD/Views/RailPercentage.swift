import SwiftUI

enum RailAppearance {
    static let size: CGFloat = 10
    static let font = Font.system(size: size, weight: .medium, design: .rounded)

    static func ink(light: Bool) -> Color {
        light ? Color(red: 0.105, green: 0.115, blue: 0.135)
              : Color(red: 0.925, green: 0.93, blue: 0.945)
    }

    // Opaque sRGB tones keep labels and timestamps distinct on both panel fills.
    static func labelInk(light: Bool) -> Color {
        light ? Color(red: 0.255, green: 0.27, blue: 0.31)
              : Color(red: 0.722, green: 0.736, blue: 0.76)
    }

    static func timestampInk(light: Bool) -> Color {
        light ? Color(red: 0.408, green: 0.425, blue: 0.465)
              : Color(red: 0.516, green: 0.53, blue: 0.57)
    }

    static func track(light: Bool) -> Color {
        light ? Color(red: 0.875, green: 0.885, blue: 0.90)
              : Color(red: 0.225, green: 0.23, blue: 0.245)
    }
}

struct RailPercentage: View {
    let remaining: Double?

    var body: some View {
        Text(remaining.map { "\(UsagePercentFormatter.string($0))%" } ?? "—")
            .font(RailAppearance.font.bold().monospacedDigit())
            .lineLimit(1)
            .fixedSize()
    }
}

struct QuotaRing: View {
    let remaining: Double?
    let size: CGFloat
    let light: Bool
    let animates: Bool
    var stale = false

    var body: some View {
        let thickness = ActivityRing.lineWidth(for: size)
        let fill = QuotaFill(remaining: remaining, light: light)
        ZStack {
            if stale {
                DottedQuotaRing()
                    .fill(RailAppearance.ink(light: light).opacity(0.57))
            } else {
                Circle().strokeBorder(RailAppearance.track(light: light), lineWidth: thickness)
                Circle().inset(by: thickness / 2)
                    .trim(from: 0, to: fill.fraction)
                    .stroke(AngularGradient(stops: fill.ringStops, center: .center),
                            style: StrokeStyle(lineWidth: thickness, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .opacity(fill.fraction > 0 ? 1 : 0)
            }
        }
        .padding(0.25)
        .animation(animates ? .easeOut(duration: 0.26) : nil, value: fill.fraction)
    }
}

/// A closed loop of discrete circles has no seam or long dash at twelve o'clock.
struct DottedQuotaRing: Shape {
    static let count = 18
    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) / 2
        let dot = radius * 0.079
        var path = Path()
        for index in 0..<Self.count {
            let angle = CGFloat(index) * 2 * .pi / CGFloat(Self.count)
            let x = rect.midX + sin(angle) * (radius - dot - 0.35)
            let y = rect.midY - cos(angle) * (radius - dot - 0.35)
            path.addEllipse(in: CGRect(x: x - dot, y: y - dot, width: dot * 2, height: dot * 2))
        }
        return path
    }
}
