import SwiftUI

/// The same native drag region works in inactive windows and on macOS 14.
/// A drag consumes only its own mouse-up. The next click is immediately valid.
struct HUDDragHandle: NSViewRepresentable {
    var onClick: (() -> Void)?

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {
        view.onClick = onClick
    }

    final class Handle: NSView {
        var onClick: (() -> Void)?
        private var press: CGPoint?
        private var initialOrigin: CGPoint?
        private var owner: HUDWindowView? { window?.delegate as? HUDWindowView }

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            press = window.convertPoint(toScreen: event.locationInWindow)
            initialOrigin = nil
            owner?.setPressed(true)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window else { return }
            move(to: window.convertPoint(toScreen: event.locationInWindow))
        }

        private func move(to location: CGPoint) {
            guard let press, let window, let owner else { return }
            let delta = CGSize(width: location.x - press.x, height: press.y - location.y)
            if initialOrigin == nil {
                guard hypot(delta.width, delta.height) >= HUDWindowMotion.dragThreshold else { return }
                owner.beginDrag(at: press)
                initialOrigin = window.frame.origin
            }
            guard let initialOrigin else { return }
            owner.drag(to: HUDWindowPlacement.originAfterDrag(startOrigin: initialOrigin, translation: delta),
                       pointer: location)
        }

        override func mouseUp(with event: NSEvent) {
            guard press != nil, let window else { return }
            // AppKit can coalesce the final drag event. Drop at the release
            // position, never invoke the button after crossing the threshold.
            let location = window.convertPoint(toScreen: event.locationInWindow)
            move(to: location)
            press = nil
            owner?.setPressed(false)
            if initialOrigin != nil {
                initialOrigin = nil
                owner?.endDrag(at: location)
            } else if bounds.contains(convert(event.locationInWindow, from: nil)) {
                onClick?()
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil, press != nil {
                press = nil
                initialOrigin = nil
                owner?.setPressed(false)
                owner?.cancelDrag()
            }
            super.viewWillMove(toWindow: newWindow)
        }
    }
}
