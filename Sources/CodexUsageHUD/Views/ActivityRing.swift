import AppKit
import QuartzCore
import SwiftUI

/// An icon-sized status indicator. Core Animation rotates a cached arc without
/// asking SwiftUI to recompute the HUD or chart on every frame.
struct ActivityRing: NSViewRepresentable, Equatable {
    let theme: ActivityVisualTheme
    let isVisible: Bool
    let isLowPowerModeEnabled: Bool
    let reducesMotion: Bool
    var hasRunningTask = false
    var fillsCompletion = false
    var light = false
    var sustainedAfter: TimeInterval = 15

    static func lineWidth(for diameter: CGFloat) -> CGFloat {
        diameter >= 38 ? 3.5 : (diameter >= 30 ? 2.75 : (diameter >= 24 ? 2 : 1.75))
    }

    var spins: Bool { theme == .thinking || hasRunningTask }
    func lapDuration(sustained: Bool) -> TimeInterval {
        if sustained { return isLowPowerModeEnabled ? 2.6 : 2 }
        return isLowPowerModeEnabled ? 1.65 : 1.05
    }
    static let closingDuration: TimeInterval = 0.40

    func makeNSView(context: Context) -> ActivityRingHost {
        let view = ActivityRingHost()
        view.configure(self)
        return view
    }

    func updateNSView(_ nsView: ActivityRingHost, context: Context) {
        nsView.configure(self)
    }

    static func dismantleNSView(_ nsView: ActivityRingHost, coordinator: Void) {
        nsView.stop()
    }
}

