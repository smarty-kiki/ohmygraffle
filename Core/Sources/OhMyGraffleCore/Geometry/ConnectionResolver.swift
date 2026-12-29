import Foundation
import CoreGraphics

/// Fully resolved geometry of one connector (anchors + polyline).
public struct ResolvedConnector: Equatable, Sendable {
    public var connectorID: UUID
    public var sourceShapeID: UUID
    public var targetShapeID: UUID
    public var startPoint: CGPoint
    public var endPoint: CGPoint
    /// Full polyline (includes startPoint and endPoint).
    public var points: [CGPoint]
    public var sourceSide: PortSide
    public var targetSide: PortSide

    public init(
        connectorID: UUID,
        sourceShapeID: UUID,
        targetShapeID: UUID,
        startPoint: CGPoint,
        endPoint: CGPoint,
        points: [CGPoint],
        sourceSide: PortSide,
        targetSide: PortSide
    ) {
        self.connectorID = connectorID
        self.sourceShapeID = sourceShapeID
        self.targetShapeID = targetShapeID
        self.startPoint = startPoint
        self.endPoint = endPoint
        self.points = points
        self.sourceSide = sourceSide
        self.targetSide = targetSide
    }

    public var polylineLength: CGFloat { PolylineMath.length(points) }
}

/// Resolves connection points (D20 auto arrangement) and polylines (E2a manual / E2b auto routing).
public enum ConnectionResolver {

    /// Resolve every connector in the document.
    public static func resolve(document: OmniDocument) -> [UUID: ResolvedConnector] {
        let shapes = document.allShapes()
        var frames: [UUID: CGRect] = [:]
        for s in shapes { frames[s.id] = s.frame }
        let connectors = document.allConnectors()

        // Collect all connector ends grouped by (shapeID, side).
        struct EndRef {
            let connectorID: UUID
            let isSource: Bool
            let shapeID: UUID
            let side: PortSide
            let otherShapeCenter: CGPoint
        }

        struct Key: Hashable {
            let shapeID: UUID
            let side: PortSide
        }

        var groups: [Key: [EndRef]] = [:]
        var sidesByConnector: [UUID: (source: PortSide, target: PortSide)] = [:]
        for c in connectors {
            let srcCenter = frames[c.source.objectID]?.center ?? .zero
            let dstCenter = frames[c.target.objectID]?.center ?? .zero
            let sides = effectiveSides(for: c, frames: frames)
            sidesByConnector[c.id] = sides
            let a = EndRef(connectorID: c.id, isSource: true, shapeID: c.source.objectID, side: sides.source, otherShapeCenter: dstCenter)
            let b = EndRef(connectorID: c.id, isSource: false, shapeID: c.target.objectID, side: sides.target, otherShapeCenter: srcCenter)
            groups[Key(shapeID: c.source.objectID, side: sides.source), default: []].append(a)
            groups[Key(shapeID: c.target.objectID, side: sides.target), default: []].append(b)
        }

        // Assign anchors per (shape, side): order endpoints to avoid crossings.
        var anchorFor: [String: CGPoint] = [:]
        func anchorKey(_ connectorID: UUID, isSource: Bool) -> String {
            "\(connectorID.uuidString)-\(isSource ? "s" : "t")"
        }

        for (key, refs) in groups {
            guard let rect = frames[key.shapeID] else { continue }
            let sorted: [EndRef]
            if key.side.isHorizontalEdge {
                // Points lie along x: sort by the other shape's center x.
                sorted = refs.sorted {
                    if abs($0.otherShapeCenter.x - $1.otherShapeCenter.x) > 0.5 {
                        return $0.otherShapeCenter.x < $1.otherShapeCenter.x
                    }
                    return anchorKey($0.connectorID, isSource: $0.isSource) < anchorKey($1.connectorID, isSource: $1.isSource)
                }
            } else {
                sorted = refs.sorted {
                    if abs($0.otherShapeCenter.y - $1.otherShapeCenter.y) > 0.5 {
                        return $0.otherShapeCenter.y < $1.otherShapeCenter.y
                    }
                    return anchorKey($0.connectorID, isSource: $0.isSource) < anchorKey($1.connectorID, isSource: $1.isSource)
                }
            }
            let anchors = ConnectionPointCalculator.anchors(in: rect, side: key.side, count: sorted.count)
            for (i, ref) in sorted.enumerated() where i < anchors.count {
                anchorFor[anchorKey(ref.connectorID, isSource: ref.isSource)] = anchors[i]
            }
        }

        // Build resolved geometry.
        var result: [UUID: ResolvedConnector] = [:]
        let allObstacles: [(UUID, CGRect)] = shapes.map { ($0.id, $0.frame) }

        for c in connectors {
            let sides = sidesByConnector[c.id] ?? (c.source.side, c.target.side)
            let start = anchorFor[anchorKey(c.id, isSource: true)] ?? frames[c.source.objectID]?.edgeMidpoint(sides.source) ?? .zero
            let end = anchorFor[anchorKey(c.id, isSource: false)] ?? frames[c.target.objectID]?.edgeMidpoint(sides.target) ?? .zero

            let points: [CGPoint]
            if c.isSelfLoop, let rect = frames[c.source.objectID] {
                if case .orthogonalManual(let waypoints) = c.routing, !waypoints.isEmpty {
                    points = OrthogonalRouter.simplify([start] + waypoints + [end])
                } else {
                    points = OrthogonalRouter.routeSelfLoop(rect: rect, start: start, startSide: sides.source, end: end, endSide: sides.target)
                }
            } else {
                switch c.routing {
                case .orthogonalManual(let waypoints):
                    points = OrthogonalRouter.simplify([start] + waypoints + [end])
                case .orthogonalAuto:
                    let obstacles = allObstacles
                        .filter { $0.0 != c.source.objectID && $0.0 != c.target.objectID }
                        .map { RoutingObstacle(id: $0.0, rect: $0.1) }
                    let request = RoutingRequest(
                        start: start,
                        startSide: sides.source,
                        end: end,
                        endSide: sides.target,
                        obstacles: obstacles
                    )
                    points = OrthogonalRouter.route(request)
                }
            }

            result[c.id] = ResolvedConnector(
                connectorID: c.id,
                sourceShapeID: c.source.objectID,
                targetShapeID: c.target.objectID,
                startPoint: start,
                endPoint: end,
                points: points,
                sourceSide: sides.source,
                targetSide: sides.target
            )
        }
        return result
    }

