import Foundation
import CoreGraphics

public enum LayoutDirection: String, CaseIterable, Sendable {
    case topToBottom
    case leftToRight
}

/// H 类自动布局能力。
public enum LayoutEngine {

    // MARK: - H1 一键自动布局（层级 / 树状）

    /// H1 一键自动布局（层级 / 树状，类似 Graphviz dot）。
    /// - 使用 `shapeIDs` 范围内的形状及它们之间的连接线（nil = 文档中全部形状）。
    /// - 保持形状尺寸不变，仅移动位置。
    /// - 按边的方向分层（source → target 向下/向右），同层内按顺序排布，层间距 `layerSpacing`，同层间距 `nodeSpacing`。
    public static func hierarchicalLayout(
        document: inout OmniDocument,
        shapeIDs: Set<UUID>? = nil,
        direction: LayoutDirection = .topToBottom,
        layerSpacing: CGFloat = 60,
        nodeSpacing: CGFloat = 40
    ) {
        let allShapes = document.allShapes()
        let scopeSet: Set<UUID> = shapeIDs ?? Set(allShapes.map(\.id))
        let scoped = allShapes.filter { scopeSet.contains($0.id) }
        guard !scoped.isEmpty else { return }

        let order = scoped.map(\.id)
        let scopeIDs = Set(order)
        var originalIndex: [UUID: Int] = [:]
        var frames: [UUID: CGRect] = [:]
        for (i, shape) in scoped.enumerated() {
            originalIndex[shape.id] = i
            frames[shape.id] = shape.frame
        }
        let center = boundingBoxCenter(of: scoped.map(\.frame))

        // 1. Collect edges within scope (deduped, document order, no self loops).
        var edges: [DirectedEdge] = []
        var seenEdges = Set<DirectedEdge>()
        for c in document.allConnectors() {
            let s = c.source.objectID
            let t = c.target.objectID
            guard s != t, scopeIDs.contains(s), scopeIDs.contains(t) else { continue }
            let edge = DirectedEdge(from: s, to: t)
            if seenEdges.insert(edge).inserted { edges.append(edge) }
        }

        var adjacency: [UUID: [UUID]] = [:]
        for id in order { adjacency[id] = [] }
        for e in edges { adjacency[e.from, default: []].append(e.to) }

        // 2. Cycle handling: DFS over the graph; edges pointing at a node currently on the
        //    DFS stack are back-edges and are ignored for ranking.
        let (finishOrder, backEdges) = dfsFinishOrder(order: order, adjacency: adjacency)

        // 3. Longest-path ranks over the remaining DAG. The reverse DFS finish order is a
        //    valid topological order of the DAG, so one pass yields final ranks.
        var rank: [UUID: Int] = [:]
        for id in order { rank[id] = 0 }
        for u in finishOrder.reversed() {
            let ru = rank[u] ?? 0
            for v in adjacency[u] ?? [] where !backEdges.contains(DirectedEdge(from: u, to: v)) {
                if ru + 1 > (rank[v] ?? 0) { rank[v] = ru + 1 }
            }
        }

        let maxRank = rank.values.max() ?? 0
        var layers: [[UUID]] = Array(repeating: [], count: maxRank + 1)
        for id in order { layers[rank[id] ?? 0].append(id) } // initial order = document order

        // 4. Crossing reduction: barycenter sweeps over the DAG edges.
        var incoming: [UUID: [UUID]] = [:]
        var outgoing: [UUID: [UUID]] = [:]
        for e in edges where !backEdges.contains(e) {
            outgoing[e.from, default: []].append(e.to)
            incoming[e.to, default: []].append(e.from)
        }
        reduceCrossings(
            layers: &layers,
            incoming: incoming,
            outgoing: outgoing,
            originalIndex: originalIndex,
            sweeps: 4
        )

        // 5. Coordinate assignment: keep each shape's size, move frames only.
        var origins: [UUID: CGPoint] = [:]
        let layerCount = layers.count
        switch direction {
        case .topToBottom:
            let rowHeights: [CGFloat] = layers.map { layer in
                layer.compactMap { frames[$0]?.height }.max() ?? 0
            }
            let totalHeight = rowHeights.reduce(0, +) + layerSpacing * CGFloat(max(0, layerCount - 1))
            var y = center.y - totalHeight / 2
            for (k, layer) in layers.enumerated() {
                let widths = layer.map { frames[$0]?.width ?? 0 }
                let totalWidth = widths.reduce(0, +) + nodeSpacing * CGFloat(max(0, layer.count - 1))
                var x = center.x - totalWidth / 2
                for (i, id) in layer.enumerated() {
                    origins[id] = CGPoint(x: x, y: y)
                    x += widths[i] + nodeSpacing
                }
                y += rowHeights[k] + layerSpacing
            }
        case .leftToRight:
            let columnWidths: [CGFloat] = layers.map { layer in
                layer.compactMap { frames[$0]?.width }.max() ?? 0
            }
            let totalWidth = columnWidths.reduce(0, +) + layerSpacing * CGFloat(max(0, layerCount - 1))
            var x = center.x - totalWidth / 2
            for (k, layer) in layers.enumerated() {
                let heights = layer.map { frames[$0]?.height ?? 0 }
                let totalHeight = heights.reduce(0, +) + nodeSpacing * CGFloat(max(0, layer.count - 1))
                var y = center.y - totalHeight / 2
                for (i, id) in layer.enumerated() {
                    origins[id] = CGPoint(x: x, y: y)
                    y += heights[i] + nodeSpacing
                }
                x += columnWidths[k] + layerSpacing
            }
        }

        for (id, origin) in origins {
            document.updateShape(id: id) { $0.frame.origin = origin }
        }
    }

