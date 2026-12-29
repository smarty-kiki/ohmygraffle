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
    ///
    /// Algorithm: A* / Dijkstra on a sparse Hanan-like grid built from the start/end stubs and
    /// the edges of every obstacle expanded by `padding` (plus an outer ring guaranteeing a way
    /// around everything). States are (grid node, travel direction); the cost is lexicographic
    /// `(bends, length)` so the route minimizes bends first and length second.
    public static func route(_ request: RoutingRequest) -> [CGPoint] {
        if request.start.distance(to: request.end) < 1e-6 {
            return [request.start]
        }

        let stub = max(0, request.stubLength)
        let startStub = pointMoved(request.start, along: request.startSide.outwardVector, by: stub)
        let endStub = pointMoved(request.end, along: request.endSide.outwardVector, by: stub)

        // The two stubs already touch: `start → startStub(=endStub) → end` is the whole route.
        if startStub.distance(to: endStub) < 1e-6 {
            return simplify([request.start, startStub, request.end])
        }

        let pad = max(0, request.padding)
        // 若某个障碍把起点/终点或端口 stub 包在内部（例如紧贴源/目标形状的其它形状，
        // 或目标形状本身就嵌套在泳道里），连接线无法避开它——直接忽略该不可避免的障碍，
        // 否则网格寻路必然失败并退化到全局网格 / 无避障 Z 形线（很慢）。
        let anchorPoints = [request.start, request.end, startStub, endStub]
        func containsStrictly(_ rect: CGRect, _ p: CGPoint) -> Bool {
            let eps: CGFloat = 1e-6
            return p.x > rect.minX + eps && p.x < rect.maxX - eps && p.y > rect.minY + eps && p.y < rect.maxY - eps
        }
        let expandedObstacles: [CGRect] = request.obstacles.compactMap { obstacle in
            // Expand first so that a zero-width/zero-height obstacle still reserves `padding`.
            let expanded = obstacle.rect.standardized.expanded(by: pad)
            return (expanded.width > 1e-6 && expanded.height > 1e-6) ? expanded : nil
        }.filter { rect in
            !anchorPoints.contains { containsStrictly(rect, $0) }
        }

        // 快速路径：先用简单 Z/L 走线尝试；无障碍阻挡时直接返回（绝大多数情况）。
        if let fast = fastRoute(request: request, startStub: startStub, endStub: endStub, obstacles: expandedObstacles) {
            return fast
        }

        // 局部障碍求解：只把起终点附近的障碍放进网格（大幅缩小 A* 网格规模）。
        // 解出后再用全部障碍校验；若穿过了远处障碍或局部无解，则退回全部障碍求解。
        if !expandedObstacles.isEmpty {
            let region = CGRect(bounding: [request.start, startStub, endStub, request.end])?
                .expanded(by: max(120, pad * 6))
            let localObstacles = expandedObstacles.filter { region?.intersects($0) ?? true }
            if localObstacles.count < expandedObstacles.count {
                if let middle = solveOnGrid(
                    request: request,
                    startStub: startStub,
                    endStub: endStub,
                    obstacles: localObstacles
                ) {
                    let simplified = simplify([request.start] + middle + [request.end])
                    if isOrthogonal(simplified), !pathHitsAnyObstacle(simplified, expandedObstacles) {
                        return simplified
                    }
                }
            }
        }

        if let middle = solveOnGrid(
            request: request,
            startStub: startStub,
            endStub: endStub,
            obstacles: expandedObstacles
        ) {
            let simplified = simplify([request.start] + middle + [request.end])
            if isOrthogonal(simplified) { return simplified }
        }

        // Fallback: ignore the obstacles and route on the same grid. The free outer ring
        // always yields a simple Z/L-shaped orthogonal route that still honours the stubs.
        if let middle = solveOnGrid(
            request: request,
            startStub: startStub,
            endStub: endStub,
            obstacles: []
        ) {
            let simplified = simplify([request.start] + middle + [request.end])
            if isOrthogonal(simplified) { return simplified }
        }

        return baselineRoute(request)
    }

    /// Self loop (E9): a connector whose both ends attach to the same shape.
    ///
    /// The loop runs along a ring offset outside `rect` (at least `stubLength` away from the
    /// shape's edges), taking the shorter way around the ring between the two anchors' sides.
    public static func routeSelfLoop(
        rect: CGRect,
        start: CGPoint,
        startSide: PortSide,
        end: CGPoint,
        endSide: PortSide,
        stubLength: CGFloat = 16
    ) -> [CGPoint] {
        let shape = rect.standardized
        let off = max(max(0, stubLength), 18)
        let outer = shape.expanded(by: off)

        func ringPoint(_ p: CGPoint, _ side: PortSide) -> CGPoint {
            switch side {
            case .top: return CGPoint(x: p.x, y: outer.minY)
            case .bottom: return CGPoint(x: p.x, y: outer.maxY)
            case .left: return CGPoint(x: outer.minX, y: p.y)
            case .right: return CGPoint(x: outer.maxX, y: p.y)
            }
        }

        func ringParam(_ p: CGPoint, _ side: PortSide) -> CGFloat {
            switch side {
            case .top: return p.x - outer.minX
            case .right: return outer.width + (p.y - outer.minY)
            case .bottom: return outer.width + outer.height + (outer.maxX - p.x)
            case .left: return outer.width * 2 + outer.height + (outer.maxY - p.y)
            }
        }

        // Degenerate: both anchors are the very same point on the same side. Leave along the
        // normal, bulge out sideways (towards the nearer side) and come back along the boundary.
        if start.distance(to: end) < 1e-6 && startSide == endSide {
            switch startSide {
            case .top, .bottom:
                let outerY = startSide == .top ? outer.minY : outer.maxY
                let goRight = start.x >= shape.midX
                let lateralX = goRight ? (shape.maxX + off) : (shape.minX - off)
                return simplify([
                    start,
                    CGPoint(x: start.x, y: outerY),
                    CGPoint(x: lateralX, y: outerY),
                    CGPoint(x: lateralX, y: end.y),
                    end
                ])
            case .left, .right:
                let outerX = startSide == .left ? outer.minX : outer.maxX
                let goDown = start.y >= shape.midY
                let lateralY = goDown ? (shape.maxY + off) : (shape.minY - off)
                return simplify([
                    start,
                    CGPoint(x: outerX, y: start.y),
                    CGPoint(x: outerX, y: lateralY),
                    CGPoint(x: end.x, y: lateralY),
                    end
                ])
            }
        }

        let sRing = ringPoint(start, startSide)
        let eRing = ringPoint(end, endSide)

        var points: [CGPoint] = [start]
        let perimeter = 2 * (outer.width + outer.height)
        if perimeter > 1e-6 {
            let t1 = ringParam(sRing, startSide)
            let t2 = ringParam(eRing, endSide)
            let corners: [(CGFloat, CGPoint)] = [
                (0, outer.topLeft),
                (outer.width, outer.topRight),
                (outer.width + outer.height, outer.bottomRight),
                (outer.width * 2 + outer.height, outer.bottomLeft)
            ]

            // Walk clockwise (increasing perimeter parameter) or counter-clockwise,
            // whichever way around the outer ring is shorter.
            var clockwise = (t2 - t1).truncatingRemainder(dividingBy: perimeter)
            if clockwise < 0 { clockwise += perimeter }
            let counterClockwise = perimeter - clockwise
            var passing: [(CGFloat, CGPoint)] = []
            if clockwise <= counterClockwise {
                for (cornerT, corner) in corners {
                    var d = (cornerT - t1).truncatingRemainder(dividingBy: perimeter)
                    if d < 0 { d += perimeter }
                    if d > 1e-6 && d < clockwise - 1e-6 { passing.append((d, corner)) }
                }
            } else {
                for (cornerT, corner) in corners {
                    var d = (t1 - cornerT).truncatingRemainder(dividingBy: perimeter)
                    if d < 0 { d += perimeter }
                    if d > 1e-6 && d < counterClockwise - 1e-6 { passing.append((d, corner)) }
                }
            }
            passing.sort { $0.0 < $1.0 }

            points.append(sRing)
            points.append(contentsOf: passing.map { $0.1 })
            points.append(eRing)
        } else {
            points.append(sRing)
            points.append(eRing)
        }
        points.append(end)
        return simplify(points)
    }

    // MARK: Manual polyline helpers (E2a / E5)

    /// Remove duplicate and collinear points, always keeping the exact first and last points.
    public static func simplify(_ points: [CGPoint], tolerance: CGFloat = 0.5) -> [CGPoint] {
        guard let first = points.first, let last = points.last else { return [] }
        if points.count == 1 { return points }
        if points.count == 2 {
            return (first.x == last.x && first.y == last.y) ? [first] : points
        }

        // Drop near-duplicate interior points.
        var dedup: [CGPoint] = [first]
        dedup.reserveCapacity(points.count)
        for p in points.dropFirst().dropLast() {
            if p.distance(to: dedup[dedup.count - 1]) > tolerance {
                dedup.append(p)
            }
        }

        let isClosedLoop = first.x == last.x && first.y == last.y
        if isClosedLoop {
            if dedup.count > 1 { dedup.append(last) }
        } else {
            if dedup.count > 1, let prev = dedup.last, prev.distance(to: last) <= tolerance {
                // The final segment is shorter than the tolerance. Drop the previous kept point
                // only if that keeps the two segments collinear (preserves orthogonality).
                let before = dedup[dedup.count - 2]
                let cross = (prev.x - before.x) * (last.y - prev.y) - (prev.y - before.y) * (last.x - prev.x)
                if abs(cross) <= 0.01 { dedup.removeLast() }
            }
            dedup.append(last)
        }

        guard dedup.count > 2 else { return dedup }

        // Drop collinear middle points.
        var result: [CGPoint] = [dedup[0]]
        result.reserveCapacity(dedup.count)
        for i in 1..<(dedup.count - 1) {
            let a = result[result.count - 1]
            let b = dedup[i]
            let c = dedup[i + 1]
            let cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
            if abs(cross) > 0.01 {
                result.append(b)
            }
        }
        result.append(dedup[dedup.count - 1])
        return result
    }

    /// E5 加折点：把 `point` 投影到最近的线段上并插入一个正交折点，返回新的完整点列。
    ///
    /// Only axis-aligned segments whose interior receives the projection are split; otherwise
    /// the input is returned unchanged. The inserted point is kept (it is a draggable waypoint),
    /// so the result is not re-simplified.
    public static func insertWaypoint(near point: CGPoint, in points: [CGPoint]) -> [CGPoint] {
        guard points.count > 1 else { return points }
        guard let nearest = PolylineMath.nearestPoint(on: points, to: point) else { return points }
        let idx = nearest.segmentIndex
        let a = points[idx]
        let b = points[idx + 1]
        let vertical = abs(a.x - b.x) < 0.5 && abs(a.y - b.y) > 0.5
        let horizontal = abs(a.y - b.y) < 0.5 && abs(a.x - b.x) > 0.5
        guard vertical || horizontal else { return points }

        let projected: CGPoint
        if vertical {
            let y = min(max(point.y, min(a.y, b.y)), max(a.y, b.y))
            projected = CGPoint(x: a.x, y: y)
        } else {
            let x = min(max(point.x, min(a.x, b.x)), max(a.x, b.x))
            projected = CGPoint(x: x, y: a.y)
        }
        // The projected point must fall strictly inside the segment (not on either endpoint).
        guard projected.distance(to: a) > 2, projected.distance(to: b) > 2 else { return points }

        var out = points
        out.insert(projected, at: idx + 1)
        return out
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
    ///
    /// The result always stays orthogonal: if the two neighbours of the removed point are no
    /// longer axis-aligned, they are reconnected with an elbow corner.
    public static func removePoint(at index: Int, in points: [CGPoint]) -> [CGPoint] {
        guard points.count > 2, index > 0, index < points.count - 1 else { return points }
        let prev = points[index - 1]
        let next = points[index + 1]
        let removed = points[index]
        let alignmentTolerance: CGFloat = 0.01

        var out = points
        if abs(prev.x - next.x) <= alignmentTolerance || abs(prev.y - next.y) <= alignmentTolerance {
            out.remove(at: index)
        } else {
            // Reconnect with an elbow. If the removed point was itself one of the two possible
            // corners, pick the *other* corner so the bend is really removed.
            let cornerA = CGPoint(x: prev.x, y: next.y)
            let cornerB = CGPoint(x: next.x, y: prev.y)
            let corner: CGPoint
            if removed.distance(to: cornerA) <= 1e-6 {
                corner = cornerB
            } else if removed.distance(to: cornerB) <= 1e-6 {
                corner = cornerA
            } else if removed.distance(to: cornerA) <= removed.distance(to: cornerB) {
                corner = cornerA
            } else {
                corner = cornerB
            }
            out[index] = corner
        }
        return simplify(out)
    }

    // MARK: Private helpers

    /// One search node on the sparse orthogonal visibility grid.
    private struct GridSearch {
        let request: RoutingRequest
        let startStub: CGPoint
        let endStub: CGPoint
        let obstacles: [CGRect]
        let eps: CGFloat

        let xs: [CGFloat]
        let ys: [CGFloat]
        let nx: Int
        let ny: Int
        let blockedH: [Bool]
        let blockedV: [Bool]
        let blockedNode: [Bool]
        let startNode: Int
        let endNode: Int
        let startDir: Int
        let endNormalDir: Int
        let endStraightDir: Int

        static let maxNodes = 200_000

        init?(request: RoutingRequest, startStub: CGPoint, endStub: CGPoint, obstacles: [CGRect], eps: CGFloat) {
            self.request = request
            self.startStub = startStub
            self.endStub = endStub
            self.obstacles = obstacles
            self.eps = eps

            // Candidate coordinate lines: anchors, stubs and expanded obstacle edges.
            var rawXs: [CGFloat] = [request.start.x, request.end.x, startStub.x, endStub.x]
            var rawYs: [CGFloat] = [request.start.y, request.end.y, startStub.y, endStub.y]
            for r in obstacles {
                rawXs.append(r.minX); rawXs.append(r.maxX)
                rawYs.append(r.minY); rawYs.append(r.maxY)
            }
            // Outer ring around everything so a route always exists.
            let margin = max(12, max(request.padding, max(0, request.stubLength)))
            let minX = rawXs.min()!, maxX = rawXs.max()!
            let minY = rawYs.min()!, maxY = rawYs.max()!
            rawXs.append(minX - margin); rawXs.append(maxX + margin)
            rawYs.append(minY - margin); rawYs.append(maxY + margin)

            let xs = OrthogonalRouter.uniqueSorted(rawXs, eps: eps)
            let ys = OrthogonalRouter.uniqueSorted(rawYs, eps: eps)
            let nx = xs.count, ny = ys.count
            guard nx >= 2, ny >= 2, nx * ny <= GridSearch.maxNodes else { return nil }
            self.xs = xs; self.ys = ys
            self.nx = nx; self.ny = ny

            func coordIndex(_ value: CGFloat, in coords: [CGFloat]) -> Int {
                var lo = 0, hi = coords.count - 1
                while lo < hi {
                    let mid = (lo + hi) / 2
                    if coords[mid] < value - eps {
                        lo = mid + 1
                    } else {
                        hi = mid
                    }
                }
                if lo + 1 < coords.count && abs(coords[lo + 1] - value) < abs(coords[lo] - value) {
                    return lo + 1
                }
                return lo
            }

            // --- Blocked edges (interior of expanded obstacles) -----------------
            let hStride = nx - 1
            var blockedH = [Bool](repeating: false, count: ny * hStride)
            var blockedV = [Bool](repeating: false, count: (ny - 1) * nx)
            for r in obstacles {
                let xL = coordIndex(r.minX, in: xs), xR = coordIndex(r.maxX, in: xs)
                let yT = coordIndex(r.minY, in: ys), yB = coordIndex(r.maxY, in: ys)
                guard xR > xL, yB > yT else { continue }
                if yB > yT + 1 {
                    for yi in (yT + 1)..<yB {
                        let rowBase = yi * hStride
                        for xi in xL..<xR { blockedH[rowBase + xi] = true }
                    }
                }
                if xR > xL + 1 {
                    for xi in (xL + 1)..<xR {
                        for yi in yT..<yB { blockedV[yi * nx + xi] = true }
                    }
                }
            }
            self.blockedH = blockedH
            self.blockedV = blockedV

            // --- Blocked nodes (anchors and the open interior of both stubs) ----
            func nodeIndex(_ p: CGPoint) -> Int {
                coordIndex(p.y, in: ys) * nx + coordIndex(p.x, in: xs)
            }
            let startNode = nodeIndex(startStub)
            let endNode = nodeIndex(endStub)
            self.startNode = startNode
            self.endNode = endNode

            var blockedNode = [Bool](repeating: false, count: nx * ny)
            let startAnchorNode = nodeIndex(request.start)
            let endAnchorNode = nodeIndex(request.end)
            if startAnchorNode != startNode && startAnchorNode != endNode { blockedNode[startAnchorNode] = true }
            if endAnchorNode != startNode && endAnchorNode != endNode { blockedNode[endAnchorNode] = true }

            func blockOpenSegment(_ a: CGPoint, _ b: CGPoint) {
                if abs(a.x - b.x) < eps, abs(a.y - b.y) > eps {
                    let xi = coordIndex(a.x, in: xs)
                    let y0 = coordIndex(min(a.y, b.y), in: ys)
                    let y1 = coordIndex(max(a.y, b.y), in: ys)
                    if y1 > y0 + 1 {
                        for yi in (y0 + 1)..<y1 { blockedNode[yi * nx + xi] = true }
                    }
                } else if abs(a.y - b.y) < eps, abs(a.x - b.x) > eps {
                    let yi = coordIndex(a.y, in: ys)
                    let x0 = coordIndex(min(a.x, b.x), in: xs)
                    let x1 = coordIndex(max(a.x, b.x), in: xs)
                    if x1 > x0 + 1 {
                        for xi in (x0 + 1)..<x1 { blockedNode[yi * nx + xi] = true }
                    }
                }
            }
            blockOpenSegment(request.start, startStub)
            blockOpenSegment(request.end, endStub)
            self.blockedNode = blockedNode

            // --- Directions: 0 = +x, 1 = +y (down), 2 = -x, 3 = -y (up) --------
            func directionIndex(_ v: CGVector) -> Int {
                if abs(v.dx) >= abs(v.dy) { return v.dx >= 0 ? 0 : 2 }
                return v.dy >= 0 ? 1 : 3
            }
            let startDir = directionIndex(request.startSide.outwardVector)
            let endNormalDir = directionIndex(request.endSide.outwardVector)
            self.startDir = startDir
            self.endNormalDir = endNormalDir
            // Travel direction of the final `endStub → end` segment (= -outward normal).
            self.endStraightDir = (endNormalDir + 2) % 4
        }

        /// Returns the grid-node path from `startStub` to `endStub`, or nil when unreachable.
        func solve() -> [CGPoint]? {
            let nx = self.nx, ny = self.ny
            let hStride = nx - 1
            let stateCount = nx * ny * 4
            var distBends = [Int](repeating: Int.max, count: stateCount)
            var distLength = [CGFloat](repeating: .greatestFiniteMagnitude, count: stateCount)
            var parent = [Int32](repeating: -1, count: stateCount)
            var heap = RouteHeap()

            let initialState = startNode * 4 + startDir
            distBends[initialState] = 0
            distLength[initialState] = 0
            heap.push(RouteHeap.Item(bends: 0, length: 0, state: Int32(initialState)))

            var bestBends = Int.max
            var bestLength = CGFloat.greatestFiniteMagnitude
            var bestState = -1

            while let item = heap.popMin() {
                let state = Int(item.state)
                // Skip stale heap entries.
                guard item.bends == distBends[state], item.length == distLength[state] else { continue }
                // No remaining state can beat the best complete route.
                if item.bends > bestBends || (item.bends == bestBends && item.length >= bestLength) { break }

                let node = state >> 2
                let dir = state & 3
                let xi = node % nx
                let yi = node / nx

                for newDir in 0..<4 {
                    // Never immediately reverse direction (U-turn).
                    if newDir == (dir + 2) % 4 { continue }

                    var nxi = xi, nyi = yi
                    var segLen: CGFloat = 0
                    switch newDir {
                    case 0: // +x
                        guard xi + 1 < nx, !blockedH[yi * hStride + xi] else { continue }
                        nxi = xi + 1
                        segLen = xs[nxi] - xs[xi]
                    case 1: // +y
                        guard yi + 1 < ny, !blockedV[yi * nx + xi] else { continue }
                        nyi = yi + 1
                        segLen = ys[nyi] - ys[yi]
                    case 2: // -x
                        guard xi - 1 >= 0, !blockedH[yi * hStride + xi - 1] else { continue }
                        nxi = xi - 1
                        segLen = xs[xi] - xs[nxi]
                    default: // -y
                        guard yi - 1 >= 0, !blockedV[(yi - 1) * nx + xi] else { continue }
                        nyi = yi - 1
                        segLen = ys[yi] - ys[nyi]
                    }

                    let nextNode = nyi * nx + nxi
                    if blockedNode[nextNode] { continue }
                    // Entering `endStub` moving along `endSide`'s outward normal means coming from
                    // the shape side; the final stub would then double back on itself.
                    if nextNode == endNode && newDir == endNormalDir { continue }

                    let bends = item.bends + (newDir == dir ? 0 : 1)
                    let length = item.length + segLen

                    if nextNode == endNode {
                        let totalBends = bends + (newDir == endStraightDir ? 0 : 1)
                        if totalBends < bestBends || (totalBends == bestBends && length < bestLength) {
                            bestBends = totalBends
                            bestLength = length
                            bestState = nextNode * 4 + newDir
                        }
                    }

                    let nextState = nextNode * 4 + newDir
                    if bends < distBends[nextState] || (bends == distBends[nextState] && length < distLength[nextState]) {
                        distBends[nextState] = bends
                        distLength[nextState] = length
                        parent[nextState] = Int32(state)
                        heap.push(RouteHeap.Item(bends: bends, length: length, state: Int32(nextState)))
                    }
                }
            }

            guard bestState >= 0 else { return nil }

            var nodePath: [Int] = []
            var cursor = bestState
            while true {
                nodePath.append(cursor >> 2)
                let previous = Int(parent[cursor])
                if previous < 0 { break }
                cursor = previous
            }
            nodePath.reverse()
            return nodePath.map { CGPoint(x: xs[$0 % nx], y: ys[$0 / nx]) }
        }
    }

    /// Binary min-heap ordered lexicographically by (bends, length, state).
    private struct RouteHeap {
        struct Item {
            var bends: Int
            var length: CGFloat
            var state: Int32
        }

        private var items: [Item] = []

        private func isOrderedBefore(_ a: Item, _ b: Item) -> Bool {
            if a.bends != b.bends { return a.bends < b.bends }
            if a.length != b.length { return a.length < b.length }
            return a.state < b.state
        }

        mutating func push(_ item: Item) {
            items.append(item)
            var i = items.count - 1
            while i > 0 {
                let parentIndex = (i - 1) / 2
                if isOrderedBefore(items[i], items[parentIndex]) {
                    items.swapAt(i, parentIndex)
                    i = parentIndex
                } else {
                    break
                }
            }
        }

        mutating func popMin() -> Item? {
            guard !items.isEmpty else { return nil }
            if items.count == 1 { return items.removeLast() }
            let minimum = items[0]
            items[0] = items.removeLast()
            var i = 0
            let count = items.count
            while true {
                let left = i * 2 + 1
                let right = left + 1
                var smallest = i
                if left < count && isOrderedBefore(items[left], items[smallest]) { smallest = left }
                if right < count && isOrderedBefore(items[right], items[smallest]) { smallest = right }
                if smallest == i { break }
                items.swapAt(i, smallest)
                i = smallest
            }
            return minimum
        }
    }

    private static func uniqueSorted(_ values: [CGFloat], eps: CGFloat) -> [CGFloat] {
        let sorted = values.sorted()
        var result: [CGFloat] = []
        result.reserveCapacity(sorted.count)
        for v in sorted {
            if let last = result.last, abs(v - last) <= eps { continue }
            result.append(v)
        }
        return result
    }

    // MARK: Fast path (simple Z/L candidates)

    /// 快速路径：先尝试简单 Z / L 正交走线；若无障碍阻挡则直接返回。
    /// 绝大多数连接线不需要走网格 A*，可将单条连接线解析从数十毫秒降到微秒级。
    private static func fastRoute(
        request: RoutingRequest,
        startStub: CGPoint,
        endStub: CGPoint,
        obstacles: [CGRect]
    ) -> [CGPoint]? {
        let s = startStub
        let e = endStub
        let pad = max(12, request.padding)
        var candidates: [[CGPoint]] = []

        func add(_ pts: [CGPoint]) { candidates.append(pts) }

        // 直线 / 单拐
        add([request.start, s, e, request.end])

        let startVertical = request.startSide.isHorizontalEdge
        let endVertical = request.endSide.isHorizontalEdge

        if startVertical && endVertical {
            let ys: [CGFloat] = [
                (s.y + e.y) / 2,
                s.y + (e.y - s.y) * 0.25,
                s.y + (e.y - s.y) * 0.75,
                min(s.y, e.y) - pad - 4,
                max(s.y, e.y) + pad + 4
            ]
            for y in ys {
                add([request.start, s, CGPoint(x: s.x, y: y), CGPoint(x: e.x, y: y), e, request.end])
            }
            let xLeft = min(s.x, e.x) - pad * 1.5 - 4
            let xRight = max(s.x, e.x) + pad * 1.5 + 4
            for x in [xLeft, xRight] {
                add([request.start, s, CGPoint(x: x, y: s.y), CGPoint(x: x, y: e.y), e, request.end])
            }
        } else if !startVertical && !endVertical {
            let xs: [CGFloat] = [
                (s.x + e.x) / 2,
                s.x + (e.x - s.x) * 0.25,
                s.x + (e.x - s.x) * 0.75,
                min(s.x, e.x) - pad - 4,
                max(s.x, e.x) + pad + 4
            ]
            for x in xs {
                add([request.start, s, CGPoint(x: x, y: s.y), CGPoint(x: x, y: e.y), e, request.end])
            }
            let yTop = min(s.y, e.y) - pad * 1.5 - 4
            let yBottom = max(s.y, e.y) + pad * 1.5 + 4
            for y in [yTop, yBottom] {
                add([request.start, s, CGPoint(x: s.x, y: y), CGPoint(x: e.x, y: y), e, request.end])
            }
        } else if startVertical && !endVertical {
            // 先横向再竖向的 L，以及先竖向再横向的 L
            add([request.start, s, CGPoint(x: e.x, y: s.y), e, request.end])
            add([request.start, s, CGPoint(x: s.x, y: e.y), e, request.end])
            let midY = (s.y + e.y) / 2
            add([request.start, s, CGPoint(x: s.x, y: midY), CGPoint(x: e.x, y: midY), CGPoint(x: e.x, y: e.y), e, request.end])
        } else {
            // 先竖向再横向的 L，以及先横向再竖向的 L
            add([request.start, s, CGPoint(x: s.x, y: e.y), e, request.end])
            add([request.start, s, CGPoint(x: e.x, y: s.y), e, request.end])
            let midX = (s.x + e.x) / 2
            add([request.start, s, CGPoint(x: midX, y: s.y), CGPoint(x: midX, y: e.y), CGPoint(x: e.x, y: e.y), e, request.end])
        }

        var best: [CGPoint]? = nil
        var bestBends = Int.max
        var bestLength = CGFloat.greatestFiniteMagnitude
        for candidate in candidates {
            let pts = simplify(candidate)
            guard isValidFastCandidate(pts, request: request, obstacles: obstacles) else { continue }
            let bends = max(0, pts.count - 2)
            let length = PolylineMath.length(pts)
            if bends < bestBends || (bends == bestBends && length < bestLength) {
                best = pts
                bestBends = bends
                bestLength = length
            }
        }
        return best
    }

    private static func isValidFastCandidate(_ points: [CGPoint], request: RoutingRequest, obstacles: [CGRect]) -> Bool {
        guard points.count >= 2, isOrthogonal(points) else { return false }
        guard let first = points.first, let last = points.last,
              first.distance(to: request.start) <= 0.5, last.distance(to: request.end) <= 0.5 else { return false }

        let nS = request.startSide.outwardVector
        let nE = request.endSide.outwardVector
        let stub = max(0, request.stubLength)

        // 首段沿起点边的外法线离开，长度不短于 stub
        let p1 = points[1]
        let v1x = p1.x - request.start.x, v1y = p1.y - request.start.y
        let along1 = v1x * nS.dx + v1y * nS.dy
        let perp1 = abs(v1x * nS.dy - v1y * nS.dx)
        guard along1 >= stub - 0.5, along1 > 0, perp1 <= 0.5 else { return false }

        // 末段沿终点边 -外法线 进入
        let q1 = points[points.count - 2]
        let v2x = request.end.x - q1.x, v2y = request.end.y - q1.y
        let along2 = v2x * nE.dx + v2y * nE.dy
        let perp2 = abs(v2x * nE.dy - v2y * nE.dx)
        guard along2 <= -(stub - 0.5), along2 < 0, perp2 <= 0.5 else { return false }

        // 端口处不允许 180° 折返
        if points.count >= 3 {
            let a = points[0], b = points[1], c = points[2]
            let d1x = b.x - a.x, d1y = b.y - a.y
            let d2x = c.x - b.x, d2y = c.y - b.y
            if d1x * d2x + d1y * d2y < -1e-6 { return false }
            let e0 = points[points.count - 3], e1 = points[points.count - 2], e2 = points[points.count - 1]
            let f1x = e1.x - e0.x, f1y = e1.y - e0.y
            let f2x = e2.x - e1.x, f2y = e2.y - e1.y
            if f1x * f2x + f1y * f2y < -1e-6 { return false }
        }

        for i in 1..<points.count {
            if fastSegmentHitsObstacleInterior(points[i - 1], points[i], obstacles) { return false }
        }
        return true
    }

    private static func pathHitsAnyObstacle(_ points: [CGPoint], _ obstacles: [CGRect]) -> Bool {
        guard points.count > 1 else { return false }
        for i in 1..<points.count {
            if fastSegmentHitsObstacleInterior(points[i - 1], points[i], obstacles) { return true }
        }
        return false
    }

    private static func fastSegmentHitsObstacleInterior(_ a: CGPoint, _ b: CGPoint, _ obstacles: [CGRect]) -> Bool {
        let eps: CGFloat = 1e-6
        let minX = min(a.x, b.x), maxX = max(a.x, b.x)
        let minY = min(a.y, b.y), maxY = max(a.y, b.y)
        let vertical = abs(a.x - b.x) <= 0.5
        let horizontal = abs(a.y - b.y) <= 0.5
        for r in obstacles {
            if vertical {
                if a.x > r.minX + eps, a.x < r.maxX - eps, maxY > r.minY + eps, minY < r.maxY - eps { return true }
            } else if horizontal {
                if a.y > r.minY + eps, a.y < r.maxY - eps, maxX > r.minX + eps, minX < r.maxX - eps { return true }
            } else {
                if maxX > r.minX + eps, minX < r.maxX - eps, maxY > r.minY + eps, minY < r.maxY - eps { return true }
            }
        }
        return false
    }

    private static func solveOnGrid(
        request: RoutingRequest,
        startStub: CGPoint,
        endStub: CGPoint,
        obstacles: [CGRect]
    ) -> [CGPoint]? {
        guard let search = GridSearch(
            request: request,
            startStub: startStub,
            endStub: endStub,
            obstacles: obstacles,
            eps: 1e-9
        ) else { return nil }
        return search.solve()
    }

    /// Simple Z/L shaped fallback route (fixed stubs only; used when no grid route exists).
    private static func baselineRoute(_ r: RoutingRequest) -> [CGPoint] {
        let startStub = pointMoved(r.start, along: r.startSide.outwardVector, by: max(0, r.stubLength))
        let endStub = pointMoved(r.end, along: r.endSide.outwardVector, by: max(0, r.stubLength))

        var pts: [CGPoint] = [r.start, startStub]
        let startVertical = r.startSide.isHorizontalEdge
        let endVertical = r.endSide.isHorizontalEdge

        if startVertical && endVertical {
            if abs(startStub.x - endStub.x) >= 0.5 {
                let midY = (startStub.y + endStub.y) / 2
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
            pts.append(CGPoint(x: startStub.x, y: endStub.y))
        } else {
            pts.append(CGPoint(x: endStub.x, y: startStub.y))
        }
        pts.append(endStub)
        pts.append(r.end)
        return simplify(pts)
    }

    private static func pointMoved(_ p: CGPoint, along v: CGVector, by d: CGFloat) -> CGPoint {
        CGPoint(x: p.x + v.dx * d, y: p.y + v.dy * d)
    }
}
