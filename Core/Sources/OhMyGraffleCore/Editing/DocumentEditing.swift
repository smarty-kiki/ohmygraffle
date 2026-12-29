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
        guard let graphic = document.graphic(withID: id) else { return nil }
        let map = resolved ?? ConnectionResolver.resolve(document: document)
        return frame(ofGraphic: graphic, in: document, resolved: map)
    }

    /// Union bounding box of several graphics.
    public static func boundingBox(of ids: Set<UUID>, in document: OmniDocument, resolved: [UUID: ResolvedConnector]? = nil) -> CGRect? {
        let map = resolved ?? ConnectionResolver.resolve(document: document)
        var result: CGRect?
        for id in ids {
            guard let graphic = document.graphic(withID: id) else { continue }
            if let f = frame(ofGraphic: graphic, in: document, resolved: map) {
                result = unionRect(result, f)
            }
        }
        return result
    }

    /// Remove ids that are descendants of another selected group (selection is normalized to top-level).
    public static func topLevelSelection(_ ids: Set<UUID>, in document: OmniDocument) -> Set<UUID> {
        var result: Set<UUID> = []
        for id in ids {
            let ancestors = document.ancestorGroupIDs(of: id)
            if ancestors.contains(where: { ids.contains($0) }) { continue }
            result.insert(id)
        }
        return result
    }

    private static func frame(ofGraphic graphic: Graphic, in document: OmniDocument, resolved: [UUID: ResolvedConnector]) -> CGRect? {
        switch graphic {
        case .shape(let shape):
            return shape.frame
        case .connector(let connector):
            let resolvedConnector = resolved[connector.id] ?? ConnectionResolver.resolve(document: document)[connector.id]
            guard let points = resolvedConnector?.points, !points.isEmpty else { return nil }
            return CGRect(bounding: points)
        case .group(let group):
            var result: CGRect?
            for child in group.children {
                if let childFrame = frame(ofGraphic: child, in: document, resolved: resolved) {
                    result = unionRect(result, childFrame)
                }
            }
            return result
        }
    }

    private static func unionRect(_ a: CGRect?, _ b: CGRect?) -> CGRect? {
        guard var ra = a else { return b }
        guard var rb = b else { return a }
        ra = ra.standardized
        rb = rb.standardized
        let minX = min(ra.minX, rb.minX)
        let minY = min(ra.minY, rb.minY)
        let maxX = max(ra.maxX, rb.maxX)
        let maxY = max(ra.maxY, rb.maxY)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    // MARK: - Layers (C1, C1a, C1b)

    /// Returns the leaf layer where new objects should go. C1: if the document has no leaf layer,
    /// one is created automatically (natural creation while drawing).
    @discardableResult
    public static func ensureEditableLayer(in document: inout OmniDocument) -> UUID {
        if let existing = document.allLeafLayers().first {
            return existing.id
        }
        let node = LayerNode.layer(name: "图层 1")
        document.canvas.layers.append(node)
        return node.id
    }

    /// Flat list of layer tree nodes with depth/parent, in display order (root first).
    public static func flattenLayers(in document: OmniDocument) -> [(node: LayerNode, depth: Int, parentID: UUID?)] {
        var result: [(node: LayerNode, depth: Int, parentID: UUID?)] = []
        func visit(_ nodes: [LayerNode], depth: Int, parentID: UUID?) {
            for node in nodes {
                result.append((node: node, depth: depth, parentID: parentID))
                if let children = node.children {
                    visit(children, depth: depth + 1, parentID: node.id)
                }
            }
        }
        visit(document.canvas.layers, depth: 0, parentID: nil)
        return result
    }

    /// Find a layer node (group or leaf) by id.
    public static func layerNode(withID id: UUID, in document: OmniDocument) -> LayerNode? {
        findLayerNode(id, in: document.canvas.layers)
    }

    /// Create an empty layer group (C1b).
    @discardableResult
    public static func createLayerGroup(name: String = "图层组", in document: inout OmniDocument, childIDs: [UUID] = []) -> UUID? {
        var uniqueIDs: [UUID] = []
        var seen: Set<UUID> = []
        for id in childIDs where seen.insert(id).inserted {
            uniqueIDs.append(id)
        }
        for id in uniqueIDs {
            guard findLayerNode(id, in: document.canvas.layers) != nil else { return nil }
        }

        let idSet = Set(uniqueIDs)
        let anchor = idSet.isEmpty ? nil : firstSelectedLayerHit(in: document.canvas.layers, ids: idSet, parentID: nil)

        var detached: [LayerNode] = []
        if !idSet.isEmpty {
            detachLayerNodes(&document.canvas.layers, ids: idSet, removed: &detached)
        }

        let newGroup = LayerNode.group(name: name, children: detached)
        var inserted = false
        if let anchor = anchor {
            if let parentID = anchor.parentID {
                inserted = insertLayerNode(newGroup, intoGroup: parentID, at: anchor.index, in: &document.canvas.layers)
            } else {
                let index = min(max(anchor.index, 0), document.canvas.layers.count)
                document.canvas.layers.insert(newGroup, at: index)
                inserted = true
            }
        }
        if !inserted {
            document.canvas.layers.append(newGroup)
        }
        return newGroup.id
    }

    /// Drag & drop move (C1a/C1b).
    /// - `parentID == nil` moves to root level at `index` (nil = end).
    /// - `parentID != nil` moves into that group at `index` (nil = end).
    /// Rejects moving a node into itself or its own descendant.
    @discardableResult
    public static func moveLayer(id: UUID, toParent parentID: UUID?, at index: Int?, in document: inout OmniDocument) -> Bool {
        guard let sourceNode = findLayerNode(id, in: document.canvas.layers) else { return false }
        if let parentID = parentID {
            if parentID == id { return false }
            guard let parentNode = findLayerNode(parentID, in: document.canvas.layers) else { return false }
            guard parentNode.children != nil else { return false }
            if let children = sourceNode.children, containsLayerNode(parentID, in: children) {
                return false
            }
        }
        guard let removed = removeLayerNode(id: id, from: &document.canvas.layers) else { return false }
        if let parentID = parentID {
            if insertLayerNode(removed, intoGroup: parentID, at: index, in: &document.canvas.layers) {
                return true
            }
            // Should not happen after validation; restore to root so nothing is lost.
            document.canvas.layers.append(removed)
            return false
        } else {
            let count = document.canvas.layers.count
            let target = index.map { min(max($0, 0), count) } ?? count
            document.canvas.layers.insert(removed, at: target)
            return true
        }
    }

    /// Delete a layer node (and its contents).
    @discardableResult
    public static func deleteLayer(id: UUID, in document: inout OmniDocument) -> Bool {
        removeLayerNode(id: id, from: &document.canvas.layers) != nil
    }

    // MARK: - Creation

    /// Add a pre-built shape to the document. C1: creates a layer automatically if needed.
    @discardableResult
    public static func addShape(_ shape: ShapeObject, to document: inout OmniDocument, layerID: UUID? = nil, at index: Int? = nil) -> ShapeObject {
        var targetLayerID: UUID?
        if let layerID = layerID,
           let node = findLayerNode(layerID, in: document.canvas.layers),
           node.children == nil {
            targetLayerID = layerID
        }
        let leafID = targetLayerID ?? ensureEditableLayer(in: &document)
        if !insertGraphic(.shape(shape), intoLeafLayer: leafID, at: index, in: &document) {
            let fallbackID = ensureEditableLayer(in: &document)
            _ = insertGraphic(.shape(shape), intoLeafLayer: fallbackID, at: index, in: &document)
        }
        return shape
    }

    /// Create & add a default shape of `kind` with `frame`.
    @discardableResult
    public static func addShape(kind: ShapeKind, frame: CGRect, in document: inout OmniDocument, layerID: UUID? = nil) -> ShapeObject {
        let shape = ShapeObject.makeDefault(kind: kind, frame: frame)
        return addShape(shape, to: &document, layerID: layerID)
    }

    /// Add an image shape (D5).
    @discardableResult
    public static func addImage(data: Data, frame: CGRect, in document: inout OmniDocument, layerID: UUID? = nil) -> ShapeObject {
        let shape = ShapeObject(kind: .image, frame: frame, fill: .none, stroke: nil, imageData: data)
        return addShape(shape, to: &document, layerID: layerID)
    }

    /// Suggest sides for a new connector (source side facing target, target side facing source).
    public static func suggestedSides(from sourceID: UUID, to targetID: UUID, in document: OmniDocument) -> (source: PortSide, target: PortSide) {
        if sourceID == targetID { return (.right, .bottom) }
        guard let sourceFrame = document.shape(withID: sourceID)?.frame,
              let targetFrame = document.shape(withID: targetID)?.frame else {
            return (.right, .left)
        }
        let sourceSide = ConnectionResolver.nearestSide(of: sourceFrame, toward: targetFrame.center)
        let targetSide = ConnectionResolver.nearestSide(of: targetFrame, toward: sourceFrame.center)
        return (sourceSide, targetSide)
    }

    /// Add a connector between two shapes; picks sides automatically when not obvious.
    @discardableResult
    public static func addConnector(from sourceID: UUID, to targetID: UUID, in document: inout OmniDocument, routing: ConnectorRouting = .orthogonalAuto) -> ConnectorObject? {
        guard document.shape(withID: sourceID) != nil, document.shape(withID: targetID) != nil else { return nil }
        let sides = suggestedSides(from: sourceID, to: targetID, in: document)
        let connector = ConnectorObject(
            source: ConnectorEndpoint(objectID: sourceID, side: sides.source),
            target: ConnectorEndpoint(objectID: targetID, side: sides.target),
            routing: routing
        )
        appendConnectorToSourceLayer(connector, sourceShapeID: sourceID, in: &document)
        return connector
    }

    /// Add a connector with explicit endpoints.
    @discardableResult
    public static func addConnector(source: ConnectorEndpoint, target: ConnectorEndpoint, in document: inout OmniDocument, routing: ConnectorRouting = .orthogonalAuto) -> ConnectorObject? {
        guard document.shape(withID: source.objectID) != nil, document.shape(withID: target.objectID) != nil else { return nil }
        let connector = ConnectorObject(source: source, target: target, routing: routing)
        appendConnectorToSourceLayer(connector, sourceShapeID: source.objectID, in: &document)
        return connector
    }

    // MARK: - Move / resize

    /// Translate selected graphics by `delta` (G2/F3). Connector waypoints move too; connectors whose
    /// endpoints are both selected keep their relative geometry.
    public static func move(ids: Set<UUID>, by delta: CGSize, in document: inout OmniDocument) {
        let top = topLevelSelection(ids, in: document)
        for id in top {
            document.updateGraphic(id: id) { graphic in
                translateGraphic(&graphic, by: delta)
            }
        }
    }

    /// Set a shape's frame directly (D12 numeric editing / resize handle).
    public static func resizeShape(id: UUID, to frame: CGRect, in document: inout OmniDocument) {
        document.updateShape(id: id) { shape in
            shape.frame = frame.standardized
        }
    }

    /// Scale (move + resize) a selection (e.g. group resize F3) from oldBounds to newBounds.
    public static func scaleSelection(ids: Set<UUID>, from oldBounds: CGRect, to newBounds: CGRect, in document: inout OmniDocument) {
        let top = topLevelSelection(ids, in: document)
        guard !top.isEmpty else { return }
        let old = oldBounds.standardized
        let new = newBounds.standardized
        let sx: CGFloat = old.width == 0 ? 1 : new.width / old.width
        let sy: CGFloat = old.height == 0 ? 1 : new.height / old.height
        for id in top {
            document.updateGraphic(id: id) { graphic in
                scaleGraphic(&graphic, from: old, to: new, sx: sx, sy: sy)
            }
        }
    }

    // MARK: - Duplicate / delete / copy-paste (G3, G4)

    /// Duplicate selected graphics with an offset (G4 / D key). Internal connectors (both ends selected)
    /// are duplicated too and rewired to the copies. Returns the new ids.
    @discardableResult
    public static func duplicate(ids: Set<UUID>, in document: inout OmniDocument, offset: CGSize = CGSize(width: 24, height: 24)) -> Set<UUID> {
        let ordered = sortedExistingTopLevel(ids, in: document)
        guard !ordered.isEmpty else { return [] }

        var shapeIDMap: [UUID: UUID] = [:]
        var rawCopies: [(sourceID: UUID, copy: Graphic, layerID: UUID?)] = []
        for id in ordered {
            guard let original = document.graphic(withID: id) else { continue }
            let copy = deepCopy(original, shapeIDMap: &shapeIDMap)
            rawCopies.append((sourceID: id, copy: copy, layerID: document.layerID(containing: id)))
        }
        guard !rawCopies.isEmpty else { return [] }

        var entries: [(sourceID: UUID, copy: Graphic, layerID: UUID?)] = []
        entries.reserveCapacity(rawCopies.count)
        for raw in rawCopies {
            var copy = remapInternalConnectors(raw.copy, shapeIDMap: shapeIDMap)
            translateGraphic(&copy, by: offset)
            entries.append((sourceID: raw.sourceID, copy: copy, layerID: raw.layerID))
        }

        var newIDs: Set<UUID> = []
        var byLayer: [UUID: [(sourceID: UUID, copy: Graphic)]] = [:]
        var layerOrder: [UUID] = []
        for entry in entries {
            newIDs.insert(entry.copy.id)
            guard let layerID = entry.layerID else { continue }
            if byLayer[layerID] == nil { layerOrder.append(layerID) }
            byLayer[layerID, default: []].append((sourceID: entry.sourceID, copy: entry.copy))
        }

        for layerID in layerOrder {
            guard let items = byLayer[layerID] else { continue }
            let sourceIDs = Set(items.map { $0.sourceID })
            let copies = items.map { $0.copy }
            _ = mutateLayerNode(&document.canvas.layers, layerID: layerID) { node in
                guard node.children == nil else { return false }
                var insertAt = node.objects.count
                if let lastOriginal = node.objects.lastIndex(where: { sourceIDs.contains($0.id) }) {
                    insertAt = lastOriginal + 1
                }
                insertAt = min(max(insertAt, 0), node.objects.count)
                node.objects.insert(contentsOf: copies, at: insertAt)
                return true
            }
        }
        return newIDs
    }

    /// Delete selected graphics. Connectors attached to deleted shapes are removed as well (G3).
    public static func delete(ids: Set<UUID>, in document: inout OmniDocument) {
        let top = topLevelSelection(ids, in: document)
        guard !top.isEmpty else { return }
        var deletedShapeIDs: Set<UUID> = []
        for id in top {
            guard let graphic = document.graphic(withID: id) else { continue }
            collectShapeIDs(in: graphic, into: &deletedShapeIDs)
            document.removeGraphic(id: id)
        }
        guard !deletedShapeIDs.isEmpty else { return }
        for connector in document.allConnectors() {
            if deletedShapeIDs.contains(connector.source.objectID) || deletedShapeIDs.contains(connector.target.objectID) {
                document.removeGraphic(id: connector.id)
            }
        }
    }

    /// Serialize a selection for the pasteboard (G3 复制 / 剪切).
    public static func copyPayload(of ids: Set<UUID>, in document: OmniDocument) -> Data? {
        let ordered = sortedExistingTopLevel(ids, in: document)
        guard !ordered.isEmpty else { return nil }
        var graphics: [Graphic] = []
        graphics.reserveCapacity(ordered.count)
        for id in ordered {
            if let graphic = document.graphic(withID: id) {
                graphics.append(graphic)
            }
        }
        guard !graphics.isEmpty else { return nil }
        return try? JSONEncoder().encode(ClipboardPayload(graphics: graphics))
    }

    /// Paste a payload into the document; returns newly created ids.
    @discardableResult
    public static func paste(payload: Data, into document: inout OmniDocument, offset: CGSize = CGSize(width: 24, height: 24)) -> Set<UUID> {
        guard let decoded = try? JSONDecoder().decode(ClipboardPayload.self, from: payload), !decoded.graphics.isEmpty else {
            return []
        }
        var shapeIDMap: [UUID: UUID] = [:]
        var copies: [Graphic] = []
        copies.reserveCapacity(decoded.graphics.count)
        for graphic in decoded.graphics {
            copies.append(deepCopy(graphic, shapeIDMap: &shapeIDMap))
        }
        var toInsert: [Graphic] = []
        for copy in copies {
            guard var filtered = remapAndFilterPasted(copy, shapeIDMap: shapeIDMap, document: document) else { continue }
            translateGraphic(&filtered, by: offset)
            toInsert.append(filtered)
        }
        guard !toInsert.isEmpty else { return [] }
        let layerID = ensureEditableLayer(in: &document)
        if !appendGraphics(toInsert, toLeafLayer: layerID, in: &document) {
            let fallback = ensureEditableLayer(in: &document)
            _ = appendGraphics(toInsert, toLeafLayer: fallback, in: &document)
        }
        return Set(toInsert.map { $0.id })
    }

    // MARK: - Grouping (F1, F5)

    /// Group the given top-level graphics (same parent) into a new GroupObject. Returns the new group id.
    @discardableResult
    public static func groupGraphics(ids: Set<UUID>, in document: inout OmniDocument) -> UUID? {
        let ordered = sortedExistingTopLevel(ids, in: document)
        guard !ordered.isEmpty else { return nil }
        let selected = Set(ordered)

        // Target leaf layer: the leaf layer of the first selected graphic in document order.
        guard let targetLayer = document.allLeafLayers().first(where: { layer in
            layer.objects.contains { graphicContainsAnyID($0, ids: selected) }
        }) else { return nil }

        let objectsBefore = targetLayer.objects
        let anchorIndex = objectsBefore.indices.last(where: { graphicContainsAnyID(objectsBefore[$0], ids: selected) })
        let insertIndex: Int
        if let anchorIndex = anchorIndex {
            insertIndex = objectsBefore[0..<anchorIndex].filter { !selected.contains($0.id) }.count
        } else {
            insertIndex = objectsBefore.count
        }

        var children: [Graphic] = []
        for layer in document.allLeafLayers() {
            collectSelectedGraphics(layer.objects, ids: selected, into: &children)
        }

        for id in ordered {
            document.removeGraphic(id: id)
        }

        let groupID = UUID()
        let newGroup = Graphic.group(GroupObject(id: groupID, children: children))
        let targetLayerID = targetLayer.id
        _ = mutateLayerNode(&document.canvas.layers, layerID: targetLayerID) { node in
            guard node.children == nil else { return false }
            let idx = min(max(insertIndex, 0), node.objects.count)
            node.objects.insert(newGroup, at: idx)
            return true
        }
        return groupID
    }

    /// Ungroup a group: children take the group's place. Returns the revealed child ids.
    @discardableResult
    public static func ungroup(groupID: UUID, in document: inout OmniDocument) -> Set<UUID> {
        guard let graphic = document.graphic(withID: groupID), case .group(let group) = graphic else {
            return []
        }
        var replaced = false
        _ = withContainerList(containing: groupID, in: &document) { list in
            guard let index = list.firstIndex(where: { $0.id == groupID }) else { return }
            list.replaceSubrange(index...index, with: group.children)
            replaced = true
        }
        return replaced ? Set(group.children.map { $0.id }) : []
    }

    // MARK: - Align / distribute (G5, G6, H3)

    public static func align(ids: Set<UUID>, mode: AlignMode, in document: inout OmniDocument) {
        let top = topLevelSelection(ids, in: document)
        guard top.count >= 2 else { return }
        let resolved = ConnectionResolver.resolve(document: document)
        guard let box = boundingBox(of: top, in: document, resolved: resolved) else { return }
        var moves: [(id: UUID, delta: CGSize)] = []
        for id in top {
            guard let itemFrame = frame(of: id, in: document, resolved: resolved) else { continue }
            var dx: CGFloat = 0
            var dy: CGFloat = 0
            switch mode {
            case .left:
                dx = box.minX - itemFrame.minX
            case .right:
                dx = box.maxX - itemFrame.maxX
            case .top:
                dy = box.minY - itemFrame.minY
            case .bottom:
                dy = box.maxY - itemFrame.maxY
            case .centerX:
                dx = box.midX - itemFrame.midX
            case .centerY:
                dy = box.midY - itemFrame.midY
            }
            if dx != 0 || dy != 0 {
                moves.append((id: id, delta: CGSize(width: dx, height: dy)))
            }
        }
        for entry in moves {
            move(ids: [entry.id], by: entry.delta, in: &document)
        }
    }

    public static func distribute(ids: Set<UUID>, axis: DistributeAxis, in document: inout OmniDocument) {
        let top = topLevelSelection(ids, in: document)
        guard top.count >= 3 else { return }
        let resolved = ConnectionResolver.resolve(document: document)
        var items: [(id: UUID, frame: CGRect)] = []
        for id in top {
            if let f = frame(of: id, in: document, resolved: resolved) {
                items.append((id: id, frame: f.standardized))
            }
        }
        guard items.count >= 3 else { return }

        switch axis {
        case .horizontal:
            items.sort {
                if $0.frame.minX != $1.frame.minX { return $0.frame.minX < $1.frame.minX }
                return $0.id.uuidString < $1.id.uuidString
            }
        case .vertical:
            items.sort {
                if $0.frame.minY != $1.frame.minY { return $0.frame.minY < $1.frame.minY }
                return $0.id.uuidString < $1.id.uuidString
            }
        }

        func minEdge(_ rect: CGRect) -> CGFloat { axis == .horizontal ? rect.minX : rect.minY }
        func maxEdge(_ rect: CGRect) -> CGFloat { axis == .horizontal ? rect.maxX : rect.maxY }
        func size(_ rect: CGRect) -> CGFloat { axis == .horizontal ? rect.width : rect.height }

        let span = maxEdge(items[items.count - 1].frame) - minEdge(items[0].frame)
        let sumSizes = items.reduce(CGFloat(0)) { $0 + size($1.frame) }
        let gap = (span - sumSizes) / CGFloat(items.count - 1)

        var cursor = minEdge(items[0].frame)
        var moves: [(id: UUID, delta: CGSize)] = []
        for i in 1..<(items.count - 1) {
            let newMin = cursor + size(items[i - 1].frame) + gap
            let delta = newMin - minEdge(items[i].frame)
            if delta != 0 {
                let sizeDelta = axis == .horizontal ? CGSize(width: delta, height: 0) : CGSize(width: 0, height: delta)
                moves.append((id: items[i].id, delta: sizeDelta))
            }
            cursor = newMin
        }
        for entry in moves {
            move(ids: [entry.id], by: entry.delta, in: &document)
        }
    }

    // MARK: - Z-order (G7, E10)

    public static func reorder(ids: Set<UUID>, operation: ZOrderOperation, in document: inout OmniDocument) {
        guard !ids.isEmpty else { return }
        var groupParents: Set<UUID> = []
        var layerParents: Set<UUID> = []
        for id in ids {
            guard document.graphic(withID: id) != nil else { continue }
            if let parentID = document.parentGroupID(of: id) {
                groupParents.insert(parentID)
            } else if let layerID = document.layerID(containing: id) {
                layerParents.insert(layerID)
            }
        }
        for parentID in groupParents {
            _ = document.updateGroup(id: parentID) { group in
                reorderList(&group.children, selected: ids, operation: operation)
            }
        }
        for layerID in layerParents {
            _ = mutateLayerNode(&document.canvas.layers, layerID: layerID) { node in
                guard node.children == nil else { return false }
                reorderList(&node.objects, selected: ids, operation: operation)
                return true
            }
        }
    }

    /// 按给定顺序重排选中的图形（`toOrder` 为自底向上顺序，与列表存储顺序一致）。
    /// 选中图形占据的原有槽位保持不变，未选中的兄弟图形位置不动，仅调整选中图形之间的相对叠放顺序。
    public static func reorder(ids: Set<UUID>, toOrder orderedIDs: [UUID], in document: inout OmniDocument) {
        let wanted = orderedIDs.filter { ids.contains($0) }
        guard wanted.count >= 2 else { return }
        let selected = Set(wanted)
        for i in document.canvas.layers.indices {
            reorderInContainers(&document.canvas.layers[i].objects, selected: selected, wanted: wanted)
        }
    }

    private static func reorderInContainers(_ list: inout [Graphic], selected: Set<UUID>, wanted: [UUID]) {
        let positions = list.indices.filter { selected.contains(list[$0].id) }
        if positions.count >= 2 {
            let currentIDs = positions.map { list[$0].id }
            let present = Set(currentIDs)
            var desired = wanted.filter { present.contains($0) }
            // 兜底：如果 wanted 缺少某些实际选中的 ID，按当前顺序补齐。
            for id in currentIDs where !desired.contains(id) {
                desired.append(id)
            }
            if desired.count == positions.count {
                let snapshot = Dictionary(uniqueKeysWithValues: positions.map { (list[$0].id, list[$0]) })
                for (slot, id) in zip(positions, desired) {
                    if let graphic = snapshot[id] {
                        list[slot] = graphic
                    }
                }
            }
        }
        for i in list.indices {
            if case .group(var group) = list[i] {
                reorderInContainers(&group.children, selected: selected, wanted: wanted)
                list[i] = .group(group)
            }
        }
    }

    // MARK: - Bulk style updates (G9)

    public static func updateShapes(ids: Set<UUID>, in document: inout OmniDocument, _ transform: (inout ShapeObject) -> Void) {
        for id in ids {
            _ = document.updateShape(id: id) { shape in
                transform(&shape)
            }
        }
    }

    public static func updateConnectors(ids: Set<UUID>, in document: inout OmniDocument, _ transform: (inout ConnectorObject) -> Void) {
        for id in ids {
            _ = document.updateConnector(id: id) { connector in
                transform(&connector)
            }
        }
    }

    // MARK: - Private helpers

    private struct ClipboardPayload: Codable {
        var graphics: [Graphic]
    }

    private static func translateGraphic(_ graphic: inout Graphic, by delta: CGSize) {
        switch graphic {
        case .shape(var shape):
            shape.frame.origin.x += delta.width
            shape.frame.origin.y += delta.height
            graphic = .shape(shape)
        case .connector(var connector):
            if case .orthogonalManual(let waypoints) = connector.routing {
                connector.routing = .orthogonalManual(waypoints: waypoints.map {
                    CGPoint(x: $0.x + delta.width, y: $0.y + delta.height)
                })
            }
            graphic = .connector(connector)
        case .group(var group):
            for i in group.children.indices {
                translateGraphic(&group.children[i], by: delta)
            }
            graphic = .group(group)
        }
    }

    private static func scaleGraphic(_ graphic: inout Graphic, from old: CGRect, to new: CGRect, sx: CGFloat, sy: CGFloat) {
        func mapPoint(_ point: CGPoint) -> CGPoint {
            CGPoint(x: new.minX + (point.x - old.minX) * sx,
                    y: new.minY + (point.y - old.minY) * sy)
        }
        switch graphic {
        case .shape(var shape):
            let origin = mapPoint(shape.frame.origin)
            shape.frame = CGRect(x: origin.x, y: origin.y, width: shape.frame.width * sx, height: shape.frame.height * sy)
            graphic = .shape(shape)
        case .connector(var connector):
            if case .orthogonalManual(let waypoints) = connector.routing {
                connector.routing = .orthogonalManual(waypoints: waypoints.map(mapPoint))
            }
            graphic = .connector(connector)
        case .group(var group):
            for i in group.children.indices {
                scaleGraphic(&group.children[i], from: old, to: new, sx: sx, sy: sy)
            }
            graphic = .group(group)
        }
    }

    private static func documentOrderIndex(in document: OmniDocument) -> [UUID: Int] {
        var order: [UUID: Int] = [:]
        for (index, graphic) in document.allGraphicsRecursive().enumerated() {
            order[graphic.id] = index
        }
        return order
    }

    private static func sortedExistingTopLevel(_ ids: Set<UUID>, in document: OmniDocument) -> [UUID] {
        let top = topLevelSelection(ids, in: document)
        let order = documentOrderIndex(in: document)
        return top
            .filter { document.graphic(withID: $0) != nil }
            .sorted {
                let a = order[$0] ?? Int.max
                let b = order[$1] ?? Int.max
                if a != b { return a < b }
                return $0.uuidString < $1.uuidString
            }
    }

    private static func deepCopy(_ graphic: Graphic, shapeIDMap: inout [UUID: UUID]) -> Graphic {
        switch graphic {
        case .shape(let shape):
            var copy = shape
            copy.id = UUID()
            shapeIDMap[shape.id] = copy.id
            return .shape(copy)
        case .connector(let connector):
            var copy = connector
            copy.id = UUID()
            return .connector(copy)
        case .group(let group):
            let newID = UUID()
            var children: [Graphic] = []
            children.reserveCapacity(group.children.count)
            for child in group.children {
                children.append(deepCopy(child, shapeIDMap: &shapeIDMap))
            }
            return .group(GroupObject(id: newID, children: children))
        }
    }

    private static func remapInternalConnectors(_ graphic: Graphic, shapeIDMap: [UUID: UUID]) -> Graphic {
        switch graphic {
        case .connector(var connector):
            if let newSource = shapeIDMap[connector.source.objectID],
               let newTarget = shapeIDMap[connector.target.objectID] {
                connector.source.objectID = newSource
                connector.target.objectID = newTarget
            }
            return .connector(connector)
        case .group(var group):
            var children: [Graphic] = []
            children.reserveCapacity(group.children.count)
            for child in group.children {
                children.append(remapInternalConnectors(child, shapeIDMap: shapeIDMap))
            }
            group.children = children
            return .group(group)
        case .shape:
            return graphic
        }
    }

    private static func remapAndFilterPasted(_ graphic: Graphic, shapeIDMap: [UUID: UUID], document: OmniDocument) -> Graphic? {
        switch graphic {
        case .shape:
            return graphic
        case .connector(var connector):
            let mappedSource = shapeIDMap[connector.source.objectID]
            let mappedTarget = shapeIDMap[connector.target.objectID]
            if mappedSource == nil, document.shape(withID: connector.source.objectID) == nil { return nil }
            if mappedTarget == nil, document.shape(withID: connector.target.objectID) == nil { return nil }
            if let mappedSource = mappedSource { connector.source.objectID = mappedSource }
            if let mappedTarget = mappedTarget { connector.target.objectID = mappedTarget }
            return .connector(connector)
        case .group(var group):
            var kept: [Graphic] = []
            kept.reserveCapacity(group.children.count)
            for child in group.children {
                if let filtered = remapAndFilterPasted(child, shapeIDMap: shapeIDMap, document: document) {
                    kept.append(filtered)
                }
            }
            group.children = kept
            return .group(group)
        }
    }

    private static func collectShapeIDs(in graphic: Graphic, into set: inout Set<UUID>) {
        switch graphic {
        case .shape(let shape):
            set.insert(shape.id)
        case .group(let group):
            for child in group.children {
                collectShapeIDs(in: child, into: &set)
            }
        case .connector:
            break
        }
    }

    // MARK: Layer tree helpers

    private static func findLayerNode(_ id: UUID, in nodes: [LayerNode]) -> LayerNode? {
        for node in nodes {
            if node.id == id { return node }
            if let children = node.children, let found = findLayerNode(id, in: children) {
                return found
            }
        }
        return nil
    }

    private static func containsLayerNode(_ id: UUID, in nodes: [LayerNode]) -> Bool {
        for node in nodes {
            if node.id == id { return true }
            if let children = node.children, containsLayerNode(id, in: children) { return true }
        }
        return false
    }

    private static func firstSelectedLayerHit(
        in nodes: [LayerNode],
        ids: Set<UUID>,
        parentID: UUID?
    ) -> (node: LayerNode, parentID: UUID?, index: Int)? {
        for (index, node) in nodes.enumerated() {
            if ids.contains(node.id) {
                return (node: node, parentID: parentID, index: index)
            }
            if let children = node.children,
               let hit = firstSelectedLayerHit(in: children, ids: ids, parentID: node.id) {
                return hit
            }
        }
        return nil
    }

    private static func detachLayerNodes(_ nodes: inout [LayerNode], ids: Set<UUID>, removed: inout [LayerNode]) {
        var index = 0
        while index < nodes.count {
            if ids.contains(nodes[index].id) {
                removed.append(nodes.remove(at: index))
                continue
            }
            if var children = nodes[index].children {
                let before = removed.count
                detachLayerNodes(&children, ids: ids, removed: &removed)
                if removed.count != before {
                    nodes[index].children = children
                }
            }
            index += 1
        }
    }

    private static func removeLayerNode(id: UUID, from nodes: inout [LayerNode]) -> LayerNode? {
        if let index = nodes.firstIndex(where: { $0.id == id }) {
            return nodes.remove(at: index)
        }
        for i in nodes.indices {
            if var children = nodes[i].children {
                if let removed = removeLayerNode(id: id, from: &children) {
                    nodes[i].children = children
                    return removed
                }
            }
        }
        return nil
    }

    private static func insertLayerNode(_ node: LayerNode, intoGroup groupID: UUID, at index: Int?, in nodes: inout [LayerNode]) -> Bool {
        for i in nodes.indices {
            if nodes[i].id == groupID {
                guard var children = nodes[i].children else { return false }
                let insertionIndex = index.map { min(max($0, 0), children.count) } ?? children.count
                children.insert(node, at: insertionIndex)
                nodes[i].children = children
                return true
            }
            if var children = nodes[i].children {
                if insertLayerNode(node, intoGroup: groupID, at: index, in: &children) {
                    nodes[i].children = children
                    return true
                }
            }
        }
        return false
    }

    /// Mutate the layer node with `layerID` wherever it is in the tree.
    private static func mutateLayerNode(_ nodes: inout [LayerNode], layerID: UUID, _ body: (inout LayerNode) -> Bool) -> Bool {
        for i in nodes.indices {
            if nodes[i].id == layerID {
                return body(&nodes[i])
            }
            if var children = nodes[i].children {
                if mutateLayerNode(&children, layerID: layerID, body) {
                    nodes[i].children = children
                    return true
                }
            }
        }
        return false
    }

    private static func insertGraphic(_ graphic: Graphic, intoLeafLayer layerID: UUID, at index: Int?, in document: inout OmniDocument) -> Bool {
        mutateLayerNode(&document.canvas.layers, layerID: layerID) { node in
            guard node.children == nil else { return false }
            let target = index.map { min(max($0, 0), node.objects.count) } ?? node.objects.count
            node.objects.insert(graphic, at: target)
            return true
        }
    }

    private static func appendGraphics(_ graphics: [Graphic], toLeafLayer layerID: UUID, in document: inout OmniDocument) -> Bool {
        mutateLayerNode(&document.canvas.layers, layerID: layerID) { node in
            guard node.children == nil else { return false }
            node.objects.append(contentsOf: graphics)
            return true
        }
    }

    private static func appendConnectorToSourceLayer(_ connector: ConnectorObject, sourceShapeID: UUID, in document: inout OmniDocument) {
        if let layerID = document.layerID(containing: sourceShapeID),
           appendGraphics([.connector(connector)], toLeafLayer: layerID, in: &document) {
            return
        }
        let fallback = ensureEditableLayer(in: &document)
        _ = appendGraphics([.connector(connector)], toLeafLayer: fallback, in: &document)
    }

    // MARK: Graphic list helpers

    /// Mutate the graphics list that directly contains `graphicID` (leaf layer objects or a group's children).
    private static func withContainerList(containing graphicID: UUID, in document: inout OmniDocument, _ body: (inout [Graphic]) -> Void) -> Bool {
        if let parentID = document.parentGroupID(of: graphicID) {
            return document.updateGroup(id: parentID) { group in
                body(&group.children)
            }
        }
        guard let layerID = document.layerID(containing: graphicID) else { return false }
        return mutateLayerNode(&document.canvas.layers, layerID: layerID) { node in
            guard node.children == nil else { return false }
            body(&node.objects)
            return true
        }
    }

    private static func reorderList(_ list: inout [Graphic], selected: Set<UUID>, operation: ZOrderOperation) {
        let count = list.count
        guard count > 1 else { return }
        switch operation {
        case .bringToFront:
            let picked = list.filter { selected.contains($0.id) }
            let rest = list.filter { !selected.contains($0.id) }
            list = rest + picked
        case .sendToBack:
            let picked = list.filter { selected.contains($0.id) }
            let rest = list.filter { !selected.contains($0.id) }
            list = picked + rest
        case .bringForward:
            var i = count - 1
            while i >= 0 {
                if selected.contains(list[i].id), i + 1 < count, !selected.contains(list[i + 1].id) {
                    list.swapAt(i, i + 1)
                }
                i -= 1
            }
        case .sendBackward:
            var i = 0
            while i < count {
                if selected.contains(list[i].id), i - 1 >= 0, !selected.contains(list[i - 1].id) {
                    list.swapAt(i, i - 1)
                }
                i += 1
            }
        }
    }

    private static func graphicContainsAnyID(_ graphic: Graphic, ids: Set<UUID>) -> Bool {
        if ids.contains(graphic.id) { return true }
        if case .group(let group) = graphic {
            return group.children.contains { graphicContainsAnyID($0, ids: ids) }
        }
        return false
    }

    private static func collectSelectedGraphics(_ list: [Graphic], ids: Set<UUID>, into output: inout [Graphic]) {
        for graphic in list {
            if ids.contains(graphic.id) {
                output.append(graphic)
            } else if case .group(let group) = graphic {
                collectSelectedGraphics(group.children, ids: ids, into: &output)
            }
        }
    }
}
