import AppKit
import SwiftUI
import Testing
@testable import CodexUsageHUD

struct HUDEdgePlacementTests {
    private let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
    private let desktop = CGRect(x: 0, y: 59, width: 1728, height: 1025)

    @Test func topAndBottomShareTheDesktopBoundaryWithTheMenuAndDock() {
        let available = HUDWindowPlacement.usableFrame(screen: screen, visible: desktop)
        #expect(available == desktop)
        for edge in [HUDSnapEdge.bottom, .top] {
            for width: CGFloat in [204, 248, 343, 387] {
                for x: CGFloat in [0, 88, 533.5, 864, 1392, 1728] {
                    let rail = HUDWindowPlacement.frame(
                        size: CGSize(width: width, height: 48), edge: edge, midY: -500, visible: available, midX: x)
                    let detail = HUDWindowPlacement.frame(
                        size: CGSize(width: 360, height: 430), edge: edge, midY: rail.midY, visible: available,
                        midX: rail.midX)
                    let stage = rail.union(detail)
                    #expect(available.contains(stage))
                    #expect(rail.minX >= 6 && rail.maxX <= 1722)
                    for frame in [rail, detail] {
                        #expect(HUDWindowPlacement.gap(frame, edge: edge, visible: available) == 0)
                        #expect(edge == .bottom ? frame.minY == 59 : frame.maxY == 1084)
                    }
                    let from = HUDWindowPlacement.contentRect(window: rail, canvas: stage, shoulder: 24, edge: edge)
                    let to = HUDWindowPlacement.contentRect(window: detail, canvas: stage, shoulder: 0, edge: edge)
                    #expect(from.width == width - 48 && from.height == 48)
                    #expect(stage.minX + from.midX == rail.midX)
                    #expect(edge == .top ? from.minY == to.minY : from.maxY == to.maxY)
                    let restored = HUDWindowPlacement.frame(
                        size: rail.size, edge: edge, midY: detail.midY, visible: available, midX: rail.midX)
                    #expect(restored == rail)
                }
            }
        }
    }

    @Test func autoHiddenBarsLeaveTheirActivationStripsFreeOnExternalDisplays() {
        for origin in [CGPoint.zero, CGPoint(x: -1920, y: -1080), CGPoint(x: 5120, y: 900)] {
            let display = CGRect(origin: origin, size: CGSize(width: 1920, height: 1080))
            for inset: CGFloat in [0, 1, 4, 60, 113] {
                let visible = display.insetBy(dx: 0, dy: inset)
                let available = HUDWindowPlacement.usableFrame(screen: display, visible: visible)
                #expect(visible.contains(available))
                #expect(available.minY == display.minY + max(inset, 4))
                #expect(available.maxY == display.maxY - max(inset, 4))
            }
        }
    }

    @Test func sideDocksAndCornerDraggingStayWithinTheUsableDisplay() {
        for offset: CGFloat in [0, 92] {
            let usable = CGRect(x: offset, y: 0, width: 1636, height: 1084)
            let visible = HUDWindowPlacement.usableFrame(screen: screen, visible: usable)
            for edge in HUDSnapEdge.allCases {
                let size = edge.isHorizontal ? CGSize(width: 387, height: 48) : CGSize(width: 48, height: 342)
                let rail = HUDWindowPlacement.frame(size: size, edge: edge, midY: 0, visible: visible, midX: 0)
                #expect(usable.contains(rail))
                for corner in [CGPoint(x: -200, y: -100), CGPoint(x: 2000, y: 1400)] {
                    let clamped = HUDWindowPlacement.clampedOrigin(corner, size: size, visible: visible)
                    #expect(visible.contains(CGRect(origin: clamped, size: size)))
                }
            }
        }
    }

    @Test func pointerChoosesAllFourEdgesEvenWhenDraggedPastTheDock() {
        for (p, edge) in [(CGPoint(x: 5, y: 360), HUDSnapEdge.left), (CGPoint(x: 1720, y: 732), .right),
                          (CGPoint(x: 486, y: 1070), .top), (CGPoint(x: 500, y: 70), .bottom),
                          (CGPoint(x: 630, y: 0), .bottom), (CGPoint(x: 1640, y: 1116), .top)] {
            for initial in HUDSnapEdge.allCases {
                #expect(HUDWindowPlacement.snapEdge(at: p, visible: desktop, current: initial) == edge)
            }
        }
    }

