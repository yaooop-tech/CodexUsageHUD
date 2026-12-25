import AppKit

enum HUDSnapEdge: String, CaseIterable {
    case left
    case right
    case top
    case bottom

    var isHorizontal: Bool { self == .top || self == .bottom }
}

struct HUDPanelConfiguration: Equatable {
    var contentSize: CGSize
    let collapsed: Bool
    let light: Bool
    let reducesMotion: Bool

    var edge: HUDSnapEdge = .right

    // The two shoulders extend parallel to the attached screen edge.
    static let railShoulder: CGFloat = 24
    var shoulder: CGFloat { collapsed ? Self.railShoulder : 0 }
    var windowSize: CGSize {
        CGSize(width: contentSize.width + (edge.isHorizontal ? 2 * shoulder : 0),
               height: contentSize.height + (edge.isHorizontal ? 0 : 2 * shoulder))
    }

    static func fill(light: Bool) -> NSColor {
        light
            ? NSColor(srgbRed: 0.985, green: 0.987, blue: 0.993, alpha: 1)
            : NSColor(srgbRed: 0.04, green: 0.04, blue: 0.05, alpha: 1)
    }
}

enum HUDWindowMotion {
    static let collapseDelay: Duration = .milliseconds(560)
    static let dragThreshold: CGFloat = 4

    static func duration(isCollapsed: Bool, reducesMotion: Bool) -> TimeInterval {
        reducesMotion ? 0 : (isCollapsed ? 0.23 : 0.29)
    }

    static func snapDuration(distance: CGFloat, reducesMotion: Bool) -> TimeInterval {
        reducesMotion ? 0 : 0.17 + min(0.14, distance / 3_200)
    }

    static func snapProgress(_ t: CGFloat) -> CGFloat {
        let x = min(1, max(0, t))
        return 1 - pow(1 - x, 3)
    }

    static func attachment(distance: CGFloat) -> CGFloat {
        let x = max(0, min(1, 1 - distance / 24))
        return x * x * (3 - 2 * x)
    }
}

/// Automatic dismissal is armed by visiting the details with a pointer.
/// An accessibility action or keyboard command can open them from anywhere.
struct HUDHoverSession {
    private var pointerDriven = false
    private var pressed = false

    mutating func visit() { pointerDriven = true }
    mutating func keyboardInput() { pointerDriven = false }
    mutating func mouseDown() {
        visit()
        pressed = true
    }
    mutating func mouseUp() { pressed = false }

    func allowsCollapse(inside: Bool, protected: Bool, assistiveInput: Bool) -> Bool {
        pointerDriven && !pressed && !inside && !protected && !assistiveInput
    }
}

struct HUDDropTarget: Equatable {
    let edge: HUDSnapEdge
    let frame: CGRect
}

enum HUDWindowPlacement {
    static func originAfterDrag(startOrigin: CGPoint, translation: CGSize) -> CGPoint {
        CGPoint(x: startOrigin.x + translation.width, y: startOrigin.y - translation.height)
    }

    static func anchoredX(
        edge: HUDSnapEdge, width: CGFloat, visibleFrame: NSRect, contentInsets: NSEdgeInsets = NSEdgeInsets()
    ) -> CGFloat {
        switch edge {
        case .left: visibleFrame.minX - contentInsets.left
        case .right: visibleFrame.maxX - width + contentInsets.right
        case .top, .bottom: visibleFrame.midX - width / 2
        }
    }

    static func collapsedRailMidY(
        savedRailMidY: Double, currentWindowMidY: CGFloat, visibleFrame: NSRect, railHeight: CGFloat
    ) -> CGFloat {
        let preferred = savedRailMidY != 0 ? CGFloat(savedRailMidY) : currentWindowMidY
        return min(max(preferred, visibleFrame.minY + railHeight / 2), visibleFrame.maxY - railHeight / 2)
    }

    // visibleFrame accounts for the current Dock, menu bar and camera
    // housing. Preserve a small system activation strip when bars hide.
    static func usableFrame(screen: CGRect, visible: CGRect) -> CGRect {
        visible.intersection(screen.insetBy(dx: 0, dy: 4))
    }

