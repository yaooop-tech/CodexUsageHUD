import AppKit
import SwiftUI
import Testing
@testable import CodexUsageHUD

struct HUDRailTests {
    @Test func quotaTypesAndResetBalanceAreIndependent() {
        let dual = HUDRailModel(provider: .codex, snapshot: snapshot(credits: 2, dual: true))
        #expect(dual.items.map { $0.title(language: .english) } == ["5h", "Weekly"])
        #expect(dual.items.map(\.percent) == ["100%", "45.5%"])
        #expect(dual.creditText == "2")
        #expect(dual.description(language: .english).contains("Reset credits  2"))
        #expect(dual.description(language: .chinese).contains("可用重置次数  2"))
        let weekly = HUDRailModel(provider: .codex, snapshot: snapshot(credits: 0))
        #expect(weekly.items.map { $0.title(language: .english) } == ["Weekly"])
        #expect(weekly.creditText == "0")
        #expect(weekly.items.first?.window?.resetsAt != nil)
        #expect(weekly.contentSize.height < dual.contentSize.height)
    }

    @Test func unavailableBalanceIsNeverRenderedAsZero() {
        let unknown = HUDRailModel(provider: .codex, snapshot: nil)
        #expect(unknown.creditText == "—")
    }

    @Test func compactSizeLeavesRoomForDatesAndStaysStableAsCreditsChange() {
        for dual in [true, false] {
            let compact = HUDRailModel(provider: .codex, snapshot: snapshot(credits: 3, dual: dual))
            #expect(compact.contentSize == CGSize(width: 48, height: dual ? 294 : 180))
            let missing = HUDRailModel(provider: .codex, snapshot: snapshot(credits: nil, dual: dual))
            #expect(missing.contentSize == compact.contentSize)
        }
    }

