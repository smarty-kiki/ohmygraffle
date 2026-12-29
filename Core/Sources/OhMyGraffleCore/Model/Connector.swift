import Foundation
import CoreGraphics

// MARK: - Port side

public enum PortSide: String, Codable, Equatable, CaseIterable, Sendable {
    case top, right, bottom, left

    /// Sides lying on a horizontal edge (top/bottom): points are placed along x.
    public var isHorizontalEdge: Bool { self == .top || self == .bottom }

    /// Outward normal direction of the side, in canvas coordinates (y grows downward).
    public var outwardVector: CGVector {
        switch self {
        case .top: return CGVector(dx: 0, dy: -1)
        case .right: return CGVector(dx: 1, dy: 0)
        case .bottom: return CGVector(dx: 0, dy: 1)
        case .left: return CGVector(dx: -1, dy: 0)
        }
    }

    public var opposite: PortSide {
        switch self {
        case .top: return .bottom
        case .bottom: return .top
        case .left: return .right
        case .right: return .left
        }
    }
}

// MARK: - Arrows

public enum ArrowStyle: String, Codable, Equatable, CaseIterable, Sendable {
    case none
    case filled
}

// MARK: - Routing

public enum ConnectorRouting: Codable, Equatable, Sendable {
    /// E2a: orthogonal polyline with user-editable intermediate waypoints.
    /// Endpoints are always resolved onto the shapes' (auto-arranged) connection points.
    case orthogonalManual(waypoints: [CGPoint])
    /// E2b: automatically optimized orthogonal polyline (no user waypoints).
    case orthogonalAuto

    public var isAuto: Bool {
        if case .orthogonalAuto = self { return true }
        return false
    }

    public var waypoints: [CGPoint] {
        if case .orthogonalManual(let points) = self { return points }
        return []
    }
}

// MARK: - Endpoint

public struct ConnectorEndpoint: Codable, Equatable, Sendable {
    /// Target shape id (connectors attach to shapes; may also attach to a group's shape? always a shape id).
    public var objectID: UUID
    /// The side of the shape the connector attaches to. Auto-arranged by D20 together with siblings on the same side.
    public var side: PortSide

    public init(objectID: UUID, side: PortSide) {
        self.objectID = objectID
        self.side = side
    }
}

// MARK: - Style

public struct ConnectorStyle: Codable, Equatable, Sendable {
    public var stroke: StrokeStyle
    public var startArrow: ArrowStyle
    public var endArrow: ArrowStyle
    public var opacity: Double

    public init(
        stroke: StrokeStyle = StrokeStyle(color: RGBAColor(red: 0.24, green: 0.24, blue: 0.26), width: 1.5, dash: [], cornerRadius: 0),
        startArrow: ArrowStyle = .none,
        endArrow: ArrowStyle = .filled,
        opacity: Double = 1
    ) {
        self.stroke = stroke
        self.startArrow = startArrow
        self.endArrow = endArrow
        self.opacity = opacity
    }

    public static let `default` = ConnectorStyle()
}

// MARK: - Label

/// E7: a connector has exactly three formal label anchor positions.
public enum ConnectorLabelPosition: String, Codable, Equatable, CaseIterable, Sendable {
    /// At the middle of the connector path.
    case middle
    /// Near the source shape (snapped along the path close to the start).
    case nearStart
    /// Near the target shape (snapped along the path close to the end).
    case nearEnd
}

public struct ConnectorLabel: Codable, Equatable, Sendable {
    public var text: String
    public var position: ConnectorLabelPosition
    public var textStyle: TextStyle

    public init(text: String, position: ConnectorLabelPosition = .middle, textStyle: TextStyle = .defaultConnectorLabel) {
        self.text = text
        self.position = position
        self.textStyle = textStyle
    }
}

// MARK: - Connector

public struct ConnectorObject: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var source: ConnectorEndpoint
    public var target: ConnectorEndpoint
    public var routing: ConnectorRouting
    public var style: ConnectorStyle
    public var label: ConnectorLabel?

    public init(
        id: UUID = UUID(),
        source: ConnectorEndpoint,
        target: ConnectorEndpoint,
        routing: ConnectorRouting = .orthogonalAuto,
        style: ConnectorStyle = .default,
        label: ConnectorLabel? = nil
    ) {
        self.id = id
        self.source = source
        self.target = target
        self.routing = routing
        self.style = style
        self.label = label
    }

    public var isSelfLoop: Bool { source.objectID == target.objectID }
}