    static func frame(
        size: CGSize, edge: HUDSnapEdge, midY: CGFloat, visible: CGRect, midX: CGFloat? = nil
    ) -> CGRect {
        if edge.isHorizontal {
            let minX = visible.minX + 6
            let maxX = visible.maxX - size.width - 6
            let proposed = ((midX ?? visible.midX) - size.width / 2).rounded()
            let x = minX <= maxX ? min(max(proposed, minX), maxX) : visible.midX - size.width / 2
            let y = edge == .top ? visible.maxY - size.height : visible.minY
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
        // A detail can fill the usable height on a short display after
        // subtracting the Dock and menu activation strips.
        let margin = min(6, max(0, (visible.height - size.height) / 2))
        let available = visible.insetBy(dx: 0, dy: margin)
        let y = collapsedRailMidY(
            savedRailMidY: 0, currentWindowMidY: midY, visibleFrame: available, railHeight: size.height)
        return CGRect(
            x: anchoredX(edge: edge, width: size.width, visibleFrame: available),
            y: (y - size.height / 2).rounded(), width: size.width, height: size.height)
    }

    // The pointer determines the target, not a tall or wide window's leading
    // corner. In the middle of the screen preserve the current axis. Near a
    // corner a small bias prevents a sideways drag from unexpectedly turning.
    static func snapEdge(at point: CGPoint, visible: CGRect, current: HUDSnapEdge) -> HUDSnapEdge {
        let side: HUDSnapEdge = point.x < visible.midX ? .left : .right
        let end: HUDSnapEdge = point.y < visible.midY ? .bottom : .top
        let dx = max(0, min(point.x - visible.minX, visible.maxX - point.x))
        let dy = max(0, min(point.y - visible.minY, visible.maxY - point.y))
        let zone = min(100, min(visible.width, visible.height) * 0.13)
        if current.isHorizontal {
            if dx <= zone && dx + 10 < dy { return side }
            return abs(point.y - visible.midY) < 10 ? current : end
        }
        if dy <= zone && dy + 10 < dx { return end }
        return abs(point.x - visible.midX) < 10 ? current : side
    }

    // A bottom panel's title may already be in the top half of the screen.
    // Require travel towards the new edge, then use the panel centre to cross
    // the current axis. An explicit drop at the far edge always wins.
    static func detailEdge(
        at point: CGPoint, from press: CGPoint, panel: CGRect, visible: CGRect, current: HUDSnapEdge
    ) -> HUDSnapEdge {
        let candidate = snapEdge(at: point, visible: visible, current: current)
        guard candidate != current else { return current }
        let travel = switch candidate {
        case .left: press.x - point.x
        case .right: point.x - press.x
        case .top: point.y - press.y
        case .bottom: press.y - point.y
        }
        guard travel >= 14 else { return current }
        if candidate.isHorizontal != current.isHorizontal { return candidate }
        let pointer = CGRect(origin: clampedOrigin(point, size: .zero, visible: visible), size: .zero)
        if gap(pointer, edge: candidate, visible: visible) <= 36 { return candidate }
        return gap(panel, edge: candidate, visible: visible) + 20 < gap(panel, edge: current, visible: visible)
            ? candidate : current
    }

    /// Share one projected geometry between the outline and the release.
    /// Turning a compact rail pivots about the pointer. A free detail panel
    /// instead remembers its own centre as the return point.
    static func dropTarget(
        edge: HUDSnapEdge, contentSize: CGSize, visible: CGRect, panel: CGRect, pivot: CGPoint?
    ) -> HUDDropTarget {
        let config = HUDPanelConfiguration(
            contentSize: contentSize, collapsed: true, light: false, reducesMotion: false, edge: edge)
        let target = frame(size: config.windowSize, edge: edge, midY: pivot?.y ?? panel.midY,
                           visible: visible, midX: pivot?.x ?? panel.midX)
        return HUDDropTarget(edge: edge, frame: target)
    }

    // A live detail resize (chart or reset pane) should not yank a freely
    // positioned window back to the nearest edge or move its title offscreen.
    static func resizedDetail(_ frame: CGRect, size: CGSize, edge: HUDSnapEdge, visible: CGRect) -> CGRect {
        let anchoredBottom = edge == .bottom && gap(frame, edge: edge, visible: visible) <= 1
        let x = edge == .right ? frame.maxX - size.width : frame.minX
        let y = anchoredBottom ? frame.minY : frame.maxY - size.height
        let origin = clampedOrigin(CGPoint(x: x, y: y), size: size, visible: visible)
        return CGRect(origin: origin, size: size)
    }

    static func gap(_ frame: CGRect, edge: HUDSnapEdge, visible: CGRect) -> CGFloat {
        switch edge {
        case .left: abs(frame.minX - visible.minX)
        case .right: abs(frame.maxX - visible.maxX)
        case .top: abs(frame.maxY - visible.maxY)
        case .bottom: abs(frame.minY - visible.minY)
        }
    }

    static func clampedOrigin(_ origin: CGPoint, size: CGSize, visible: CGRect) -> CGPoint {
        CGPoint(x: max(visible.minX, min(origin.x, visible.maxX - size.width)),
                y: max(visible.minY, min(origin.y, visible.maxY - size.height)))
    }

    // The screen origin is bottom-left and the layer canvas is flipped.
    static func contentRect(window: CGRect, canvas: CGRect, shoulder: CGFloat, edge: HUDSnapEdge = .right) -> CGRect {
        let rect = CGRect(x: window.minX - canvas.minX, y: canvas.maxY - window.maxY,
                          width: window.width, height: window.height)
        return edge.isHorizontal ? rect.insetBy(dx: shoulder, dy: 0) : rect.insetBy(dx: 0, dy: shoulder)
    }
}

/// Keep the same clockwise path commands for all edges and the detail panel.
/// At full attachment the short sides shrink to a point, joining
/// the outer corner directly to a reverse curve tangent to the screen.
enum HUDContour {
    static func path(in rect: CGRect, edge: HUDSnapEdge, attachment: CGFloat) -> CGPath {
        let p = CGMutablePath()
        let amount = min(1.11, max(0, attachment))
        let contact = min(1, amount)
        let halfThickness = (edge.isHorizontal ? rect.height : rect.width) / 2
        let shoulder = HUDPanelConfiguration.railShoulder
        let radius = min(13, rect.width / 2, rect.height / 2)
        let loose = radius * (1 - contact)
        let end = loose + halfThickness * contact
        let outer = loose + min(rect.width / 2, shoulder, rect.height / 2) * contact
        // Only the screen-side tip stretches on rebound. Its longest reach
        // is 21 × 1.11 = 23.31pt, inside the transparent 24pt margin.
        let tip = loose - min(halfThickness, shoulder - 3) * amount
        // Vary the inset on each side instead of rotating the path. Core
        // Animation can then pair the same corners even across a change of axis.
        let dx = edge.isHorizontal ? outer : end
        let dy = edge.isHorizontal ? end : outer
        let top = edge == .top ? tip : dx
        let bottom = edge == .bottom ? tip : dx
        let left = edge == .left ? tip : dy
        let right = edge == .right ? tip : dy
        let x = rect.minX, y = rect.minY, maxX = rect.maxX, maxY = rect.maxY
        p.move(to: CGPoint(x: x + top, y: y))
        p.addLine(to: CGPoint(x: maxX - top, y: y))
        corner(p, around: CGPoint(x: maxX, y: y), to: CGPoint(x: maxX, y: y + right))
        p.addLine(to: CGPoint(x: maxX, y: maxY - right))
        corner(p, around: CGPoint(x: maxX, y: maxY), to: CGPoint(x: maxX - bottom, y: maxY))
        p.addLine(to: CGPoint(x: x + bottom, y: maxY))
        corner(p, around: CGPoint(x: x, y: maxY), to: CGPoint(x: x, y: maxY - left))
        p.addLine(to: CGPoint(x: x, y: y + left))
        corner(p, around: CGPoint(x: x, y: y), to: CGPoint(x: x + top, y: y))
        p.closeSubpath()
        return p
    }

    /// Three cubic segments in a 48-unit square. The first and second
    /// differences agree at each internal knot. Three collinear points at
    /// each end bring curvature to zero before the next straight or inverse arc.
    private static func corner(_ path: CGMutablePath, around origin: CGPoint, to end: CGPoint) {
        let start = path.currentPoint
        let dx = (start.x - origin.x) / 48, dy = (start.y - origin.y) / 48
        let ex = (end.x - origin.x) / 48, ey = (end.y - origin.y) / 48
        func point(_ a: CGFloat, _ b: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + a * dx + b * ex, y: origin.y + a * dy + b * ey)
        }
        path.addCurve(to: point(25, 4), control1: point(44, 0), control2: point(34, 0))
        path.addCurve(to: point(4, 25), control1: point(16, 8), control2: point(8, 16))
        path.addCurve(to: end, control1: point(0, 34), control2: point(0, 44))
    }
}
