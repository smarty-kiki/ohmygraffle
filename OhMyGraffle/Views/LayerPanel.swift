import SwiftUI
import OhMyGraffleCore

// MARK: - Layer panel (J5, C1a, C1b)

struct LayerPanel: View {
    @Bindable var model: EditorModel
    @Environment(\.dismiss) private var dismiss

    @State private var dropTargetID: UUID?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    let items = displayItems(in: model.document)
                    if items.isEmpty {
                        Text("暂无图层。在画布上直接绘制对象时会自然创建图层。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(items, id: \.node.id) { item in
                        row(item)
                            .listRowBackground(rowBackground(for: item.node.id))
                    }
                    rootDropZone
                } header: {
                    HStack {
                        Text("图层（顶部为最上层）")
                        Spacer()
                        Button {
                            addLayerGroup()
                        } label: {
                            Label("新建图层组", systemImage: "folder.badge.plus")
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                    }
                } footer: {
                    Text("长按并拖动可排序：拖到图层组上可放入组内，拖到其它图层上可调整顺序，拖到「移到顶层」可拖出组外。在画布上直接绘制对象时，图层会自然创建。")
                        .font(.caption2)
                }
            }
            .navigationTitle("图层")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: Rows

    @ViewBuilder
    private func row(_ item: (node: LayerNode, depth: Int, parentID: UUID?)) -> some View {
        let node = item.node
        HStack(spacing: 8) {
            Image(systemName: node.isGroup ? "folder" : "square.stack.3d.up")
                .foregroundStyle(node.isGroup ? Color.accentColor : Color.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(node.name)
                    .font(.subheadline)
                Text(node.isGroup ? "图层组 · \(node.children?.count ?? 0) 项" : "\(node.objects.count) 个对象")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if dropTargetID == node.id {
                Image(systemName: "arrow.down.to.line.circle.fill")
                    .foregroundStyle(Color.accentColor)
            }
            Image(systemName: "line.3.horizontal")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.leading, CGFloat(item.depth) * 16)
        .contentShape(Rectangle())
        .draggable(node.id.uuidString)
        .dropDestination(for: String.self) { items, _ in
            guard let first = items.first, let draggedID = UUID(uuidString: first) else { return false }
            handleDrop(draggedID: draggedID, onto: item)
            return true
        } isTargeted: { targeted in
            if targeted {
                dropTargetID = node.id
            } else if dropTargetID == node.id {
                dropTargetID = nil
            }
        }
    }

    private var rootDropZone: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.up.to.line.circle")
                .foregroundStyle(Color.secondary)
            Text("拖到此处 → 移到顶层（拖出组外）")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { items, _ in
            guard let first = items.first, let draggedID = UUID(uuidString: first) else { return false }
            model.perform("layer-move") { doc in
                _ = DocumentEditing.moveLayer(id: draggedID, toParent: nil, at: nil, in: &doc)
            }
            return true
        } isTargeted: { targeted in
            if targeted { dropTargetID = nil }
        }
    }

    private func rowBackground(for id: UUID) -> Color {
        dropTargetID == id ? Color.accentColor.opacity(0.12) : Color.clear
    }

    // MARK: Display order (top-most first)

    private func displayItems(in document: OmniDocument) -> [(node: LayerNode, depth: Int, parentID: UUID?)] {
        var out: [(node: LayerNode, depth: Int, parentID: UUID?)] = []
        func visit(_ nodes: [LayerNode], depth: Int, parentID: UUID?) {
            for node in nodes.reversed() {
                out.append((node: node, depth: depth, parentID: parentID))
                if let children = node.children {
                    visit(children, depth: depth + 1, parentID: node.id)
                }
            }
        }
        visit(document.canvas.layers, depth: 0, parentID: nil)
        return out
    }

    // MARK: Drop handling

    private func handleDrop(draggedID: UUID, onto item: (node: LayerNode, depth: Int, parentID: UUID?)) {
        guard draggedID != item.node.id else { return }
        if item.node.isGroup {
            // C1b: 拖入组内
            model.perform("layer-move") { doc in
                _ = DocumentEditing.moveLayer(id: draggedID, toParent: item.node.id, at: nil, in: &doc)
            }
        } else {
            // C1a: 放到该图层上方（同父级排序）
            dropAbove(dragged: draggedID, target: item.node.id)
        }
    }

    private func dropAbove(dragged: UUID, target: UUID) {
        guard dragged != target, let node = DocumentEditing.layerNode(withID: target, in: model.document) else { return }
        let isTargetGroup = node.isGroup
        guard !isTargetGroup else { return }
        let (parentID, siblings) = siblings(of: target)
        let targetIdx = siblings.firstIndex(where: { $0.id == target }) ?? 0
        var insertIndex = targetIdx + 1 // 更高 index = 更上层
        if let draggedIdx = siblings.firstIndex(where: { $0.id == dragged }), draggedIdx < targetIdx {
            insertIndex = targetIdx
        }
        model.perform("layer-move") { doc in
            _ = DocumentEditing.moveLayer(id: dragged, toParent: parentID, at: insertIndex, in: &doc)
        }
    }

    private func siblings(of id: UUID) -> (parentID: UUID?, siblings: [LayerNode]) {
        var result: (UUID?, [LayerNode]) = (nil, model.document.canvas.layers)
        func visit(_ nodes: [LayerNode], parentID: UUID?) {
            for node in nodes {
                if node.id == id {
                    result = (parentID, nodes)
                    return
                }
                if let children = node.children {
                    if children.contains(where: { $0.id == id }) || contains(id, in: children) {
                        visit(children, parentID: node.id)
                        return
                    }
                }
            }
        }
        func contains(_ target: UUID, in nodes: [LayerNode]) -> Bool {
            for node in nodes {
                if node.id == target { return true }
                if let children = node.children, contains(target, in: children) { return true }
            }
            return false
        }
        visit(model.document.canvas.layers, parentID: nil)
        return result
    }

    private func addLayerGroup() {
        model.perform("layer-group") { doc in
            _ = DocumentEditing.createLayerGroup(name: "图层组", in: &doc)
        }
    }
}
