import SwiftUI

/// The same sRGB endpoints feed SwiftUI meters and Core Animation layers.
struct IndicatorGradient: Equatable {
    let trail: CGColor
    let head: CGColor

    init(trail: CGColor, head: CGColor) {
        self.trail = trail
        self.head = head
    }

    init(_ start: UInt32, _ end: UInt32) {
        func rgb(_ hex: UInt32) -> CGColor {
            CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
                    green: CGFloat((hex >> 8) & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        self.init(trail: rgb(start), head: rgb(end))
    }

    var linear: LinearGradient {
        LinearGradient(colors: [Color(cgColor: trail), Color(cgColor: head)],
                       startPoint: .leading, endPoint: .trailing)
    }
}

enum UsageTint: Equatable {
    case healthy, caution, low, critical, unknown

    init(remaining: Double?) {
        guard let remaining else { self = .unknown; return }
        switch remaining {
        case ...10: self = .critical
        case ...20: self = .low
        case ...50: self = .caution
        default: self = .healthy
        }
    }

    func gradient(light: Bool) -> IndicatorGradient {
        switch (self, light) {
        case (.healthy, false):  IndicatorGradient(0x5CFF50, 0x00E3E8)
        case (.healthy, true):   IndicatorGradient(0x00A834, 0x0096C3)
        case (.caution, false):  IndicatorGradient(0xFF7300, 0xFFF316)
        case (.caution, true):   IndicatorGradient(0xF24A00, 0xB48C00)
        case (.low, false):      IndicatorGradient(0xFF3428, 0xFF9F00)
        case (.low, true):       IndicatorGradient(0xE31C0A, 0xF16500)
        case (.critical, false): IndicatorGradient(0xFF2379, 0xFF3221)
        case (.critical, true):  IndicatorGradient(0xD60062, 0xEF2618)
        case (.unknown, _):      IndicatorGradient(0x888888, 0x888888)
        }
    }
}

/// The fill and color range are identical in a quota row and its ring.
struct QuotaFill {
    let fraction: CGFloat
    let colors: IndicatorGradient

    init(remaining: Double?, light: Bool) {
        fraction = min(1, max(0, (remaining ?? 0) / 100))
        colors = UsageTint(remaining: remaining).gradient(light: light)
    }

    var ringStops: [Gradient.Stop] {
        // Stretch both colors across even a short arc. On nearly full rings,
        // blend back to the starting color before crossing twelve o'clock.
        let peak = min(0.80, max(fraction, 0.001))
        let start = Color(cgColor: colors.trail)
        return [.init(color: start, location: 0),
                .init(color: Color(cgColor: colors.head), location: peak),
                .init(color: start, location: 1)]
    }
}