    // MARK: - H4 思维导图布局（根居中，分支向左右展开）

    /// H4 思维导图布局：
    /// - 根节点取 `rootID`（若在范围内），否则取文档顺序最早创建的所选形状，放在整体包围盒中心；
    /// - 根节点的直接分支按数量均衡分配到左右两侧：右侧取前 ceil(n/2) 个，左侧取其余 floor(n/2) 个
    ///   （1 个→右；2 个→右、左；3 个→右、右、左；4 个→右、右、左、左）；
    /// - 每个分支的后续子分支沿同一侧继续向外水平展开，纵向按子树高度紧凑排布。
    /// `ringSpacing` 为列与列之间的水平间距，`nodeSpacing` 为兄弟子树之间的垂直间距。
    public static func radialLayout(
        document: inout OmniDocument,
        rootID: UUID? = nil,
        shapeIDs: Set<UUID>? = nil,
        ringSpacing: CGFloat = 80,
        nodeSpacing: CGFloat = 40
    ) {
        let allShapes = document.allShapes()
        let scopeSet: Set<UUID> = shapeIDs ?? Set(allShapes.map(\.id))
        let scoped = allShapes.filter { scopeSet.contains($0.id) }
        guard !scoped.isEmpty else { return }

        let order = scoped.map(\.id)
        let scopeIDs = Set(order)
        var documentIndex: [UUID: Int] = [:]
        var frames: [UUID: CGRect] = [:]
        for (i, shape) in scoped.enumerated() {
            documentIndex[shape.id] = i
            frames[shape.id] = shape.frame
        }
        let center = boundingBoxCenter(of: scoped.map(\.frame))

        // 根节点：显式 rootID 优先；否则取最早创建（文档顺序最靠前）的形状。
        let root: UUID
        if let rootID, scopeIDs.contains(rootID) {
            root = rootID
        } else {
            root = order[0]
        }

        // 无向邻接表；邻居顺序按文档顺序，保证结果确定。
        var adjacent: [UUID: [UUID]] = [:]
        for c in document.allConnectors() {
            let s = c.source.objectID
            let t = c.target.objectID
            guard s != t, scopeIDs.contains(s), scopeIDs.contains(t) else { continue }
            if !(adjacent[s] ?? []).contains(t) { adjacent[s, default: []].append(t) }
            if !(adjacent[t] ?? []).contains(s) { adjacent[t, default: []].append(s) }
        }
        for id in order {
            adjacent[id]?.sort { (documentIndex[$0] ?? 0) < (documentIndex[$1] ?? 0) }
        }

        // 从根做 BFS 生成树；没有连接到根的孤立形状也作为根的分支参与左右分布。
        var children: [UUID: [UUID]] = [:]
        var visited: Set<UUID> = [root]
        var queue: [UUID] = [root]
        var head = 0
        while head < queue.count {
            let u = queue[head]
            head += 1
            for v in adjacent[u] ?? [] where !visited.contains(v) {
                visited.insert(v)
                children[u, default: []].append(v)
                queue.append(v)
            }
        }
        let unreachable = order.filter { !visited.contains($0) }
        if !unreachable.isEmpty {
            children[root, default: []].append(contentsOf: unreachable)
        }
        for id in order {
            children[id]?.sort { (documentIndex[$0] ?? 0) < (documentIndex[$1] ?? 0) }
        }

        // 根的直接分支：前 ceil(n/2) 个放右侧，其余 floor(n/2) 个放左侧。
        let rootChildren = children[root] ?? []
        guard !rootChildren.isEmpty else {
            if let frame = frames[root] {
                document.updateShape(id: root) {
                    $0.frame.origin = CGPoint(x: center.x - frame.width / 2, y: center.y - frame.height / 2)
                }
            }
            return
        }
        let rightCount = (rootChildren.count + 1) / 2
        let rightBranches = Array(rootChildren.prefix(rightCount))
        let leftBranches = Array(rootChildren.dropFirst(rightCount))

        enum Side { case right, left }
        var sideOf: [UUID: Side] = [:]
        var depthOf: [UUID: Int] = [:]
        func assignSide(_ id: UUID, side: Side, depth: Int) {
            sideOf[id] = side
            depthOf[id] = depth
            for child in children[id] ?? [] {
                assignSide(child, side: side, depth: depth + 1)
            }
        }
        for id in rightBranches { assignSide(id, side: .right, depth: 1) }
        for id in leftBranches { assignSide(id, side: .left, depth: 1) }

        // 每一侧的每一层确定一个列中心位置（按该层最大节点宽度）。
        let maxDepth = depthOf.values.max() ?? 0
        var rightWidths: [Int: CGFloat] = [:]
        var leftWidths: [Int: CGFloat] = [:]
        for id in order {
            guard let side = sideOf[id], let depth = depthOf[id], let frame = frames[id] else { continue }
            switch side {
            case .right: rightWidths[depth] = max(rightWidths[depth] ?? 0, frame.width)
            case .left: leftWidths[depth] = max(leftWidths[depth] ?? 0, frame.width)
            }
        }
        var rightX: [Int: CGFloat] = [:]
        var leftX: [Int: CGFloat] = [:]
        let rootWidth = frames[root]?.width ?? 0
        if maxDepth > 0 {
            var cursor = center.x + rootWidth / 2 + ringSpacing
            for depth in 1...maxDepth {
                guard let width = rightWidths[depth], width > 0 else { continue }
                rightX[depth] = cursor + width / 2
                cursor += width + ringSpacing
            }
            cursor = center.x - rootWidth / 2 - ringSpacing
            for depth in 1...maxDepth {
                guard let width = leftWidths[depth], width > 0 else { continue }
                leftX[depth] = cursor - width / 2
                cursor -= width + ringSpacing
            }
        }

        // 纵向：每棵子树的高度取自身高度与子树块高度的较大值，父节点垂直居中于子树块。
        var subtreeHeights: [UUID: CGFloat] = [:]
        func subtreeHeight(_ id: UUID) -> CGFloat {
            if let cached = subtreeHeights[id] { return cached }
            let ownHeight = frames[id]?.height ?? 0
            let kids = children[id] ?? []
            let result: CGFloat
            if kids.isEmpty {
                result = ownHeight
            } else {
                let kidsTotal = kids.reduce(CGFloat(0)) { $0 + subtreeHeight($1) }
                    + nodeSpacing * CGFloat(kids.count - 1)
                result = max(ownHeight, kidsTotal)
            }
            subtreeHeights[id] = result
            return result
        }

        var targets: [UUID: CGPoint] = [root: center]
        func place(_ id: UUID, top: CGFloat) {
            guard let side = sideOf[id], let depth = depthOf[id] else { return }
            let span = subtreeHeight(id)
            let kids = children[id] ?? []
            let x: CGFloat
            switch side {
            case .right: x = rightX[depth] ?? center.x
            case .left: x = leftX[depth] ?? center.x
            }
            if kids.isEmpty {
                targets[id] = CGPoint(x: x, y: top + span / 2)
                return
            }
            let kidsTotal = kids.reduce(CGFloat(0)) { $0 + subtreeHeight($1) }
                + nodeSpacing * CGFloat(kids.count - 1)
            var cursor = top + (span - kidsTotal) / 2
            for child in kids {
                let height = subtreeHeight(child)
                place(child, top: cursor)
                cursor += height + nodeSpacing
            }
            targets[id] = CGPoint(x: x, y: top + span / 2)
        }

        for branches in [rightBranches, leftBranches] where !branches.isEmpty {
            let total = branches.reduce(CGFloat(0)) { $0 + subtreeHeight($1) }
                + nodeSpacing * CGFloat(branches.count - 1)
            var cursor = center.y - total / 2
            for branch in branches {
                let height = subtreeHeight(branch)
                place(branch, top: cursor)
                cursor += height + nodeSpacing
            }
        }

        for id in order {
            guard let target = targets[id], let frame = frames[id] else { continue }
            let origin = CGPoint(x: target.x - frame.width / 2, y: target.y - frame.height / 2)
            document.updateShape(id: id) { $0.frame.origin = origin }
        }
    }

