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
public enum ConnectorLabelPosition: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    /// At the middle of the connector path.
    case middle
    /// Near the source shape (snapped along the path close to the start).
    case nearStart
    /// Near the target shape (snapped along the path close to the end).
    case nearEnd

    /// 固定展示顺序：起点附近 → 正中 → 终点附近。
    public static let orderedCases: [ConnectorLabelPosition] = [.nearStart, .middle, .nearEnd]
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
    /// E7: 三个正式位置（起点附近 / 正中 / 终点附近）各最多一个文字标签。
    /// 按 `ConnectorLabelPosition.orderedCases` 排序。
    public var labels: [ConnectorLabel]

    public init(
        id: UUID = UUID(),
        source: ConnectorEndpoint,
        target: ConnectorEndpoint,
        routing: ConnectorRouting = .orthogonalAuto,
        style: ConnectorStyle = .default,
        label: ConnectorLabel? = nil,
        labels: [ConnectorLabel] = []
    ) {
        self.id = id
        self.source = source
        self.target = target
        self.routing = routing
        self.style = style
        let initial = labels.isEmpty ? (label.map { [$0] } ?? []) : labels
        self.labels = ConnectorObject.normalizedLabels(initial)
    }

    public var isSelfLoop: Bool { source.objectID == target.objectID }

    /// 兼容旧的单标签接口：读取第一个标签；写入时按标签自身 position 添加 / 更新（nil 删除全部标签）。
    public var label: ConnectorLabel? {
        get { labels.first }
        set {
            if let newValue {
                setLabel(newValue, at: newValue.position)
            } else {
                labels.removeAll()
            }
        }
    }

    /// 取某个正式位置上的标签。
    public func label(at position: ConnectorLabelPosition) -> ConnectorLabel? {
        labels.first { $0.position == position }
    }

    /// 在某个正式位置设置标签；传 nil 删除该位置的标签（其它位置的标签不受影响）。
    public mutating func setLabel(_ label: ConnectorLabel?, at position: ConnectorLabelPosition) {
        labels.removeAll { $0.position == position }
        if var label {
            label.position = position
            labels.append(label)
            labels = ConnectorObject.normalizedLabels(labels)
        }
    }

    /// 去重（同一位置只保留一个）并按固定顺序排序。
    public static func normalizedLabels(_ input: [ConnectorLabel]) -> [ConnectorLabel] {
        var byPosition: [ConnectorLabelPosition: ConnectorLabel] = [:]
        for label in input {
            byPosition[label.position] = label
        }
        return ConnectorLabelPosition.orderedCases.compactMap { byPosition[$0] }
    }

    private enum CodingKeys: String, CodingKey {
        case id, source, target, routing, style, labels
        /// 旧版快照只有单个 label 字段，解码时兼容读取。
        case label
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        source = try container.decode(ConnectorEndpoint.self, forKey: .source)
        target = try container.decode(ConnectorEndpoint.self, forKey: .target)
        routing = try container.decode(ConnectorRouting.self, forKey: .routing)
        style = try container.decode(ConnectorStyle.self, forKey: .style)
        if let list = try container.decodeIfPresent([ConnectorLabel].self, forKey: .labels) {
            labels = ConnectorObject.normalizedLabels(list)
        } else if let single = try container.decodeIfPresent(ConnectorLabel.self, forKey: .label) {
            labels = ConnectorObject.normalizedLabels([single])
        } else {
            labels = []
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(source, forKey: .source)
        try container.encode(target, forKey: .target)
        try container.encode(routing, forKey: .routing)
        try container.encode(style, forKey: .style)
        try container.encode(labels, forKey: .labels)
    }
}