@MainActor
final class ActivityRingHost: NSView {
    private let track = CAShapeLayer()
    private let gradient = CAGradientLayer()
    private let disk = CAGradientLayer()
    private let diskMask = CAShapeLayer()
    private let arc = CAShapeLayer()
    private var configuration: ActivityRing?
    private var startedSpinning: CFTimeInterval?
    private var slowDown: Task<Void, Never>?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        HUDContentClipping.apply(to: self)
        track.fillColor = nil
        disk.name = "completed-tasks"
        disk.opacity = 0
        disk.startPoint = CGPoint(x: 0.16, y: 0.16)
        disk.endPoint = CGPoint(x: 0.84, y: 0.84)
        disk.mask = diskMask
        arc.fillColor = nil
        arc.strokeColor = NSColor.white.cgColor
        arc.lineCap = .round
        gradient.type = .conic
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        gradient.locations = [0, 0.11, 0.56, 0.83, 0.935, 1]
        gradient.mask = arc
        gradient.shouldRasterize = true
        layer?.addSublayer(track)
        layer?.addSublayer(gradient)
        layer?.addSublayer(disk)
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(_ next: ActivityRing) {
        guard next != configuration else { return }
        if !next.spins {
            startedSpinning = nil
        } else if startedSpinning == nil {
            startedSpinning = CACurrentMediaTime()
        }
        if next.theme != configuration?.theme || next.spins != configuration?.spins
            || next.fillsCompletion != configuration?.fillsCompletion
            || next.light != configuration?.light {
            let colors = next.theme.ringColors(light: next.light)
            let spinning = next.spins
            // The transition starts exactly where the rotating arc was last
            // presented. The model layers immediately hold the settled result.
            let previousLap = gradient.animation(forKey: "spin")?.duration
            let wasSpinning = next.isVisible && !next.reducesMotion && previousLap != nil
            let closes = next.theme == .completion && !spinning && wasSpinning
            let pose = gradient.presentation()?.transform ?? gradient.transform
            let oldColors = gradient.presentation()?.colors ?? gradient.colors
            let start = arc.strokeStart
            let end = arc.strokeEnd
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if !(wasSpinning && spinning) { cancelMotion() }
            track.strokeColor = colors.trail.copy(alpha: 0.18)
            track.opacity = spinning ? 1 : 0
            let filled = next.fillsCompletion && next.theme == .completion && !spinning
            disk.colors = filled ? [colors.trail, colors.head] : nil
            gradient.opacity = filled ? 0 : 1
            disk.opacity = filled ? 1 : 0
            if spinning {
                // Center the conic seam in the gap. A round cap at angle zero
                // would otherwise pick up a sliver of the bright end color.
                arc.strokeStart = 0.105
                arc.strokeEnd = 0.895
                let clear = colors.trail.copy(alpha: 0) ?? CGColor.clear
                gradient.colors = [clear, clear, colors.trail, colors.head, colors.head, clear]
                if wasSpinning, let oldColors {
                    // Change the phase colour without restarting the rotation.
                    let tint = CABasicAnimation(keyPath: "colors")
                    tint.fromValue = oldColors
                    tint.toValue = gradient.colors
                    tint.duration = 0.18
                    gradient.add(tint, forKey: "phase.tint")
                }
            } else {
                arc.strokeStart = 0
                arc.strokeEnd = 1
                // Keep both sides of the conic seam the same color.
                gradient.colors = [colors.trail, colors.trail, colors.head,
                                   colors.trail, colors.trail, colors.trail]
            }
            if wasSpinning && !spinning && next.theme == .attention {
                // Signal the transition to waiting once. A stationary ring
                // never breathes continuously or replays on a layout pass.
                let pulse = CAKeyframeAnimation(keyPath: "opacity")
                pulse.values = [1, 0.75, 1]
                pulse.keyTimes = [0, 0.42, 1]
                pulse.duration = 0.52
                pulse.calculationMode = .cubic
                gradient.add(pulse, forKey: "attention.pulse")
            }
            if closes, let oldColors, let previousLap {
                let angle = atan2(pose.m12, pose.m11)
                let travel = .pi * ActivityRing.closingDuration / previousLap
                close(gradient, "transform.rotation.z", from: angle, to: angle + travel)
                close(gradient, "colors", from: oldColors, to: gradient.colors)
                close(arc, "strokeStart", from: start, to: 0)
                close(arc, "strokeEnd", from: end, to: 1)
                if filled {
                    // Fade out the rim when the expanding disk reaches it. A
                    // single diagonal gradient then covers the entire circle.
                    let rim = CAKeyframeAnimation(keyPath: "opacity")
                    rim.keyTimes = [0, 0.73, 1]
                    rim.values = [1, 1, 0]
                    rim.duration = ActivityRing.closingDuration
                    gradient.add(rim, forKey: "finish.rim")
                    let fill = CAKeyframeAnimation(keyPath: "opacity")
                    fill.keyTimes = [0, 0.23, 0.61, 1]
                    fill.values = [0, 0, 1, 1]
                    fill.duration = ActivityRing.closingDuration
                    disk.add(fill, forKey: "finish.fill")
                    let grow = CAKeyframeAnimation(keyPath: "transform.scale")
                    grow.keyTimes = [0, 0.23, 0.82, 1]
                    grow.values = [0.66, 0.66, 1, 1]
                    grow.duration = ActivityRing.closingDuration
                    grow.calculationMode = .cubic
                    disk.add(grow, forKey: "finish.grow")
                }
            }
            CATransaction.commit()
        }
        configuration = next
        synchronize()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        synchronize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        synchronize()
    }

    override func viewDidHide() {
        super.viewDidHide()
        cancelMotion()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        synchronize()
    }

    override func layout() {
        super.layout()
        synchronize()
    }

    func stop() {
        configuration = nil
        startedSpinning = nil
        cancelMotion()
    }

