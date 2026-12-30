import Foundation
import SwiftUI
import Observation
import AppKit
import OhMyGraffleCore

// MARK: - Tool types

enum ToolMode: String, CaseIterable, Identifiable {
    case select, shape, connector, text, hand

    var id: String { rawValue }
    var title: String {
        switch self {
        case .select: return "选择"
        case .shape: return "形状"
        case .connector: return "连接线"
        case .text: return "文字"
        case .hand: return "抓手"
        }
    }
    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .shape: return "square.on.square"
        case .connector: return "arrow.up.right"
        case .text: return "text.cursor"
        case .hand: return "hand.raised"
        }
    }
}

enum ShapeToolKind: String, CaseIterable, Identifiable {
    case rectangle, roundedRectangle, diamond, swimlaneHorizontal, swimlaneVertical

    var id: String { rawValue }
    var title: String {
        switch self {
        case .rectangle: return "矩形"
        case .roundedRectangle: return "圆角矩形"
        case .diamond: return "菱形"
        case .swimlaneHorizontal: return "泳道（横）"
        case .swimlaneVertical: return "泳道（纵）"
        }
    }
    var symbol: String {
        switch self {
        case .rectangle: return "rectangle"
        case .roundedRectangle: return "rectangle.roundedtop"
        case .diamond: return "diamond"
        case .swimlaneHorizontal: return "rectangle.split.1x2"
        case .swimlaneVertical: return "rectangle.split.2x1"
        }
    }
    var shapeKind: ShapeKind {
        switch self {
        case .rectangle: return .rectangle
        case .roundedRectangle: return .roundedRectangle
        case .diamond: return .diamond
        case .swimlaneHorizontal: return .swimlane(.horizontal)
        case .swimlaneVertical: return .swimlane(.vertical)
        }
    }
}

/// B5 智能对齐参考线（画布坐标）。
struct SnapGuide: Equatable {
    var from: CGPoint
    var to: CGPoint
}

/// 选中的连接线折点（index 为 resolved.points 中的下标，1...count-2）。
struct WaypointRef: Equatable, Hashable {
    let connectorID: UUID
    let index: Int
}

enum TextEditTarget: Equatable {
    case shape(UUID)
    case connectorLabel(UUID, ConnectorLabelPosition)
}

/// Editing ownership state for a document window.
/// `.readOnlySyncing` means a CLI (or another window) owns the file; the document only reloads
/// external changes and rejects every local mutation.
enum DocumentEditMode: Equatable {
    case editable
    case readOnlySyncing
}

extension ConnectorLabelPosition {
    /// 属性面板里使用的完整位置名称。
    var title: String {
        switch self {
        case .nearStart: return "起点附近"
        case .middle: return "正中"
        case .nearEnd: return "终点附近"
        }
    }

    /// 紧凑位置名称（按钮 / 菜单用）。
    var shortTitle: String {
        switch self {
        case .nearStart: return "起点"
        case .middle: return "正中"
        case .nearEnd: return "终点"
        }
    }
}

/// D19 样式快照（吸管取样式 / 套用样式）。
struct StyleSnapshot: Codable, Equatable {
    var fill: FillStyle
    var stroke: StrokeStyle?
    var shadow: ShadowStyle?
    var cornerRadius: Double
    var opacity: Double
    var textStyle: TextStyle
}

struct ShapeStylePreset: Identifiable {
    let id = UUID()
    let name: String
    let fill: FillStyle
    let stroke: StrokeStyle?
    let textColor: RGBAColor
}

// MARK: - EditorModel

@MainActor
@Observable
final class EditorModel {
    static let clipboardType = "com.ohmygraffle.clipboard"
    /// 方向键普通步长（像素 / 画布点）。
    static let nudgeStep: CGFloat = 10
    /// Shift + 方向键的精细步长：一次 1 像素。
    static let fineNudgeStep: CGFloat = 1

    // MARK: Document & history

    var document: OmniDocument {
        didSet {
            documentRevision &+= 1
            if searchHasRun {
                searchHits = DocumentSearch.search(searchQuery, in: document, resolved: resolvedConnectors)
            }
            if !isApplyingExternalDocument {
                onDocumentChange?(document)
            }
        }
    }

    /// Current editing ownership mode (managed by DocumentLockController).
    var editMode: DocumentEditMode = .editable
    var isReadOnly: Bool { editMode == .readOnlySyncing }
    var isEditable: Bool { editMode == .editable }
    @ObservationIgnored private var isApplyingExternalDocument = false

    /// 文档修订号：每次 document 变化自增，用于派生数据缓存失效。
    private(set) var documentRevision: Int = 0

    @ObservationIgnored private var resolvedCacheRevision: Int = -1
    @ObservationIgnored private var resolvedCache: [UUID: ResolvedConnector] = [:]
    @ObservationIgnored private var contentBoundsCacheRevision: Int = -1
    @ObservationIgnored private var contentBoundsCache: CGRect?

    @ObservationIgnored var onDocumentChange: ((OmniDocument) -> Void)?
    @ObservationIgnored let shortcuts: ShortcutSettings
    private var history: UndoHistory<OmniDocument>

    // MARK: Selection & tools

    var selection: Set<UUID> = [] {
        didSet {
            guard oldValue != selection else { return }
            // 维护选择顺序：最后选中的排在末尾（D 模式多选时以最后选中的形状为基准）。
            selectionOrder.removeAll { !selection.contains($0) }
            let added = selection.subtracting(oldValue)
            if !added.isEmpty {
                // 批量选择（框选 / 全选）时按文档顺序稳定排列，避免 Set 迭代顺序导致 D 模式复制源不确定。
                let documentRank = Dictionary(
                    document.allGraphicsRecursive().enumerated().map { ($0.element.id, $0.offset) },
                    uniquingKeysWith: { first, _ in first }
                )
                selectionOrder.append(contentsOf: added.sorted { lhs, rhs in
                    let l = documentRank[lhs] ?? Int.max
                    let r = documentRank[rhs] ?? Int.max
                    if l != r { return l < r }
                    return lhs.uuidString < rhs.uuidString
                })
            }
        }
    }
    /// 选择顺序（最近选中的在末尾）。
    private(set) var selectionOrder: [UUID] = []
    var selectedWaypoint: WaypointRef?
    var tool: ToolMode = .select {
        didSet {
            // 不记录上次使用的形状：进入 / 离开形状模式时都回到第一个形状。
            guard oldValue != tool else { return }
            if oldValue == .shape || tool == .shape {
                resetShapeToolKind()
            }
        }
    }
    var shapeToolKind: ShapeToolKind = .rectangle
    /// F2/F4：已进入的分组（外层 → 内层）。
    var groupStack: [UUID] = []

    /// 形状模式下按 ↑/↓ 在形状之间切换（首尾循环）。
    func stepShapeToolKind(by delta: Int) {
        let all = ShapeToolKind.allCases
        guard !all.isEmpty, let index = all.firstIndex(of: shapeToolKind) else { return }
        let next = ((index + delta) % all.count + all.count) % all.count
        shapeToolKind = all[next]
    }

    /// 回到第一个形状（矩形）。
    func resetShapeToolKind() {
        if let first = ShapeToolKind.allCases.first {
            shapeToolKind = first
        }
    }

    // MARK: Text editing

    var textEditTarget: TextEditTarget?
    var textEditBuffer: String = ""
    /// 文字编辑弹层首次获得焦点时是否全选现有文字（标签点击编辑时为 true；直接打字带入首字时为 false）。
    var textEditSelectAllOnFocus: Bool = false

    // MARK: Viewport (canvas coordinates at view top-left + zoom)

    var zoom: CGFloat = 1
    var pan: CGPoint = .zero
    var viewSize: CGSize = .zero
    @ObservationIgnored private var didInitViewport = false

    // MARK: Transient feedback

