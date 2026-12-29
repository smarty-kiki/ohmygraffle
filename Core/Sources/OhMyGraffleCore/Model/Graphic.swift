import Foundation
import CoreGraphics

// MARK: - Shape kinds

public enum SwimlaneOrientation: String, Codable, Equatable, Sendable {
    /// Header band along the top, content area below.
    case horizontal
    /// Header band along the left, content area on the right.
    case vertical
}

public enum ShapeKind: Codable, Equatable, Sendable {
    case rectangle
    case roundedRectangle
    case diamond
    case textBlock
    case swimlane(SwimlaneOrientation)
    case image

    public var isSwimlane: Bool {
        if case .swimlane = self { return true }
        return false
    }
}

// MARK: - Shape

public struct ShapeObject: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var kind: ShapeKind
    /// Frame in canvas coordinates (top-left origin, y grows downward).
    public var frame: CGRect
    public var text: String
    public var textStyle: TextStyle
    public var fill: FillStyle
    public var stroke: StrokeStyle?
    public var shadow: ShadowStyle?
    public var opacity: Double
    /// Corner radius (D14). Used when rendering rectangles / rounded rectangles.
    public var cornerRadius: Double
    /// Inline image bytes for `.image` shapes (D5).
    public var imageData: Data?
    /// Header band thickness for swimlane shapes (D4).
    public var swimlaneHeaderSize: Double
    /// Optional header fill for swimlane shapes.
    public var swimlaneHeaderFill: FillStyle

    public init(
        id: UUID = UUID(),
        kind: ShapeKind,
        frame: CGRect,
        text: String = "",
        textStyle: TextStyle = .defaultShapeText,
        fill: FillStyle = .solid(.white),
        stroke: StrokeStyle? = StrokeStyle(),
        shadow: ShadowStyle? = nil,
        opacity: Double = 1,
        cornerRadius: Double = 0,
        imageData: Data? = nil,
        swimlaneHeaderSize: Double = 36,
        swimlaneHeaderFill: FillStyle = .solid(RGBAColor(red: 0.93, green: 0.94, blue: 0.96))
    ) {
        self.id = id
        self.kind = kind
        self.frame = frame
        self.text = text
        self.textStyle = textStyle
        self.fill = fill
        self.stroke = stroke
        self.shadow = shadow
        self.opacity = opacity
        self.cornerRadius = cornerRadius
        self.imageData = imageData
        self.swimlaneHeaderSize = swimlaneHeaderSize
        self.swimlaneHeaderFill = swimlaneHeaderFill
    }

    public var isTextBlock: Bool {
        if case .textBlock = kind { return true }
        return false
    }

    public var isImage: Bool {
        if case .image = kind { return true }
        return false
    }

    /// Defaults used when creating new shapes from the toolbar / palette.
    public static func makeDefault(kind: ShapeKind, frame: CGRect) -> ShapeObject {
        switch kind {
        case .textBlock:
            return ShapeObject(
                kind: .textBlock,
                frame: frame,
                text: "文本",
                textStyle: .defaultTextBlock,
                fill: .none,
                stroke: nil,
                cornerRadius: 0
            )
        case .diamond:
            return ShapeObject(kind: .diamond, frame: frame, cornerRadius: 0)
        case .roundedRectangle:
            return ShapeObject(kind: .roundedRectangle, frame: frame, cornerRadius: 10)
        case .rectangle:
            return ShapeObject(kind: .rectangle, frame: frame, cornerRadius: 0)
        case .swimlane(let orientation):
            var s = ShapeObject(kind: .swimlane(orientation), frame: frame, text: "泳道", cornerRadius: 2)
            s.swimlaneHeaderSize = 36
            return s
        case .image:
            return ShapeObject(kind: .image, frame: frame, fill: .none, stroke: nil)
        }
    }
}

// MARK: - Group

public struct GroupObject: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var children: [Graphic]

    public init(id: UUID = UUID(), children: [Graphic] = []) {
        self.id = id
        self.children = children
    }
}

// MARK: - Graphic

public enum Graphic: Codable, Equatable, Identifiable, Sendable {
    case shape(ShapeObject)
    case connector(ConnectorObject)
    case group(GroupObject)

    public var id: UUID {
        switch self {
        case .shape(let shape): return shape.id
        case .connector(let connector): return connector.id
        case .group(let group): return group.id
        }
    }

    public var isConnector: Bool {
        if case .connector = self { return true }
        return false
    }

    public var shape: ShapeObject? {
        if case .shape(let value) = self { return value }
        return nil
    }

    public var connector: ConnectorObject? {
        if case .connector(let value) = self { return value }
        return nil
    }

    public var group: GroupObject? {
        if case .group(let value) = self { return value }
        return nil
    }
}
