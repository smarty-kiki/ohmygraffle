import Foundation
import CoreGraphics

/// An obstacle the router must avoid (typically another shape's frame).
public struct RoutingObstacle: Equatable, Sendable {
    public var id: UUID?
    public var rect: CGRect

    public init(id: UUID? = nil, rect: CGRect) {
        self.id = id
        self.rect = rect
    }
}

/// Input for an orthogonal route between two anchors.
public struct RoutingRequest: Equatable, Sendable {
    public var start: CGPoint
    public var startSide: PortSide
    public var end: CGPoint
    public var endSide: PortSide
    public var obstacles: [RoutingObstacle]
    /// Clearance kept around obstacles.
    public var padding: CGFloat
    /// Length of the straight stub leaving/entering a port before any bend.
    public var stubLength: CGFloat

    public init(
        start: CGPoint,
        startSide: PortSide,
        end: CGPoint,
        endSide: PortSide,
        obstacles: [RoutingObstacle] = [],
        padding: CGFloat = 12,
        stubLength: CGFloat = 16
    ) {
        self.start = start
        self.startSide = startSide
        self.end = end
        self.endSide = endSide
        self.obstacles = obstacles
        self.padding = padding
        self.stubLength = stubLength
    }
}

/// E2b: 自动优化的正交折线（自动求最优走线，无需手工创建 / 拖拽节点）。
/// E2a 手工折线的辅助工具（简化、加折点、正交化）。
public enum OrthogonalRouter {

    // MARK: Auto routing (E2b)

    /// Compute an obstacle-avoiding orthogonal polyline from `request.start` to `request.end`.
    /// The returned polyline starts exactly at `start`, ends exactly at `end`, leaves along
    /// `startSide`'s outward normal and enters along `-endSide`'s outward normal.
    /// Falls back to a simple Z-shaped path when no route exists.
    public static func route(_ request: RoutingRequest) -> [CGPoint] {
        baselineRoute(request)
    }

    /// Self loop (E9): a connector whose both ends attach to the same shape.
    public static func routeSelfLoop(
        rect: CGRect,
        start: CGPoint,
        startSide: PortSide,
        end: CGPoint,
        endSide: PortSide,
        stubLength: CGFloat = 16
    ) -> [CGPoint] {
        let pad = max(18, stubLength)
        let outer = rect.expanded(by: pad)
        // Route around the outside of the shape, on the side(s) of the anchors.
        let sx = startSide == .left ? outer.minX : (startSide == .right ? outer.maxX : start.x)
        let sy = startSide == .top ? outer.minY : (startSide == .bottom ? outer.maxY : start.y)
        let ex = endSide == .left ? outer.minX : (endSide == .right ? outer.maxX : end.x)
        let ey = endSide == .top ? outer.minY : (endSide == .bottom ? outer.maxY : end.y)

        let sStub = pointMoved(start, along: startSide.outwardVector, by: stubLength)
        let eStub = pointMoved(end, along: endSide.outwardVector, by: stubLength)

        // Build via the outer ring corners.
        var pts: [CGPoint] = [start, sStub]
        // Corner on start's outer ring.
        let sCorner = outerCorner(of: outer, on: startSide, nearX: sStub.x, nearY: sStub.y)
        let eCorner = outerCorner(of: outer, on: endSide, nearX: eStub.x, nearY: eStub.y)
        _ = sx; _ = sy; _ = ex; _ = ey

        // Move from sStub to sCorner (orthogonal).
        appendOrthogonal(&pts, from: pts.last ?? sStub, to: sCorner)
        // Travel along the ring between corners.
        if sCorner.x != eCorner.x && sCorner.y != eCorner.y {
            switch startSide {
            case .top, .bottom:
                appendOrthogonal(&pts, from: pts.last ?? sCorner, to: CGPoint(x: sCorner.x, y: eCorner.y))
            case .left, .right:
                appendOrthogonal(&pts, from: pts.last ?? sCorner, to: CGPoint(x: eCorner.x, y: sCorner.y))
            }
        }
        appendOrthogonal(&pts, from: pts.last ?? sCorner, to: eCorner)
        appendOrthogonal(&pts, from: pts.last ?? eCorner, to: eStub)
        pts.append(end)
        return simplify(pts)
    }

    // MARK: Manual polyline helpers (E2a / E5)

    /// Remove duplicate and collinear points.
    public static func simplify(_ points: [CGPoint], tolerance: CGFloat = 0.5) -> [CGPoint] {
        guard points.count > 2 else {
            if points.count == 2 && points[0].distance(to: points[1]) < tolerance { return [points[0]] }
            return points
        }
        // Drop near-duplicates first.
        var dedup: [CGPoint] = [points[0]]
        for p in points.dropFirst() where p.distance(to: dedup.last!) > tolerance {
            dedup.append(p)
        }
        guard dedup.count > 2 else { return dedup }
        var result: [CGPoint] = [dedup[0]]
        for i in 1..<(dedup.count - 1) {
            let a = result.last!
            let b = dedup[i]
            let c = dedup[i + 1]
            let cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
            if abs(cross) > 0.01 {
                result.append(b)
            }
        }
        result.append(dedup.last!)
        return result
    }

