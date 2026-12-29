import Foundation
import CoreGraphics

// MARK: - Traversal / lookup helpers on OmniDocument

public extension OmniDocument {

    /// All leaf layers in document order (left-to-right depth-first through layer groups).
    func allLeafLayers() -> [LayerNode] {
        var result: [LayerNode] = []
        func visit(_ nodes: [LayerNode]) {
            for node in nodes {
                if let children = node.children {
                    visit(children)
                } else {
                    result.append(node)
                }
            }
        }
        visit(canvas.layers)
        return result
    }

    /// All graphics that live directly on leaf layers (not descending into GroupObject).
    func topLevelGraphics() -> [(layerID: UUID, graphic: Graphic)] {
        var result: [(UUID, Graphic)] = []
        for layer in allLeafLayers() {
            for g in layer.objects { result.append((layer.id, g)) }
        }
        return result
    }

    /// Every graphic including those nested inside groups (depth-first, parent before children).
    func allGraphicsRecursive() -> [Graphic] {
        var result: [Graphic] = []
        func visit(_ list: [Graphic]) {
            for g in list {
                result.append(g)
                if case .group(let group) = g { visit(group.children) }
            }
        }
        for layer in allLeafLayers() { visit(layer.objects) }
        return result
    }

    func allShapes() -> [ShapeObject] {
        allGraphicsRecursive().compactMap { $0.shape }
    }

    func allConnectors() -> [ConnectorObject] {
        allGraphicsRecursive().compactMap { $0.connector }
    }

    func shape(withID id: UUID) -> ShapeObject? {
        allShapes().first { $0.id == id }
    }

    func connector(withID id: UUID) -> ConnectorObject? {
        allConnectors().first { $0.id == id }
    }

    func group(withID id: UUID) -> GroupObject? {
        allGraphicsRecursive().first { $0.id == id }?.group
    }

    func graphic(withID id: UUID) -> Graphic? {
        allGraphicsRecursive().first { $0.id == id }
    }

    /// Leaf layer containing the given graphic (or group) id.
    func layerID(containing id: UUID) -> UUID? {
        for layer in allLeafLayers() {
            if containsGraphic(layer.objects, id: id) { return layer.id }
        }
        return nil
    }

    private func containsGraphic(_ list: [Graphic], id: UUID) -> Bool {
        for g in list {
            if g.id == id { return true }
            if case .group(let group) = g, containsGraphic(group.children, id: id) { return true }
        }
        return false
    }

    /// Ancestor group ids (outermost first) for a graphic id; empty for top-level graphics.
    func ancestorGroupIDs(of id: UUID) -> [UUID] {
        var path: [UUID] = []
        func visit(_ list: [Graphic], _ stack: [UUID]) -> Bool {
            for g in list {
                if g.id == id { path = stack; return true }
                if case .group(let group) = g {
                    if visit(group.children, stack + [group.id]) { return true }
                }
            }
            return false
        }
        for layer in allLeafLayers() {
            if visit(layer.objects, []) { break }
        }
        return path
    }

    /// Parent group id if the graphic is inside a group (nil = top level or not found).
    func parentGroupID(of id: UUID) -> UUID? {
        ancestorGroupIDs(of: id).last
    }

    /// Whether `ancestorID` is an ancestor group of `id`.
    func isAncestor(_ ancestorID: UUID, of id: UUID) -> Bool {
        ancestorGroupIDs(of: id).contains(ancestorID)
    }

    // MARK: Mutation helpers

    /// Update the graphic with `id` anywhere in the tree (including nested groups).
    @discardableResult
    mutating func updateGraphic(id: UUID, _ body: (inout Graphic) -> Void) -> Bool {
        for i in canvas.layers.indices {
            if mutateGraphics(list: &canvas.layers[i].objects, id: id, body) { return true }
            if var children = canvas.layers[i].children {
                if mutateLayerChildren(&children, id: id, body) {
                    canvas.layers[i].children = children
                    return true
                }
            }
        }
        return false
    }

    private mutating func mutateLayerChildren(_ nodes: inout [LayerNode], id: UUID, _ body: (inout Graphic) -> Void) -> Bool {
        for i in nodes.indices {
            if mutateGraphics(list: &nodes[i].objects, id: id, body) { return true }
            if var children = nodes[i].children {
                if mutateLayerChildren(&children, id: id, body) {
                    nodes[i].children = children
                    return true
                }
            }
        }
        return false
    }

    private func mutateGraphics(list: inout [Graphic], id: UUID, _ body: (inout Graphic) -> Void) -> Bool {
        for i in list.indices {
            if list[i].id == id {
                body(&list[i])
                return true
            }
            if case .group(var group) = list[i] {
                if mutateGraphics(list: &group.children, id: id, body) {
                    list[i] = .group(group)
                    return true
                }
            }
        }
        return false
    }

    @discardableResult
    mutating func updateShape(id: UUID, _ body: (inout ShapeObject) -> Void) -> Bool {
        var changed = false
        updateGraphic(id: id) { graphic in
            if case .shape(var shape) = graphic {
                body(&shape)
                graphic = .shape(shape)
                changed = true
            }
        }
        return changed
    }

    @discardableResult
    mutating func updateConnector(id: UUID, _ body: (inout ConnectorObject) -> Void) -> Bool {
        var changed = false
        updateGraphic(id: id) { graphic in
            if case .connector(var connector) = graphic {
                body(&connector)
                graphic = .connector(connector)
                changed = true
            }
        }
        return changed
    }

    @discardableResult
    mutating func updateGroup(id: UUID, _ body: (inout GroupObject) -> Void) -> Bool {
        var changed = false
        updateGraphic(id: id) { graphic in
            if case .group(var group) = graphic {
                body(&group)
                graphic = .group(group)
                changed = true
            }
        }
        return changed
    }

    /// Remove graphic with `id` from wherever it is and return it.
    @discardableResult
    mutating func removeGraphic(id: UUID) -> Graphic? {
        for i in canvas.layers.indices {
            if let removed = removeFrom(list: &canvas.layers[i].objects, id: id) { return removed }
            if var children = canvas.layers[i].children {
                if let removed = removeFromChildren(&children, id: id) {
                    canvas.layers[i].children = children
                    return removed
                }
            }
        }
        return nil
    }

    private mutating func removeFromChildren(_ nodes: inout [LayerNode], id: UUID) -> Graphic? {
        for i in nodes.indices {
            if let removed = removeFrom(list: &nodes[i].objects, id: id) { return removed }
            if var children = nodes[i].children {
                if let removed = removeFromChildren(&children, id: id) {
                    nodes[i].children = children
                    return removed
                }
            }
        }
        return nil
    }

    private func removeFrom(list: inout [Graphic], id: UUID) -> Graphic? {
        if let idx = list.firstIndex(where: { $0.id == id }) {
            return list.remove(at: idx)
        }
        for i in list.indices {
            if case .group(var group) = list[i] {
                if let removed = removeFrom(list: &group.children, id: id) {
                    list[i] = .group(group)
                    return removed
                }
            }
        }
        return nil
    }
}