    @Test func centerAndAmbiguousCornersPreserveTheDragAxis() {
        for point in [CGPoint(x: 8, y: 64), CGPoint(x: 1720, y: 1074), CGPoint(x: 550, y: 230)] {
            for edge in HUDSnapEdge.allCases {
                #expect(HUDWindowPlacement.snapEdge(at: point, visible: desktop, current: edge).isHorizontal == edge.isHorizontal)
            }
        }
    }

    @Test func movingABottomHeaderSidewaysOnShortScreensDoesNotFlipItToTheTop() {
        for height: CGFloat in [460, 600, 800, 900] {
            let area = CGRect(x: -1440, y: 62, width: 1440, height: height)
            let panel = CGRect(x: -886, y: area.minY, width: 360, height: 430)
            let press = CGPoint(x: panel.minX + 55, y: panel.maxY - 22)
            for dx: CGFloat in [-150, -5, 5, 150] {
                for dy: CGFloat in [-2, 0, 3, 11] {
                    let point = CGPoint(x: press.x + dx, y: press.y + dy)
                    #expect(HUDWindowPlacement.detailEdge(
                        at: point, from: press, panel: panel.offsetBy(dx: dx, dy: max(0, dy)),
                        visible: area, current: .bottom) == .bottom)
                }
            }
            let top = CGPoint(x: press.x, y: area.maxY - 18)
            #expect(HUDWindowPlacement.detailEdge(
                at: top, from: press, panel: panel.offsetBy(dx: 0, dy: area.maxY - panel.maxY),
                visible: area, current: .bottom) == .top)
        }
    }

    @Test func deliberateDetailDropsStillReachAllFourEdges() {
        let panel = CGRect(x: 710, y: 480, width: 360, height: 430)
        let press = CGPoint(x: panel.minX + 40, y: panel.maxY - 21)
        let destinations: [(HUDSnapEdge, CGPoint)] = [
            (.bottom, CGPoint(x: desktop.midX, y: desktop.minY + 8)),
            (.top, CGPoint(x: desktop.midX, y: desktop.maxY - 8)),
            (.left, CGPoint(x: desktop.minX + 8, y: desktop.midY)),
            (.right, CGPoint(x: desktop.maxX - 8, y: desktop.midY))
        ]
        for (edge, pointer) in destinations {
            for original in HUDSnapEdge.allCases {
                #expect(HUDWindowPlacement.detailEdge(
                    at: pointer, from: press, panel: panel, visible: desktop, current: original) == edge)
            }
        }
    }

    @Test func projectedRailMatchesTheActualReturnPointAcrossDisplays() {
        for area in [desktop, desktop.offsetBy(dx: -1728, dy: -1100)] {
            for edge in HUDSnapEdge.allCases {
                let content = edge.isHorizontal ? CGSize(width: 339, height: 48) : CGSize(width: 48, height: 294)
                let panel = CGRect(x: area.midX - 90, y: area.midY - 120, width: 360, height: 430)
                let pivots: [CGPoint?] = [nil, area.origin, CGPoint(x: area.maxX + 30, y: area.maxY + 50)]
                for pivot in pivots {
                    let target = HUDWindowPlacement.dropTarget(
                        edge: edge, contentSize: content, visible: area, panel: panel, pivot: pivot)
                    #expect(area.contains(target.frame))
                    #expect(HUDWindowPlacement.gap(target.frame, edge: edge, visible: area) == 0)
                    #expect(target.frame.size == (edge.isHorizontal
                        ? CGSize(width: 387, height: 48) : CGSize(width: 48, height: 342)))
                    let returned = HUDWindowPlacement.frame(
                        size: target.frame.size, edge: edge, midY: target.frame.midY, visible: area, midX: target.frame.midX)
                    #expect(returned == target.frame)
                }
            }
        }
    }

    @Test func resizingKeepsTheTitleOrTheDockAnchorInPlace() {
        let detached = CGRect(x: 340, y: 571, width: 360, height: 430)
        let docked = CGRect(x: 340, y: desktop.minY, width: 360, height: 430)
        for height: CGFloat in [228, 430, 620, 680] {
            let size = CGSize(width: 360, height: height)
            let resized = HUDWindowPlacement.resizedDetail(detached, size: size, edge: .right, visible: desktop)
            #expect(desktop.contains(resized))
            #expect(resized.maxY == detached.maxY && resized.minX == detached.minX)
            let bottom = HUDWindowPlacement.resizedDetail(docked, size: size, edge: .bottom, visible: desktop)
            #expect(desktop.contains(bottom))
            #expect(bottom.origin == docked.origin)
        }
    }

    @Test func nearlyFullHeightDetailsDoNotInvadeAutoHiddenBarStrips() {
        let small = CGRect(x: 0, y: -688, width: 1280, height: 688)
        let available = HUDWindowPlacement.usableFrame(screen: small, visible: small)
        for edge in [HUDSnapEdge.left, .right] {
            let detail = HUDWindowPlacement.frame(
                size: CGSize(width: 360, height: 676), edge: edge, midY: 5, visible: available)
            #expect(available.contains(detail))
        }
    }

    @Test func hoverOnlyDismissesAfterAnUnprotectedPointerVisit() {
        var hover = HUDHoverSession()
        #expect(HUDWindowMotion.collapseDelay == .milliseconds(560))
        #expect(!hover.allowsCollapse(inside: false, protected: false, assistiveInput: false))
        hover.visit()
        #expect(!hover.allowsCollapse(inside: true, protected: false, assistiveInput: false))
        #expect(!hover.allowsCollapse(inside: false, protected: true, assistiveInput: false))
        #expect(!hover.allowsCollapse(inside: false, protected: false, assistiveInput: true))
        #expect(hover.allowsCollapse(inside: false, protected: false, assistiveInput: false))
        hover.mouseDown()
        #expect(!hover.allowsCollapse(inside: false, protected: false, assistiveInput: false))
        hover.mouseUp()
        #expect(hover.allowsCollapse(inside: false, protected: false, assistiveInput: false))
        hover.keyboardInput()
        #expect(!hover.allowsCollapse(inside: false, protected: false, assistiveInput: false))
        hover.visit()
        #expect(hover.allowsCollapse(inside: false, protected: false, assistiveInput: false))
    }

    @MainActor @Test func previewCannotInterceptMouseOrKeyboard() {
        _ = NSApplication.shared
        let preview = HUDSnapPreview()
        defer { preview.close() }
        #expect(preview.ignoresMouseEvents)
        #expect(!preview.canBecomeKey && !preview.canBecomeMain)
        #expect(preview.styleMask.contains(.nonactivatingPanel))
        #expect(preview.isExcludedFromWindowsMenu)
        #expect(preview.animationBehavior == .none)
        #expect(!preview.isVisible)
    }

    @MainActor @Test func reversingAMorphReusesTheOriginalHostAndKeepsTheContour() throws {
        let stage = CGRect(x: 0, y: 0, width: 360, height: 430)
        let rail = CGRect(x: 312, y: 125, width: 48, height: 180)
        let canvas = HUDPanelCanvas(frame: stage)
        defer { canvas.reset() }
        canvas.install(AnyView(Text("Rail")), size: rail.size)
        let original = try #require(canvas.subviews.first)
        canvas.settle(size: stage.size, rect: rail, edge: .right, attached: true)
        canvas.install(AnyView(Text("Detail")), size: stage.size)
        canvas.morph(size: stage.size, from: rail, to: stage, fromEdge: .right, toEdge: .right,
                     fromAttachment: 1, collapsed: false, duration: 0.29)
        let larger = CGRect(x: -32, y: 0, width: 392, height: 448)
        let sample = canvas.sample(from: stage, to: larger, returningSize: rail.size)
        let path = try #require(sample.shape)
        #expect(larger.size.width == path.boundingBoxOfPath.maxX)
        #expect(path.boundingBoxOfPath.minY >= 18)
        canvas.install(AnyView(Text("Rail")), size: rail.size, reversing: true)
        canvas.settle(size: stage.size, rect: rail, edge: .right, attached: true)
        #expect(canvas.subviews.count == 1)
        #expect(canvas.subviews.first === original)
        #expect(original.alphaValue == 1)
        #expect(original.layer?.animationKeys()?.isEmpty ?? true)
    }
}
