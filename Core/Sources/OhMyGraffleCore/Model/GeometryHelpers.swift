import Foundation
import CoreGraphics

// MARK: - Point helpers

public extension CGPoint {
    static func + (lhs: CGPoint, rhs: CGPoint) -> CGPoint {
        CGPoint(x: lhs.x + rhs.x, y: lhs.y + rhs.y)
    }

    static func - (lhs: CGPoint, rhs: CGPoint) -> CGPoint {
        CGPoint(x: lhs.x - rhs.x, y: lhs.y - rhs.y)
    }

    static func * (lhs: CGPoint, rhs: CGFloat) -> CGPoint {
        CGPoint(x: lhs.x * rhs, y: lhs.y * rhs)
    }

    func distance(to other: CGPoint) -> CGFloat {
        hypot(x - other.x, y - other.y)
    }

    func offset(dx: CGFloat, dy: CGFloat) -> CGPoint {
        CGPoint(x: x + dx, y: y + dy)
    }
}

public extension CGVector {
    var length: CGFloat { hypot(dx, dy) }

    var normalized: CGVector {
        let len = length
        guard len > 0.0001 else { return CGVector(dx: 0, dy: 0) }
        return CGVector(dx: dx / len, dy: dy / len)
    }
}

// MARK: - Rect helpers

public extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }

    var topLeft: CGPoint { CGPoint(x: minX, y: minY) }
    var topRight: CGPoint { CGPoint(x: maxX, y: minY) }
    var bottomLeft: CGPoint { CGPoint(x: minX, y: maxY) }
    var bottomRight: CGPoint { CGPoint(x: maxX, y: maxY) }

    /// Midpoint of one of the four edges.
    func edgeMidpoint(_ side: PortSide) -> CGPoint {
        switch side {
        case .top: return CGPoint(x: midX, y: minY)
        case .bottom: return CGPoint(x: midX, y: maxY)
        case .left: return CGPoint(x: minX, y: midY)
        case .right: return CGPoint(x: maxX, y: midY)
        }
    }

    init(center: CGPoint, size: CGSize) {
        self.init(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    }

    init?(bounding points: [CGPoint]) {
        guard let first = points.first else { return nil }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points.dropFirst() {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        if maxX - minX < 0.0001 { maxX = minX + 0.0001 }
        if maxY - minY < 0.0001 { maxY = minY + 0.0001 }
        self.init(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Bounding box that contains both rects even if one is null.
    func unionNonEmpty(_ other: CGRect) -> CGRect {
        if isNull || isEmpty { return other }
        if other.isNull || other.isEmpty { return self }
        return union(other)
    }

    func expanded(by amount: CGFloat) -> CGRect {
        insetBy(dx: -amount, dy: -amount)
    }

    var corners: [CGPoint] { [topLeft, topRight, bottomRight, bottomLeft] }
}

public extension CGSize {
    var half: CGSize { CGSize(width: width / 2, height: height / 2) }
}

// MARK: - Polyline helpers

public enum PolylineMath {
    /// Total length of a polyline.
    public static func length(_ points: [CGPoint]) -> CGFloat {
        guard points.count > 1 else { return 0 }
        var total: CGFloat = 0
        for i in 1..<points.count { total += points[i - 1].distance(to: points[i]) }
        return total
    }

    /// Walk along the polyline by `distance` from the start and return the point (clamped to ends).
    public static func pointAlong(_ points: [CGPoint], distance: CGFloat) -> CGPoint {
        guard let first = points.first else { return .zero }
        guard points.count > 1 else { return first }
        var remaining = max(0, distance)
        for i in 1..<points.count {
            let a = points[i - 1], b = points[i]
            let seg = a.distance(to: b)
            if remaining <= seg || i == points.count - 1 {
                guard seg > 0.0001 else { return b }
                let t = min(1, max(0, remaining / seg))
                return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            }
            remaining -= seg
        }
        return points.last ?? first
    }

    /// Direction (unit vector) of the polyline at `distance` from the start.
    public static func directionAlong(_ points: [CGPoint], distance: CGFloat) -> CGVector {
        guard points.count > 1 else { return CGVector(dx: 1, dy: 0) }
        var remaining = max(0, distance)
        for i in 1..<points.count {
            let a = points[i - 1], b = points[i]
            let seg = a.distance(to: b)
            if remaining <= seg || i == points.count - 1 {
                return CGVector(dx: b.x - a.x, dy: b.y - a.y).normalized
            }
            remaining -= seg
        }
        return CGVector(dx: 1, dy: 0)
    }

    /// Shortest distance from `point` to the polyline segments.
    public static func distance(from point: CGPoint, toPolyline points: [CGPoint]) -> CGFloat {
        guard !points.isEmpty else { return .greatestFiniteMagnitude }
        guard points.count > 1 else { return point.distance(to: points[0]) }
        var best = CGFloat.greatestFiniteMagnitude
        for i in 1..<points.count {
            best = min(best, distance(from: point, toSegment: points[i - 1], points[i]))
        }
        return best
    }

    /// Distance from point to segment a-b.
    public static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        if len2 < 0.0001 { return p.distance(to: a) }
        var t = ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2
        t = min(1, max(0, t))
        let proj = CGPoint(x: a.x + dx * t, y: a.y + dy * t)
        return p.distance(to: proj)
    }

    /// Nearest point on polyline (returns point and distance from start along polyline).
    public static func nearestPoint(on points: [CGPoint], to p: CGPoint) -> (point: CGPoint, distanceAlong: CGFloat, segmentIndex: Int)? {
        guard points.count > 1 else { return nil }
        var bestDist = CGFloat.greatestFiniteMagnitude
        var bestPoint = points[0]
        var bestAlong: CGFloat = 0
        var bestSeg = 0
        var accumulated: CGFloat = 0
        for i in 1..<points.count {
            let a = points[i - 1], b = points[i]
            let dx = b.x - a.x, dy = b.y - a.y
            let len2 = dx * dx + dy * dy
            let segLen = sqrt(len2)
            var t: CGFloat = 0
            if len2 > 0.0001 {
                t = ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2
                t = min(1, max(0, t))
            }
            let proj = CGPoint(x: a.x + dx * t, y: a.y + dy * t)
            let dist = p.distance(to: proj)
            if dist < bestDist {
                bestDist = dist
                bestPoint = proj
                bestAlong = accumulated + segLen * t
                bestSeg = i - 1
            }
            accumulated += segLen
        }
        return (bestPoint, bestAlong, bestSeg)
    }
}
