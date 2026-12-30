import SwiftUI
import OhMyGraffleCore

// MARK: - Inspector element type (type tabs)

/// 属性面板 type 筛选使用的系统名词（与系统 / OmniGraffle 中文术语一致：形状、线条、文字、图像、群组）。
enum InspectorElementType: String, Hashable, Identifiable, CaseIterable {
    case rectangle, roundedRectangle, diamond, swimlaneHorizontal, swimlaneVertical, connector, text, image, group

    var id: String { rawValue }

    struct Group: Identifiable {
        let type: InspectorElementType
        let shapes: [ShapeObject]
        let connectors: [ConnectorObject]
        let groups: [GroupObject]

        var id: String { type.rawValue }
        var count: Int {
            switch type {
            case .connector: return connectors.count
            case .group: return groups.count
            default: return shapes.count
            }
        }
    }

    /// type tab 顺序：形状种类（矩形 / 圆角矩形 / 菱形 / 泳道）→ 线条 → 文字 → 图像 → 群组。
    static let tabOrder: [InspectorElementType] = [
        .rectangle, .roundedRectangle, .diamond, .swimlaneHorizontal, .swimlaneVertical,
        .connector, .text, .image, .group
    ]

    init?(shape: ShapeObject) {
        switch shape.kind {
        case .rectangle: self = .rectangle
        case .roundedRectangle: self = .roundedRectangle
        case .diamond: self = .diamond
        case .swimlane(.horizontal): self = .swimlaneHorizontal
        case .swimlane(.vertical): self = .swimlaneVertical
        case .textBlock: self = .text
        case .image: self = .image
        }
    }

    var displayName: String {
        switch self {
        case .rectangle: return "矩形"
        case .roundedRectangle: return "圆角矩形"
        case .diamond: return "菱形"
        case .swimlaneHorizontal: return "泳道（横）"
        case .swimlaneVertical: return "泳道（纵）"
        case .connector: return "线条"
        case .text: return "文字"
        case .image: return "图像"
        case .group: return "群组"
        }
    }

    /// 只选中一个元素时的标题：具体形状统称“形状”，其余使用各自的系统名词。
    var singleTitle: String {
        switch self {
        case .rectangle, .roundedRectangle, .diamond, .swimlaneHorizontal, .swimlaneVertical:
            return "形状"
        default:
            return displayName
        }
    }

    var symbol: String {
        switch self {
        case .rectangle: return "rectangle"
        case .roundedRectangle: return "rectangle.roundedtop"
        case .diamond: return "diamond"
        case .swimlaneHorizontal: return "rectangle.split.1x2"
        case .swimlaneVertical: return "rectangle.split.2x1"
        case .connector: return "arrow.up.right"
        case .text: return "text.cursor"
        case .image: return "photo"
        case .group: return "square.on.square.dashed"
        }
    }
}

// MARK: - Inspector panel (J1–J4, J7, D19)

/// 右侧浮层：选中元素后，以“下一步可执行的操作”的形式展示当前逻辑与内容。
struct InspectorPanel: View {
    @Bindable var model: EditorModel
    @State private var selectedType: InspectorElementType?

    // 图层拖拽排序状态（自定义拖拽：实时挤压预览 + 拖拽行跟随指针，原位置不留占位）。
    @State private var draggingZOrderID: UUID?
    @State private var draggingZOrderStartIndex: Int?
    @State private var zOrderDragTranslation: CGFloat = 0
    @State private var zOrderPreviewOrder: [UUID] = []

    private let zOrderRowHeight: CGFloat = 28
    private let zOrderRowSpacing: CGFloat = 4
    private var zOrderRowStep: CGFloat { zOrderRowHeight + zOrderRowSpacing }

    /// 顶部标题 / type tabs 区域固定高度，切换单选、复选、未选中时高度不变。
    private let headerAreaHeight: CGFloat = 40

    private var singleShape: ShapeObject? {
        let shapes = model.selectedShapes
        return shapes.count == 1 ? shapes[0] : nil
    }

    private var singleConnector: ConnectorObject? {
        let connectors = model.selectedConnectors
        return connectors.count == 1 ? connectors[0] : nil
    }

    private var isSingleSelection: Bool { model.selection.count == 1 }

    /// 只选中一个元素时的元素类型（只作为标题，不显示 type tab）。
    private var singleSelectionType: InspectorElementType? {
        guard isSingleSelection else { return nil }
        if let shape = model.selectedShapes.first { return InspectorElementType(shape: shape) }
        if !model.selectedConnectors.isEmpty { return .connector }
        if !model.selectedGroups.isEmpty { return .group }
        return nil
    }

    private var singleTitle: String {
        singleSelectionType?.singleTitle ?? "属性"
    }

