import AppKit
import SwiftUI

enum TokenChartInteractionPolicy: Equatable {
    case pan(CGFloat)
    case zoom(Double)
    case passThrough

    static func scroll(
        precise: Bool,
        deltaX: CGFloat,
        deltaY: CGFloat
    ) -> TokenChartInteractionPolicy {
        if precise {
            guard abs(deltaX) > max(0.2, abs(deltaY)) else {
                return .passThrough
            }
            return .pan(deltaX)
        }
        guard abs(deltaY) > 0.01 else { return .passThrough }
        return .zoom(exp(Double(deltaY) * 0.08))
    }
}

enum TokenChartMagnificationPolicy {
    static func scale(for magnificationDelta: CGFloat) -> Double {
        min(1.25, max(0.75, 1 + Double(magnificationDelta)))
    }
}

struct TokenChartInputBridge: NSViewRepresentable {
    let onPan: @MainActor (CGFloat, CGFloat) -> Void
    let onZoom: @MainActor (Double, Double) -> Void
    let onHover: @MainActor (Double?) -> Void
    let onDraggingChanged: @MainActor (Bool) -> Void
    let onStep: @MainActor (Int) -> Void
    let onFocusChanged: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> TokenChartInputView {
        let view = TokenChartInputView()
        update(view)
        return view
    }

    func updateNSView(_ nsView: TokenChartInputView, context: Context) {
        update(nsView)
    }

    static func dismantleNSView(
        _ nsView: TokenChartInputView,
        coordinator: ()
    ) {
        nsView.invalidateInputLifecycle()
    }

    private func update(_ view: TokenChartInputView) {
        view.onPan = onPan
        view.onZoom = onZoom
        view.onHover = onHover
        view.onDraggingChanged = onDraggingChanged
        view.onStep = onStep
        view.onFocusChanged = onFocusChanged
    }
}

