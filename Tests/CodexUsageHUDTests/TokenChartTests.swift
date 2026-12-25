import AppKit
import Foundation
import SwiftUI
import Testing
@testable import CodexUsageHUD

struct TokenChartTests {
    private func trend(through day: Int = 20) -> TokenUsageTrend {
        let calendar = Calendar(identifier: .gregorian)
        let reference = calendar.date(from: DateComponents(year: 2026, month: 7, day: day + 1))!
        let buckets = (1 ... day).map {
            AccountTokenUsageDailyBucket(startDate: String(format: "2026-07-%02d", $0), tokens: Int64($0))
        }
        return TokenUsageTrend(
            buckets: [
                .init(startDate: "2026-05-01", tokens: 1_000_000),
                .init(startDate: "2026-06-22", tokens: 5_000)
            ] + buckets,
            referenceDate: reference)
    }

    private func window(_ trend: TokenUsageTrend, _ viewport: TokenChartViewport) -> TokenChartRenderWindow {
        TokenChartRenderWindow(
            points: trend.points, leadingDate: viewport.leadingDate,
            trailingDate: viewport.trailingDate, hasSourceData: trend.hasSourceData)
    }

    @Test func reopeningAndRefreshingFollowSelectedMonth() {
        let initial = trend()
        let reopened = TokenChartViewport(trend: initial, selectedRange: .oneMonth)
        let month = window(initial, reopened).statistics
        #expect(reopened.matches(.oneMonth))
        #expect(month.rangeLabel == "6/20–7/20")
        #expect(month.dayCount == 31)
        #expect(month.total == 5_210)
        #expect(month.dailyAverage == 168)
        #expect(month.peakPoint?.tokens == 5_000)
        #expect(month.totalLabel(language: .english) == "31D total")
        #expect(month.accessibilityDescription(language: .english).contains("daily peak 5000 on 6/22"))
        #expect(month.accessibilityDescription(language: .chinese).contains("总量 5210"))
        #expect(initial.total == 119)
        #expect(initial.peakPoint?.tokens == 20)

        let updated = trend(through: 21)
        let refreshed = TokenChartViewport(trend: updated, selectedRange: .oneMonth, previous: reopened)
        let latest = window(updated, refreshed).statistics
        #expect(latest.rangeLabel == "6/21–7/21")
        #expect(latest.total == 5_231)
        #expect(latest.peakPoint?.tokens == 5_000)
        #expect(window(updated, TokenChartViewport(trend: updated, selectedRange: .all))
            .statistics.peakPoint?.tokens == 1_000_000)
    }

    @Test func refreshingPreservesCustomDatesAndExcludesInterpolatedValues() {
        let initial = trend()
        var custom = TokenChartViewport(trend: initial)
        custom.pan(by: 25, plotWidth: 100)
        let visible = window(initial, custom)
        #expect(visible.points.count == 8)
        #expect(visible.selectablePoints.count == 6)
        #expect(visible.statistics.rangeLabel == "7/13–7/18")
        #expect(visible.statistics.total == 93)
        #expect(visible.statistics.dailyAverage == 16)
        #expect(visible.statistics.peakPoint?.tokens == 18)

        let updated = trend(through: 22)
        let refreshed = TokenChartViewport(trend: updated, selectedRange: nil, previous: custom)
        #expect(window(updated, refreshed).statistics == visible.statistics)
        let reset = TokenChartViewport(trend: updated, selectedRange: .sevenDays, previous: custom)
        #expect(reset.matches(.sevenDays))
        #expect(window(updated, reset).statistics.total == updated.total)
    }

    @Test func yearToDateOnJanuaryFirstDoesNotIncludeDecember() {
        let calendar = Calendar(identifier: .gregorian)
        let history = TokenUsageTrend(
            buckets: [
                .init(startDate: "2025-12-31", tokens: 1_000),
                .init(startDate: "2026-01-01", tokens: 3)
            ],
            referenceDate: calendar.date(from: DateComponents(year: 2026, month: 1, day: 2))!)
        let viewport = TokenChartViewport(trend: history, selectedRange: .yearToDate)
        let visible = window(history, viewport)
        #expect(viewport.plotDomain.lowerBound < viewport.plotDomain.upperBound)
        #expect(visible.statistics.dayCount == 1)
        #expect(visible.statistics.total == 3)
        #expect(visible.statistics.dailyAverage == 3)
        #expect(visible.statistics.peakPoint?.tokens == 3)
        #expect(visible.points.count == 1)
        #expect(history.rangeLabel == "2025-12-26–2026-01-01")
    }

    @Test func localDateBucketsAndWeeklyTotalsSpanDaylightSavingChanges() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let history = TokenUsageTrend(
            buckets: [
                .init(startDate: "2026-03-01", tokens: 100),
                .init(startDate: "2026-03-04", tokens: 1),
                .init(startDate: "2026-03-10", tokens: 2)
            ],
            referenceDate: calendar.date(from: DateComponents(year: 2026, month: 3, day: 11))!,
            calendar: calendar)
        let viewport = TokenChartViewport(trend: history)
        let visible = window(history, viewport)
        #expect(viewport.domainLength == 143 * 3_600)
        #expect(visible.statistics.dayCount == 7)
        #expect(visible.statistics.rangeLabel == "3/4–3/10")
        #expect(visible.statistics.total == 3)
        #expect(visible.selectablePoints.first?.tokens == 1)
        #expect(visible.selectablePoints.last?.tokens == 2)
    }

    @Test func arrowKeysOnlyStepThroughRealVisibleDays() throws {
        let initial = trend()
        var viewport = TokenChartViewport(trend: initial)
        viewport.pan(by: 25, plotWidth: 100)
        let visible = window(initial, viewport)
        let first = try #require(visible.step(from: nil, by: 1))
        let last = try #require(visible.step(from: nil, by: -1))
        #expect(first.tokens == 13)
        #expect(last.tokens == 18)
        #expect(visible.step(from: first.date, by: -1) == first)
        #expect(visible.step(from: last.date, by: 1) == last)
        #expect(visible.step(from: first.date, by: 1)?.tokens == 14)
        #expect(visible.step(from: last.date, by: -1)?.tokens == 17)
        #expect(visible.nearestPoint(to: viewport.leadingDate) == first)
        #expect(visible.nearestPoint(to: viewport.trailingDate) == last)
    }

    @Test func missingDataDoesNotAnnounceArtificialZeroDays() {
        let missing = TokenUsageTrend(buckets: nil)
        let visible = window(missing, TokenChartViewport(trend: missing))
        #expect(visible.statistics.total == nil)
        #expect(visible.statistics.dailyAverage == nil)
        #expect(visible.statistics.peakPoint == nil)
        #expect(visible.step(from: nil, by: 1) == nil)
        #expect(visible.statistics.accessibilityDescription(language: .chinese)
            == L10n.text(.tokenUnavailable, language: .chinese))
    }

    @MainActor
    @Test func nativeArrowEventsAndDiagonalGestures() throws {
        let view = TokenChartInputView(frame: NSRect(x: 20, y: 10, width: 320, height: 74))
        var steps: [Int] = []
        view.onStep = { steps.append($0) }
        for (key, character) in [(123, "\u{F702}"), (124, "\u{F703}")] {
            let event = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
                timestamp: 0, windowNumber: 0, context: nil, characters: character,
                charactersIgnoringModifiers: character, isARepeat: false, keyCode: UInt16(key)))
            view.keyDown(with: event)
        }
        #expect(steps == [-1, 1])
        #expect(TokenChartInteractionPolicy.scroll(precise: true, deltaX: 8, deltaY: 10) == .passThrough)
        view.invalidateInputLifecycle()
        #expect(view.onStep == nil)
    }

    @MainActor
    @Test func nativeChartBuffersDragAndRestoresManualViewport() throws {
        _ = NSApplication.shared
        let history = trend()
        var preset: TokenChartRange? = .oneMonth
        var custom: TokenChartViewport?
        var active = false
        var changes = 0
        let section = TokenSection(
            trend: history, summary: nil, language: .english,
            selectedRange: Binding(get: { preset }, set: { preset = $0 }),
            isInteracting: Binding(get: { active }, set: { active = $0 }),
            customViewport: Binding(get: { custom }, set: { custom = $0; changes += 1 }))
        let host = NSHostingView(rootView: section.frame(width: 332))
        let size = host.fittingSize
        #expect(size == CGSize(width: 332, height: 196))
        let panel = NSWindow(
            contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .fullSizeContentView],
            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.contentView = host
        host.layoutSubtreeIfNeeded()
        func input(in view: NSView) -> TokenChartInputView? {
            if let chart = view as? TokenChartInputView { return chart }
            for child in view.subviews {
                if let chart = input(in: child) { return chart }
            }
            return nil
        }
        let chart = try #require(input(in: host))
        let center = chart.convert(CGPoint(x: chart.bounds.midX, y: chart.bounds.midY), to: host.superview)
        let hitChart = host.hitTest(center) === chart
        #expect(hitChart)
        chart.onDraggingChanged?(true)
        chart.onPan?(12, 320)
        chart.onPan?(18, 320)
        #expect(active)
        #expect(changes == 0)
        chart.onDraggingChanged?(false)
        #expect(!active)
        #expect(changes == 1)
        #expect(preset == nil)
        var expected = TokenChartViewport(trend: history, selectedRange: .oneMonth)
        expected.pan(by: 30, plotWidth: 320)
        let reopened = TokenChartViewport(trend: history, selectedRange: preset, previous: custom)
        #expect(reopened == expected)
    }
}
