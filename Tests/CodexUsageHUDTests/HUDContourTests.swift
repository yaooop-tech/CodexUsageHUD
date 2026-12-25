import AppKit
import Testing
@testable import CodexUsageHUD

struct HUDContourTests {
    @Test func shouldersStayInsideTheCanvasThroughoutSnapAndRebound() {
        for edge in HUDSnapEdge.allCases {
            let horizontal = edge.isHorizontal
            let lengths: [CGFloat] = horizontal ? [156, 200, 295, 339] : [153, 180, 267, 294]
            for length in lengths {
                let size = horizontal ? CGSize(width: length, height: 48) : CGSize(width: 48, height: length)
                let config = HUDPanelConfiguration(
                    contentSize: size, collapsed: true, light: false, reducesMotion: false, edge: edge)
                #expect(config.shoulder == 24)
                let canvas = CGRect(origin: .zero, size: config.windowSize)
                let panel = HUDWindowPlacement.contentRect(
                    window: canvas, canvas: canvas, shoulder: config.shoulder, edge: edge)
                #expect(panel.size == size)
                let attached = panel.insetBy(dx: horizontal ? -21 : 0, dy: horizontal ? 0 : -21)
                var previous = panel
                for step in 0 ... 111 {
                    let path = HUDContour.path(in: panel, edge: edge, attachment: CGFloat(step) / 100)
                    let bounds = path.boundingBoxOfPath
                    #expect(canvas.contains(bounds))
                    #expect(bounds.contains(previous))
                    #expect((horizontal ? bounds.height : bounds.width) == 48)
                    if step == 0 { #expect(bounds == panel) }
                    if step == 100 { #expect(bounds == attached) }
                    previous = bounds
                }
                let margin = horizontal ? previous.minX : previous.minY
                #expect(margin > 0.5 && margin < 1)
            }
        }
    }

    @Test func mirroredRailsAndDetailsUseMatchingMorphCommands() throws {
        let detail = CGRect(x: 0, y: 0, width: 360, height: 430)
        let regular = Outline(HUDContour.path(in: detail, edge: .right, attachment: 0))
        #expect(regular.curves.first?.first == CGPoint(x: 347, y: 0))
        for edge in [HUDSnapEdge.left, .right, .top, .bottom] {
            #expect(Outline(HUDContour.path(in: detail, edge: edge, attachment: 0)) == regular)
        }
        for height: CGFloat in [153, 180, 267, 294] {
            let panel = CGRect(x: 35, y: 84, width: 48, height: height)
            for amount: CGFloat in [0, 0.2, 13 / 34, 0.7, 1, 1.11] {
                let left = Outline(HUDContour.path(in: panel, edge: .left, attachment: amount))
                let right = Outline(HUDContour.path(in: panel, edge: .right, attachment: amount))
                #expect(left.commands == regular.commands)
                #expect(right.commands == regular.commands)
                try #require(left.curves.count == 12 && right.curves.count == 12)
                for (a, b) in zip(left.curves.joined(), right.curves.joined().reversed()) {
                    #expect(abs(a.x + b.x - 2 * panel.midX) < 1e-8)
                    #expect(abs(a.y - b.y) < 1e-8)
                }
            }
        }
    }

    @Test func topAndBottomReflectAcrossTheHorizontalAxisWithoutReorderingCorners() throws {
        let panel = CGRect(x: 35, y: 84, width: 295, height: 48)
        let regular = Outline(HUDContour.path(in: panel, edge: .right, attachment: 0))
        for amount: CGFloat in [0, 0.2, 13 / 34, 0.7, 1, 1.11] {
            let top = Outline(HUDContour.path(in: panel, edge: .top, attachment: amount))
            let bottom = Outline(HUDContour.path(in: panel, edge: .bottom, attachment: amount))
            #expect(top.commands == regular.commands)
            #expect(bottom.commands == regular.commands)
            try #require(top.curves.count == 12 && bottom.curves.count == 12)
            for half in [0..<6, 6..<12] {
                let upper = top.curves[half].joined()
                let lower = bottom.curves[half].joined().reversed()
                for (a, b) in zip(upper, lower) {
                    #expect(abs(a.x - b.x) < 1e-8)
                    #expect(abs(a.y + b.y - 2 * panel.midY) < 1e-8)
                }
            }
        }
    }

    @Test func attachedCornersMeetWithoutFlatEdgesOrCurvatureJumps() throws {
        let panel = CGRect(x: 0, y: 24, width: 48, height: 180)
        let outline = Outline(HUDContour.path(in: panel, edge: .right, attachment: 1))
        let curves = outline.curves
        try #require(curves.count == 12)
        #expect(curves[11].last == curves[0].first)
        #expect(curves[5].last == curves[6].first)
        #expect(curves[0].first == CGPoint(x: panel.midX, y: panel.minY))
        #expect(curves[2].last == CGPoint(x: panel.maxX, y: panel.minY - 21))
        checkCurvature(curves)
    }

    @Test func horizontalCornersJoinAtMidHeightAndExtendOnlyOnTheAttachedEdge() throws {
        let panel = CGRect(x: 24, y: 0, width: 200, height: 48)
        for edge in [HUDSnapEdge.top, .bottom] {
            let path = HUDContour.path(in: panel, edge: edge, attachment: 1)
            let curves = Outline(path).curves
            try #require(curves.count == 12)
            #expect(curves[2].last == curves[3].first)
            #expect(curves[8].last == curves[9].first)
            #expect(curves[2].last == CGPoint(x: panel.maxX, y: panel.midY))
            #expect(curves[8].last == CGPoint(x: panel.minX, y: panel.midY))
            let near: CGFloat = edge == .top ? panel.minY : panel.maxY
            #expect(curves[edge == .top ? 0 : 6].first == CGPoint(
                x: edge == .top ? panel.maxX + 21 : panel.minX - 21, y: near))
            checkCurvature(curves)
        }
    }