@MainActor
final class TokenChartInputView: NSView {
    var onPan: ((CGFloat, CGFloat) -> Void)?
    var onZoom: ((Double, Double) -> Void)?
    var onHover: ((Double?) -> Void)?
    var onDraggingChanged: ((Bool) -> Void)?
    var onStep: ((Int) -> Void)?
    var onFocusChanged: ((Bool) -> Void)?
    private var trackingAreaReference: NSTrackingArea?
    private var lastDragPoint: NSPoint?
    private var hasDragged = false
    private var isScrolling = false
    private weak var gestureWindow: NSWindow?
    private var magnificationRecognizer: NSMagnificationGestureRecognizer?

    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        reinstallMagnificationRecognizer()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        reinstallMagnificationRecognizer()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window !== gestureWindow else { return }
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        gestureWindow = window
        if let window {
            reinstallMagnificationRecognizer()
            updateTrackingAreas()
            NotificationCenter.default.addObserver(
                self, selector: #selector(cancelInteraction),
                name: NSWindow.didResignKeyNotification, object: window)
        }
    }

    @objc private func cancelInteraction() {
        // A switch to another app can swallow the final mouseUp/scroll phase.
        hasDragged = false
        isScrolling = false
        lastDragPoint = nil
        onDraggingChanged?(false)
        onHover?(nil)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        onFocusChanged?(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        onFocusChanged?(false)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty else {
            return super.keyDown(with: event)
        }
        switch event.specialKey {
        case .leftArrow: onStep?(-1)
        case .rightArrow: onStep?(1)
        default: super.keyDown(with: event)
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // .inVisibleRect already resizes the area with its view.
        guard trackingAreaReference == nil else { return }
        let trackingArea = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
            owner: self)
        addTrackingArea(trackingArea)
        trackingAreaReference = trackingArea
    }

    override func mouseEntered(with event: NSEvent) {
        onHover?(anchorFraction(for: event))
    }

    override func scrollWheel(with event: NSEvent) {
        let phase = event.phase.union(event.momentumPhase)
        if isScrolling, !phase.intersection([.ended, .cancelled]).isEmpty {
            isScrolling = false
            onDraggingChanged?(false)
        }
        switch TokenChartInteractionPolicy.scroll(
            precise: event.hasPreciseScrollingDeltas,
            deltaX: event.scrollingDeltaX,
            deltaY: event.scrollingDeltaY
        ) {
        case .pan(let delta):
            if !isScrolling, !phase.intersection([.began, .changed]).isEmpty {
                isScrolling = true
                onDraggingChanged?(true)
            }
            onPan?(delta, bounds.width)
        case .zoom(let scale):
            onZoom?(scale, anchorFraction(for: event))
        case .passThrough:
            super.scrollWheel(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        lastDragPoint = convert(event.locationInWindow, from: nil)
        hasDragged = false
        onHover?(anchorFraction(for: event))
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let previous = lastDragPoint else { return }
        // Preserve a click (and the selected preset) through minor hand movement.
        if !hasDragged {
            guard abs(point.x - previous.x) >= 3 else { return }
            hasDragged = true
            onDraggingChanged?(true)
        }
        onPan?(point.x - previous.x, bounds.width)
        lastDragPoint = point
    }

    override func mouseUp(with event: NSEvent) {
        lastDragPoint = nil
        if hasDragged { onDraggingChanged?(false) }
        hasDragged = false
        let point = convert(event.locationInWindow, from: nil)
        onHover?(bounds.contains(point) ? anchorFraction(for: point) : nil)
    }

    @objc private func handleMagnification(_ recognizer: NSMagnificationGestureRecognizer) {
        switch recognizer.state {
        case .began:
            onDraggingChanged?(true)
            recognizer.magnification = 0
        case .changed:
            let delta = recognizer.magnification
            guard abs(delta) > 0.0001 else { return }
            onZoom?(
                TokenChartMagnificationPolicy.scale(for: delta),
                anchorFraction(for: recognizer.location(in: self)))
            recognizer.magnification = 0
        case .ended, .cancelled, .failed:
            onDraggingChanged?(false)
            onHover?(anchorFraction(for: recognizer.location(in: self)))
        default:
            break
        }
    }

    func reinstallMagnificationRecognizer() {
        if let magnificationRecognizer {
            removeGestureRecognizer(magnificationRecognizer)
        }
        let recognizer = NSMagnificationGestureRecognizer(
            target: self,
            action: #selector(handleMagnification(_:)))
        magnificationRecognizer = recognizer
        addGestureRecognizer(recognizer)
    }

    func invalidateInputLifecycle() {
        // SwiftUI resets the external interaction flag from onDisappear.
        // Avoid mutating SwiftUI state synchronously during dismantle.
        onDraggingChanged = nil
        onFocusChanged = nil
        onStep = nil
        onPan = nil
        onZoom = nil
        onHover = nil
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        if let trackingAreaReference { removeTrackingArea(trackingAreaReference) }
        trackingAreaReference = nil
        if let magnificationRecognizer {
            removeGestureRecognizer(magnificationRecognizer)
        }
        magnificationRecognizer = nil
        gestureWindow = nil
        lastDragPoint = nil
        hasDragged = false
        isScrolling = false
    }

    var magnificationRecognizerForTesting: NSMagnificationGestureRecognizer? {
        magnificationRecognizer
    }

    override func mouseMoved(with event: NSEvent) {
        onHover?(anchorFraction(for: event))
    }

    override func mouseExited(with event: NSEvent) {
        onHover?(nil)
    }

    private func anchorFraction(for event: NSEvent) -> Double {
        let point = convert(event.locationInWindow, from: nil)
        return anchorFraction(for: point)
    }

    private func anchorFraction(for point: NSPoint) -> Double {
        guard bounds.width > 1 else { return 0.5 }
        return min(1, max(0, Double(point.x / bounds.width)))
    }
}