    // MARK: - H5 自动连线

    /// H5 自动连线：把选中形状按顺序串成流程（相邻两两创建自动正交连接线），返回新建连接线 id。
    @discardableResult
    public static func autoConnect(
        document: inout OmniDocument,
        shapeIDs: [UUID],
        routing: ConnectorRouting = .orthogonalAuto
    ) -> [UUID] {
        guard shapeIDs.count >= 2 else { return [] }
        let shapesByID = Dictionary(uniqueKeysWithValues: document.allShapes().map { ($0.id, $0) })

        var createdIDs: [UUID] = []
        for i in 0..<(shapeIDs.count - 1) {
            let sourceID = shapeIDs[i]
            let targetID = shapeIDs[i + 1]
            guard sourceID != targetID,
                  let sourceShape = shapesByID[sourceID],
                  let targetShape = shapesByID[targetID] else { continue }

            let sourceSide = ConnectionResolver.nearestSide(of: sourceShape.frame, toward: targetShape.frame.center)
            let targetSide = ConnectionResolver.nearestSide(of: targetShape.frame, toward: sourceShape.frame.center)
            let connector = ConnectorObject(
                source: ConnectorEndpoint(objectID: sourceID, side: sourceSide),
                target: ConnectorEndpoint(objectID: targetID, side: targetSide),
                routing: routing
            )
            guard appendGraphic(.connector(connector), inLeafContaining: sourceID, in: &document) else { continue }
            createdIDs.append(connector.id)
        }
        return createdIDs
    }

