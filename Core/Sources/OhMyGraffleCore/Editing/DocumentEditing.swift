import Foundation
import CoreGraphics

public enum AlignMode: String, CaseIterable, Sendable {
    case left, right, top, bottom, centerX, centerY
}

public enum DistributeAxis: String, CaseIterable, Sendable {
    case horizontal, vertical
}

public enum ZOrderOperation: String, CaseIterable, Sendable {
    case bringToFront, sendToBack, bringForward, sendBackward
}

/// Pure value-type editing operations on `OmniDocument`.
/// Every function mutates the document in place; the caller (app) is responsible for undo bookkeeping.
public enum DocumentEditing {

    // MARK: - Frames & selection

    /// Canvas-space bounding box of a graphic (shape frame / group union / connector polyline bbox).
    public static func frame(of id: UUID, in document: OmniDocument, resolved: [UUID: ResolvedConnector]? = nil) -> CGRect? {
        fatalError("TODO: DocumentEditing.frame(of:in:resolved:)")
    }

    /// Union bounding box of several graphics.
    public static func boundingBox(of ids: Set<UUID>, in document: OmniDocument, resolved: [UUID: ResolvedConnector]? = nil) -> CGRect? {
        fatalError("TODO: DocumentEditing.boundingBox(of:in:resolved:)")
    }

    /// Remove ids that are descendants of another selected group (selection is normalized to top-level).
    public static func topLevelSelection(_ ids: Set<UUID>, in document: OmniDocument) -> Set<UUID> {
        fatalError("TODO: DocumentEditing.topLevelSelection")
    }

    // MARK: - Layers (C1, C1a, C1b)

    /// Returns the leaf layer where new objects should go. C1: if the document has no leaf layer,
    /// one is created automatically (natural creation while drawing).
    @discardableResult
    public static func ensureEditableLayer(in document: inout OmniDocument) -> UUID {
        fatalError("TODO: DocumentEditing.ensureEditableLayer")
    }

    /// Flat list of layer tree nodes with depth/parent, in display order (root first).
    public static func flattenLayers(in document: OmniDocument) -> [(node: LayerNode, depth: Int, parentID: UUID?)] {
        fatalError("TODO: DocumentEditing.flattenLayers")
    }

    /// Find a layer node (group or leaf) by id.
    public static func layerNode(withID id: UUID, in document: OmniDocument) -> LayerNode? {
        fatalError("TODO: DocumentEditing.layerNode")
    }

    /// Create an empty layer group (C1b).
    @discardableResult
    public static func createLayerGroup(name: String = "图层组", in document: inout OmniDocument, childIDs: [UUID] = []) -> UUID? {
        fatalError("TODO: DocumentEditing.createLayerGroup")
    }

    /// Drag & drop move (C1a/C1b).
    /// - `parentID == nil` moves to root level at `index` (nil = end).
    /// - `parentID != nil` moves into that group at `index` (nil = end).
    /// Rejects moving a node into itself or its own descendant.
    @discardableResult
    public static func moveLayer(id: UUID, toParent parentID: UUID?, at index: Int?, in document: inout OmniDocument) -> Bool {
        fatalError("TODO: DocumentEditing.moveLayer")
    }

    /// Delete a layer node (and its contents).
    @discardableResult
    public static func deleteLayer(id: UUID, in document: inout OmniDocument) -> Bool {
        fatalError("TODO: DocumentEditing.deleteLayer")
    }

    // MARK: - Creation

    /// Add a pre-built shape to the document. C1: creates a layer automatically if needed.
    @discardableResult
    public static func addShape(_ shape: ShapeObject, to document: inout OmniDocument, layerID: UUID? = nil, at index: Int? = nil) -> ShapeObject {
        fatalError("TODO: DocumentEditing.addShape(_:to:layerID:at:)")
    }

    /// Create & add a default shape of `kind` with `frame`.
    @discardableResult
    public static func addShape(kind: ShapeKind, frame: CGRect, in document: inout OmniDocument, layerID: UUID? = nil) -> ShapeObject {
        fatalError("TODO: DocumentEditing.addShape(kind:frame:in:layerID:)")
    }

    /// Add an image shape (D5).
    @discardableResult
    public static func addImage(data: Data, frame: CGRect, in document: inout OmniDocument, layerID: UUID? = nil) -> ShapeObject {
        fatalError("TODO: DocumentEditing.addImage")
    }

    /// Suggest sides for a new connector (source side facing target, target side facing source).
    public static func suggestedSides(from sourceID: UUID, to targetID: UUID, in document: OmniDocument) -> (source: PortSide, target: PortSide) {
        fatalError("TODO: DocumentEditing.suggestedSides")
    }