    /// E7: 把连接线上的任意点击位置归入三段之一（按折线弧长三等分）：
    /// 起点段 → `.nearStart`，中段 → `.middle`，终点段 → `.nearEnd`。
    public static func labelPosition(for point: CGPoint, on resolved: ResolvedConnector) -> ConnectorLabelPosition {
        let total = resolved.polylineLength
        guard total > 0.001, let nearest = PolylineMath.nearestPoint(on: resolved.points, to: point) else {
            return .middle
        }
        let ratio = nearest.distanceAlong / total
        if ratio < 1.0 / 3.0 { return .nearStart }
        if ratio > 2.0 / 3.0 { return .nearEnd }
        return .middle
    }

    /// E7: the label anchor point along a resolved connector for one of the three formal positions.
    public static func labelAnchor(for resolved: ResolvedConnector, position: ConnectorLabelPosition) -> CGPoint {
        let total = resolved.polylineLength
        let near = min(26, max(12, total * 0.25))
        switch position {
        case .middle:
            return PolylineMath.pointAlong(resolved.points, distance: total / 2)
        case .nearStart:
            return PolylineMath.pointAlong(resolved.points, distance: near)
        case .nearEnd:
            return PolylineMath.pointAlong(resolved.points, distance: max(0, total - near))
        }
    }

    // MARK: - Automatic side selection (D20 part 2)

    /// 实际生效的连接边：
    /// - 自动优化连接线（非自环）根据两个形状的相对方向自动选择所在边；
    /// - 手工折线 / 自环保持端点记录的边不变（用户手工控制）。
    private static func effectiveSides(for connector: ConnectorObject, frames: [UUID: CGRect]) -> (source: PortSide, target: PortSide) {
        let stored = (connector.source.side, connector.target.side)
        guard !connector.isSelfLoop, connector.routing.isAuto,
              let sf = frames[connector.source.objectID], let tf = frames[connector.target.objectID] else {
            return stored
        }
        return (facingSide(from: sf, to: tf), facingSide(from: tf, to: sf))
    }

    /// 形状 `rect` 面对 `other` 的那条边：
    /// 若两矩形在水平方向有重叠（上下关系明确）→ 选 下/上 边；
    /// 若在垂直方向有重叠（左右关系明确）→ 选 右/左 边；
    /// 对角无重叠时按宽高归一化后的中心偏移取较大的方向。
    private static func facingSide(from rect: CGRect, to other: CGRect) -> PortSide {
        let dx = other.midX - rect.midX
        let dy = other.midY - rect.midY
        let horizontalOverlap = rect.minX <= other.maxX && other.minX <= rect.maxX
        let verticalOverlap = rect.minY <= other.maxY && other.minY <= rect.maxY
        if horizontalOverlap && !verticalOverlap {
            return dy >= 0 ? .bottom : .top
        }
        if verticalOverlap && !horizontalOverlap {
            return dx >= 0 ? .right : .left
        }
        let nx = dx / max(rect.width / 2, 0.001)
        let ny = dy / max(rect.height / 2, 0.001)
        if abs(nx) >= abs(ny) {
            return nx >= 0 ? .right : .left
        }
        return ny >= 0 ? .bottom : .top
    }

    /// Suggest which side of `rect` faces `point` (used when creating a connector by dragging).
    public static func nearestSide(of rect: CGRect, toward point: CGPoint) -> PortSide {
        let dx = point.x - rect.midX
        let dy = point.y - rect.midY
        let nx = dx / max(rect.width / 2, 0.001)
        let ny = dy / max(rect.height / 2, 0.001)
        if abs(nx) >= abs(ny) {
            return nx >= 0 ? .right : .left
        } else {
            return ny >= 0 ? .bottom : .top
        }
    }

    /// Side chosen for a connector leaving `rect` toward `point` (same logic, outward direction).
    public static func sideForDrag(from rect: CGRect, toward point: CGPoint) -> PortSide {
        nearestSide(of: rect, toward: point)
    }
}