    private func close(_ layer: CALayer, _ property: String, from: Any, to: Any?) {
        let animation = CABasicAnimation(keyPath: property)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = ActivityRing.closingDuration
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.50, 0.40, 1)
        layer.add(animation, forKey: "finish." + property)
    }

    private func cancelMotion() {
        slowDown?.cancel()
        slowDown = nil
        gradient.removeAllAnimations()
        arc.removeAllAnimations()
        disk.removeAllAnimations()
    }

    private func synchronize() {
        guard let window, let configuration, !bounds.isEmpty else {
            cancelMotion()
            return
        }
        let scale = window.backingScaleFactor
        if gradient.bounds.size != bounds.size || gradient.rasterizationScale != scale {
            layoutRing(scale: scale)
        }
        guard configuration.isVisible, !configuration.reducesMotion, !isHiddenOrHasHiddenAncestor else {
            cancelMotion()
            return
        }
        guard configuration.spins, let startedSpinning else { return }
        // Visibility includes the window's occlusion and the system's sleep
        // state. Keep the original task age across power and visibility changes.
        let remaining = configuration.sustainedAfter - (CACurrentMediaTime() - startedSpinning)
        if remaining > 0, slowDown == nil {
            slowDown = Task { [weak self] in
                do {
                    try await Task.sleep(for: .seconds(remaining), tolerance: .milliseconds(50))
                } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.slowDown = nil
                self.synchronize()
            }
        }
        let sustained = remaining <= 0
        let lowPower = configuration.isLowPowerModeEnabled
        let duration = configuration.lapDuration(sustained: sustained)
        let previous = gradient.animation(forKey: "spin")
        guard previous?.duration != duration else { return }
        let ceiling: Float = lowPower ? (sustained ? 20 : 24) : (sustained ? 24 : 30)
        let frames = CAFrameRateRange(minimum: 12, maximum: ceiling, preferred: ceiling)
        let now = gradient.convertTime(CACurrentMediaTime(), from: nil)
        var angle = 0.0
        var begin = now
        if let previous {
            // Bridge the current pose to the new orbit at linearly changing
            // speed. Both the angle and its derivative match at the handoff.
            let pose = gradient.presentation()?.transform ?? gradient.transform
            let start = atan2(pose.m12, pose.m11)
            let ramp = CABasicAnimation(keyPath: "transform.rotation.z")
            ramp.duration = 0.55
            ramp.beginTime = now
            angle = start + .pi * ramp.duration * (1 / previous.duration + 1 / duration)
            ramp.fromValue = start
            ramp.toValue = angle
            let slope = Float(2 * duration / (previous.duration + duration))
            ramp.timingFunction = CAMediaTimingFunction(controlPoints: 1/3, slope/3, 2/3, (1 + slope)/3)
            ramp.preferredFrameRateRange = frames
            gradient.add(ramp, forKey: "spin.ramp")
            begin += ramp.duration
        }
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.beginTime = begin
        spin.fromValue = angle
        spin.toValue = angle + 2 * Double.pi
        spin.duration = duration
        spin.timingFunction = CAMediaTimingFunction(name: .linear)
        spin.repeatCount = .infinity
        spin.preferredFrameRateRange = frames
        gradient.add(spin, forKey: "spin")
    }

    private func layoutRing(scale: CGFloat) {
        let diameter = min(bounds.width, bounds.height)
        let lineWidth = ActivityRing.lineWidth(for: diameter)
        let path = CGMutablePath()
        path.addArc(
            center: CGPoint(x: bounds.midX, y: bounds.midY),
            radius: max(0, (diameter - lineWidth) / 2 - 0.25),
            startAngle: 0, endAngle: 2 * .pi, clockwise: false)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Keep the gradient layer on whole pixels. A fractional layer origin
        // clipped the antialiasing on its right and bottom edges at 2×.
        disk.frame = bounds
        disk.contentsScale = scale
        diskMask.frame = disk.bounds
        diskMask.contentsScale = scale
        let padding = 1 / scale
        diskMask.path = CGPath(ellipseIn: disk.bounds.insetBy(dx: padding, dy: padding), transform: nil)
        gradient.frame = bounds
        gradient.rasterizationScale = scale
        gradient.contentsScale = scale
        for shape in [arc, track] {
            shape.frame = bounds
            shape.contentsScale = scale
            shape.path = path
            shape.lineWidth = lineWidth
        }
        CATransaction.commit()
    }
}
