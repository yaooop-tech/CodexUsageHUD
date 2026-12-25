import AppKit
import CoreGraphics
import QuartzCore
import SwiftUI

enum ActivityVisualTheme: String, Sendable, Hashable {
    case completion
    case thinking
    case attention
    case error

    init?(state: AgentActivityState) {
        switch state {
        case .idle:
            return nil
        case .unread:
            self = .completion
        case .thinking:
            self = .thinking
        case .attention:
            self = .attention
        case .error:
            self = .error
        }
    }

    func ringColors(light: Bool) -> IndicatorGradient {
        switch self {
        case .thinking:
            // Keep the original two blue spinner endpoints, including their
            // fractional sRGB components, independent of the quota palette.
            func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor {
                CGColor(srgbRed: r, green: g, blue: b, alpha: 1)
            }
            return light
                ? IndicatorGradient(trail: rgb(0.04, 0.22, 0.82), head: rgb(0, 0.50, 0.82))
                : IndicatorGradient(trail: rgb(0.02, 0.39, 1), head: rgb(0, 0.78, 0.96))
        case .attention:
            return UsageTint.low.gradient(light: light)
        case .error:
            return UsageTint.critical.gradient(light: light)
        case .completion:
            return UsageTint.healthy.gradient(light: light)
        }
    }
}

struct WindowVisibilityReader: NSViewRepresentable {
    @Binding var isVisible: Bool

    func makeNSView(context: Context) -> VisibilityView {
        let view = VisibilityView()
        view.visibility = $isVisible
        return view
    }

    func updateNSView(_ nsView: VisibilityView, context: Context) {
        nsView.visibility = $isVisible
    }

    static func dismantleNSView(_ nsView: VisibilityView, coordinator: Void) {
        nsView.detach()
    }

    // Observe the actual window attachment. A deferred lookup from makeNSView
    // can run before attachment, leaving the HUD permanently marked hidden.
    final class VisibilityView: NSView {
        var visibility: Binding<Bool>?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeObserver()
            guard let window, visibility != nil else { return }
            NotificationCenter.default.addObserver(
                self, selector: #selector(occlusionChanged(_:)),
                name: NSWindow.didChangeOcclusionStateNotification, object: window)
            publishVisibility()
        }

        func detach() {
            removeObserver()
            visibility = nil
        }

        private func removeObserver() {
            NotificationCenter.default.removeObserver(
                self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        }

        @objc private func occlusionChanged(_ notification: Notification) {
            publishVisibility()
        }

        private func publishVisibility() {
            DispatchQueue.main.async { [weak self] in
                guard let window = self?.window, let visibility = self?.visibility else { return }
                let visible = window.occlusionState.contains(.visible)
                if visible != visibility.wrappedValue {
                    visibility.wrappedValue = visible
                }
            }
        }
    }
}