    var snapGuides: [SnapGuide] = []
    var statusMessage: String?

    // MARK: D19 Style tools

    var eyedropperActive = false
    var recentColors: [RGBAColor] = []

    static let shapePresets: [ShapeStylePreset] = [
        ShapeStylePreset(name: "默认", fill: .solid(.white), stroke: StrokeStyle(), textColor: RGBAColor(red: 0.12, green: 0.12, blue: 0.14)),
        ShapeStylePreset(name: "浅蓝", fill: .solid(RGBAColor(red: 0.87, green: 0.93, blue: 1.0)), stroke: StrokeStyle(color: RGBAColor(red: 0.2, green: 0.45, blue: 0.8)), textColor: RGBAColor(red: 0.07, green: 0.2, blue: 0.42)),
        ShapeStylePreset(name: "浅绿", fill: .solid(RGBAColor(red: 0.86, green: 0.96, blue: 0.87)), stroke: StrokeStyle(color: RGBAColor(red: 0.25, green: 0.6, blue: 0.35)), textColor: RGBAColor(red: 0.1, green: 0.3, blue: 0.15)),
        ShapeStylePreset(name: "浅橙", fill: .solid(RGBAColor(red: 1.0, green: 0.92, blue: 0.8)), stroke: StrokeStyle(color: RGBAColor(red: 0.85, green: 0.55, blue: 0.15)), textColor: RGBAColor(red: 0.4, green: 0.24, blue: 0.04)),
        ShapeStylePreset(name: "浅紫", fill: .solid(RGBAColor(red: 0.92, green: 0.88, blue: 1.0)), stroke: StrokeStyle(color: RGBAColor(red: 0.5, green: 0.35, blue: 0.8)), textColor: RGBAColor(red: 0.25, green: 0.15, blue: 0.45)),
        ShapeStylePreset(name: "浅红", fill: .solid(RGBAColor(red: 1.0, green: 0.89, blue: 0.89)), stroke: StrokeStyle(color: RGBAColor(red: 0.8, green: 0.3, blue: 0.3)), textColor: RGBAColor(red: 0.42, green: 0.1, blue: 0.1)),
        ShapeStylePreset(name: "深灰", fill: .solid(RGBAColor(red: 0.2, green: 0.2, blue: 0.22)), stroke: StrokeStyle(color: RGBAColor(red: 0.1, green: 0.1, blue: 0.12)), textColor: .white),
        ShapeStylePreset(name: "无填充", fill: .none, stroke: StrokeStyle(color: RGBAColor(red: 0.24, green: 0.24, blue: 0.26), width: 1.5), textColor: RGBAColor(red: 0.12, green: 0.12, blue: 0.14))
    ]

    static let paletteColors: [RGBAColor] = [
        RGBAColor(red: 0, green: 0, blue: 0), RGBAColor(red: 0.45, green: 0.45, blue: 0.48), RGBAColor(red: 0.8, green: 0.8, blue: 0.82),
        RGBAColor(red: 1, green: 1, blue: 1), RGBAColor(red: 0.9, green: 0.25, blue: 0.25), RGBAColor(red: 0.96, green: 0.55, blue: 0.2),
        RGBAColor(red: 0.98, green: 0.82, blue: 0.25), RGBAColor(red: 0.3, green: 0.7, blue: 0.35), RGBAColor(red: 0.2, green: 0.6, blue: 0.85),
        RGBAColor(red: 0.3, green: 0.4, blue: 0.88), RGBAColor(red: 0.6, green: 0.4, blue: 0.85), RGBAColor(red: 0.9, green: 0.45, blue: 0.65)
    ]

    // MARK: Search (K4)

    var searchQuery: String = "" {
        didSet {
            guard oldValue != searchQuery else { return }
            searchHits = []
            searchHasRun = false
        }
    }
    var searchHits: [SearchHit] = []
    @ObservationIgnored private var searchHasRun = false

    // 由快捷键触发的界面请求（视图监听这些 token 执行展开搜索 / 导出 / 切换浮层等）。
    var searchRequestToken: Int = 0
    var toggleInspectorRequestToken: Int = 0
    var canvasFocusRequestToken: Int = 0

    // MARK: Init

    init(document: OmniDocument, shortcuts: ShortcutSettings? = nil) {
        self.document = document
        self.shortcuts = shortcuts ?? ShortcutSettings()
        self.history = UndoHistory(initial: document)
    }

    // MARK: History

    var canUndo: Bool { history.canUndo }
    var canUndoStep: Bool { history.canUndoStep }
    var canRedo: Bool { history.canRedo }

    /// 唯一写入口：修改文档 → 记录撤销（可按 mergeKey 合并）→ 写回绑定（触发自动保存）。
    @discardableResult
    func perform(_ kind: String, mergeKey: String? = nil, _ mutate: (inout OmniDocument) -> Void) -> Bool {
        guard ensureEditable() else { return false }
        var next = document
        mutate(&next)
        guard next != document else { return false }
        history.record(next, kind: kind, mergeKey: mergeKey)
        document = next
        pruneSelection()
        return true
    }

    @discardableResult
    private func ensureEditable() -> Bool {
        if isEditable { return true }
        statusMessage = "只读同步中，无法编辑"
        return false
    }

    func undo() {
        guard ensureEditable(), let state = history.undoGroup() else { return }
        document = state
        pruneSelection()
    }

    func undoStep() {
        guard ensureEditable(), let state = history.undoStep() else { return }
        document = state
        pruneSelection()
    }

    func redo() {
        guard ensureEditable(), let state = history.redo() else { return }
        document = state
        pruneSelection()
    }

    // MARK: External sync (read-only viewers)

    /// Enter read-only synced mode; local mutation entry points are rejected until editable again.
    func enterReadOnlyMode() {
        guard !isReadOnly else { return }
        editMode = .readOnlySyncing
        textEditTarget = nil
        textEditBuffer = ""
        textEditSelectAllOnFocus = false
        selectedWaypoint = nil
        eyedropperActive = false
        snapGuides = []
        tool = .select
    }

    /// Return to editable mode. External reloads invalidate undo history, so callers normally reset it.
    func enterEditableMode(resetHistory: Bool) {
        editMode = .editable
        if resetHistory {
            history = UndoHistory(initial: document)
        }
    }

    /// Reload a document written by the external editor without touching the FileDocument binding
    /// (and without firing onDocumentChange / autosave).
    func applyExternalDocument(_ newDocument: OmniDocument) {
        guard isReadOnly else { return }
        textEditTarget = nil
        textEditBuffer = ""
        textEditSelectAllOnFocus = false
        selectedWaypoint = nil
        eyedropperActive = false
        snapGuides = []
        isApplyingExternalDocument = true
        document = newDocument
        isApplyingExternalDocument = false
        history = UndoHistory(initial: newDocument)
        pruneSelection()
    }

    private func pruneSelection() {
        let valid = Set(document.allGraphicsRecursive().map(\.id))
        selection = selection.filter { valid.contains($0) }
        if let wp = selectedWaypoint, document.connector(withID: wp.connectorID) == nil {
            selectedWaypoint = nil
        }
        groupStack = groupStack.filter { document.group(withID: $0) != nil }
    }

    // MARK: Derived selection info

    /// 连接线解析结果（锚点 + 折线）。按文档修订号缓存，避免每次绘制 / 命中测试都重跑寻路。
    var resolvedConnectors: [UUID: ResolvedConnector] {
        if resolvedCacheRevision != documentRevision {
            resolvedCache = ConnectionResolver.resolve(document: document)
            resolvedCacheRevision = documentRevision
        }
        return resolvedCache
    }

    /// 文档内容包围盒（带缓存，随文档修订号失效）。
    var documentContentBounds: CGRect? {
        if contentBoundsCacheRevision != documentRevision {
            contentBoundsCache = DocumentRenderer.contentBounds(document: document, resolved: resolvedConnectors)
            contentBoundsCacheRevision = documentRevision
        }
        return contentBoundsCache
    }