    private func checkCurvature(_ curves: [[CGPoint]]) {
        // Collinear endpoint handles give a horizontal or vertical tangent
        // with zero curvature, even where a corner bends the other way.
        for start in stride(from: 0, to: 12, by: 3) {
            let first = curves[start], last = curves[start + 2]
            let horizontal = start.isMultiple(of: 2)
            #expect(first.prefix(3).allSatisfy { horizontal ? $0.y == first[0].y : $0.x == first[0].x })
            #expect(last.suffix(3).allSatisfy { horizontal ? $0.x == last[3].x : $0.y == last[3].y })
            for index in start ... (start + 1) {
                let a = curves[index], b = curves[index + 1]
                for axis in [\CGPoint.x, \CGPoint.y] {
                    let p = a.map { $0[keyPath: axis] }, q = b.map { $0[keyPath: axis] }
                    #expect(abs((p[3] - p[2]) - (q[1] - q[0])) < 1e-8)
                    let secondIn = p[3] - 2 * p[2] + p[1]
                    let secondOut = q[2] - 2 * q[1] + q[0]
                    #expect(abs(secondIn - secondOut) < 1e-8)
                }
            }
        }
    }

    private struct Outline: Equatable {
        var commands: [CGPathElementType] = []
        var lineEnds: [CGPoint] = []
        var curves: [[CGPoint]] = []

        init(_ path: CGPath) {
            var previous = CGPoint.zero
            path.applyWithBlock { element in
                let type = element.pointee.type
                let points = element.pointee.points
                commands.append(type)
                switch type {
                case .moveToPoint, .addLineToPoint:
                    previous = points[0]
                    lineEnds.append(previous)
                case .addCurveToPoint:
                    curves.append([previous, points[0], points[1], points[2]])
                    previous = points[2]
                default: break
                }
            }
        }
    }
}