    /// Add a connector between two shapes; picks sides automatically when not obvious.
    @discardableResult
    public static func addConnector(from sourceID: UUID, to targetID: UUID, in document: inout OmniDocument, routing: ConnectorRouting = .orthogonalAuto) -> ConnectorObject? {
        fatalError("TODO: DocumentEditing.addConnector(from:to:in:routing:)")
    }

    /// Add a connector with explicit endpoints.
    @discardableResult
    public static func addConnector(source: ConnectorEndpoint, target: ConnectorEndpoint, in document: inout OmniDocument, routing: ConnectorRouting = .orthogonalAuto) -> ConnectorObject? {
        fatalError("TODO: DocumentEditing.addConnector(source:target:in:routing:)")
    }

    // MARK: - Move / resize

    /// Translate selected graphics by `delta` (G2/F3). Connector waypoints move too; connectors whose
    /// endpoints are both selected keep their relative geometry.
    public static func move(ids: Set<UUID>, by delta: CGSize, in document: inout OmniDocument) {
        fatalError("TODO: DocumentEditing.move")
    }

    /// Set a shape's frame directly (D12 numeric editing / resize handle).
    public static func resizeShape(id: UUID, to frame: CGRect, in document: inout OmniDocument) {
        fatalError("TODO: DocumentEditing.resizeShape")
    }

    /// Scale (move + resize) a selection (e.g. group resize F3) from oldBounds to newBounds.
    public static func scaleSelection(ids: Set<UUID>, from oldBounds: CGRect, to newBounds: CGRect, in document: inout OmniDocument) {
        fatalError("TODO: DocumentEditing.scaleSelection")
    }

    // MARK: - Duplicate / delete / copy-paste (G3, G4)

    /// Duplicate selected graphics with an offset (G4 / D key). Internal connectors (both ends selected)
    /// are duplicated too and rewired to the copies. Returns the new ids.
    @discardableResult
    public static func duplicate(ids: Set<UUID>, in document: inout OmniDocument, offset: CGSize = CGSize(width: 24, height: 24)) -> Set<UUID> {
        fatalError("TODO: DocumentEditing.duplicate")
    }

    /// Delete selected graphics. Connectors attached to deleted shapes are removed as well (G3).
    public static func delete(ids: Set<UUID>, in document: inout OmniDocument) {
        fatalError("TODO: DocumentEditing.delete")
    }

    /// Serialize a selection for the pasteboard (G3 复制 / 剪切).
    public static func copyPayload(of ids: Set<UUID>, in document: OmniDocument) -> Data? {
        fatalError("TODO: DocumentEditing.copyPayload")
    }

    /// Paste a payload into the document; returns newly created ids.
    @discardableResult
    public static func paste(payload: Data, into document: inout OmniDocument, offset: CGSize = CGSize(width: 24, height: 24)) -> Set<UUID> {
        fatalError("TODO: DocumentEditing.paste")
    }

    // MARK: - Grouping (F1, F5)

    /// Group the given top-level graphics (same parent) into a new GroupObject. Returns the new group id.
    @discardableResult
    public static func groupGraphics(ids: Set<UUID>, in document: inout OmniDocument) -> UUID? {
        fatalError("TODO: DocumentEditing.groupGraphics")
    }

    /// Ungroup a group: children take the group's place. Returns the revealed child ids.
    @discardableResult
    public static func ungroup(groupID: UUID, in document: inout OmniDocument) -> Set<UUID> {
        fatalError("TODO: DocumentEditing.ungroup")
    }

    // MARK: - Align / distribute (G5, G6, H3)

    public static func align(ids: Set<UUID>, mode: AlignMode, in document: inout OmniDocument) {
        fatalError("TODO: DocumentEditing.align")
    }

    public static func distribute(ids: Set<UUID>, axis: DistributeAxis, in document: inout OmniDocument) {
        fatalError("TODO: DocumentEditing.distribute")
    }

    // MARK: - Z-order (G7, E10)

    public static func reorder(ids: Set<UUID>, operation: ZOrderOperation, in document: inout OmniDocument) {
        fatalError("TODO: DocumentEditing.reorder")
    }

    // MARK: - Bulk style updates (G9)

    public static func updateShapes(ids: Set<UUID>, in document: inout OmniDocument, _ transform: (inout ShapeObject) -> Void) {
        fatalError("TODO: DocumentEditing.updateShapes")
    }

    public static func updateConnectors(ids: Set<UUID>, in document: inout OmniDocument, _ transform: (inout ConnectorObject) -> Void) {
        fatalError("TODO: DocumentEditing.updateConnectors")
    }
}