    var selectedShapes: [ShapeObject] {
        document.allShapes().filter { selection.contains($0.id) }
    }

    var selectedConnectors: [ConnectorObject] {
        document.allConnectors().filter { selection.contains($0.id) }
    }

    var selectedGroups: [GroupObject] {
        document.allGraphicsRecursive().compactMap { $0.group }.filter { selection.contains($0.id) }
    }

    func descendantShapeIDs(of groupID: UUID) -> [UUID] {
        guard let group = document.group(withID: groupID) else { return [] }
        var out: [UUID] = []
        func visit(_ list: [Graphic]) {
            for g in list {
                switch g {
                case .shape(let shape): out.append(shape.id)
                case .group(let sub): visit(sub.children)
                case .connector: break
                }
            }
        }
        visit(group.children)
        return out
    }

    /// 属性面板按类型 tab 筛选时的可编辑范围（nil 表示不筛选，作用于全部选中对象）。
    /// 由 InspectorPanel 在切换 type tab 时设置，切换选择 / 关闭面板时清空。
    var inspectorEditingScope: Set<UUID>?

    /// 可编辑样式的形状（含选中分组内的子形状，G9 批量）。
    var editableShapeIDs: [UUID] {
        var out: [UUID] = []
        for id in selection {
            if document.shape(withID: id) != nil { out.append(id) }
            else if document.group(withID: id) != nil { out.append(contentsOf: descendantShapeIDs(of: id)) }
        }
        return out
    }

    var selectedConnectorIDs: [UUID] {
        selection.compactMap { document.connector(withID: $0) != nil ? $0 : nil }
    }

    /// 应用属性面板类型筛选后的可编辑形状 ID 集合。
    private var scopedEditableShapeIDs: Set<UUID> {
        let base = Set(editableShapeIDs)
        guard let scope = inspectorEditingScope else { return base }
        return base.intersection(scope)
    }

    /// 应用属性面板类型筛选后的可编辑连接线 ID 集合。
    private var scopedSelectedConnectorIDs: Set<UUID> {
        let base = Set(selectedConnectorIDs)
        guard let scope = inspectorEditingScope else { return base }
        return base.intersection(scope)
    }

    /// 当前属性面板筛选范围内是否有可改样式的形状（供调色板等判断目标）。
    var inspectorScopeHasEditableShapes: Bool { !scopedEditableShapeIDs.isEmpty }

    /// 当前属性面板筛选范围内是否有可改样式的连接线。
    var inspectorScopeHasEditableConnectors: Bool { !scopedSelectedConnectorIDs.isEmpty }

    /// 当前属性面板筛选范围内可编辑的形状（按文档顺序）。
    var scopedSelectedShapes: [ShapeObject] {
        let ids = scopedEditableShapeIDs
        return document.allShapes().filter { ids.contains($0.id) }
    }

    /// 当前属性面板筛选范围内可编辑的连接线（按文档顺序）。
    var scopedSelectedConnectors: [ConnectorObject] {
        let ids = scopedSelectedConnectorIDs
        return document.allConnectors().filter { ids.contains($0.id) }
    }

    // MARK: Selection

    func select(_ id: UUID, toggle: Bool = false) {
        selectedWaypoint = nil
        if toggle {
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
        } else {
            selection = [id]
        }
    }

    func clearSelection() {
        selection.removeAll()
        selectedWaypoint = nil
    }

    func selectAll() {
        let ids: Set<UUID>
        if let container = groupStack.last, let group = document.group(withID: container) {
            ids = Set(group.children.map(\.id))
        } else {
            ids = Set(document.topLevelGraphics().map { $0.graphic.id })
        }
        setSelectionInDocumentOrder(ids)
        selectedWaypoint = nil
    }

    /// 批量设置选区（框选 / 全选），并按文档顺序固定选择顺序，保证 D 模式复制源确定。
    func setSelectionInDocumentOrder(_ ids: Set<UUID>) {
        selection = ids
        selectionOrder = document.allGraphicsRecursive().map(\.id).filter { ids.contains($0) }
    }

    func deleteSelection() {
        guard ensureEditable() else { return }
        if let wp = selectedWaypoint {
            removeWaypoint(from: wp.connectorID, at: wp.index - 1)
            selectedWaypoint = nil
            return
        }
        guard !selection.isEmpty else { return }
        let ids = selection
        clearSelection()
        perform("delete") { doc in DocumentEditing.delete(ids: ids, in: &doc) }
    }

    @discardableResult
    func duplicateSelection() -> Set<UUID> {
        guard ensureEditable(), !selection.isEmpty else { return [] }
        let ids = selection
        var newIDs: Set<UUID> = []
        perform("duplicate") { doc in newIDs = DocumentEditing.duplicate(ids: ids, in: &doc) }
        if !newIDs.isEmpty {
            selection = newIDs
            groupStack = []
        }
        return newIDs
    }

    /// 按住 D 时点击画布（OmniGraffle 的 D 模式）：在点击位置 `point` 创建一个形状。
    /// - 形状种类取当前 `shapeToolKind`（每次按 D 都从第一个「矩形」开始，按住 D 用 ↑↓ 切换）。
    /// - 若当前选中了形状且与目标种类**相同**：复制最后选中的那个形状的**样式与尺寸**放到该位置；
    ///   若种类**不同**：只复制颜色、边线、阴影、透明度、文字样式等样式，尺寸用目标形状的默认尺寸。
    /// - 若没有选中形状：创建目标种类的默认形状。
    /// - 新形状与所有选中的形状用连接线相连，成为新的选中项（连续按住 D 继续点击可链式创建）。
    @discardableResult
    func duplicateClickCreate(at point: CGPoint) -> UUID? {
        guard ensureEditable() else { return nil }
        let expanded: Set<UUID> = Set(selection.flatMap { id -> [UUID] in
            if document.shape(withID: id) != nil { return [id] }
            if document.group(withID: id) != nil { return descendantShapeIDs(of: id) }
            return []
        })
        let orderedSelected = document.allShapes().map(\.id).filter { expanded.contains($0) }
        let source = lastSelectedShape(fallbackID: orderedSelected.first)
        let newID = UUID()
        let targetKind = shapeToolKind.shapeKind
        let sameKind = source?.kind == targetKind
        let size: CGSize
        if let source, sameKind {
            size = source.frame.size
        } else {
            size = defaultShapeSize(for: targetKind)
        }
        let frame = CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)