    // MARK: - H2 自动正交走线 / 一键整理连线

    /// H2 自动正交走线 / 一键整理连线：把指定（或全部）连接线切换为自动优化的正交折线。
    public static func autoRouteAll(document: inout OmniDocument, connectorIDs: Set<UUID>? = nil) {
        for connector in document.allConnectors() {
            if let connectorIDs, !connectorIDs.contains(connector.id) { continue }
            document.updateConnector(id: connector.id) { $0.routing = .orthogonalAuto }
        }
    }

    // MARK: - H3 自动对齐与等距分布

    /// H3 自动对齐与等距分布（针对选中形状）。
    public static func autoArrange(document: inout OmniDocument, shapeIDs: Set<UUID>) {
        let selected = document.allShapes().filter { shapeIDs.contains($0.id) }
        guard selected.count >= 2 else { return }

        // Sort by current minX; ties keep document order.
        let sorted = selected.enumerated().sorted { a, b in
            let ax = a.element.frame.minX
            let bx = b.element.frame.minX
            if ax != bx { return ax < bx }
            return a.offset < b.offset
        }.map(\.element)

        // Align all minY to the topmost (smallest minY) shape.
        let topY = selected.map(\.frame.minY).min() ?? 0

        // Equal gaps between adjacent shapes, preserving the outer span
        // (first shape's left edge and last shape's right edge stay put).
        let outerMinX = sorted[0].frame.minX
        let outerMaxX = sorted[sorted.count - 1].frame.maxX
        let totalWidth = sorted.reduce(CGFloat(0)) { $0 + $1.frame.width }
        let gap = (outerMaxX - outerMinX - totalWidth) / CGFloat(sorted.count - 1)

        var origins: [UUID: CGPoint] = [:]
        var x = outerMinX
        for (i, shape) in sorted.enumerated() {
            if i > 0 {
                x += sorted[i - 1].frame.width + gap
            }
            origins[shape.id] = CGPoint(x: x, y: topY)
        }

        for shape in sorted {
            guard let origin = origins[shape.id] else { continue }
            document.updateShape(id: shape.id) { $0.frame.origin = origin }
        }
    }

