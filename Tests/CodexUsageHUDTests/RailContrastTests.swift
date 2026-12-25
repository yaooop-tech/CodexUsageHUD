import AppKit
import SwiftUI
import Testing
@testable import CodexUsageHUD

struct RailContrastTests {
    @MainActor @Test(arguments: [true, false])
    func compactTextStaysLegibleAndTiered(light: Bool) throws {
        let background = try luminance(HUDPanelConfiguration.fill(light: light))
        func contrast(_ color: Color) throws -> CGFloat {
            let foreground = try luminance(NSColor(color))
            return (max(foreground, background) + 0.05) / (min(foreground, background) + 0.05)
        }

        let percentage = try contrast(RailAppearance.ink(light: light))
        let label = try contrast(RailAppearance.labelInk(light: light))
        let timestamp = try contrast(RailAppearance.timestampInk(light: light))
        #expect(RailAppearance.size == 10)
        #expect(percentage >= 15)
        #expect(percentage >= label * 1.5)
        #expect(label >= timestamp * 1.6)
        #expect(timestamp >= 4.5)
    }

    private func luminance(_ color: NSColor) throws -> CGFloat {
        let rgb = try #require(color.usingColorSpace(.sRGB))
        #expect(rgb.alphaComponent == 1)
        func linear(_ value: CGFloat) -> CGFloat {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb.redComponent)
            + 0.7152 * linear(rgb.greenComponent)
            + 0.0722 * linear(rgb.blueComponent)
    }
}
