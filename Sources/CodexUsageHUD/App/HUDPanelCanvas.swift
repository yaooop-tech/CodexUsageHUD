import AppKit
import QuartzCore
import SwiftUI

/// Only the outline and the two fixed-size hosting layers animate. No chart
/// relayout, NSWindow resize or preference writes occur on individual frames.
@MainActor
final class HUDPanelCanvas: NSView {
    private let clip = CAShapeLayer()
    private let outline = CAShapeLayer()
    private var active: NSHostingView<AnyView>?
    private var outgoing: NSHostingView<AnyView>?
    private var lastAttachment: CGFloat?
    private var lastEdge: HUDSnapEdge?
    private var contentRect = CGRect.zero
    private var initialShape: CGPath?

    struct TransitionSample {
        let shape: CGPath?
        let outgoingOpacity: Float
        let incomingOpacity: Float
    }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.mask = clip
        outline.fillColor = nil
        outline.lineWidth = 1
        outline.zPosition = 100
        layer?.addSublayer(outline)
    }

    required init?(coder: NSCoder) { nil }

    func setLight(_ light: Bool) {
        withoutActions {
            layer?.backgroundColor = HUDPanelConfiguration.fill(light: light).cgColor
            outline.strokeColor = (light ? NSColor.black : NSColor.white).withAlphaComponent(light ? 0.20 : 0.09).cgColor
        }
    }

    func updateContent(_ content: AnyView) {
        active?.rootView = content
    }

    func setPressed(_ pressed: Bool) {
        withoutActions { outline.lineWidth = pressed ? 4 : 1 }
    }

    /// Reversing an expansion starts at the outline actually on screen.
    /// Translate the presentation path when the union of the frames changes.
    func sample(from previous: CGRect, to stage: CGRect, returningSize: CGSize) -> TransitionSample {
        var transform = CGAffineTransform(translationX: previous.minX - stage.minX, y: stage.maxY - previous.maxY)
        let shape = clip.presentation()?.path ?? initialShape ?? clip.path
        let outgoingOpacity = active?.layer?.presentation()?.opacity ?? 0
        let incomingOpacity = outgoing?.frame.size == returningSize
            ? outgoing?.layer?.presentation()?.opacity ?? (1 - outgoingOpacity) : 0
        return TransitionSample(shape: shape?.copy(using: &transform), outgoingOpacity: outgoingOpacity,
                                incomingOpacity: incomingOpacity)
    }

    func install(_ content: AnyView, size: CGSize, reversing: Bool = false) {
        let view: NSHostingView<AnyView>
        if reversing, let returning = outgoing, returning.frame.size == size {
            view = returning
            view.layer?.removeAnimation(forKey: "hud-out")
            view.alphaValue = 1
            view.rootView = content
        } else {
            outgoing?.removeFromSuperview()
            view = NSHostingView(rootView: content)
        }
        active?.layer?.removeAnimation(forKey: "hud-in")
        active?.layer?.removeAnimation(forKey: "hud-shift")
        view.sizingOptions = []
        // The entire transparent title area belongs to the detail's controls.
        view.safeAreaRegions = []
        view.wantsLayer = true
        view.frame = CGRect(origin: .zero, size: size)
        outgoing = active
        active = view
        addSubview(view)
    }

    func reset() {
        active?.removeFromSuperview()
        outgoing?.removeFromSuperview()
        active = nil
        outgoing = nil
        clip.removeAllAnimations()
        outline.removeAllAnimations()
        lastAttachment = nil
        lastEdge = nil
        initialShape = nil
    }

    func settle(size: CGSize, rect: CGRect, edge: HUDSnapEdge, attached: Bool) {
        withoutActions {
            outgoing?.removeFromSuperview()
            outgoing = nil
            active?.layer?.removeAnimation(forKey: "hud-in")
            active?.layer?.removeAnimation(forKey: "hud-shift")
            clip.removeAnimation(forKey: "hud-shape")
            outline.removeAnimation(forKey: "hud-shape")
            initialShape = nil
            layoutCanvas(size: size, rect: rect)
            setAttachment(attached ? 1 : 0, edge: edge)
        }
    }

    func morph(
        size: CGSize, from: CGRect, to: CGRect, fromEdge: HUDSnapEdge,
        toEdge: HUDSnapEdge, fromAttachment: CGFloat, collapsed: Bool, duration: TimeInterval,
        sample: TransitionSample? = nil, resizingDetail: Bool = false
    ) {
        withoutActions {
            layoutCanvas(size: size, rect: to)
            if !resizingDetail {
                outgoing?.frame = from
                outgoing?.alphaValue = 0
            }
            setAttachment(collapsed ? 1 : 0, edge: toEdge)
            let path = CABasicAnimation(keyPath: "path")
            initialShape = sample?.shape ?? HUDContour.path(in: from, edge: fromEdge, attachment: fromAttachment)
            path.fromValue = initialShape
            path.toValue = clip.path
            path.duration = duration
            path.timingFunction = CAMediaTimingFunction(controlPoints: 0.19, 0.78, 0.24, 1)
            clip.add(path, forKey: "hud-shape")
            outline.add(path, forKey: "hud-shape")
            if resizingDetail {
                // Keep the title attached to the top of the changing outline,
                // even when opening a section moves a bottom panel upward.
                let delta = from.minY - to.minY
                if abs(delta) > 0.5 {
                    let offset = CABasicAnimation(keyPath: "transform.translation.y")
                    offset.fromValue = delta
                    offset.toValue = 0
                    offset.timingFunction = path.timingFunction
                    offset.duration = duration
                    active?.layer?.add(offset, forKey: "hud-shift")
                }
                return
            }

            let fadeOut = CABasicAnimation(keyPath: "opacity")
            fadeOut.fromValue = sample?.outgoingOpacity ?? 1
            fadeOut.toValue = 0
            fadeOut.duration = duration * 0.43
            outgoing?.layer?.add(fadeOut, forKey: "hud-out")

            let fadeIn = CAKeyframeAnimation(keyPath: "opacity")
            let visible = sample?.incomingOpacity ?? 0
            fadeIn.values = [visible, visible, 1, 1]
            fadeIn.keyTimes = [0, 0.18, 0.88, 1]
            fadeIn.duration = duration
            active?.layer?.add(fadeIn, forKey: "hud-in")

            let shift = CABasicAnimation(keyPath: toEdge.isHorizontal
                ? "transform.translation.y" : "transform.translation.x")
            let positive = toEdge == .right || toEdge == .bottom
            shift.fromValue = (positive ? 1 : -1) * (collapsed ? 4 : 16) * (1 - visible)
            shift.toValue = 0
            shift.duration = duration
            shift.timingFunction = path.timingFunction
            active?.layer?.add(shift, forKey: "hud-shift")
        }
    }

    func setAttachment(_ amount: CGFloat, edge: HUDSnapEdge) {
        guard amount != lastAttachment || edge != lastEdge else { return }
        let path = HUDContour.path(in: contentRect, edge: edge, attachment: amount)
        withoutActions {
            clip.path = path
            outline.path = path
        }
        lastAttachment = amount
        lastEdge = edge
    }

    private func layoutCanvas(size: CGSize, rect: CGRect) {
        frame = CGRect(origin: .zero, size: size)
        contentRect = rect
        lastAttachment = nil
        clip.frame = bounds
        outline.frame = bounds
        clip.contentsScale = window?.backingScaleFactor ?? 2
        outline.contentsScale = clip.contentsScale
        active?.frame = rect
    }

    private func withoutActions(_ work: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        work()
        CATransaction.commit()
    }
}

