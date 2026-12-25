import AppKit
import QuartzCore
import SwiftUI
import Testing
@testable import CodexUsageHUD

@MainActor
@Suite(.serialized)
struct ActivityRenderingTests {
    // AppKit commits its layer changes on a run-loop turn. Busy CI runners
    // can resume a sleeping test before the queued animation work executes.
    private func waitForLayers(_ ready: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(3))
        while !ready() && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private final class OcclusionWindow: NSWindow {
        var simulatedVisible = false
        override var occlusionState: NSWindow.OcclusionState {
            simulatedVisible ? .visible : []
        }
    }

    @Test func visibilityFollowsLateAttachmentAndIgnoresDismantledUpdates() async {
        _ = NSApplication.shared
        let window = OcclusionWindow(
            contentRect: NSRect(x: 0, y: 0, width: 24, height: 24),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = WindowVisibilityReader.VisibilityView()
        var visible = true
        view.visibility = Binding(get: { visible }, set: { visible = $0 })
        func flushChanges() async {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
        await flushChanges()
        window.contentView = view
        await flushChanges()
        #expect(!visible)
        window.simulatedVisible = true
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        await flushChanges()
        #expect(visible)
        window.simulatedVisible = false
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        view.detach()
        await flushChanges()
        #expect(visible)
    }

    private func window(containing view: NSView) -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        return window
    }

    @Test func blueRunningColorsMatchTheOriginalSpinner() {
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor {
            CGColor(srgbRed: r, green: g, blue: b, alpha: 1)
        }
        let dark = ActivityVisualTheme.thinking.ringColors(light: false)
        let light = ActivityVisualTheme.thinking.ringColors(light: true)
        #expect(dark.trail == rgb(0.02, 0.39, 1) && dark.head == rgb(0, 0.78, 0.96))
        #expect(light.trail == rgb(0.04, 0.22, 0.82) && light.head == rgb(0, 0.50, 0.82))
    }

    @Test func stationaryTaskRingsHaveDistinctGradientsWithoutASeam() throws {
        let host = ActivityRingHost(frame: NSRect(x: 0, y: 0, width: 32, height: 32))
        let window = window(containing: host)
        defer { window.close() }
        let ring = try #require(host.layer?.sublayers?.compactMap { $0 as? CAGradientLayer }.first)
        for light in [true, false] {
            for theme in [ActivityVisualTheme.attention, .error, .completion] {
                host.configure(ActivityRing(theme: theme, isVisible: true, isLowPowerModeEnabled: false,
                                            reducesMotion: false, light: light))
                let colors = try #require(ring.colors as? [CGColor])
                let pair = theme.ringColors(light: light)
                #expect(colors.first == colors.last)
                #expect(pair.head != pair.trail)
                #expect(colors.contains(pair.trail) && colors.contains(pair.head))
                #expect(ring.animationKeys()?.isEmpty ?? true)
            }
        }
    }

    @Test func spinningTailNeverSamplesTheBrightEndOfTheGradient() throws {
        let host = ActivityRingHost(frame: NSRect(x: 0, y: 0, width: 30, height: 30))
        let window = window(containing: host)
        defer { window.close() }
        let gradient = try #require(host.layer?.sublayers?.compactMap { $0 as? CAGradientLayer }.first)
        let mask = try #require(gradient.mask as? CAShapeLayer)
        for theme in [ActivityVisualTheme.thinking, .attention, .error] {
            host.configure(ActivityRing(
                theme: theme, isVisible: true, isLowPowerModeEnabled: false,
                reducesMotion: false, hasRunningTask: true))
            let stops = try #require(gradient.locations?.map(\.doubleValue))
            let colors = try #require(gradient.colors as? [CGColor])
            try #require(stops.count == colors.count && stops.count >= 4)
            // Leave at least the entire round cap on either side of the seam.
            let cap = mask.lineWidth / 2 / (.pi * (host.bounds.width - mask.lineWidth - 0.5))
            #expect(mask.strokeStart > cap)
            #expect(mask.strokeEnd < 1 - cap)
            #expect(stops[1] >= mask.strokeStart)
            #expect(stops[stops.count - 2] > mask.strokeEnd + cap)
            #expect(colors[0].alpha == 0 && colors[1].alpha == 0)
            #expect(colors.last?.alpha == 0)
            #expect(colors[colors.count - 2].alpha == 1)
        }
    }

    @Test func activityRingRotatesOnlyForVisibleWork() throws {
        let host = ActivityRingHost(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
        let window = window(containing: host)
        defer { window.close() }
        func configure(
            _ theme: ActivityVisualTheme = .thinking,
            visible: Bool = true, lowPower: Bool = false, reduceMotion: Bool = false
        ) {
            host.configure(ActivityRing(
                theme: theme,
                isVisible: visible,
                isLowPowerModeEnabled: lowPower,
                reducesMotion: reduceMotion))
        }
        configure()
        let gradient = try #require(host.layer?.sublayers?.compactMap { $0 as? CAGradientLayer }.first)
        let mask = try #require(gradient.mask as? CAShapeLayer)
        #expect(mask.strokeEnd < 1)
        #expect(mask.path?.isEmpty == false)
        #expect(host.hitTest(CGPoint(x: 12, y: 12)) == nil)
        let spin = try #require(gradient.animation(forKey: "spin"))
        for _ in 0 ..< 20 {
            host.layout()
            configure()
        }
        #expect(gradient.animation(forKey: "spin") === spin)
        configure(lowPower: true)
        let slow = try #require(gradient.animation(forKey: "spin"))
        #expect(slow.duration > spin.duration)
        configure(visible: false)
        #expect(gradient.animation(forKey: "spin") == nil)
        configure(reduceMotion: true)
        #expect(gradient.animation(forKey: "spin") == nil)
        for status in [ActivityVisualTheme.attention, .completion, .error] {
            configure(status)
            #expect(gradient.animation(forKey: "spin") == nil)
            #expect(mask.strokeStart == 0)
            #expect(mask.strokeEnd == 1)
        }
        host.configure(ActivityRing(
            theme: .attention, isVisible: true, isLowPowerModeEnabled: false,
            reducesMotion: false, hasRunningTask: true))
        #expect(gradient.animation(forKey: "spin") != nil)
        #expect(mask.strokeEnd < 1)
        configure()
        #expect(gradient.animation(forKey: "spin") != nil)
        host.stop()
        #expect(gradient.animation(forKey: "spin") == nil)
    }

    @Test func sustainedSpinRampsOnceAndKeepsItsPhaseAcrossPowerChanges() async throws {
        let host = ActivityRingHost(frame: NSRect(x: 0, y: 0, width: 30, height: 30))
        let window = window(containing: host)
        defer { host.stop(); window.close() }
        let ring = try #require(host.layer?.sublayers?.compactMap { $0 as? CAGradientLayer }.first)
        var state = ActivityRing(
            theme: .thinking, isVisible: true, isLowPowerModeEnabled: false, reducesMotion: false)
        #expect(state.sustainedAfter == 15)
        state.sustainedAfter = 0.05
        host.configure(state)
        let initial = try #require(ring.animation(forKey: "spin"))
        #expect(initial.preferredFrameRateRange.maximum <= 30)
        try await waitForLayers { ring.animation(forKey: "spin.ramp") != nil }
        let sustained = try #require(ring.animation(forKey: "spin") as? CABasicAnimation)
        #expect(sustained.duration == 2 && sustained.duration > initial.duration)
        #expect(sustained.preferredFrameRateRange.maximum <= 24)
        let ramp = try #require(ring.animation(forKey: "spin.ramp") as? CABasicAnimation)
        #expect(ramp.repeatCount == 0)
        #expect(abs(ramp.beginTime + ramp.duration - sustained.beginTime) < 0.0001)
        #expect(ramp.toValue as? NSNumber == sustained.fromValue as? NSNumber)
        host.layout()
        #expect(ring.animation(forKey: "spin") === sustained)

        host.configure(ActivityRing(
            theme: .thinking, isVisible: true, isLowPowerModeEnabled: true,
            reducesMotion: false, sustainedAfter: state.sustainedAfter))
        let battery = try #require(ring.animation(forKey: "spin") as? CABasicAnimation)
        let handoff = try #require(ring.animation(forKey: "spin.ramp") as? CABasicAnimation)
        #expect(battery.duration > sustained.duration && battery.preferredFrameRateRange.maximum <= 24)
        #expect(handoff.toValue as? NSNumber == battery.fromValue as? NSNumber)
        host.isHidden = true
        #expect(ring.animationKeys()?.isEmpty ?? true)
        host.isHidden = false
        #expect(ring.animation(forKey: "spin")?.duration == battery.duration)
    }

    @Test func inputPulsesOnlyWhenRunningWorkStopsAndRespectsReducedMotion() throws {
        let host = ActivityRingHost(frame: NSRect(x: 0, y: 0, width: 30, height: 30))
        let window = window(containing: host)
        defer { host.stop(); window.close() }
        let ring = try #require(host.layer?.sublayers?.compactMap { $0 as? CAGradientLayer }.first)
        let running = ActivityRing(
            theme: .thinking, isVisible: true, isLowPowerModeEnabled: false, reducesMotion: false)
        let waiting = ActivityRing(
            theme: .attention, isVisible: true, isLowPowerModeEnabled: false, reducesMotion: false)
        host.configure(running)
        host.configure(waiting)
        let pulse = try #require(ring.animation(forKey: "attention.pulse"))
        #expect(pulse.repeatCount == 0 && pulse.duration < 0.7)
        #expect(ring.animation(forKey: "spin") == nil)
        host.layout()
        host.configure(waiting)
        #expect(ring.animation(forKey: "attention.pulse") === pulse)
        host.configure(running)
        host.configure(ActivityRing(
            theme: .attention, isVisible: true, isLowPowerModeEnabled: false, reducesMotion: true))
        #expect(ring.animationKeys()?.isEmpty ?? true)
    }

    @Test func completionClosesTheExistingArcOnceAndStops() async throws {
        let host = ActivityRingHost(frame: NSRect(x: 0, y: 0, width: 30, height: 30))
        let window = window(containing: host)
        defer { window.close() }
        window.ignoresMouseEvents = true
        window.alphaValue = 0.01
        window.orderBack(nil)
        let ring = try #require(host.layer?.sublayers?.compactMap { $0 as? CAGradientLayer }.first)
        let arc = try #require(ring.mask as? CAShapeLayer)
        func configure(_ theme: ActivityVisualTheme, visible: Bool = true, reduce: Bool = false) {
            host.configure(ActivityRing(
                theme: theme, isVisible: visible, isLowPowerModeEnabled: true, reducesMotion: reduce,
                hasRunningTask: theme == .thinking))
        }
        configure(.thinking)
        let spinning = try #require(ring.animation(forKey: "spin"))
        #expect(spinning.preferredFrameRateRange.maximum <= 24)
        let start = arc.strokeStart
        let end = arc.strokeEnd
        configure(.completion)
        #expect(ring.animation(forKey: "spin") == nil)
        #expect(arc.strokeStart == 0 && arc.strokeEnd == 1)
        let opening = try #require(arc.animation(forKey: "finish.strokeStart") as? CABasicAnimation)
        let closing = try #require(arc.animation(forKey: "finish.strokeEnd") as? CABasicAnimation)
        let fromStart = try #require(opening.fromValue as? NSNumber)
        let fromEnd = try #require(closing.fromValue as? NSNumber)
        #expect(abs(fromStart.doubleValue - start) < 0.00001)
        #expect(abs(fromEnd.doubleValue - end) < 0.00001)
        let color = try #require(ring.animation(forKey: "finish.colors") as? CABasicAnimation)
        #expect(color.duration == ActivityRing.closingDuration && color.repeatCount == 0)
        let settled = try #require(ring.colors as? [CGColor])
        let palette = ActivityVisualTheme.completion.ringColors(light: false)
        #expect(settled.first == settled.last)
        #expect(settled.contains(palette.trail) && settled.contains(palette.head))
        configure(.completion)
        host.layout()
        #expect(ring.animation(forKey: "finish.colors") === color)
        CATransaction.flush()
        try await waitForLayers {
            (ring.animationKeys()?.isEmpty ?? true) && (arc.animationKeys()?.isEmpty ?? true)
        }
        #expect(ring.animationKeys()?.isEmpty ?? true)
        #expect(arc.animationKeys()?.isEmpty ?? true)
        configure(.thinking)
        configure(.completion)
        configure(.thinking)
        #expect(ring.animationKeys() == ["spin"])
        #expect(arc.animationKeys()?.isEmpty ?? true)
        configure(.completion, visible: false)
        #expect(ring.animationKeys()?.isEmpty ?? true)
        configure(.thinking)
        configure(.completion, reduce: true)
        #expect(ring.animationKeys()?.isEmpty ?? true)
        #expect(arc.animationKeys()?.isEmpty ?? true)
    }

    @Test func powerSourceAndSystemLowPowerModeWorkIndependently() {
        #expect(!ApplicationPowerCoordinator.conservesEnergy(source: "AC Power", lowPowerMode: false))
        #expect(ApplicationPowerCoordinator.conservesEnergy(source: "AC Power", lowPowerMode: true))
        #expect(ApplicationPowerCoordinator.conservesEnergy(source: "Battery Power", lowPowerMode: false))
        #expect(ApplicationPowerCoordinator.conservesEnergy(source: "UPS Power", lowPowerMode: false))
        #expect(ApplicationPowerCoordinator.conservesEnergy(source: nil, lowPowerMode: true))
    }

    @Test func removingTheWindowReleasesBothHalvesOfAnInterruptedMorph() {
        let canvas = HUDPanelCanvas(frame: NSRect(x: 0, y: 0, width: 48, height: 228))
        for i in 1...4 {
            canvas.install(AnyView(Text(String(i))), size: CGSize(width: 48, height: 180))
            #expect(canvas.subviews.count <= 2)
        }
        canvas.reset()
        #expect(canvas.subviews.isEmpty)
    }

    @Test func gradientCompletionAppearsOnlyOnTheRailAndStopsWhenHidden() throws {
        let size: CGFloat = 32
        for light in [false, true] {
            let host = ActivityRingHost(frame: NSRect(x: 0, y: 0, width: size, height: size))
            let window = window(containing: host)
            defer { window.close() }
            let disk = try #require(host.layer?.sublayers?.first { $0.name == "completed-tasks" } as? CAGradientLayer)
            let ring = try #require(host.layer?.sublayers?.compactMap { $0 as? CAGradientLayer }.first)
            func configure(_ theme: ActivityVisualTheme, visible: Bool = true, fill: Bool = true) {
                host.configure(ActivityRing(
                    theme: theme, isVisible: visible, isLowPowerModeEnabled: false, reducesMotion: false,
                    hasRunningTask: theme == .thinking, fillsCompletion: fill, light: light))
            }
            configure(.thinking)
            #expect(disk.opacity == 0)
            configure(.completion)
            #expect(disk.opacity == 1)
            let mask = try #require(disk.mask as? CAShapeLayer)
            let circle = try #require(mask.path?.boundingBoxOfPath)
            #expect(disk.frame == host.bounds && mask.frame == disk.bounds)
            #expect(mask.contentsScale == window.backingScaleFactor)
            let padding = 1 / window.backingScaleFactor
            #expect(circle == disk.bounds.insetBy(dx: padding, dy: padding))
            #expect(disk.startPoint != disk.endPoint)
            let palette = UsageTint.healthy.gradient(light: light)
            #expect(disk.colors as? [CGColor] == [palette.trail, palette.head])
            #expect(ring.opacity == 0 && ring.animation(forKey: "finish.rim") != nil)
            let fill = try #require(disk.animation(forKey: "finish.fill"))
            #expect(fill.duration == ActivityRing.closingDuration && fill.repeatCount == 0)
            host.layout()
            #expect(disk.animation(forKey: "finish.fill") === fill)
            configure(.completion, visible: false)
            #expect(disk.animationKeys()?.isEmpty ?? true)
            configure(.completion, fill: false)
            #expect(disk.opacity == 0 && ring.opacity == 1)
            configure(.thinking)
            #expect(disk.opacity == 0)
            configure(.error)
            #expect(disk.opacity == 0)
        }
    }

    @Test func activePhaseChangesTintWithoutRestartingTheSpin() throws {
        let host = ActivityRingHost(frame: NSRect(x: 0, y: 0, width: 32, height: 32))
        let window = window(containing: host)
        defer { window.close() }
        let ring = try #require(host.layer?.sublayers?.compactMap { $0 as? CAGradientLayer }.first)
        func apply(_ theme: ActivityVisualTheme) {
            host.configure(ActivityRing(theme: theme, isVisible: true, isLowPowerModeEnabled: false,
                                        reducesMotion: false, hasRunningTask: true))
        }
        apply(.thinking)
        let spin = try #require(ring.animation(forKey: "spin"))
        for theme in [ActivityVisualTheme.attention, .error, .thinking] {
            apply(theme)
            #expect(ring.animation(forKey: "spin") === spin)
            let tint = try #require(ring.animation(forKey: "phase.tint"))
            #expect(tint.duration > 0 && tint.duration < 0.3 && tint.repeatCount == 0)
        }
        host.stop()
        #expect(ring.animationKeys()?.isEmpty ?? true)
    }
}