    // MARK: - Private helpers

    private struct DirectedEdge: Hashable {
        let from: UUID
        let to: UUID
    }

    /// Union bounding box center of the given frames.
    private static func boundingBoxCenter(of frames: [CGRect]) -> CGPoint {
        guard let first = frames.first else { return .zero }
        var minX = first.minX
        var maxX = first.maxX
        var minY = first.minY
        var maxY = first.maxY
        for frame in frames.dropFirst() {
            minX = min(minX, frame.minX)
            maxX = max(maxX, frame.maxX)
            minY = min(minY, frame.minY)
            maxY = max(maxY, frame.maxY)
        }
        return CGPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
    }

    /// Iterative DFS returning the finish order and all back-edges (edges to a node that is
    /// still on the DFS stack). Ignoring back-edges leaves a DAG whose reverse finish order
    /// is a valid topological order.
    private static func dfsFinishOrder(
        order: [UUID],
        adjacency: [UUID: [UUID]]
    ) -> (finishOrder: [UUID], backEdges: Set<DirectedEdge>) {
        // state: nil = white, 1 = gray (on stack), 2 = black (finished)
        var state: [UUID: Int] = [:]
        var finishOrder: [UUID] = []
        var backEdges = Set<DirectedEdge>()

        for root in order where state[root] == nil {
            state[root] = 1
            var stack: [(node: UUID, nextNeighbor: Int)] = [(root, 0)]
            while let top = stack.last {
                let u = top.node
                let neighbors = adjacency[u] ?? []
                if top.nextNeighbor < neighbors.count {
                    stack[stack.count - 1].nextNeighbor += 1
                    let v = neighbors[top.nextNeighbor]
                    switch state[v] {
                    case nil:
                        state[v] = 1
                        stack.append((v, 0))
                    case 1:
                        backEdges.insert(DirectedEdge(from: u, to: v))
                    default:
                        break
                    }
                } else {
                    state[u] = 2
                    finishOrder.append(u)
                    stack.removeLast()
                }
            }
        }
        return (finishOrder, backEdges)
    }