/// A single inert outline only exists for the duration of a drag. Motion is
/// driven by actual pointer events, including when Reduce Motion is enabled.
@MainActor
final class HUDSnapPreview: NSPanel {
    private let shape = CAShapeLayer()
    private var target: HUDDropTarget?

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isExcludedFromWindowsMenu = true
        setAccessibilityElement(false)
        animationBehavior = .none
        backgroundColor = .clear
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        contentView?.wantsLayer = true
        contentView?.layer?.addSublayer(shape)
        shape.fillColor = NSColor.systemBlue.withAlphaComponent(0.09).cgColor
        shape.strokeColor = NSColor.systemBlue.withAlphaComponent(0.54).cgColor
        shape.lineWidth = 1.5
    }

    func show(_ target: HUDDropTarget, over window: NSWindow) {
        guard self.target != target || !isVisible else { return }
        let redraw = self.target?.edge != target.edge || self.target?.frame.size != target.frame.size
        self.target = target
        if redraw {
            setFrame(target.frame, display: false)
        } else {
            setFrameOrigin(target.frame.origin)
        }
        if redraw || shape.contentsScale != backingScaleFactor {
            let bounds = CGRect(origin: .zero, size: target.frame.size)
            let rect = HUDWindowPlacement.contentRect(
                window: bounds, canvas: bounds, shoulder: HUDPanelConfiguration.railShoulder, edge: target.edge)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            shape.frame = bounds
            shape.contentsScale = backingScaleFactor
            // NSPanel's plain content view uses bottom-left coordinates.
            var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: bounds.height)
            shape.path = HUDContour.path(in: rect, edge: target.edge, attachment: 1).copy(using: &flip)
            CATransaction.commit()
        }
        if !isVisible {
            level = window.level
            order(.above, relativeTo: window.windowNumber)
        }
    }
}
