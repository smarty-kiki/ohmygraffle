import Foundation
import CoreGraphics

/// The root document of ohmygraffle.
/// Simplified OmniGraffle model: exactly ONE infinite canvas (no multiple canvases / artboards).
public struct OmniDocument: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var canvas: Canvas

    public init(version: Int = OmniDocument.currentVersion, canvas: Canvas = Canvas()) {
        self.version = version
        self.canvas = canvas
    }

    /// A fresh document with a single empty layer "图层 1".
    public static func newDocument() -> OmniDocument {
        OmniDocument(canvas: Canvas())
    }
}

/// Single infinite canvas.
public struct Canvas: Codable, Equatable, Sendable {
    /// Layer tree. Leaf layers hold objects; groups hold child layers/groups.
    public var layers: [LayerNode]
    /// Default canvas background (single default style, see B8).
    public var backgroundColor: RGBAColor
    /// Default grid style (single default style, see B4/B8).
    public var grid: GridStyle

    public init(
        layers: [LayerNode] = [LayerNode.layer(name: "图层 1")],
        backgroundColor: RGBAColor = .white,
        grid: GridStyle = .default
    ) {
        self.layers = layers
        self.backgroundColor = backgroundColor
        self.grid = grid
    }
}

public struct GridStyle: Codable, Equatable, Sendable {
    public var isVisible: Bool
    public var isSnapEnabled: Bool
    /// Grid spacing in canvas points.
    public var spacing: Double
    public var color: RGBAColor
    public var lineWidth: Double

    public init(
        isVisible: Bool = true,
        isSnapEnabled: Bool = true,
        spacing: Double = 20,
        color: RGBAColor = RGBAColor(red: 0.86, green: 0.86, blue: 0.9),
        lineWidth: Double = 0.5
    ) {
        self.isVisible = isVisible
        self.isSnapEnabled = isSnapEnabled
        self.spacing = spacing
        self.color = color
        self.lineWidth = lineWidth
    }

    public static let `default` = GridStyle()
}

/// A node of the layer tree.
/// - When `children == nil` it is a leaf **layer** that can hold graphics (`objects`).
/// - When `children != nil` it is a **layer group** (containment) holding child layers / groups.
public struct LayerNode: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// nil => leaf layer; non-nil => layer group.
    public var children: [LayerNode]?
    /// Graphics owned by a leaf layer. Always empty for groups.
    public var objects: [Graphic]

    public init(id: UUID = UUID(), name: String, children: [LayerNode]? = nil, objects: [Graphic] = []) {
        self.id = id
        self.name = name
        self.children = children
        self.objects = objects
    }

    public static func layer(id: UUID = UUID(), name: String, objects: [Graphic] = []) -> LayerNode {
        LayerNode(id: id, name: name, children: nil, objects: objects)
    }

    public static func group(id: UUID = UUID(), name: String, children: [LayerNode] = []) -> LayerNode {
        LayerNode(id: id, name: name, children: children, objects: [])
    }

    public var isGroup: Bool { children != nil }
}