        var created = false
        perform("duplicate-click") { doc in
            let shape: ShapeObject
            if let source, sameKind {
                shape = ShapeObject(
                    id: newID,
                    kind: targetKind,
                    frame: frame,
                    text: "",
                    textStyle: source.textStyle,
                    fill: source.fill,
                    stroke: source.stroke,
                    shadow: source.shadow,
                    opacity: source.opacity,
                    cornerRadius: source.cornerRadius,
                    imageData: source.imageData,
                    swimlaneHeaderSize: source.swimlaneHeaderSize,
                    swimlaneHeaderFill: source.swimlaneHeaderFill
                )
            } else if let source {
                // 形状不同：只复制样式（颜色、边线、阴影、透明度、文字样式），不复制尺寸。
                var s = ShapeObject.makeDefault(kind: targetKind, frame: frame)
                s.id = newID
                s.text = ""
                s.textStyle = source.textStyle
                s.fill = source.fill
                s.stroke = source.stroke
                s.shadow = source.shadow
                s.opacity = source.opacity
                shape = s
            } else {
                var defaultShape = ShapeObject.makeDefault(kind: targetKind, frame: frame)
                defaultShape.id = newID
                shape = defaultShape
            }
            _ = DocumentEditing.addShape(shape, to: &doc)
            for sid in orderedSelected where sid != newID {
                _ = DocumentEditing.addConnector(from: sid, to: newID, in: &doc, routing: .orthogonalAuto)
            }
            created = true
        }
        guard created else { return nil }
        selection = [newID]
        selectedWaypoint = nil
        groupStack = []
        return newID
    }

    /// D 模式复制源：取最后选中的形状（多选时以最后选中的为准；分组取其内的最后一个子形状）。
    private func lastSelectedShape(fallbackID: UUID?) -> ShapeObject? {
        for id in selectionOrder.reversed() where selection.contains(id) {
            if let shape = document.shape(withID: id) { return shape }
            if document.group(withID: id) != nil {
                let descendants = descendantShapeIDs(of: id)
                if let last = descendants.last, let shape = document.shape(withID: last) { return shape }
            }
        }
        return fallbackID.flatMap { document.shape(withID: $0) }
    }

    /// 未复制尺寸时（无选中 / 形状不同）新形状的默认尺寸。
    private func defaultShapeSize(for kind: ShapeKind) -> CGSize {
        if case .swimlane = kind { return CGSize(width: 280, height: 180) }
        return CGSize(width: 140, height: 64)
    }

    func copySelection() {
        guard let payload = DocumentEditing.copyPayload(of: selection, in: document) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        // 1) 应用内：自定义 JSON 剪贴板数据（粘贴回本应用时保持可编辑元素与连接关系）。
        pasteboard.setData(payload, forType: NSPasteboard.PasteboardType(Self.clipboardType))
        // 2) 其他程序：把所选元素渲染为透明底 PNG 图片写入剪贴板，可直接粘贴到其它应用。
        if let png = PNGRenderer.renderPNGData(
            document: document,
            options: PNGExportOptions(area: .selection(selection), background: .transparent, scale: 2)
        ) {
            pasteboard.setData(png, forType: .png)
            // 额外的 TIFF 回退，兼容只读取 TIFF 图片的 macOS 应用（同样保留透明通道）。
            if let image = NSImage(data: png), let tiff = image.tiffRepresentation {
                pasteboard.setData(tiff, forType: .tiff)
            }
        }
        statusMessage = "已复制"
    }

    func cutSelection() {
        guard ensureEditable() else { return }
        copySelection()
        deleteSelection()
    }

    /// 粘贴（⌘V / 右键菜单）：
    /// 1. 应用内复制的图形 → 粘贴为新图形（保持原有偏移规则）；
    /// 2. 剪贴板里的图片（截图 / 图片文件）→ 作为图片形状插入到 `point`；
    /// 3. 剪贴板里的文字 → 作为文字块插入到 `point`。
    /// `point` 为画布坐标（通常为最后一次鼠标点击位置）；为 nil 时取当前视口中心。
    @discardableResult
    func pasteFromPasteboard(at point: CGPoint? = nil) -> Bool {
        guard ensureEditable() else { return false }
        let pasteboard = NSPasteboard.general
        let internalType = NSPasteboard.PasteboardType(Self.clipboardType)

        // 1. 应用内复制的图形
        if let data = pasteboard.data(forType: internalType) {
            var newIDs: Set<UUID> = []
            perform("paste") { doc in newIDs = DocumentEditing.paste(payload: data, into: &doc) }
            if !newIDs.isEmpty {
                selection = newIDs
                groupStack = []
                return true
            }
        }

        let target = point ?? CGPoint(x: visibleCanvasRect.midX, y: visibleCanvasRect.midY)

        // 2. 图片（截图 / 复制图片文件）→ 图片形状
        if let image = imageFromPasteboard(pasteboard), let data = pngData(from: image) {
            let maxSide: CGFloat = 320
            let rawW = max(image.size.width, 1)
            let rawH = max(image.size.height, 1)
            let scale = min(1, maxSide / max(rawW, rawH))
            let size = CGSize(width: max(40, rawW * scale), height: max(24, rawH * scale))
            let rect = CGRect(x: target.x - size.width / 2, y: target.y - size.height / 2, width: size.width, height: size.height)
            return addImage(data: data, frame: rect) != nil
        }

        // 3. 文字 → 若当前单选了一个形状 / 文本框，直接粘贴进去（替换其文字）；否则新建文字块。
        if let raw = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let selectedShapes = self.selectedShapes
            if selection.count == 1, selectedShapes.count == 1 {
                let targetShape = selectedShapes[0]
                var canHoldText = true
                if case .image = targetShape.kind { canHoldText = false }
                if canHoldText {
                    perform("paste-text") { doc in
                        doc.updateShape(id: targetShape.id) { shape in
                            shape.text = raw
                        }
                    }
                    selection = [targetShape.id]
                    selectedWaypoint = nil
                    return true
                }
            }

            let style = TextStyle.defaultTextBlock
            let measured = DocumentRenderer.textSize(for: raw, style: style, maxWidth: 320)
            let width = max(80, min(340, measured.width + 16))
            let height = max(26, measured.height + 8)
            let rect = CGRect(x: target.x - width / 2, y: target.y - height / 2, width: width, height: height)
            var created: UUID?
            perform("paste-text") { doc in
                let shape = DocumentEditing.addShape(kind: .textBlock, frame: rect, in: &doc)
                doc.updateShape(id: shape.id) { s in
                    s.text = raw
                    s.textStyle = style
                }
                created = shape.id
            }
            if let created {
                selection = [created]
                selectedWaypoint = nil
                groupStack = []
                return true
            }
        }
        return false
    }

    var canPaste: Bool {
        let pasteboard = NSPasteboard.general
        if pasteboard.data(forType: NSPasteboard.PasteboardType(Self.clipboardType)) != nil { return true }
        if imageFromPasteboard(pasteboard) != nil { return true }
        if let string = pasteboard.string(forType: .string), !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        return false
    }

    private func imageFromPasteboard(_ pasteboard: NSPasteboard) -> NSImage? {
        if let image = NSImage(pasteboard: pasteboard), image.size.width > 0, image.size.height > 0 {
            return image
        }
        // 从 Finder 复制的图片文件
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            for url in urls {
                if let image = NSImage(contentsOf: url), image.size.width > 0, image.size.height > 0 {
                    return image
                }
            }
        }
        return nil
    }

    private func pngData(from image: NSImage) -> Data? {
        if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let data = rep.representation(using: .png, properties: [:]) {
            return data
        }
        return nil
    }

    // MARK: Creation

    @discardableResult
    func addShape(kind: ShapeKind, frame: CGRect) -> UUID? {
        guard ensureEditable() else { return nil }
        var newID: UUID?
        perform("addShape") { doc in
            let shape = DocumentEditing.addShape(kind: kind, frame: frame, in: &doc)
            if case .textBlock = kind {
                // 新建文本框默认是空的，立刻进入编辑时不再带占位文字“文本”。
                doc.updateShape(id: shape.id) { $0.text = "" }
            }
            newID = shape.id
        }
        if let newID {
            selection = [newID]
            selectedWaypoint = nil
            groupStack = []
        }
        return newID
    }

    @discardableResult
    func addImage(data: Data, frame: CGRect) -> UUID? {
        guard ensureEditable() else { return nil }
        var newID: UUID?
        perform("addImage") { doc in
            let shape = DocumentEditing.addImage(data: data, frame: frame, in: &doc)
            newID = shape.id
        }
        if let newID {
            selection = [newID]
            selectedWaypoint = nil
            groupStack = []
        }
        return newID
    }

    @discardableResult
    func addConnector(from sourceID: UUID, sourceSide: PortSide, to targetID: UUID, targetSide: PortSide) -> UUID? {
        guard ensureEditable() else { return nil }
        var newID: UUID?
        perform("addConnector") { doc in
            let connector = DocumentEditing.addConnector(
                source: ConnectorEndpoint(objectID: sourceID, side: sourceSide),
                target: ConnectorEndpoint(objectID: targetID, side: targetSide),
                in: &doc,
                routing: .orthogonalAuto
            )
            newID = connector?.id
        }
        if let newID {
            selection = [newID]
            selectedWaypoint = nil
        }
        return newID
    }

    // MARK: Move / resize

    func move(ids: Set<UUID>, by delta: CGSize, mergeKey: String? = nil) {
        perform("move", mergeKey: mergeKey) { doc in
            DocumentEditing.move(ids: ids, by: delta, in: &doc)
        }
    }

    func nudgeSelection(dx: CGFloat, dy: CGFloat) {
        let ids = DocumentEditing.topLevelSelection(selection, in: document)
        guard !ids.isEmpty else { return }
        let key = "nudge-" + ids.map(\.uuidString).sorted().joined(separator: ",")
        perform("nudge", mergeKey: key) { doc in
            DocumentEditing.move(ids: ids, by: CGSize(width: dx, height: dy), in: &doc)
        }
    }

    func resizeShape(id: UUID, to frame: CGRect, mergeKey: String? = nil) {
        perform("resize", mergeKey: mergeKey) { doc in
            DocumentEditing.resizeShape(id: id, to: frame, in: &doc)
        }
    }

    func scaleSelection(ids: Set<UUID>, from oldBounds: CGRect, to newBounds: CGRect, mergeKey: String? = nil) {
        perform("scale", mergeKey: mergeKey) { doc in
            DocumentEditing.scaleSelection(ids: ids, from: oldBounds, to: newBounds, in: &doc)
        }
    }

    // MARK: Group (F1–F5)

    func ungroupSelection() {
        var revealed: Set<UUID> = []
        perform("ungroup") { doc in
            for id in self.selection where doc.group(withID: id) != nil {
                revealed.formUnion(DocumentEditing.ungroup(groupID: id, in: &doc))
            }
        }
        if !revealed.isEmpty {
            selection = revealed
        }
    }

    var canUngroup: Bool {
        selection.contains { document.group(withID: $0) != nil }
    }

    func enterGroup(_ id: UUID) {
        guard let group = document.group(withID: id) else { return }
        groupStack.append(id)
        selection = Set(group.children.map(\.id))
    }

    func exitGroup() {
        guard let last = groupStack.popLast() else { return }
        selection = [last]
        selectedWaypoint = nil
    }

    // MARK: Alignment / distribution / z-order / auto layout

    /// 参与「对齐与分布 / 层级与组合」的形状类对象：形状（含文本、图片、泳道）与群组，不含连接线。
    var selectedShapeLikeIDs: Set<UUID> {
        Set(selectedShapes.map(\.id)).union(selectedGroups.map(\.id))
    }

    /// 形状类选中对象数量（连接线不计入）。
    var shapeLikeSelectionCount: Int { selectedShapeLikeIDs.count }

    /// 仅对选中的形状类对象执行对齐（连接线不参与）。
    func alignShapeLikeSelection(_ mode: AlignMode) {
        let ids = selectedShapeLikeIDs
        guard ids.count >= 2 else { return }
        perform("align") { doc in DocumentEditing.align(ids: ids, mode: mode, in: &doc) }
    }

    /// 仅对选中的形状类对象执行等距分布（至少 3 个；连接线不参与）。
    func distributeShapeLikeSelection(_ axis: DistributeAxis) {
        let ids = selectedShapeLikeIDs
        guard ids.count >= 3 else { return }
        perform("distribute") { doc in DocumentEditing.distribute(ids: ids, axis: axis, in: &doc) }
    }

    /// 按拖拽后的顺序重排选中的形状类对象（`bottomToTopOrder` 为自底向上顺序，连接线不参与）。
    func reorderShapeLikeSelection(toOrder bottomToTopOrder: [UUID]) {
        let ids = selectedShapeLikeIDs
        guard ids.count >= 2 else { return }
        perform("zorder") { doc in
            DocumentEditing.reorder(ids: ids, toOrder: bottomToTopOrder, in: &doc)
        }
    }

    /// 仅把选中的形状类对象创建为一个分组（连接线不参与）。
    func groupShapeLikeSelection() {
        let ids = DocumentEditing.topLevelSelection(selectedShapeLikeIDs, in: document)
        guard !ids.isEmpty else { return }
        var gid: UUID?
        perform("group") { doc in
            gid = DocumentEditing.groupGraphics(ids: ids, in: &doc)
        }
        if let gid {
            selection = [gid]
            groupStack.removeAll()
        }
    }

    /// 自动布局作用到的形状集合：直接选中的形状 + 选中分组内的全部子形状（纯连接线选择时为空）。
    private func selectedShapeIDSet() -> Set<UUID> {
        Set(editableShapeIDs)
    }

    /// H1 一键自动布局（层级 / 树状）。
    func autoLayoutHierarchical(direction: LayoutDirection = .topToBottom) {
        let shapes = selectedShapeIDSet()
        let scope: Set<UUID>? = shapes.isEmpty ? nil : shapes
        perform("layout-hierarchical") { doc in
            LayoutEngine.hierarchicalLayout(document: &doc, shapeIDs: scope, direction: direction)
        }
    }

    /// H4 思维导图 / 径向布局。
    func autoLayoutRadial() {
        let shapes = selectedShapeIDSet()
        let scope: Set<UUID>? = shapes.isEmpty ? nil : shapes
        let root: UUID? = shapes.count == 1 ? shapes.first : nil
        perform("layout-radial") { doc in
            LayoutEngine.radialLayout(document: &doc, rootID: root, shapeIDs: scope)
        }
    }

    /// H2 一键自动走线（选中连接线或全部连接线切换为自动优化正交折线）。
    func autoRouteAll() {
        let selected = selectedConnectorIDs
        let scope: Set<UUID>? = selected.isEmpty ? nil : Set(selected)
        perform("auto-route") { doc in
            LayoutEngine.autoRouteAll(document: &doc, connectorIDs: scope)
        }
    }

    /// H3 网格布局：按文字调整单个形状宽高，并把所选区域平均铺满为整齐网格。
    func gridAlignSelection() {
        let shapes = selectedShapeIDSet()
        guard shapes.count >= 2 else { return }
        perform("grid-align") { doc in
            LayoutEngine.gridAlign(document: &doc, shapeIDs: shapes)
        }
    }

    /// H5 自动连线：按文档顺序把选中的多个形状（含选中分组内的子形状）串成流程。
    func autoConnectSelection() {
        let targets = selectedShapeIDSet()
        let ordered = document.allShapes().map(\.id).filter { targets.contains($0) }
        guard ordered.count >= 2 else { return }
        var created: [UUID] = []
        perform("auto-connect") { doc in
            created = LayoutEngine.autoConnect(document: &doc, shapeIDs: ordered)
        }
        if !created.isEmpty {
            selection = Set(created)
        }
    }

    // MARK: Viewport

    func updateViewSize(_ size: CGSize) {
        viewSize = size
        if !didInitViewport && size.width > 0 && size.height > 0 {
            didInitViewport = true
            zoom = 1
            pan = CGPoint(x: -size.width / 2, y: -size.height / 2)
            if let content = documentContentBounds, !content.isNull, !content.isEmpty {
                zoomToFit()
            }
        }
    }

    func viewPoint(forCanvas p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - pan.x) * zoom, y: (p.y - pan.y) * zoom)
    }

    func canvasPoint(forView p: CGPoint) -> CGPoint {
        CGPoint(x: p.x / zoom + pan.x, y: p.y / zoom + pan.y)
    }

    var visibleCanvasRect: CGRect {
        CGRect(x: pan.x, y: pan.y, width: viewSize.width / zoom, height: viewSize.height / zoom)
    }

    func zoomBy(_ factor: CGFloat, anchorViewPoint: CGPoint? = nil) {
        let newZoom = min(8, max(0.05, zoom * factor))
        let anchor = anchorViewPoint ?? CGPoint(x: viewSize.width / 2, y: viewSize.height / 2)
        let canvasAtAnchor = CGPoint(x: pan.x + anchor.x / zoom, y: pan.y + anchor.y / zoom)
        zoom = newZoom
        pan = CGPoint(x: canvasAtAnchor.x - anchor.x / newZoom, y: canvasAtAnchor.y - anchor.y / newZoom)
    }

    func zoomIn() { zoomBy(1.25) }
    func zoomOut() { zoomBy(0.8) }

    func zoomActualSize() {
        let center = canvasPoint(forView: CGPoint(x: viewSize.width / 2, y: viewSize.height / 2))
        zoom = 1
        pan = CGPoint(x: center.x - viewSize.width / 2, y: center.y - viewSize.height / 2)
    }

    func zoomToFit() {
        guard viewSize.width > 0, viewSize.height > 0 else { return }
        let bounds: CGRect?
        if selection.isEmpty {
            bounds = documentContentBounds
        } else {
            bounds = DocumentRenderer.bounds(of: selection, document: document)
        }
        guard let rect = bounds, rect.width > 0.5, rect.height > 0.5 else {
            zoom = 1
            pan = CGPoint(x: -viewSize.width / 2, y: -viewSize.height / 2)
            return
        }
        let padding: CGFloat = 60
        let fit = min((viewSize.width - padding * 2) / rect.width, (viewSize.height - padding * 2) / rect.height)
        zoom = min(4, max(0.05, fit))
        pan = CGPoint(x: rect.midX - viewSize.width / (2 * zoom), y: rect.midY - viewSize.height / (2 * zoom))
    }

    func centerOn(rect: CGRect) {
        guard viewSize.width > 0 else { return }
        pan = CGPoint(x: rect.midX - viewSize.width / (2 * zoom), y: rect.midY - viewSize.height / (2 * zoom))
    }

    // MARK: Text editing (D8 / E7)

    func beginTextEditing(shapeID: UUID, initialText: String? = nil) {
        guard ensureEditable(), let shape = document.shape(withID: shapeID) else { return }
        selection = [shapeID]
        selectedWaypoint = nil
        textEditSelectAllOnFocus = false
        textEditBuffer = initialText ?? shape.text
        textEditTarget = .shape(shapeID)
    }

    /// 快捷键「编辑文字」：编辑当前单选形状的文字；单选连接线时编辑其标签（无标签时新建正中标签）。
    func beginTextEditingForSelection() {
        guard ensureEditable() else { return }
        if let shape = selectedShapes.first, selection.count == 1 {
            if case .image = shape.kind { return }
            beginTextEditing(shapeID: shape.id)
        } else if let connector = selectedConnectors.first, selection.count == 1 {
            beginLabelEditing(connectorID: connector.id, position: preferredLabelPosition(for: connector))
        }
    }

    /// 单选连接线进行文字编辑时优先使用的标签位置：已有正中标签优先，其次已有标签，否则正中。
    func preferredLabelPosition(for connector: ConnectorObject) -> ConnectorLabelPosition {
        if connector.label(at: .middle) != nil { return .middle }
        if let first = connector.labels.first { return first.position }
        return .middle
    }

    func toggleBoldOnSelection() {
        guard let shape = selectedShapes.first else { return }
        setBold(!shape.textStyle.isBold)
    }

    func toggleItalicOnSelection() {
        guard let shape = selectedShapes.first else { return }
        setItalic(!shape.textStyle.isItalic)
    }

    func toggleUnderlineOnSelection() {
        guard let shape = selectedShapes.first else { return }
        setUnderline(!shape.textStyle.isUnderlined)
    }

    func beginLabelEditing(connectorID: UUID, position: ConnectorLabelPosition, initialText: String? = nil) {
        guard ensureEditable(), let connector = document.connector(withID: connectorID) else { return }
        selection = [connectorID]
        selectedWaypoint = nil
        let existingText = connector.label(at: position)?.text
        // 点击已有标签进入编辑时全选原文字，直接打字即可整体替换；由打字触发的编辑（initialText 非空）把光标放到末尾继续输入。
        textEditSelectAllOnFocus = (initialText == nil && existingText != nil)
        textEditBuffer = initialText ?? existingText ?? ""
        textEditTarget = .connectorLabel(connectorID, position)
    }

    func commitTextEditing() {
        guard ensureEditable(), let target = textEditTarget else { return }
        let text = textEditBuffer
        textEditTarget = nil
        textEditSelectAllOnFocus = false
        switch target {
        case .shape(let id):
            let isTextBlock = document.shape(withID: id)?.isTextBlock ?? false
            if isTextBlock && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // 文本框退出编辑时仍为空：移除这个空文本框。
                perform("text") { doc in
                    DocumentEditing.delete(ids: [id], in: &doc)
                }
            } else {
                perform("text") { doc in
                    doc.updateShape(id: id) { $0.text = text }
                }
            }
        case .connectorLabel(let id, let position):
            guard let connector = document.connector(withID: id) else { return }
            let existing = connector.label(at: position)
            let isEmpty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            // 新建时直接空提交：什么都不做，不产生空标签 / 撤销记录。
            if isEmpty && existing == nil { return }
            // 文字没有变化：不产生撤销记录。
            if !isEmpty, let existing, existing.text == text { return }
            perform("label") { doc in
                doc.updateConnector(id: id) { connector in
                    if isEmpty {
                        // 把文字清空 → 该位置的标签消失。
                        connector.setLabel(nil, at: position)
                    } else {
                        var label = connector.label(at: position) ?? ConnectorLabel(text: text, position: position)
                        label.text = text
                        connector.setLabel(label, at: position)
                    }
                }
            }
        }
    }

    func cancelTextEditing() {
        let target = textEditTarget
        textEditTarget = nil
        textEditBuffer = ""
        textEditSelectAllOnFocus = false
        // 文本框（文字块）退出编辑（取消）后如果本身没有文字，同样移除它。
        if case .shape(let id) = target,
           let shape = document.shape(withID: id),
           shape.isTextBlock,
           shape.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            perform("delete-empty-text") { doc in
                DocumentEditing.delete(ids: [id], in: &doc)
            }
        }
    }

    // MARK: Shape style edits (J1–J3, G9)

    private func updateSelectedShapes(kind: String = "style", mergeKey: String? = nil, _ transform: (inout ShapeObject) -> Void) {
        guard ensureEditable() else { return }
        let ids = scopedEditableShapeIDs
        guard !ids.isEmpty else { return }
        perform(kind, mergeKey: mergeKey) { doc in
            DocumentEditing.updateShapes(ids: ids, in: &doc, transform)
        }
    }

    func setFill(_ fill: FillStyle, mergeKey: String? = nil) {
        guard ensureEditable() else { return }
        if let color = fill.color { addRecentColor(color) }
        updateSelectedShapes(mergeKey: mergeKey) { $0.fill = fill }
    }

    func setStrokeEnabled(_ enabled: Bool) {
        updateSelectedShapes { shape in
            if enabled {
                if shape.stroke == nil {
                    shape.stroke = StrokeStyle(color: RGBAColor(red: 0.24, green: 0.24, blue: 0.26), width: 1.5)
                }
            } else {
                shape.stroke = nil
            }
        }
    }

    func setStrokeColor(_ color: RGBAColor, mergeKey: String? = nil) {
        guard ensureEditable() else { return }
        addRecentColor(color)
        updateSelectedShapes(mergeKey: mergeKey) { shape in
            var stroke = shape.stroke ?? StrokeStyle()
            stroke.color = color
            shape.stroke = stroke
        }
    }

    func setStrokeWidth(_ width: Double, mergeKey: String? = nil) {
        updateSelectedShapes(mergeKey: mergeKey) { shape in
            var stroke = shape.stroke ?? StrokeStyle()
            stroke.width = max(0, width)
            shape.stroke = stroke
        }
    }

    func setStrokeDash(_ dash: [Double], mergeKey: String? = nil) {
        updateSelectedShapes(mergeKey: mergeKey) { shape in
            var stroke = shape.stroke ?? StrokeStyle()
            stroke.dash = dash
            shape.stroke = stroke
        }
    }

    func setShadowEnabled(_ enabled: Bool) {
        updateSelectedShapes { shape in
            shape.shadow = enabled ? ShadowStyle() : nil
        }
    }

    func setShadowBlur(_ blur: Double, mergeKey: String? = nil) {
        updateSelectedShapes(mergeKey: mergeKey) { shape in
            var shadow = shape.shadow ?? ShadowStyle()
            shadow.blur = max(0, blur)
            shape.shadow = shadow
        }
    }

    func setCornerRadius(_ radius: Double, mergeKey: String? = nil) {
        updateSelectedShapes(mergeKey: mergeKey) { $0.cornerRadius = max(0, radius) }
    }

    func setOpacity(_ opacity: Double, mergeKey: String? = nil) {
        updateSelectedShapes(mergeKey: mergeKey) { $0.opacity = min(1, max(0, opacity)) }
    }

    func setText(_ text: String, mergeKey: String? = nil) {
        updateSelectedShapes(kind: "text", mergeKey: mergeKey) { $0.text = text }
    }

    private func updateSelectedTextStyle(kind: String = "textStyle", mergeKey: String? = nil, _ transform: (inout TextStyle) -> Void) {
        guard ensureEditable() else { return }
        let ids = scopedEditableShapeIDs
        guard !ids.isEmpty else { return }
        perform(kind, mergeKey: mergeKey) { doc in
            DocumentEditing.updateShapes(ids: ids, in: &doc) { shape in
                var style = shape.textStyle
                transform(&style)
                shape.textStyle = style
            }
        }
    }

    func setFontName(_ name: String) {
        updateSelectedTextStyle(kind: "font") { $0.fontName = name }
    }

    func setFontSize(_ size: Double, mergeKey: String? = nil) {
        updateSelectedTextStyle(mergeKey: mergeKey) { $0.fontSize = min(200, max(6, size)) }
    }

    func setBold(_ on: Bool) {
        updateSelectedTextStyle { style in
            style.isBold = on
            style.fontName = Self.fontName(base: style.fontName, bold: on)
        }
    }

    func setItalic(_ on: Bool) { updateSelectedTextStyle { $0.isItalic = on } }
    func setUnderline(_ on: Bool) { updateSelectedTextStyle { $0.isUnderlined = on } }

    func setTextColor(_ color: RGBAColor, mergeKey: String? = nil) {
        guard ensureEditable() else { return }
        addRecentColor(color)
        updateSelectedTextStyle(mergeKey: mergeKey) { $0.color = color }
    }

    func setTextHorizontalAlignment(_ alignment: TextHorizontalAlignment) {
        updateSelectedTextStyle(kind: "alignment") { $0.horizontalAlignment = alignment }
    }

    func setTextVerticalAlignment(_ alignment: TextVerticalAlignment) {
        updateSelectedTextStyle(kind: "alignment") { $0.verticalAlignment = alignment }
    }

    /// 九宫格对齐：一次修改水平 + 垂直对齐，只产生一条撤销步骤。
    func setTextAlignment(horizontal: TextHorizontalAlignment, vertical: TextVerticalAlignment) {
        updateSelectedTextStyle(kind: "alignment") { style in
            style.horizontalAlignment = horizontal
            style.verticalAlignment = vertical
        }
    }

    /// Bold 切换时在 PingFang 常规/粗体字体名之间切换（其它字体保持不变，由渲染层加 trait）。
    private static func fontName(base: String, bold: Bool) -> String {
        if base.hasPrefix("PingFangSC") {
            return bold ? "PingFangSC-Semibold" : "PingFangSC-Regular"
        }
        return base
    }

    // MARK: Connector edits (J4, E2–E5, E7, E10)

    private func updateSelectedConnectors(kind: String = "connectorStyle", mergeKey: String? = nil, _ transform: (inout ConnectorObject) -> Void) {
        guard ensureEditable() else { return }
        let ids = scopedSelectedConnectorIDs
        guard !ids.isEmpty else { return }
        perform(kind, mergeKey: mergeKey) { doc in
            DocumentEditing.updateConnectors(ids: ids, in: &doc, transform)
        }
    }

    func setConnectorRouting(_ routing: ConnectorRouting) {
        updateSelectedConnectors(kind: "routing") { $0.routing = routing }
    }

    /// 切换为手工正交折线：用当前解析出的折线中间点作为初始折点，并固化当前自动选择的连接边，画面不跳变。
    func switchSelectedToManualRouting() {
        let resolved = resolvedConnectors
        updateSelectedConnectors(kind: "routing") { connector in
            if connector.routing.isAuto, let r = resolved[connector.id] {
                let inner = Array(r.points.dropFirst().dropLast())
                connector.source.side = r.sourceSide
                connector.target.side = r.targetSide
                connector.routing = .orthogonalManual(waypoints: inner)
            }
        }
    }

    func setConnectorColor(_ color: RGBAColor, mergeKey: String? = nil) {
        guard ensureEditable() else { return }
        addRecentColor(color)
        updateSelectedConnectors(mergeKey: mergeKey) { $0.style.stroke.color = color }
    }

    func setConnectorWidth(_ width: Double, mergeKey: String? = nil) {
        updateSelectedConnectors(mergeKey: mergeKey) { $0.style.stroke.width = min(20, max(0.5, width)) }
    }

    func setConnectorDash(_ dash: [Double], mergeKey: String? = nil) {
        updateSelectedConnectors(mergeKey: mergeKey) { $0.style.stroke.dash = dash }
    }

    func setConnectorCornerRadius(_ radius: Double, mergeKey: String? = nil) {
        updateSelectedConnectors(mergeKey: mergeKey) { $0.style.stroke.cornerRadius = min(40, max(0, radius)) }
    }

    func setConnectorStartArrow(_ arrow: ArrowStyle) {
        updateSelectedConnectors { $0.style.startArrow = arrow }
    }

    func setConnectorEndArrow(_ arrow: ArrowStyle) {
        updateSelectedConnectors { $0.style.endArrow = arrow }
    }

    /// 批量修改所选连接线的起点/终点边；手工折线保留原有折点，并为端点与新折点之间补上正交拐角。
    private func updateSelectedConnectorSide(_ change: (inout ConnectorObject) -> Void) {
        guard ensureEditable() else { return }
        let ids = scopedSelectedConnectorIDs
        guard !ids.isEmpty else { return }
        perform("side") { doc in
            for id in ids {
                doc.updateConnector(id: id) { change(&$0) }
            }
            let resolved = ConnectionResolver.resolve(document: doc)
            for id in ids {
                guard let connector = doc.connector(withID: id),
                      case .orthogonalManual(let waypoints) = connector.routing,
                      !waypoints.isEmpty,
                      let r = resolved[id] else { continue }
                var full: [CGPoint] = [r.startPoint]
                if let first = waypoints.first,
                   abs(first.x - r.startPoint.x) > 0.5, abs(first.y - r.startPoint.y) > 0.5 {
                    let elbow: CGPoint
                    switch r.sourceSide {
                    case .top, .bottom: elbow = CGPoint(x: r.startPoint.x, y: first.y)
                    case .left, .right: elbow = CGPoint(x: first.x, y: r.startPoint.y)
                    }
                    full.append(elbow)
                }
                full.append(contentsOf: waypoints)
                if let last = waypoints.last,
                   abs(last.x - r.endPoint.x) > 0.5, abs(last.y - r.endPoint.y) > 0.5 {
                    let elbow: CGPoint
                    switch r.targetSide {
                    case .top, .bottom: elbow = CGPoint(x: r.endPoint.x, y: last.y)
                    case .left, .right: elbow = CGPoint(x: last.x, y: r.endPoint.y)
                    }
                    full.append(elbow)
                }
                full.append(r.endPoint)
                let inner = Array(OrthogonalRouter.simplify(full).dropFirst().dropLast())
                doc.updateConnector(id: id) { $0.routing = .orthogonalManual(waypoints: inner) }
            }
        }
    }

    /// 改换起点所在的边（D20：换边后同边其它连接点会自动重排；手工折线保留折点）。
    func setConnectorSourceSide(_ side: PortSide) {
        updateSelectedConnectorSide { $0.source.side = side }
    }

    /// 改换终点所在的边（D20：换边后同边其它连接点会自动重排；手工折线保留折点）。
    func setConnectorTargetSide(_ side: PortSide) {
        updateSelectedConnectorSide { $0.target.side = side }
    }

    /// 删除指定位置的标签（其它位置的标签保留）。
    func removeConnectorLabel(at position: ConnectorLabelPosition) {
        updateSelectedConnectors(kind: "label") { $0.setLabel(nil, at: position) }
    }

    // MARK: Waypoints (E5)

    private func orthogonalize(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count > 2 else { return points }
        var out: [CGPoint] = [points[0]]
        for i in 1..<points.count {
            let prev = out[out.count - 1]
            let cur = points[i]
            if abs(prev.x - cur.x) > 0.5 && abs(prev.y - cur.y) > 0.5 {
                let elbow: CGPoint
                if out.count >= 2 {
                    let before = out[out.count - 2]
                    if abs(before.x - prev.x) < 0.5 {
                        elbow = CGPoint(x: prev.x, y: cur.y)
                    } else {
                        elbow = CGPoint(x: cur.x, y: prev.y)
                    }
                } else {
                    elbow = CGPoint(x: cur.x, y: prev.y)
                }
                out.append(elbow)
            }
            out.append(cur)
        }
        return OrthogonalRouter.simplify(out)
    }

    func addWaypoint(to connectorID: UUID, near point: CGPoint) {
        guard let connector = document.connector(withID: connectorID) else { return }
        let resolved = resolvedConnectors[connectorID]
        let start = resolved?.startPoint ?? .zero
        let end = resolved?.endPoint ?? .zero
        let current: [CGPoint]
        switch connector.routing {
        case .orthogonalManual(let waypoints):
            current = [start] + waypoints + [end]
        case .orthogonalAuto:
            current = resolved?.points ?? [start, end]
        }
        let updated = OrthogonalRouter.insertWaypoint(near: point, in: current)
        let inner = Array(updated.dropFirst().dropLast())
        guard inner != connector.routing.waypoints || connector.routing.isAuto else { return }
        perform("waypoint") { doc in
            doc.updateConnector(id: connectorID) { c in
                c.routing = .orthogonalManual(waypoints: inner)
            }
        }
    }

    func removeWaypoint(from connectorID: UUID, at index: Int) {
        guard ensureEditable(), let connector = document.connector(withID: connectorID),
              case .orthogonalManual(let waypoints) = connector.routing,
              index >= 0, index < waypoints.count else { return }
        let resolved = resolvedConnectors[connectorID]
        let start = resolved?.startPoint ?? .zero
        let end = resolved?.endPoint ?? .zero
        let current = [start] + waypoints + [end]
        let updated = OrthogonalRouter.removePoint(at: index + 1, in: current)
        let inner = Array(updated.dropFirst().dropLast())
        perform("waypoint") { doc in
            doc.updateConnector(id: connectorID) { c in
                c.routing = .orthogonalManual(waypoints: inner)
            }
        }
        selectedWaypoint = nil
    }

    /// 拖动折点（E5）。候选点可能与相邻段不再正交，这里自动补肘点保持正交折线。
    func moveWaypoint(of connectorID: UUID, at index: Int, to point: CGPoint, mergeKey: String? = nil) {
        guard let connector = document.connector(withID: connectorID),
              case .orthogonalManual(var waypoints) = connector.routing,
              index >= 0, index < waypoints.count else { return }
        let resolved = resolvedConnectors[connectorID]
        let start = resolved?.startPoint ?? .zero
        let end = resolved?.endPoint ?? .zero
        waypoints[index] = point
        let full = orthogonalize([start] + waypoints + [end])
        let inner = Array(full.dropFirst().dropLast())
        perform("waypoint", mergeKey: mergeKey ?? "waypoint-\(connectorID.uuidString)-\(index)") { doc in
            doc.updateConnector(id: connectorID) { c in
                c.routing = .orthogonalManual(waypoints: inner)
            }
        }
    }

    // MARK: D19 style presets / eyedropper

    func applyShapePreset(_ preset: ShapeStylePreset) {
        guard ensureEditable() else { return }
        updateSelectedShapes(kind: "preset") { shape in
            shape.fill = preset.fill
            shape.stroke = preset.stroke
            shape.textStyle.color = preset.textColor
        }
        if let color = preset.fill.color { addRecentColor(color) }
    }

    func beginEyedropper() {
        guard ensureEditable() else { return }
        eyedropperActive = true
        statusMessage = "吸管：点选一个形状取样式"
    }

    /// 吸管模式下点击/选中形状时由画布调用。
    @discardableResult
    func eyedropperPick(shapeID: UUID) -> Bool {
        guard ensureEditable(), eyedropperActive else { return false }
        eyedropperActive = false
        guard let source = document.shape(withID: shapeID) else { return true }
        let snap = StyleSnapshot(
            fill: source.fill,
            stroke: source.stroke,
            shadow: source.shadow,
            cornerRadius: source.cornerRadius,
            opacity: source.opacity,
            textStyle: source.textStyle
        )
        let targets = scopedEditableShapeIDs.filter { $0 != shapeID }
        guard !targets.isEmpty else {
            selection = [shapeID]
            statusMessage = "请先选中要套用样式的形状，再用吸管点选来源形状"
            return true
        }
        let ids = Set(targets)
        perform("eyedropper") { doc in
            DocumentEditing.updateShapes(ids: ids, in: &doc) { shape in
                shape.fill = snap.fill
                shape.stroke = snap.stroke
                shape.shadow = snap.shadow
                shape.cornerRadius = snap.cornerRadius
                shape.opacity = snap.opacity
                shape.textStyle = snap.textStyle
            }
        }
        statusMessage = "已套用样式"
        return true
    }

    func addRecentColor(_ color: RGBAColor) {
        guard color.alpha > 0.01 else { return }
        recentColors.removeAll { $0 == color }
        recentColors.insert(color, at: 0)
        if recentColors.count > 8 { recentColors.removeLast(recentColors.count - 8) }
    }

    // MARK: Search (K4)

    func runSearch() {
        searchHasRun = true
        searchHits = DocumentSearch.search(searchQuery, in: document, resolved: resolvedConnectors)
    }

    @discardableResult
    func selectSearchHit(_ hit: SearchHit) -> Bool {
        guard document.graphic(withID: hit.objectID) != nil else { return false }
        selection = [hit.objectID]
        selectedWaypoint = nil
        groupStack = []
        centerOn(rect: hit.anchorRect.expanded(by: 120))
        return true
    }

    func updateSearchQuery(_ query: String) {
        searchQuery = query
        searchHits = []
        searchHasRun = false
    }

    func clearSearch() {
        if !searchQuery.isEmpty {
            searchQuery = ""
        }
        searchHits = []
        searchHasRun = false
    }

    /// 请求把键盘焦点还给画布（搜索框收起后恢复方向键 / 按住式快捷键响应）。
    func requestCanvasFocus() {
        canvasFocusRequestToken &+= 1
    }

}