    /// Barycenter sweeps: repeatedly sort layers by the mean position of their neighbors in
    /// the adjacent layer. Deterministic tie-break by original document index.
    private static func reduceCrossings(
        layers: inout [[UUID]],
        incoming: [UUID: [UUID]],
        outgoing: [UUID: [UUID]],
        originalIndex: [UUID: Int],
        sweeps: Int
    ) {
        guard layers.count > 1, sweeps > 0 else { return }
        let maxRank = layers.count - 1
        for sweep in 0..<sweeps {
            if sweep % 2 == 0 {
                // Downward sweep: previous layer is the reference.
                for k in 1...maxRank {
                    sortLayer(
                        &layers,
                        at: k,
                        neighborIDs: { incoming[$0] ?? [] },
                        referenceLayer: layers[k - 1],
                        originalIndex: originalIndex
                    )
                }
            } else {
                // Upward sweep: next layer is the reference.
                for k in stride(from: maxRank - 1, through: 0, by: -1) {
                    sortLayer(
                        &layers,
                        at: k,
                        neighborIDs: { outgoing[$0] ?? [] },
                        referenceLayer: layers[k + 1],
                        originalIndex: originalIndex
                    )
                }
            }
        }
    }

    private static func sortLayer(
        _ layers: inout [[UUID]],
        at k: Int,
        neighborIDs: (UUID) -> [UUID],
        referenceLayer: [UUID],
        originalIndex: [UUID: Int]
    ) {
        var referencePosition: [UUID: CGFloat] = [:]
        for (i, id) in referenceLayer.enumerated() { referencePosition[id] = CGFloat(i) }
        var currentPosition: [UUID: CGFloat] = [:]
        for (i, id) in layers[k].enumerated() { currentPosition[id] = CGFloat(i) }

        var entries: [(id: UUID, key: CGFloat, tie: Int)] = []
        entries.reserveCapacity(layers[k].count)
        for id in layers[k] {
            let positions = neighborIDs(id).compactMap { referencePosition[$0] }
            let key: CGFloat
            if positions.isEmpty {
                key = currentPosition[id] ?? 0
            } else {
                key = positions.reduce(0, +) / CGFloat(positions.count)
            }
            entries.append((id, key, originalIndex[id] ?? Int.max))
        }
        entries.sort { a, b in
            if a.key != b.key { return a.key < b.key }
            if a.tie != b.tie { return a.tie < b.tie }
            return a.id.uuidString < b.id.uuidString
        }
        layers[k] = entries.map(\.id)
    }

    /// Append a graphic to the leaf layer that contains `anchorID` (falling back to the
    /// first leaf layer, or a newly created leaf layer when the document has none).
    @discardableResult
    private static func appendGraphic(_ graphic: Graphic, inLeafContaining anchorID: UUID, in document: inout OmniDocument) -> Bool {
        if let layerID = document.layerID(containing: anchorID),
           appendGraphic(graphic, toLeafLayerWithID: layerID, in: &document.canvas.layers) {
            return true
        }
        if let firstLeafID = document.allLeafLayers().first?.id,
           appendGraphic(graphic, toLeafLayerWithID: firstLeafID, in: &document.canvas.layers) {
            return true
        }
        document.canvas.layers.append(LayerNode.layer(name: "图层 1", objects: [graphic]))
        return true
    }

    private static func appendGraphic(_ graphic: Graphic, toLeafLayerWithID targetID: UUID, in nodes: inout [LayerNode]) -> Bool {
        for i in nodes.indices {
            if nodes[i].children == nil {
                if nodes[i].id == targetID {
                    nodes[i].objects.append(graphic)
                    return true
                }
            } else if var children = nodes[i].children {
                if appendGraphic(graphic, toLeafLayerWithID: targetID, in: &children) {
                    nodes[i].children = children
                    return true
                }
            }
        }
        return false
    }
}