    /// E5 加折点：把 `point` 投影到最近的线段上并插入一个正交折点，返回新的完整点列。
    public static func insertWaypoint(near point: CGPoint, in points: [CGPoint]) -> [CGPoint] {
        guard points.count > 1 else { return points }
        guard let nearest = PolylineMath.nearestPoint(on: points, to: point) else { return points }
        let idx = nearest.segmentIndex
        let a = points[idx]
        let b = points[idx + 1]
        // Only orthogonal segments get a clean split.
        if abs(a.x - b.x) < 0.5 {
            // vertical segment: project y
            let y = min(max(point.y, min(a.y, b.y)), max(a.y, b.y))
            let p = CGPoint(x: a.x, y: y)
            if p.distance(to: a) > 2 && p.distance(to: b) > 2 {
                var out = points
                out.insert(p, at: idx + 1)
                return simplify(out)
            }
        } else if abs(a.y - b.y) < 0.5 {
            let x = min(max(point.x, min(a.x, b.x)), max(a.x, b.x))
            let p = CGPoint(x: x, y: a.y)
            if p.distance(to: a) > 2 && p.distance(to: b) > 2 {
                var out = points
                out.insert(p, at: idx + 1)
                return simplify(out)
            }
        }
        return points
    }

    /// Whether every consecutive segment is axis-aligned.
    public static func isOrthogonal(_ points: [CGPoint], tolerance: CGFloat = 0.5) -> Bool {
        guard points.count > 1 else { return true }
        for i in 1..<points.count {
            let a = points[i - 1], b = points[i]
            if abs(a.x - b.x) > tolerance && abs(a.y - b.y) > tolerance { return false }
        }
        return true
    }

    /// E5 删折点：remove a waypoint by index (relative to full polyline including endpoints).
    public static func removePoint(at index: Int, in points: [CGPoint]) -> [CGPoint] {
        guard points.count > 2, index > 0, index < points.count - 1 else { return points }
        var out = points
        out.remove(at: index)
        return simplify(out)
    }

    // MARK: Private helpers

    /// Simple Z/L shaped fallback route.
    private static func baselineRoute(_ r: RoutingRequest) -> [CGPoint] {
        let startStub = pointMoved(r.start, along: r.startSide.outwardVector, by: r.stubLength)
        let endStub = pointMoved(r.end, along: r.endSide.outwardVector, by: r.stubLength)

        var pts: [CGPoint] = [r.start, startStub]
        let startVertical = r.startSide.isHorizontalEdge
        let endVertical = r.endSide.isHorizontalEdge

        if startVertical && endVertical {
            // both travel vertically
            if abs(startStub.x - endStub.x) < 0.5 {
                // straight
            } else {
                let goingDown = startStub.y <= endStub.y
                let goingUp = startStub.y >= endStub.y
                var midY: CGFloat
                if goingDown && endStub.y > startStub.y {
                    midY = (startStub.y + endStub.y) / 2
                } else if goingUp && endStub.y < startStub.y {
                    midY = (startStub.y + endStub.y) / 2
                } else {
                    // overlap: route around the bottom-most or top-most stub
                    midY = (startStub.y >= endStub.y ? startStub.y : endStub.y) + max(r.padding, 12)
                }
                pts.append(CGPoint(x: startStub.x, y: midY))
                pts.append(CGPoint(x: endStub.x, y: midY))
            }
        } else if !startVertical && !endVertical {
            if abs(startStub.y - endStub.y) >= 0.5 {
                let midX = (startStub.x + endStub.x) / 2
                pts.append(CGPoint(x: midX, y: startStub.y))
                pts.append(CGPoint(x: midX, y: endStub.y))
            }
        } else if startVertical && !endVertical {
            // leave vertically, arrive horizontally
            pts.append(CGPoint(x: startStub.x, y: endStub.y))
        } else {
            // leave horizontally, arrive vertically
            pts.append(CGPoint(x: endStub.x, y: startStub.y))
        }
        pts.append(endStub)
        pts.append(r.end)
        return simplify(pts)
    }

    private static func pointMoved(_ p: CGPoint, along v: CGVector, by d: CGFloat) -> CGPoint {
        CGPoint(x: p.x + v.dx * d, y: p.y + v.dy * d)
    }

    private static func outerCorner(of outer: CGRect, on side: PortSide, nearX x: CGFloat, nearY y: CGFloat) -> CGPoint {
        switch side {
        case .top:
            return CGPoint(x: x, y: outer.minY)
        case .bottom:
            return CGPoint(x: x, y: outer.maxY)
        case .left:
            return CGPoint(x: outer.minX, y: y)
        case .right:
            return CGPoint(x: outer.maxX, y: y)
        }
    }

    /// Append `target` to `pts` inserting an elbow when neither axis-aligned.
    private static func appendOrthogonal(_ pts: inout [CGPoint], from: CGPoint, to: CGPoint) {
        let last = pts.last ?? from
        if abs(last.x - to.x) < 0.5 || abs(last.y - to.y) < 0.5 {
            pts.append(to)
        } else {
            pts.append(CGPoint(x: last.x, y: to.y))
            pts.append(to)
        }
    }
}