    var body: some View {
        // 顶部标题 / type tabs 固定不动，不随内容滚动；滚动只发生在 tab 以下的区域。
        VStack(alignment: .leading, spacing: 0) {
            headerArea
                .frame(maxWidth: .infinity, minHeight: headerAreaHeight, maxHeight: headerAreaHeight, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if model.selection.isEmpty {
                        emptyState
                    } else {
                        nextStepCaption
                        actionContent
                        PaletteSection(model: model)
                    }
                }
                .padding(14)
            }
        }
        .disabled(model.isReadOnly)
        .onChange(of: model.selection) { _, _ in
            resetTypeSelection()
            resetZOrderDrag()
        }
        .onAppear { syncEditingScope() }
        .onDisappear {
            model.inspectorEditingScope = nil
            resetZOrderDrag()
        }
    }

    // MARK: Header (single: type title; multi: type tabs)

    @ViewBuilder
    private var headerArea: some View {
        if model.selection.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text("下一步可执行的操作")
                    .font(.headline)
                Text("选择元素后，这里会显示下一步可执行的操作。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        } else if isSingleSelection {
            HStack(spacing: 8) {
                Image(systemName: singleSelectionType?.symbol ?? "cursorarrow")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(singleTitle)
                    .font(.title3.weight(.semibold))
            }
            .accessibilityElement(children: .combine)
        } else {
            typeTabs
        }
    }

    private var typeTabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                typeTab(title: "全部", selected: selectedType == nil) {
                    selectType(nil)
                }
                ForEach(typeGroups) { group in
                    typeTab(title: "\(group.type.displayName) \(group.count)", selected: selectedType == group.type) {
                        selectType(group.type)
                    }
                }
            }
            .padding(.vertical, 1)
        }
        .accessibilityLabel("元素类型")
    }

    private func typeTab(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(selected ? Color.white : Color.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    selected ? Color.accentColor : Color(nsColor: .controlBackgroundColor).opacity(0.9),
                    in: Capsule()
                )
                .overlay(
                    Capsule().stroke(selected ? Color.clear : Color.primary.opacity(0.08), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var nextStepCaption: some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            Text(nextStepCaptionText)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.top, 2)
    }

    private var nextStepCaptionText: String {
        if isSingleSelection {
            return "下一步可以执行的操作"
        }
        if let type = selectedType, let group = typeGroups.first(where: { $0.type == type }) {
            return "可对「\(type.displayName)」（\(group.count) 个）执行的操作"
        }
        return "可对全部选中元素执行的操作"
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "cursorarrow.click.2")
                    .foregroundStyle(Color.accentColor)
                Text("先选择元素")
                    .font(.subheadline.weight(.semibold))
            }
            Text("选中后，这里会按元素类型显示下一步可以执行的操作；多选时可在顶部切换类型。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.06), lineWidth: 1))
    }

    // MARK: Action content

    @ViewBuilder
    private var actionContent: some View {
        if isSingleSelection {
            allSectionsContent
        } else if let type = selectedType {
            typeFilteredSections(type)
        } else {
            allSectionsContent
        }
    }

    /// 是否显示「对齐与分布」「层级与组合」：仅多选的「全部」tab，且至少选中 2 个形状类对象（形状 / 文本 / 图像 / 群组，不含连接线）。
    private var showsShapeOperations: Bool {
        !isSingleSelection && selectedType == nil && model.shapeLikeSelectionCount >= 2
    }

    /// “全部” tab / 单选：保持原有内容与逻辑。
    @ViewBuilder
    private var allSectionsContent: some View {
        // 群组操作始终排在最前面。
        if model.selectedShapes.isEmpty, model.selectedConnectors.isEmpty, !model.selectedGroups.isEmpty {
            groupSection()
        }

        if showsShapeOperations {
            alignmentAndDistributionSection
            layerAndGroupingSection
            autoLayoutSection
        }

        if let shape = singleShape {
            shapeSections(shape)
        } else if let template = model.editableShapeIDs.first.flatMap({ model.document.shape(withID: $0) }) {
            bulkShapeSections(template)
        }

        if let connector = singleConnector {
            connectorSections(connector)
        } else if !model.selectedConnectors.isEmpty {
            bulkConnectorSections()
        }
    }

    /// 点击某个 type tab 后，只显示该类型元素对应的可操作属性。
    @ViewBuilder
    private func typeFilteredSections(_ type: InspectorElementType) -> some View {
        if let group = typeGroups.first(where: { $0.type == type }) {
            switch type {
            case .connector:
                if group.connectors.count == 1, let connector = group.connectors.first {
                    connectorSections(connector)
                } else {
                    bulkConnectorSections()
                }
            case .group:
                groupSection()
                let descendantIDs = group.groups.flatMap { model.descendantShapeIDs(of: $0.id) }
                if let template = descendantIDs.compactMap({ model.document.shape(withID: $0) }).first {
                    bulkShapeSections(template, count: descendantIDs.count)
                }
            default:
                if group.shapes.count == 1, let shape = group.shapes.first {
                    shapeSections(shape)
                } else if let template = group.shapes.first {
                    bulkShapeSections(template, count: group.shapes.count)
                }
            }
        }
    }

    // MARK: 对齐与分布 / 层级与组合（仅多选“全部” tab）

    @ViewBuilder
    private var alignmentAndDistributionSection: some View {
        let canDistribute = model.shapeLikeSelectionCount >= 3
        actionSection("对齐与分布", symbol: "align.horizontal.left", hint: "对齐所选形状，或让它们的间距均匀") {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    compactIconButton("align.horizontal.left", title: "左对齐") { model.alignShapeLikeSelection(.left) }
                    compactIconButton("align.horizontal.center", title: "水平居中") { model.alignShapeLikeSelection(.centerX) }
                    compactIconButton("align.horizontal.right", title: "右对齐") { model.alignShapeLikeSelection(.right) }
                    compactIconButton("align.vertical.top", title: "顶对齐") { model.alignShapeLikeSelection(.top) }
                    compactIconButton("align.vertical.center", title: "垂直居中") { model.alignShapeLikeSelection(.centerY) }
                    compactIconButton("align.vertical.bottom", title: "底对齐") { model.alignShapeLikeSelection(.bottom) }
                }
                HStack(spacing: 6) {
                    Button {
                        model.distributeShapeLikeSelection(.horizontal)
                    } label: {
                        Label("水平等距分布", systemImage: "distribute.horizontal.center")
                            .frame(maxWidth: .infinity)
                    }
                    Button {
                        model.distributeShapeLikeSelection(.vertical)
                    } label: {
                        Label("垂直等距分布", systemImage: "distribute.vertical.center")
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .font(.caption)
                .disabled(!canDistribute)

                if !canDistribute {
                    Text("等距分布需要至少 3 个形状。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var layerAndGroupingSection: some View {
        actionSection("层级与组合", symbol: "square.3.layers.3d", hint: "拖动条目调整叠放顺序（上方更靠前），或创建 / 解散分组") {
            VStack(alignment: .leading, spacing: 6) {
                layerOrderList
                HStack(spacing: 6) {
                    Button {
                        model.groupShapeLikeSelection()
                    } label: {
                        Label("创建分组", systemImage: "square.on.square.dashed")
                            .frame(maxWidth: .infinity)
                    }
                    if model.canUngroup {
                        Button {
                            model.ungroupSelection()
                        } label: {
                            Label("解散分组", systemImage: "square.on.square")
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .font(.caption)
            }
        }
    }

    private struct ZOrderItem: Identifiable {
        let id: UUID
        let title: String
        let symbol: String
    }

    /// 当前选中的形状类对象，按从上到下的叠放顺序排列（第一个为最顶层）。
    private var selectedZOrderItemsTopFirst: [ZOrderItem] {
        let ids = model.selectedShapeLikeIDs
        guard !ids.isEmpty else { return [] }
        let graphics = model.document.allGraphicsRecursive().filter { ids.contains($0.id) }
        return graphics.reversed().map { graphic in
            switch graphic {
            case .shape(let shape):
                let type = InspectorElementType(shape: shape)
                let trimmed = shape.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let title: String
                if trimmed.isEmpty {
                    title = type?.displayName ?? "形状"
                } else {
                    let flat = trimmed.replacingOccurrences(of: "\n", with: " ")
                    title = flat.count > 14 ? String(flat.prefix(14)) + "…" : flat
                }
                return ZOrderItem(id: shape.id, title: title, symbol: type?.symbol ?? "square")
            case .group:
                return ZOrderItem(id: graphic.id, title: "群组", symbol: "square.on.square.dashed")
            case .connector(let connector):
                return ZOrderItem(id: connector.id, title: "线条", symbol: "arrow.up.right")
            }
        }
    }

    /// 所选图层列表：纵向排列，可直接拖拽条目调整叠放顺序（上方为更靠前）。
    /// 拖拽时行本身跟随指针移动，不保留原位置占位；经过其它行时其它行实时让位。
    private var layerOrderList: some View {
        let items = selectedZOrderItemsTopFirst
        let count = items.count
        let totalHeight = CGFloat(count) * zOrderRowHeight + CGFloat(max(count - 1, 0)) * zOrderRowSpacing
        return ZStack(alignment: .topLeading) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let isDragging = draggingZOrderID == item.id
                let slot = zOrderDisplaySlot(for: item.id, fallback: index)
                let y: CGFloat = isDragging
                    ? CGFloat(draggingZOrderStartIndex ?? index) * zOrderRowStep + zOrderDragTranslation
                    : CGFloat(slot) * zOrderRowStep
                layerOrderRow(item, isTop: slot == 0, isBottom: slot == count - 1, isDragging: isDragging)
                    .offset(y: y)
                    .zIndex(isDragging ? 1 : 0)
                    .animation(isDragging ? nil : .easeInOut(duration: 0.14), value: zOrderPreviewOrder)
                    .gesture(zOrderDragGesture(for: item, index: index, items: items))
            }
        }
        .frame(maxWidth: .infinity, minHeight: totalHeight, maxHeight: totalHeight, alignment: .topLeading)
    }

    private func layerOrderRow(_ item: ZOrderItem, isTop: Bool, isBottom: Bool, isDragging: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
            Image(systemName: item.symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 16, alignment: .center)
            Text(item.title)
                .font(.caption)
                .lineLimit(1)
            Spacer(minLength: 4)
            if isTop {
                Text("最上层")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            } else if isBottom {
                Text("最下层")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: zOrderRowHeight)
        .background(
            isDragging ? Color.accentColor.opacity(0.18) : Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 6)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(isDragging ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.06), lineWidth: 1)
        )
        .shadow(color: isDragging ? Color.black.opacity(0.16) : Color.clear, radius: isDragging ? 5 : 0, y: isDragging ? 2 : 0)
        .contentShape(Rectangle())
        .accessibilityLabel("\(item.title)，拖动调整叠放顺序")
    }

    private func zOrderDisplaySlot(for id: UUID, fallback: Int) -> Int {
        zOrderPreviewOrder.firstIndex(of: id) ?? fallback
    }

    private func zOrderDragGesture(for item: ZOrderItem, index: Int, items: [ZOrderItem]) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                if draggingZOrderID != item.id {
                    draggingZOrderID = item.id
                    draggingZOrderStartIndex = index
                    zOrderDragTranslation = 0
                    zOrderPreviewOrder = items.map(\.id)
                }
                zOrderDragTranslation = value.translation.height
                guard let start = draggingZOrderStartIndex else { return }
                let raw = CGFloat(start) + value.translation.height / zOrderRowStep
                let target = min(max(Int(raw.rounded()), 0), max(items.count - 1, 0))
                var order = items.map(\.id)
                order.removeAll { $0 == item.id }
                order.insert(item.id, at: min(max(target, 0), order.count))
                if order != zOrderPreviewOrder {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        zOrderPreviewOrder = order
                    }
                }
            }
            .onEnded { _ in
                finishZOrderDrag(baseOrder: items.map(\.id))
            }
    }

    private func finishZOrderDrag(baseOrder: [UUID]) {
        guard draggingZOrderID != nil else { return }
        let finalOrder = zOrderPreviewOrder.isEmpty ? baseOrder : zOrderPreviewOrder
        let changed = finalOrder != baseOrder
        // 松手时直接落位（不做回弹动画，避免出现“往上飘一下”的效果）。
        draggingZOrderID = nil
        draggingZOrderStartIndex = nil
        zOrderDragTranslation = 0
        zOrderPreviewOrder = []
        if changed {
            // 模型存储自底向上，界面列表为从上到下，提交时反转。
            model.reorderShapeLikeSelection(toOrder: Array(finalOrder.reversed()))
        }
    }

    private func resetZOrderDrag() {
        draggingZOrderID = nil
        draggingZOrderStartIndex = nil
        zOrderDragTranslation = 0
        zOrderPreviewOrder = []
    }

    @ViewBuilder
    private var autoLayoutSection: some View {
        actionSection("自动布局", symbol: "square.grid.3x3.topleft.filled", hint: "根据所选形状自动排列、对齐、走线或连线") {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    autoLayoutButton("层级向下", symbol: "square.grid.3x3.topleft.filled", help: "层级自动布局（向下）") {
                        model.autoLayoutHierarchical(direction: .topToBottom)
                    }
                    autoLayoutButton("层级向右", symbol: "square.grid.3x3.topleft.filled", help: "层级自动布局（向右）") {
                        model.autoLayoutHierarchical(direction: .leftToRight)
                    }
                }
                HStack(spacing: 6) {
                    autoLayoutButton("思维导图", symbol: "circle.grid.cross", help: "思维导图布局（根节点居中，分支向左右展开）") {
                        model.autoLayoutRadial()
                    }
                    autoLayoutButton("自动走线", symbol: "arrow.triangle.turn.up.right.diamond", help: "一键自动走线") {
                        model.autoRouteAll()
                    }
                }
                HStack(spacing: 6) {
                    autoLayoutButton("网格布局", symbol: "square.grid.3x3", help: "网格布局（按字数最多的形状统一尺寸并均匀铺满所选区域）") {
                        model.gridAlignSelection()
                    }
                    autoLayoutButton("自动连线", symbol: "link", help: "自动连线（选中形状串成流程）") {
                        model.autoConnectSelection()
                    }
                }
            }
        }
    }

    private func autoLayoutButton(_ title: String, symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.caption)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help(help)
        .accessibilityLabel(help)
    }

    private func compactIconButton(_ symbol: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(maxWidth: .infinity, minHeight: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help(title)
        .accessibilityLabel(title)
    }

    // MARK: Type grouping

    private var typeGroups: [InspectorElementType.Group] {
        var shapesByType: [InspectorElementType: [ShapeObject]] = [:]
        for shape in model.selectedShapes {
            guard let type = InspectorElementType(shape: shape) else { continue }
            shapesByType[type, default: []].append(shape)
        }
        let connectors = model.selectedConnectors
        let groups = model.selectedGroups
        var result: [InspectorElementType.Group] = []
        for type in InspectorElementType.tabOrder {
            switch type {
            case .connector:
                if !connectors.isEmpty {
                    result.append(.init(type: .connector, shapes: [], connectors: connectors, groups: []))
                }
            case .group:
                if !groups.isEmpty {
                    result.append(.init(type: .group, shapes: [], connectors: [], groups: groups))
                }
            default:
                if let shapes = shapesByType[type], !shapes.isEmpty {
                    result.append(.init(type: type, shapes: shapes, connectors: [], groups: []))
                }
            }
        }
        return result
    }

    private func selectType(_ type: InspectorElementType?) {
        selectedType = type
        syncEditingScope()
    }

    private func resetTypeSelection() {
        selectedType = nil
        model.inspectorEditingScope = nil
    }

    /// 根据当前选中的 type tab 限制属性编辑作用的元素范围，避免修改到其它类型的元素。
    private func syncEditingScope() {
        guard !isSingleSelection, model.selection.count > 1, let type = selectedType,
              let group = typeGroups.first(where: { $0.type == type }) else {
            model.inspectorEditingScope = nil
            return
        }
        switch type {
        case .connector:
            model.inspectorEditingScope = Set(group.connectors.map(\.id))
        case .group:
            var ids: Set<UUID> = []
            for g in group.groups {
                ids.formUnion(model.descendantShapeIDs(of: g.id))
            }
            model.inspectorEditingScope = ids
        default:
            model.inspectorEditingScope = Set(group.shapes.map(\.id))
        }
    }

    // MARK: J1 / J2 / J3 – shape

    @ViewBuilder
    private func shapeSections(_ shape: ShapeObject) -> some View {
        actionSection("调整位置和大小", symbol: "arrow.up.left.and.arrow.down.right", hint: "输入坐标、尺寸、圆角与透明度，或在画布上拖动缩放手柄") {
            HStack(spacing: 8) {
                NumberField(label: "X", value: Double(shape.frame.minX)) { v in updateFrame(shape, x: v) }
                NumberField(label: "Y", value: Double(shape.frame.minY)) { v in updateFrame(shape, y: v) }
            }
            HStack(spacing: 8) {
                NumberField(label: "宽", value: Double(shape.frame.width)) { v in updateFrame(shape, width: v) }
                NumberField(label: "高", value: Double(shape.frame.height)) { v in updateFrame(shape, height: v) }
            }
            HStack(spacing: 8) {
                NumberField(label: "圆角", value: shape.cornerRadius) { v in model.setCornerRadius(v, mergeKey: "corner-\(shape.id.uuidString)") }
                Spacer()
            }
            HStack {
                Text("透明度").font(.caption).foregroundStyle(.secondary)
                Slider(
                    value: Binding(
                        get: { model.document.shape(withID: shape.id)?.opacity ?? shape.opacity },
                        set: { v in model.setOpacity(v, mergeKey: "opacity-\(shape.id.uuidString)") }
                    ),
                    in: 0...1
                )
                Text("\(Int(shape.opacity * 100))%")
                    .font(.caption.monospacedDigit())
                    .frame(width: 38, alignment: .trailing)
            }
            if shape.isImage {
                Text("图片形状：可拖动缩放手柄调整大小。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }

        actionSection("设置填充、描边与阴影", symbol: "paintbrush", hint: "调整当前形状的外观样式") {
            shapeStyleControls(shape)
        }

        if !shape.isImage {
            actionSection("编辑文字与排版", symbol: "textformat.size", hint: "修改文字内容、字体、颜色与对齐方式") {
                textStyleControls(shape, showContent: true)
            }
        }
    }

    @ViewBuilder
    private func bulkShapeSections(_ template: ShapeObject, count: Int? = nil) -> some View {
        actionSection("批量设置样式（\(count ?? max(model.editableShapeIDs.count, 1)) 个对象）", symbol: "paintbrush", hint: "以下修改会应用到所选形状") {
            shapeStyleControls(template)
        }
        actionSection("批量设置文字", symbol: "textformat.size", hint: "统一字体、字号、颜色与对齐方式") {
            textStyleControls(template, showContent: false)
        }
    }

    @ViewBuilder
    private func shapeStyleControls(_ shape: ShapeObject) -> some View {
        Toggle(
            "填充",
            isOn: Binding(
                get: { shape.fill.color != nil },
                set: { on in model.setFill(on ? .solid(.white) : .none) }
            )
        )
        .font(.footnote)

        if let fillColor = shape.fill.color {
            ColorPicker(
                "填充颜色",
                selection: Binding(
                    get: { fillColor.swiftUIColor },
                    set: { c in model.setFill(.solid(RGBAColor(c)), mergeKey: "fillColor") }
                ),
                supportsOpacity: true
            )
            .font(.footnote)
        }

        Toggle(
            "描边",
            isOn: Binding(
                get: { shape.stroke != nil },
                set: { on in model.setStrokeEnabled(on) }
            )
        )
        .font(.footnote)

        if let stroke = shape.stroke {
            ColorPicker(
                "描边颜色",
                selection: Binding(
                    get: { stroke.color.swiftUIColor },
                    set: { c in model.setStrokeColor(RGBAColor(c), mergeKey: "strokeColor") }
                )
            )
            .font(.footnote)
            HStack {
                Text("粗细").font(.caption).foregroundStyle(.secondary)
                Slider(
                    value: Binding(
                        get: { stroke.width },
                        set: { v in model.setStrokeWidth(v, mergeKey: "strokeWidth") }
                    ),
                    in: 0.5...12
                )
                Text(String(format: "%.1f", stroke.width))
                    .font(.caption.monospacedDigit())
                    .frame(width: 30, alignment: .trailing)
            }
            Picker(
                "线型",
                selection: Binding(
                    get: { dashKind(stroke.dash) },
                    set: { kind in model.setStrokeDash(dashPattern(kind)) }
                )
            ) {
                Text("实线").tag(0)
                Text("虚线").tag(1)
                Text("点线").tag(2)
            }
            .pickerStyle(.segmented)
            .font(.footnote)
        }

        Toggle(
            "阴影",
            isOn: Binding(
                get: { shape.shadow != nil },
                set: { on in model.setShadowEnabled(on) }
            )
        )
        .font(.footnote)

        if let shadow = shape.shadow {
            HStack {
                Text("模糊").font(.caption).foregroundStyle(.secondary)
                Slider(
                    value: Binding(
                        get: { shadow.blur },
                        set: { v in model.setShadowBlur(v, mergeKey: "shadowBlur") }
                    ),
                    in: 0...30
                )
                Text("\(Int(shadow.blur))")
                    .font(.caption.monospacedDigit())
                    .frame(width: 26, alignment: .trailing)
            }
        }
    }

    @ViewBuilder
    private func textStyleControls(_ shape: ShapeObject, showContent: Bool) -> some View {
        if showContent {
            TextField(
                "文字内容",
                text: Binding(
                    get: { model.document.shape(withID: shape.id)?.text ?? shape.text },
                    set: { v in model.setText(v, mergeKey: "textField-\(shape.id.uuidString)") }
                ),
                axis: .vertical
            )
            .textFieldStyle(.roundedBorder)
            .lineLimit(1...4)
            .font(.footnote)
        }

        Picker(
            "字体",
            selection: Binding(
                get: { shape.textStyle.fontName },
                set: { v in model.setFontName(v) }
            )
        ) {
            ForEach(TextStyle.availableFonts, id: \.fontName) { font in
                Text(font.displayName).tag(font.fontName)
            }
        }
        .pickerStyle(.menu)
        .font(.footnote)

        HStack(spacing: 8) {
            Text("字号").font(.caption).foregroundStyle(.secondary)
            NumberField(label: "", value: shape.textStyle.fontSize) { v in
                model.setFontSize(v, mergeKey: "fontSize")
            }
            Spacer()
            Toggle("B", isOn: Binding(get: { shape.textStyle.isBold }, set: { model.setBold($0) }))
                .toggleStyle(.button)
                .font(.caption.bold())
            Toggle("I", isOn: Binding(get: { shape.textStyle.isItalic }, set: { model.setItalic($0) }))
                .toggleStyle(.button)
                .font(.caption.italic())
            Toggle("U", isOn: Binding(get: { shape.textStyle.isUnderlined }, set: { model.setUnderline($0) }))
                .toggleStyle(.button)
                .font(.caption)
        }

        ColorPicker(
            "文字颜色",
            selection: Binding(
                get: { shape.textStyle.color.swiftUIColor },
                set: { c in model.setTextColor(RGBAColor(c), mergeKey: "textColor") }
            )
        )
        .font(.footnote)

        textAlignmentGrid(shape)
    }

    /// 文字对齐：九宫格（左上 → 右下），同时对应水平 + 垂直对齐。
    @ViewBuilder
    private func textAlignmentGrid(_ shape: ShapeObject) -> some View {
        let anchors: [(h: TextHorizontalAlignment, v: TextVerticalAlignment, title: String)] = [
            (.left, .top, "左上"), (.center, .top, "上中"), (.right, .top, "右上"),
            (.left, .middle, "左中"), (.center, .middle, "中"), (.right, .middle, "右中"),
            (.left, .bottom, "左下"), (.center, .bottom, "下中"), (.right, .bottom, "右下")
        ]
        HStack(alignment: .top, spacing: 12) {
            Text("对齐")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: 4) {
                        ForEach(0..<3, id: \.self) { column in
                            let anchor = anchors[row * 3 + column]
                            let selected = shape.textStyle.horizontalAlignment == anchor.h
                                && shape.textStyle.verticalAlignment == anchor.v
                            Button {
                                model.setTextAlignment(horizontal: anchor.h, vertical: anchor.v)
                            } label: {
                                ZStack(alignment: alignment(h: anchor.h, v: anchor.v)) {
                                    RoundedRectangle(cornerRadius: 4)
                                        .stroke(Color.primary.opacity(0.25), lineWidth: 1)
                                        .frame(width: 22, height: 16)
                                    RoundedRectangle(cornerRadius: 1.5)
                                        .fill(selected ? Color.accentColor : Color.secondary.opacity(0.85))
                                        .frame(width: 8, height: 3)
                                        .padding(3)
                                }
                                .frame(width: 32, height: 26)
                                .background(
                                    selected ? Color.accentColor.opacity(0.16) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 6)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(selected ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1)
                                )
                                // 整个按钮格子都响应点击（透明区域 / 描边内侧也算命中）。
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(anchor.title)
                            .accessibilityLabel(anchor.title)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
            }
        }
    }

    private func alignment(h: TextHorizontalAlignment, v: TextVerticalAlignment) -> Alignment {
        let horizontal: HorizontalAlignment
        switch h {
        case .left: horizontal = .leading
        case .center: horizontal = .center
        case .right: horizontal = .trailing
        }
        let vertical: VerticalAlignment
        switch v {
        case .top: vertical = .top
        case .middle: vertical = .center
        case .bottom: vertical = .bottom
        }
        return Alignment(horizontal: horizontal, vertical: vertical)
    }

    // MARK: J4 – connector

    @ViewBuilder
    private func connectorSections(_ connector: ConnectorObject) -> some View {
        actionSection("设置走线与连接边", symbol: "arrow.triangle.turn.up.right.diamond", hint: "切换自动优化走线，或为手工折线指定连接边") {
            Picker(
                "线型",
                selection: Binding(
                    get: { connector.routing.isAuto ? 0 : 1 },
                    set: { value in
                        if value == 0 {
                            model.setConnectorRouting(.orthogonalAuto)
                        } else {
                            model.switchSelectedToManualRouting()
                        }
                    }
                )
            ) {
                Text("自动优化").tag(0)
                Text("手工折线").tag(1)
            }
            .pickerStyle(.segmented)
            .font(.footnote)

            // D20：自动优化连接线按两个形状的相对方向自动选择所在边；手工折线可手动指定边
            if connector.routing.isAuto && !connector.isSelfLoop {
                let resolvedSides = model.resolvedConnectors[connector.id]
                HStack(spacing: 6) {
                    Text("连接边").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text("自动：起点\(sideTitle(resolvedSides?.sourceSide ?? connector.source.side)) → 终点\(sideTitle(resolvedSides?.targetSide ?? connector.target.side))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("会随两个形状的相对方向自动换边，并在该边中部自动排布连接点。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 6) {
                    Text("起点边").font(.caption).foregroundStyle(.secondary).frame(width: 42, alignment: .leading)
                    Picker("", selection: Binding(get: { connector.source.side }, set: { model.setConnectorSourceSide($0) })) {
                        Text("上").tag(PortSide.top)
                        Text("右").tag(PortSide.right)
                        Text("下").tag(PortSide.bottom)
                        Text("左").tag(PortSide.left)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                HStack(spacing: 6) {
                    Text("终点边").font(.caption).foregroundStyle(.secondary).frame(width: 42, alignment: .leading)
                    Picker("", selection: Binding(get: { connector.target.side }, set: { model.setConnectorTargetSide($0) })) {
                        Text("上").tag(PortSide.top)
                        Text("右").tag(PortSide.right)
                        Text("下").tag(PortSide.bottom)
                        Text("左").tag(PortSide.left)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }
        }

        actionSection("设置箭头与线条样式", symbol: "arrow.up.right", hint: "起点/终点箭头、颜色、粗细、虚实与拐角") {
            connectorAppearanceControls(connector)
        }

        actionSection("添加或编辑文字标签", symbol: "tag", hint: "点击线条的起点、正中、终点三段可添加标签；再次点击标签可编辑，清空文字即可删除") {
            let liveConnector = model.document.connector(withID: connector.id) ?? connector
            let existing = ConnectorLabelPosition.orderedCases.filter { liveConnector.label(at: $0) != nil }
            let missing = ConnectorLabelPosition.orderedCases.filter { liveConnector.label(at: $0) == nil }

            if existing.isEmpty {
                Text("还没有标签。点击连接线的三段，或使用下方按钮添加。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ForEach(existing, id: \.self) { position in
                if let label = liveConnector.label(at: position) {
                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(position.title)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(label.text)
                                .font(.footnote)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 8)
                        Button("编辑") {
                            model.beginLabelEditing(connectorID: liveConnector.id, position: position)
                        }
                        .font(.caption)
                        Button(role: .destructive) {
                            model.removeConnectorLabel(at: position)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                        .help("删除该标签")
                    }
                    .padding(.vertical, 2)
                }
            }

            if !missing.isEmpty {
                HStack(spacing: 6) {
                    ForEach(missing, id: \.self) { position in
                        Button {
                            model.beginLabelEditing(connectorID: liveConnector.id, position: position)
                        } label: {
                            Label("添加\(position.shortTitle)", systemImage: "plus")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }

        if case .orthogonalManual(let waypoints) = connector.routing {
            actionSection("调整折点", symbol: "slider.horizontal.3", hint: "拖动折点手柄，或双击连接线新增折点") {
                if waypoints.isEmpty {
                    Text("双击连接线可添加折点")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(waypoints.enumerated()), id: \.offset) { index, _ in
                    HStack {
                        Text("折点 \(index + 1)").font(.caption)
                        Spacer()
                        Button(role: .destructive) {
                            model.removeWaypoint(from: connector.id, at: index)
                        } label: {
                            Text("删除").font(.caption)
                        }
                    }
                }
                if !waypoints.isEmpty {
                    Text("拖动折点手柄可调整位置；双击连接线可新增折点；选中折点后按 ⌫ 可删除。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    /// 单个 / 多条连接线共用的箭头与线条样式控件（setter 均作用于当前属性面板筛选范围内的连接线）。
    @ViewBuilder
    private func connectorAppearanceControls(_ connector: ConnectorObject) -> some View {
        HStack(spacing: 6) {
            Text("起点").font(.caption).foregroundStyle(.secondary).frame(width: 30, alignment: .leading)
            Picker("", selection: Binding(get: { connector.style.startArrow }, set: { model.setConnectorStartArrow($0) })) {
                Text("无").tag(ArrowStyle.none)
                Text("实心箭头").tag(ArrowStyle.filled)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        HStack(spacing: 6) {
            Text("终点").font(.caption).foregroundStyle(.secondary).frame(width: 30, alignment: .leading)
            Picker("", selection: Binding(get: { connector.style.endArrow }, set: { model.setConnectorEndArrow($0) })) {
                Text("无").tag(ArrowStyle.none)
                Text("实心箭头").tag(ArrowStyle.filled)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }

        ColorPicker(
            "颜色",
            selection: Binding(
                get: { connector.style.stroke.color.swiftUIColor },
                set: { c in model.setConnectorColor(RGBAColor(c), mergeKey: "connColor") }
            )
        )
        .font(.footnote)

        HStack {
            Text("粗细").font(.caption).foregroundStyle(.secondary)
            Slider(
                value: Binding(
                    get: { connector.style.stroke.width },
                    set: { v in model.setConnectorWidth(v, mergeKey: "connWidth") }
                ),
                in: 0.5...12
            )
            Text(String(format: "%.1f", connector.style.stroke.width))
                .font(.caption.monospacedDigit())
                .frame(width: 30, alignment: .trailing)
        }

        Picker(
            "虚线",
            selection: Binding(
                get: { dashKind(connector.style.stroke.dash) },
                set: { k in model.setConnectorDash(dashPattern(k)) }
            )
        ) {
            Text("实线").tag(0)
            Text("虚线").tag(1)
            Text("点线").tag(2)
        }
        .pickerStyle(.segmented)
        .font(.footnote)

        HStack {
            Text("拐角圆角").font(.caption).foregroundStyle(.secondary)
            Slider(
                value: Binding(
                    get: { connector.style.stroke.cornerRadius },
                    set: { v in model.setConnectorCornerRadius(v, mergeKey: "connCorner") }
                ),
                in: 0...24
            )
            Text("\(Int(connector.style.stroke.cornerRadius))")
                .font(.caption.monospacedDigit())
                .frame(width: 24, alignment: .trailing)
        }
    }

    @ViewBuilder
    private func bulkConnectorSections() -> some View {
        let connectors = model.scopedSelectedConnectors
        actionSection("批量设置线条（\(connectors.count) 条）", symbol: "arrow.up.right", hint: "为所选线条统一设置箭头、颜色、粗细、虚实与拐角") {
            if let template = connectors.first {
                Text("多条连接线：以下修改会应用到所选线条。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                connectorAppearanceControls(template)
            } else {
                Text("没有可批量设置的连接线。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func groupSection() -> some View {
        actionSection("群组操作", symbol: "square.on.square.dashed", hint: "进入组内编辑，或解散当前群组") {
            let count = model.selectedGroups.reduce(0) { $0 + $1.children.count }
            Text("已选择分组（直接子对象 \(count) 个）。双击分组可进入组内编辑。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button(role: .destructive) {
                model.ungroupSelection()
            } label: {
                Label("解散分组", systemImage: "square.on.square")
            }
            .font(.footnote)
        }
    }

    // MARK: Helpers

    private func updateFrame(_ shape: ShapeObject, x: Double? = nil, y: Double? = nil, width: Double? = nil, height: Double? = nil) {
        var frame = shape.frame
        if let x { frame.origin.x = CGFloat(x) }
        if let y { frame.origin.y = CGFloat(y) }
        if let width { frame.size.width = CGFloat(max(4, width)) }
        if let height { frame.size.height = CGFloat(max(4, height)) }
        model.resizeShape(id: shape.id, to: frame, mergeKey: "frame-\(shape.id.uuidString)")
    }

    private func sideTitle(_ side: PortSide) -> String {
        switch side {
        case .top: return "上"
        case .right: return "右"
        case .bottom: return "下"
        case .left: return "左"
        }
    }

    private func dashKind(_ dash: [Double]) -> Int {
        if dash.isEmpty { return 0 }
        if dash.count == 2 && dash[0] <= 2.5 { return 2 }
        return 1
    }

    private func dashPattern(_ kind: Int) -> [Double] {
        switch kind {
        case 1: return [6, 4]
        case 2: return [1.5, 3]
        default: return []
        }
    }

    @ViewBuilder
    private func actionSection<Content: View>(_ title: String, symbol: String, hint: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24, height: 24)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    Text(hint)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            content()
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.72), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }
}

// MARK: - NumberField

struct NumberField: View {
    let label: String
    let value: Double
    let onCommit: (Double) -> Void

    var body: some View {
        HStack(spacing: 4) {
            if !label.isEmpty {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 16, alignment: .leading)
            }
            TextField(
                "",
                value: Binding(
                    get: { value },
                    set: { newValue in
                        if abs(newValue - value) > 0.0001 { onCommit(newValue) }
                    }
                ),
                format: .number.precision(.fractionLength(0...1))
            )
            .textFieldStyle(.roundedBorder)
            .font(.footnote.monospacedDigit())
            .frame(width: 58)
        }
    }
}

// MARK: - J7 Palette + D19

struct PaletteSection: View {
    var model: EditorModel

    private var showsShapeStyleTools: Bool {
        model.inspectorScopeHasEditableShapes
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showsShapeStyleTools {
                Text("样式预设").font(.subheadline).bold()
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], spacing: 8) {
                    ForEach(EditorModel.shapePresets) { preset in
                        Button {
                            model.applyShapePreset(preset)
                        } label: {
                            HStack(spacing: 4) {
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(preset.fill.color?.swiftUIColor ?? Color.clear)
                                    .frame(width: 16, height: 16)
                                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.5), lineWidth: 0.5))
                                Text(preset.name)
                                    .font(.caption)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .padding(.horizontal, 4)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 6) {
                    Button {
                        model.beginEyedropper()
                    } label: {
                        Label("吸管", systemImage: "eyedropper")
                    }
                    .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Text("调色板").font(.subheadline).bold()
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6) {
                ForEach(Array(EditorModel.paletteColors.enumerated()), id: \.offset) { _, color in
                    Button {
                        applyColor(color)
                    } label: {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(color.swiftUIColor)
                            .frame(height: 24)
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.15), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                }
            }

            if !model.recentColors.isEmpty {
                Text("最近使用").font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    ForEach(Array(model.recentColors.enumerated()), id: \.offset) { _, color in
                        Button {
                            applyColor(color)
                        } label: {
                            RoundedRectangle(cornerRadius: 5)
                                .fill(color.swiftUIColor)
                                .frame(width: 24, height: 24)
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.15), lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
            }

            ColorPicker(
                "自定义颜色",
                selection: Binding(
                    get: { currentColor.swiftUIColor },
                    set: { c in applyColor(RGBAColor(c)) }
                ),
                supportsOpacity: true
            )
            .font(.footnote)
        }
    }

    private var currentColor: RGBAColor {
        if let shape = model.scopedSelectedShapes.first, let color = shape.fill.color { return color }
        if let connector = model.scopedSelectedConnectors.first { return connector.style.stroke.color }
        return RGBAColor(red: 0.3, green: 0.4, blue: 0.88)
    }

    private func applyColor(_ color: RGBAColor) {
        if model.inspectorScopeHasEditableShapes {
            model.setFill(.solid(color))
        } else if model.inspectorScopeHasEditableConnectors {
            model.setConnectorColor(color)
        } else {
            model.addRecentColor(color)
        }
    }
}