    @Test func horizontalSizeReservesStableSpaceForGroupsAndResetCredits() {
        for dual in [false, true] {
            for credits: Int64? in [nil, 0, 2, 99, 100] {
                let rail = HUDRailModel(provider: .codex, snapshot: snapshot(credits: credits, dual: dual))
                #expect(rail.horizontalContentSize == CGSize(width: dual ? 339 : 200, height: 48))
                if credits == 100 { #expect(rail.visibleCredits == "99+") }
            }
        }
    }

    @MainActor @Test func changingEdgesUpdatesHostedRailSizeInBothLanguages() {
        _ = NSApplication.shared
        for language in AppLanguage.allCases {
            let rail = HUDRailModel(provider: .codex, snapshot: snapshot(credits: 100, dual: true))
            func view(horizontal: Bool) -> HUDRailView {
                HUDRailView(model: rail, horizontal: horizontal, activity: .empty, language: language,
                            light: false, permitsActiveWork: false, lowPower: false, reducesMotion: true,
                            onExpand: {})
            }
            let vertical = view(horizontal: false)
            let horizontal = view(horizontal: true)
            #expect(vertical != horizontal)
            let host = NSHostingView(rootView: vertical.equatable())
            #expect(host.fittingSize == rail.contentSize)
            host.rootView = horizontal.equatable()
            #expect(host.fittingSize == rail.horizontalContentSize)
        }
    }

    @MainActor @Test func horizontalResetColumnsFitWithoutTruncation() {
        _ = NSApplication.shared
        for text in ["12/31", "23:59", "--:--"] {
            let time = Text(text).monospacedDigit().font(RailAppearance.font)
            let host = NSHostingView(rootView: time.fixedSize())
            #expect(host.fittingSize.width <= HUDRailModel.Horizontal.timestamp)
        }
        for text in ["—", "0", "99", "99+"] {
            let label = RailCreditsLabel(text: text, horizontal: true).font(RailAppearance.font)
            let host = NSHostingView(rootView: label.fixedSize())
            #expect(host.fittingSize.width <= HUDRailModel.Horizontal.credits - 4)
            #expect(host.fittingSize.height == 18)
        }
    }

    @Test func liquidShouldersMirrorAndStayWithinTheWindow() {
        let panel = CGRect(x: 0, y: 24, width: 48, height: 180)
        for edge in [HUDSnapEdge.left, .right] {
            let loose = HUDContour.path(in: panel, edge: edge, attachment: 0)
            let attached = HUDContour.path(in: panel, edge: edge, attachment: 1)
            let contact = HUDContour.path(in: panel, edge: edge, attachment: 1.11)
            #expect(loose.boundingBoxOfPath == panel)
            #expect(attached.boundingBoxOfPath.minY < panel.minY)
            #expect(contact.boundingBoxOfPath.minY >= 0)
            #expect(contact.boundingBoxOfPath.maxY <= 228)
            let near = CGPoint(x: edge == .right ? panel.maxX - 0.5 : 0.5, y: 11)
            let opposite = CGPoint(x: panel.width - near.x, y: near.y)
            #expect(attached.contains(near))
            #expect(!attached.contains(opposite))
        }
    }

    @Test func snapSlowsTowardsTheEdge() {
        let positions = (0...20).map { HUDWindowMotion.snapProgress(CGFloat($0) / 20) }
        #expect(positions.first == 0 && positions.last == 1)
        #expect(positions == positions.sorted())
        #expect(positions[10] > 0.75)
        #expect(HUDWindowMotion.attachment(distance: 30) == 0)
        #expect(HUDWindowMotion.attachment(distance: 0) == 1)
    }

    @Test func completionReplacesMarkStartingAtOne() {
        #expect(RailActivityPresentation(theme: nil, unread: 0).center == .mark)
        #expect(RailActivityPresentation(theme: .thinking, unread: 0).center == .mark)
        for (count, text) in [(1, "1"), (2, "2"), (9, "9"), (10, "10"), (99, "99"), (100, "99+")] {
            let completed = RailActivityPresentation(theme: .completion, unread: count)
            #expect(completed.center == .completed(text))
            #expect(completed.badge == nil)
            let running = RailActivityPresentation(theme: .thinking, unread: count)
            #expect(running.center == .mark)
            #expect(running.badge == text)
        }
    }

    @Test func actionSymbolsRemainVisibleAlongsideUnreadResults() {
        let waiting = RailActivityPresentation(theme: .attention, unread: 2)
        #expect(waiting.center == .question && waiting.badge == "2")
        let failed = RailActivityPresentation(theme: .error, unread: 12)
        #expect(failed.center == .error && failed.badge == "12")
        #expect(RailActivityPresentation(theme: .attention, unread: 0).badge == nil)
    }

    @Test func percentBandsCoverAllFourThresholdsAndMissingValues() {
        #expect(UsageTint(remaining: nil) == .unknown)
        #expect(UsageTint(remaining: 100) == .healthy)
        #expect(UsageTint(remaining: 50.1) == .healthy)
        #expect(UsageTint(remaining: 50) == .caution)
        #expect(UsageTint(remaining: 20.1) == .caution)
        #expect(UsageTint(remaining: 20) == .low)
        #expect(UsageTint(remaining: 10.1) == .low)
        #expect(UsageTint(remaining: 10) == .critical)
        #expect(UsageTint(remaining: 0) == .critical)
    }

    @MainActor @Test func compactNumbersFitWithoutReducingTheFrame() {
        _ = NSApplication.shared
        for percent: Double? in [nil, 0, 0.1, 9.9, 10, 12.5, 42, 88, 99.9, 100] {
            let host = NSHostingView(rootView: RailPercentage(remaining: percent))
            let size = host.fittingSize
            #expect(size.width <= 40 && size.width > 0, "Percent width was \(size.width)")
            #expect(size.height <= 22 && size.height > 0, "Percent height was \(size.height)")
        }
    }

    @MainActor @Test func neutralTextAndFilledCountsContrastWithBothSurfaces() throws {
        func luminance(_ color: NSColor) throws -> Double {
            let rgb = try #require(color.usingColorSpace(.sRGB))
            func linear(_ channel: CGFloat) -> Double {
                channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(rgb.redComponent)
                + 0.7152 * linear(rgb.greenComponent)
                + 0.0722 * linear(rgb.blueComponent)
        }
        for light in [false, true] {
            let background = try luminance(HUDPanelConfiguration.fill(light: light))
            let ink = try luminance(NSColor(RailAppearance.ink(light: light)))
            func contrast(_ a: Double, _ b: Double) -> Double {
                (max(a, b) + 0.05) / (min(a, b) + 0.05)
            }
            #expect(contrast(ink, background) >= 7)
            for band in [UsageTint.healthy, .caution, .low, .critical] {
                let pair = band.gradient(light: light)
                #expect(pair.trail != pair.head)
                let start = try #require(NSColor(cgColor: pair.trail))
                let end = try #require(NSColor(cgColor: pair.head))
                for i in 0...10 {
                    let sample = try #require(start.blended(withFraction: CGFloat(i) / 10, of: end))
                    let stroke = try luminance(sample)
                    #expect(contrast(background, stroke) >= 3)
                    if band == .healthy { #expect(contrast(stroke, 0) >= 4.5) }
                }
            }
        }
    }

    @Test func marksStayInsideRingAndKeepCodexTerminalCutouts() throws {
        let box = CGRect(x: 6, y: 6, width: 18, height: 18)
        for provider in UsageProvider.allCases {
            let path = ProviderMark(provider: provider).path(in: box)
            #expect(!path.isEmpty)
            #expect(box.insetBy(dx: -0.1, dy: -0.1).contains(path.cgPath.boundingBoxOfPath))
        }
        let mark = ProviderMark(provider: .codex).path(in: CGRect(x: 0, y: 0, width: 24, height: 24))
        // Path.contains on macOS 15 can report a hit on the centerline of
        // the rounded cutout. Sample the visible even-odd fill instead.
        let scale = 8
        let side = 24 * scale
        let bitmap = try #require(CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        bitmap.translateBy(x: 0, y: CGFloat(side))
        bitmap.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        bitmap.setFillColor(gray: 0, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        bitmap.setFillColor(gray: 1, alpha: 1)
        bitmap.addPath(mark.cgPath)
        bitmap.fillPath(using: .evenOdd)
        bitmap.flush()
        let pixels = try #require(bitmap.data).assumingMemoryBound(to: UInt8.self)
        func level(_ x: Double, _ y: Double) -> UInt8 {
            let col = Int(x * Double(scale))
            let row = Int(y * Double(scale))
            return pixels[row * bitmap.bytesPerRow + col]
        }
        #expect(level(12, 12) == 255)
        #expect(level(9.6, 12.05) == 0)
        #expect(level(15, 15.78) == 0)
        #expect(level(15, 14) == 255)
        #expect(level(15, 17.5) == 255)
        #expect(level(1, 1) == 0)
    }

    @Test func secondaryQuotaNeverDuplicatesActivityOrCredits() {
        var mixed = AgentActivitySummary.empty.providerSummaries
        mixed[.codex] = .init(provider: .codex, thinkingCount: 1, attentionCount: 0, errorCount: 0,
                              unreadCompletionCount: 2)
        let summary = AgentActivitySummary(providerSummaries: mixed)
        let dual = HUDRailModel(provider: .codex, snapshot: snapshot(credits: 1, dual: true))
        #expect(dual.items.map { $0.title(language: .chinese) } == ["5 小时", "周额度"])
        let states = dual.items.map { dual.activity(for: $0, summary: summary) }
        #expect(states == [summary, .empty])
        #expect(dual.items.map { $0.window?.remainingPercent } == [100, 45.5])
        #expect(dual.creditText == "1")
        let weekly = HUDRailModel(provider: .codex, snapshot: snapshot(credits: 0))
        #expect(weekly.activity(for: weekly.items[0], summary: summary) == summary)
    }

    @MainActor @Test func quotaUsesRemainingFractionIncludingZeroAndUnknown() {
        for (remaining, fraction): (Double?, Double) in [(nil,0), (-1,0), (0,0), (0.1,0.001),
                                                         (42,0.42), (100,1), (110,1)] {
            let gauge = QuotaFill(remaining: remaining, light: false)
            #expect(abs(gauge.fraction - fraction) < 0.00001)
        }
    }

    @Test func arcUsesBothBarColorsAtEveryLevelAndClosesWithoutASeam() throws {
        for light in [false, true] {
            for value in [0.1, 5, 10, 14, 20, 37, 50, 61, 80, 92, 99.9, 100] {
                let fill = QuotaFill(remaining: value, light: light)
                let stops = fill.ringStops
                try #require(stops.count == 3)
                #expect(stops[0].color == Color(cgColor: fill.colors.trail))
                #expect(stops[1].color == Color(cgColor: fill.colors.head))
                #expect(stops[0].color == stops[2].color)
                #expect(stops[0].location == 0 && stops[2].location == 1)
                #expect(stops[1].location > 0 && stops[1].location <= fill.fraction)
                if value <= 80 { #expect(stops[1].location == fill.fraction) }
            }
        }
    }

    @MainActor @Test func everyLocalizedCycleLabelFitsTheNarrowRail() {
        _ = NSApplication.shared
        for kind in UsageWindowKind.allCases {
            for language in AppLanguage.allCases {
                let text = HUDRailModel.Item(kind: kind, window: nil).title(language: language)
                let host = NSHostingView(rootView: Text(text).font(RailAppearance.font).fixedSize())
                #expect(host.fittingSize.width <= HUDRailModel.Horizontal.label, "Title width for \(text): \(host.fittingSize.width)")
                #expect(host.fittingSize.height <= 14)
            }
        }
    }

    private func snapshot(credits: Int64?, dual: Bool = false) -> UsageSnapshot {
        let primary = RateLimitWindow(usedPercent: 0, windowDurationMins: 300, resetsAt: 1_800_000_000)
        let weekly = RateLimitWindow(usedPercent: 54.5, windowDurationMins: 10_080, resetsAt: 1_800_300_000)
        let limit = RateLimitSnapshot(
            limitId: "codex", limitName: "Codex", primary: dual ? primary : weekly, secondary: dual ? weekly : nil,
            credits: nil, individualLimit: nil, spendControlReached: nil, planType: nil, rateLimitReachedType: nil)
        return UsageSnapshot(
            provider: .codex, account: nil, requiresOpenaiAuth: false, rateLimit: limit, resetCredits: credits,
            tokenUsage: nil, source: .appServer, sourceUpdatedAt: nil,
            sourceError: nil, fetchedAt: Date())
    }
}
