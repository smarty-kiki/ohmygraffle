import SwiftUI
import AppKit
import OhMyGraffleCore

// MARK: - SwiftUI wrapper

/// 通过一个小型 SwiftUI View 观察会影响画布绘制的模型属性（缩放/平移/选区/文档修订/焦点请求），
/// 让工具栏缩放、小地图拖动、搜索跳转等非画布自身事件也能触发 NSViewRepresentable 更新重绘。
struct CanvasContainer: View {
    let model: EditorModel
    let shortcutRevision: Int
    let editingActive: Bool

    var body: some View {
        CanvasRepresentable(
            model: model,
            shortcutRevision: shortcutRevision,
            editingActive: editingActive,
            zoom: model.zoom,
            pan: model.pan,
            selection: model.selection,
            documentRevision: model.documentRevision,
            selectedWaypoint: model.selectedWaypoint,
            canvasFocusRequestToken: model.canvasFocusRequestToken
        )
    }
}

private struct CanvasRepresentable: NSViewRepresentable {
    let model: EditorModel
    let shortcutRevision: Int
    let editingActive: Bool
    let zoom: CGFloat
    let pan: CGPoint
    let selection: Set<UUID>
    let documentRevision: Int
    let selectedWaypoint: WaypointRef?
    let canvasFocusRequestToken: Int

    func makeNSView(context: Context) -> CanvasNSView {
        let view = CanvasNSView()
        view.model = model
        view.shortcutRevision = shortcutRevision
        view.updateEditingState(editing: editingActive)
        view.applyFocusRequest(canvasFocusRequestToken)
        return view
    }

    func updateNSView(_ nsView: CanvasNSView, context: Context) {
        nsView.model = model
        nsView.updateEditingState(editing: editingActive)
        nsView.applyShortcutRevision(shortcutRevision)
        nsView.applyFocusRequest(canvasFocusRequestToken)
        nsView.needsDisplay = true
    }
}

// MARK: - Canvas view (AppKit)

final class CanvasNSView: NSView {

    weak var model: EditorModel? {
        didSet { needsDisplay = true }
    }

    // MARK: Resize handles

    private enum HandleKind: CaseIterable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

        var unit: CGPoint {
            switch self {
            case .topLeft: return CGPoint(x: 0, y: 0)
            case .top: return CGPoint(x: 0.5, y: 0)
            case .topRight: return CGPoint(x: 1, y: 0)
            case .right: return CGPoint(x: 1, y: 0.5)
            case .bottomRight: return CGPoint(x: 1, y: 1)
            case .bottom: return CGPoint(x: 0.5, y: 1)
            case .bottomLeft: return CGPoint(x: 0, y: 1)
            case .left: return CGPoint(x: 0, y: 0.5)
            }
        }
    }

    private enum HitResult {
        case handle(HandleKind)
        case waypoint(WaypointRef)
        case shape(UUID)
        case connector(UUID)
        case connectorLabel(UUID, ConnectorLabelPosition)
        case none
    }

    private enum DragMode {
        case none
        case panCanvas(lastViewPoint: CGPoint)
        case marquee(startView: CGPoint, currentView: CGPoint)
        case moveSelection(ids: Set<UUID>, startCanvas: CGPoint, bbox: CGRect, lastDelta: CGSize, mergeKey: String)
        case resizeHandle(handle: HandleKind, shapeID: UUID?, scaleIDs: Set<UUID>, originalBounds: CGRect, currentBounds: CGRect, startCanvas: CGPoint)
        case moveWaypoint(WaypointRef)
        case drawText(startCanvas: CGPoint, currentCanvas: CGPoint)
        case drawConnector(sourceID: UUID, startCanvas: CGPoint, currentCanvas: CGPoint, targetID: UUID?, targetSide: PortSide?)
    }

    private enum ContextAction {
        case editText(UUID)
        case editLabel(UUID, ConnectorLabelPosition)
        case deleteLabel(UUID, ConnectorLabelPosition)
        case copy, cut, delete
        case group, ungroup
        case paste, selectAll, zoomToFit
    }

    private let readout = CoordinateReadoutView(frame: .zero)
    private var drag: DragMode = .none
    /// 按住式（spring-loaded）模式快捷键：按住临时切换模式，松开回到默认的选择模式。
    private var momentaryTool: ShortcutCommand?
    /// 触发按住式工具的物理按键码（兼容带修饰键的快捷键，松开该键即复位）。
    private var momentaryKeyCode: UInt16?
    /// 按住 D（D 模式）：点击画布在该位置创建形状并连线，松开回到选择模式。
    private var duplicateKeyHeld = false
    private var duplicateKeyCode: UInt16?
    private var duplicatedOnMouseDown = false
    /// Shift 点击加选已在 mouseDown 处理：mouseUp 时不再重复切换。
    private var selectionToggledOnMouseDown = false
    private var doubleClickHandled = false
    /// mouseDown 时该连接线是否是唯一选中元素（用于区分「单选后点击线段加标签」与「首次点击选中」）。
    private var connectorWasSoleSelectionOnMouseDown = false
    /// 最后一次鼠标点击的画布坐标（粘贴图片/文字时的落点）。
    private var lastClickCanvasPoint: CGPoint?
    private var addToSelection = false
    private var mouseDownPoint: CGPoint?
    private var didDrag = false
    private var trackingArea: NSTrackingArea?
    var shortcutRevision: Int = 0
    private var lastShortcutRevision: Int = 0
    private var wasEditing = false
    private var lastFocusRequestToken: Int = 0

    // MARK: Init / view lifecycle

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.cgColor
        clipsToBounds = true
        layer?.masksToBounds = true
        addSubview(readout)
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            window?.makeFirstResponder(self)
        }
        updateTrackingAreas()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func layout() {
        super.layout()
        readout.frame = CGRect(x: 24, y: bounds.height - 30, width: 170, height: 22)
        if let model, bounds.size.width > 0, bounds.size.height > 0, model.viewSize != bounds.size {
            model.updateViewSize(bounds.size)
        }
    }

    func updateEditingState(editing: Bool) {
        if editing && !wasEditing {
            wasEditing = true
            resetMomentaryState()
            if window?.firstResponder === self {
                window?.makeFirstResponder(nil)
            }
        } else if !editing && wasEditing {
            wasEditing = false
            if window != nil {
                window?.makeFirstResponder(self)
            }
        }
    }

    func applyShortcutRevision(_ revision: Int) {
        guard revision != lastShortcutRevision else { return }
        lastShortcutRevision = revision
        needsDisplay = true
    }

    /// 外部（如搜索框收起）请求把第一响应者还给画布。
    func applyFocusRequest(_ token: Int) {
        guard token != lastFocusRequestToken else { return }
        lastFocusRequestToken = token
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            // 若此时用户已经重新聚焦到某个文本输入框，不要把它抢回画布。
            if let responder = window.firstResponder, responder !== self, responder is NSText { return }
            if window.firstResponder !== self {
                window.makeFirstResponder(self)
            }
        }
    }

    override func resignFirstResponder() -> Bool {
        resetMomentaryState()
        return super.resignFirstResponder()
    }

    private func isToolCommand(_ command: ShortcutCommand) -> Bool {
        switch command {
        case .toolSelect, .toolConnector, .toolText, .toolHand: return true
        default: return false
        }
    }

    private func toolMode(for command: ShortcutCommand) -> ToolMode {
        switch command {
        case .toolSelect: return .select
        case .duplicate: return .shape
        case .toolConnector: return .connector
        case .toolText: return .text
        case .toolHand: return .hand
        default: return .select
        }
    }

    /// 松开 / 失焦 / 开始编辑时，还原按住式快捷键的临时状态。
    private func resetMomentaryState() {
        if momentaryTool != nil {
            momentaryTool = nil
            momentaryKeyCode = nil
            model?.tool = .select
        }
        if duplicateKeyHeld {
            duplicateKeyHeld = false
            duplicateKeyCode = nil
            model?.tool = .select
        }
        duplicatedOnMouseDown = false
    }

    // MARK: Coordinate conversion

    private func toView(_ p: CGPoint) -> CGPoint {
        guard let model else { return p }
        return CGPoint(x: (p.x - model.pan.x) * model.zoom, y: (p.y - model.pan.y) * model.zoom)
    }

    private func toCanvas(_ p: CGPoint) -> CGPoint {
        guard let model else { return p }
        return CGPoint(x: p.x / model.zoom + model.pan.x, y: p.y / model.zoom + model.pan.y)
    }

    private func viewRect(_ r: CGRect) -> CGRect {
        let origin = toView(r.origin)
        let zoom = model?.zoom ?? 1
        return CGRect(x: origin.x, y: origin.y, width: r.width * zoom, height: r.height * zoom)
    }

    private func updateReadout(_ canvasPoint: CGPoint) {
        readout.text = String(format: "x: %.0f   y: %.0f", canvasPoint.x, canvasPoint.y)
    }

    private func fillRoundedRect(_ ctx: CGContext, _ rect: CGRect, radius: CGFloat, fill: NSColor?, stroke: NSColor?, lineWidth: CGFloat = 1) {
        let path = CGPath(roundedRect: rect, cornerWidth: min(radius, rect.width / 2), cornerHeight: min(radius, rect.height / 2), transform: nil)
        if let fill {
            ctx.setFillColor(fill.cgColor)
            ctx.addPath(path)
            ctx.fillPath()
        }
        if let stroke {
            ctx.setStrokeColor(stroke.cgColor)
            ctx.setLineWidth(lineWidth)
            ctx.addPath(path)
            ctx.strokePath()
        }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let model else { return }
        let zoom = model.zoom
        let pan = model.pan

        // 1. Canvas background (B8 default style)
        ctx.setFillColor(model.document.canvas.backgroundColor.cgColor)
        ctx.fill(bounds)

        // 2. Grid (B4 default style)
        if model.document.canvas.grid.isVisible {
            drawGrid(ctx, model: model)
        }

        // 3. Document content (shared renderer)
        let resolved = model.resolvedConnectors
        ctx.saveGState()
        ctx.translateBy(x: -pan.x * zoom, y: -pan.y * zoom)
        ctx.scaleBy(x: zoom, y: zoom)
        DocumentRenderer.draw(document: model.document, in: ctx, resolved: resolved)
        ctx.restoreGState()

        // 4. Overlays (view coordinates)
        drawSelectionOverlay(ctx, model: model, resolved: resolved)
        drawDragPreview(ctx, model: model)
        drawSnapGuides(ctx, model: model)
        drawRulers(ctx, model: model)
    }

    private func drawGrid(_ ctx: CGContext, model: EditorModel) {
        let grid = model.document.canvas.grid
        let zoom = model.zoom
        let spacing = CGFloat(grid.spacing)
        guard spacing > 0, spacing * zoom >= 6 else { return }
        let pan = model.pan
        let step = spacing * zoom

        ctx.saveGState()
        ctx.setStrokeColor(grid.color.withAlpha(0.9).cgColor)
        ctx.setLineWidth(max(0.5, CGFloat(grid.lineWidth)))
        ctx.setLineDash(phase: 0, lengths: [])

        var x = -pan.x * zoom
        x = x.truncatingRemainder(dividingBy: step)
        if x < 0 { x += step }
        while x < bounds.width {
            ctx.move(to: CGPoint(x: x, y: 0))
            ctx.addLine(to: CGPoint(x: x, y: bounds.height))
            x += step
        }
        var y = -pan.y * zoom
        y = y.truncatingRemainder(dividingBy: step)
        if y < 0 { y += step }
        while y < bounds.height {
            ctx.move(to: CGPoint(x: 0, y: y))
            ctx.addLine(to: CGPoint(x: bounds.width, y: y))
            y += step
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func selectionHandleBounds(resolved: [UUID: ResolvedConnector]) -> CGRect? {
        guard let model else { return nil }
        let ids = DocumentEditing.topLevelSelection(model.selection, in: model.document)
        let nonConnectors = ids.filter { model.document.connector(withID: $0) == nil }
        guard !nonConnectors.isEmpty else { return nil }
        if nonConnectors.count == 1, let id = nonConnectors.first {
            if let shape = model.document.shape(withID: id) { return shape.frame }
            return DocumentEditing.frame(of: id, in: model.document, resolved: resolved)
        }
        return DocumentEditing.boundingBox(of: Set(nonConnectors), in: model.document, resolved: resolved)
    }

    private func drawSelectionOverlay(_ ctx: CGContext, model: EditorModel, resolved: [UUID: ResolvedConnector]) {
        let zoom = model.zoom
        let blue = NSColor.systemBlue

        for id in model.selection {
            if let connector = model.document.connector(withID: id), let r = resolved[id], r.points.count > 1 {
                // Connector highlight
                let path = CGMutablePath()
                let pts = r.points.map { toView($0) }
                path.move(to: pts[0])
                for p in pts.dropFirst() { path.addLine(to: p) }
                ctx.saveGState()
                ctx.setStrokeColor(blue.withAlphaComponent(0.45).cgColor)
                ctx.setLineWidth(max(6, 10 * zoom))
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.addPath(path)
                ctx.strokePath()
                ctx.restoreGState()

                // Waypoint handles (E5) for manual routing
                if !model.isReadOnly, case .orthogonalManual(let waypoints) = connector.routing {
                    for (i, p) in waypoints.enumerated() {
                        let vp = toView(p)
                        let isSelected = model.selectedWaypoint == WaypointRef(connectorID: id, index: i + 1)
                        let handle = CGRect(x: vp.x - 6, y: vp.y - 6, width: 12, height: 12)
                        ctx.setFillColor((isSelected ? blue : NSColor.white).cgColor)
                        ctx.fill(handle)
                        ctx.setStrokeColor(blue.cgColor)
                        ctx.setLineWidth(1.5)
                        ctx.stroke(handle)
                    }
                }
            } else if let shape = model.document.shape(withID: id) {
                let vr = viewRect(shape.frame)
                ctx.setStrokeColor(blue.cgColor)
                ctx.setLineWidth(1.5)
                ctx.setLineDash(phase: 0, lengths: [])
                ctx.stroke(vr)
            } else if model.document.group(withID: id) != nil {
                if let f = DocumentEditing.frame(of: id, in: model.document, resolved: resolved) {
                    let vr = viewRect(f)
                    ctx.saveGState()
                    ctx.setStrokeColor(blue.cgColor)
                    ctx.setLineWidth(1.5)
                    ctx.setLineDash(phase: 0, lengths: [5, 4])
                    ctx.stroke(vr)
                    ctx.restoreGState()
                }
            }
        }

        // Resize handles (G2 / F3)
        if !model.isReadOnly, let bounds = selectionHandleBounds(resolved: resolved), bounds.width > 0, bounds.height > 0 {
            let vr = viewRect(bounds)
            if model.selection.count > 1 || !model.selectedGroups.isEmpty {
                ctx.saveGState()
                ctx.setStrokeColor(blue.withAlphaComponent(0.7).cgColor)
                ctx.setLineWidth(1)
                ctx.setLineDash(phase: 0, lengths: [4, 3])
                ctx.stroke(vr)
                ctx.restoreGState()
            }
            for kind in HandleKind.allCases {
                let p = CGPoint(x: vr.minX + vr.width * kind.unit.x, y: vr.minY + vr.height * kind.unit.y)
                let size: CGFloat = 10
                let r = CGRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size)
                fillRoundedRect(ctx, r, radius: 2, fill: .white, stroke: blue, lineWidth: 1.5)
            }
        }
    }

    private func drawDragPreview(_ ctx: CGContext, model: EditorModel) {
        switch drag {
        case .marquee(let start, let current):
            let r = CGRect(x: min(start.x, current.x), y: min(start.y, current.y), width: abs(current.x - start.x), height: abs(current.y - start.y))
            ctx.setFillColor(NSColor.systemBlue.withAlphaComponent(0.08).cgColor)
            ctx.fill(r)
            ctx.setStrokeColor(NSColor.systemBlue.cgColor)
            ctx.setLineWidth(1)
            ctx.stroke(r)

        case .drawText(let startCanvas, let currentCanvas):
            let a = toView(startCanvas)
            let b = toView(currentCanvas)
            let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: max(2, abs(b.x - a.x)), height: max(2, abs(b.y - a.y)))
            ctx.saveGState()
            ctx.setFillColor(NSColor.systemBlue.withAlphaComponent(0.1).cgColor)
            ctx.fill(r)
            ctx.setStrokeColor(NSColor.systemBlue.cgColor)
            ctx.setLineWidth(1.5)
            ctx.setLineDash(phase: 0, lengths: [5, 4])
            ctx.stroke(r)
            ctx.restoreGState()

        case .drawConnector(let sourceID, _, let currentCanvas, let targetID, let targetSide):
            if let source = model.document.shape(withID: sourceID) {
                let vr = viewRect(source.frame)
                ctx.setStrokeColor(NSColor.systemBlue.cgColor)
                ctx.setLineWidth(2)
                ctx.stroke(vr)
                let from = toView(source.frame.center)
                let to = toView(currentCanvas)
                ctx.saveGState()
                ctx.setStrokeColor(NSColor.systemBlue.withAlphaComponent(0.8).cgColor)
                ctx.setLineWidth(1.5)
                ctx.setLineDash(phase: 0, lengths: [6, 4])
                ctx.move(to: from)
                ctx.addLine(to: to)
                ctx.strokePath()
                ctx.restoreGState()
            }
            // Highlight potential target (E8)
            if let targetID, let target = model.document.shape(withID: targetID) {
                let vr = viewRect(target.frame)
                ctx.setStrokeColor(NSColor.systemGreen.cgColor)
                ctx.setLineWidth(2.5)
                ctx.stroke(vr)
                for side in PortSide.allCases {
                    let anchor = ConnectionPointCalculator.anchors(in: target.frame, side: side, count: 1)[0]
                    let vp = toView(anchor)
                    let dot = CGRect(x: vp.x - 4, y: vp.y - 4, width: 8, height: 8)
                    ctx.setFillColor((side == targetSide ? NSColor.systemGreen : NSColor.white).cgColor)
                    ctx.fillEllipse(in: dot)
                    ctx.setStrokeColor(NSColor.systemGreen.cgColor)
                    ctx.setLineWidth(1.5)
                    ctx.strokeEllipse(in: dot)
                }
            }

        default:
            break
        }
    }

    private func drawSnapGuides(_ ctx: CGContext, model: EditorModel) {
        guard !model.snapGuides.isEmpty else { return }
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.systemPink.cgColor)
        ctx.setLineWidth(1)
        for guide in model.snapGuides {
            ctx.move(to: toView(guide.from))
            ctx.addLine(to: toView(guide.to))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawRulers(_ ctx: CGContext, model: EditorModel) {
        let thickness: CGFloat = 20
        let zoom = model.zoom
        let pan = model.pan

        ctx.setFillColor(NSColor.windowBackgroundColor.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: bounds.width, height: thickness))
        ctx.fill(CGRect(x: 0, y: 0, width: thickness, height: bounds.height))

        let candidates: [CGFloat] = [5, 10, 20, 50, 100, 200, 500, 1000, 2000, 5000]
        var step: CGFloat = 10000
        for c in candidates where c * zoom >= 44 {
            step = c
            break
        }

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        ctx.setStrokeColor(NSColor.separatorColor.cgColor)
        ctx.setLineWidth(1)

        var x = floor(pan.x / step) * step
        let maxX = pan.x + bounds.width / zoom
        while x <= maxX {
            let vx = (x - pan.x) * zoom
            if vx > thickness + 4 {
                ctx.move(to: CGPoint(x: vx, y: thickness - 6))
                ctx.addLine(to: CGPoint(x: vx, y: thickness))
                ctx.strokePath()
                ("\(Int(x))" as NSString).draw(at: CGPoint(x: vx + 2, y: 2), withAttributes: attrs)
            }
            x += step
        }

        var y = floor(pan.y / step) * step
        let maxY = pan.y + bounds.height / zoom
        while y <= maxY {
            let vy = (y - pan.y) * zoom
            if vy > thickness + 4 {
                ctx.move(to: CGPoint(x: thickness - 6, y: vy))
                ctx.addLine(to: CGPoint(x: thickness, y: vy))
                ctx.strokePath()
                ("\(Int(y))" as NSString).draw(at: CGPoint(x: 1, y: vy + 1), withAttributes: attrs)
            }
            y += step
        }

        ctx.setStrokeColor(NSColor.separatorColor.cgColor)
        ctx.move(to: CGPoint(x: 0, y: thickness))
        ctx.addLine(to: CGPoint(x: bounds.width, y: thickness))
        ctx.move(to: CGPoint(x: thickness, y: 0))
        ctx.addLine(to: CGPoint(x: thickness, y: bounds.height))
        ctx.strokePath()
    }

    // MARK: Hit testing

    private func hit(at viewPoint: CGPoint) -> HitResult {
        guard let model else { return .none }

        // 1. Resize handles (view space)
        if !model.isReadOnly, let bounds = selectionHandleBounds(resolved: model.resolvedConnectors), bounds.width > 0, bounds.height > 0 {
            let vr = viewRect(bounds)
            for kind in HandleKind.allCases {
                let p = CGPoint(x: vr.minX + vr.width * kind.unit.x, y: vr.minY + vr.height * kind.unit.y)
                if p.distance(to: viewPoint) <= 12 {
                    return .handle(kind)
                }
            }
        }

        // 2. Waypoint handles of selected manual connectors
        let resolved = model.resolvedConnectors
        if !model.isReadOnly {
            for id in model.selection {
                guard let connector = model.document.connector(withID: id),
                      case .orthogonalManual(let waypoints) = connector.routing else { continue }
                for (i, p) in waypoints.enumerated() {
                    if toView(p).distance(to: viewPoint) <= 12 {
                        return .waypoint(WaypointRef(connectorID: id, index: i + 1))
                    }
                }
            }
        }

        // 3. Shapes & connectors, topmost first
        let canvasPoint = toCanvas(viewPoint)
        let candidates: [Graphic]
        if let containerID = model.groupStack.last, let group = model.document.group(withID: containerID) {
            candidates = group.children
        } else {
            var all: [Graphic] = []
            for layer in model.document.allLeafLayers() { all.append(contentsOf: layer.objects) }
            candidates = all
        }
        for graphic in candidates.reversed() {
            switch graphic {
            case .shape(let shape):
                if shape.frame.expanded(by: 2 / model.zoom).contains(canvasPoint) {
                    return .shape(shape.id)
                }
            case .group(let group):
                if model.groupStack.contains(group.id) {
                    if let inner = hitInGroup(group, at: canvasPoint, model: model, resolved: resolved) {
                        return inner
                    }
                } else if let frame = DocumentEditing.frame(of: group.id, in: model.document, resolved: resolved),
                          frame.expanded(by: 2 / model.zoom).contains(canvasPoint) {
                    return .shape(group.id)
                }
            case .connector(let connector):
                guard let r = resolved[connector.id] else { continue }
                // 标签优先：点击已有标签进入编辑（先于线段命中）。
                for label in connector.labels where !label.text.isEmpty {
                    let anchor = ConnectionResolver.labelAnchor(for: r, position: label.position)
                    let lb = DocumentRenderer.labelBounds(for: label, anchor: anchor).expanded(by: 4 / model.zoom)
                    if lb.contains(canvasPoint) {
                        return .connectorLabel(connector.id, label.position)
                    }
                }
                let tolerance = max(8, 10 / model.zoom)
                if PolylineMath.distance(from: canvasPoint, toPolyline: r.points) <= tolerance {
                    return .connector(connector.id)
                }
            }
        }
        return .none
    }

    private func hitInGroup(_ group: GroupObject, at canvasPoint: CGPoint, model: EditorModel, resolved: [UUID: ResolvedConnector]) -> HitResult? {
        for graphic in group.children.reversed() {
            switch graphic {
            case .shape(let shape):
                if shape.frame.expanded(by: 2 / model.zoom).contains(canvasPoint) { return .shape(shape.id) }
            case .group(let sub):
                if model.groupStack.contains(sub.id) {
                    if let inner = hitInGroup(sub, at: canvasPoint, model: model, resolved: resolved) { return inner }
                } else if let frame = DocumentEditing.frame(of: sub.id, in: model.document, resolved: resolved),
                          frame.expanded(by: 2 / model.zoom).contains(canvasPoint) {
                    return .shape(sub.id)
                }
            case .connector(let connector):
                guard let r = resolved[connector.id] else { continue }
                for label in connector.labels where !label.text.isEmpty {
                    let anchor = ConnectionResolver.labelAnchor(for: r, position: label.position)
                    let lb = DocumentRenderer.labelBounds(for: label, anchor: anchor).expanded(by: 4 / model.zoom)
                    if lb.contains(canvasPoint) { return .connectorLabel(connector.id, label.position) }
                }
                let tolerance = max(8, 10 / model.zoom)
                if PolylineMath.distance(from: canvasPoint, toPolyline: r.points) <= tolerance { return .connector(connector.id) }
            }
        }
        return nil
    }

    /// Only shapes (for connector drag targets).
    private func shapeHit(at viewPoint: CGPoint) -> UUID? {
        guard let model else { return nil }
        let p = toCanvas(viewPoint)
        var candidates: [Graphic]
        if let containerID = model.groupStack.last, let group = model.document.group(withID: containerID) {
            candidates = group.children
        } else {
            var all: [Graphic] = []
            for layer in model.document.allLeafLayers() { all.append(contentsOf: layer.objects) }
            candidates = all
        }
        for graphic in candidates.reversed() {
            switch graphic {
            case .shape(let shape):
                if shape.frame.contains(p) { return shape.id }
            case .group(let group):
                if model.groupStack.contains(group.id) {
                    for child in group.children.reversed() {
                        if case .shape(let shape) = child, shape.frame.contains(p) { return shape.id }
                    }
                    if let f = DocumentEditing.frame(of: group.id, in: model.document), f.contains(p) { return group.id }
                } else if let f = DocumentEditing.frame(of: group.id, in: model.document), f.contains(p) {
                    return group.id
                }
            case .connector:
                break
            }
        }
        return nil
    }

    private func sideNear(point: CGPoint, in frame: CGRect) -> PortSide {
        let dTop = abs(point.y - frame.minY)
        let dBottom = abs(point.y - frame.maxY)
        let dLeft = abs(point.x - frame.minX)
        let dRight = abs(point.x - frame.maxX)
        let minimum = min(dTop, dBottom, dLeft, dRight)
        if minimum == dTop { return .top }
        if minimum == dBottom { return .bottom }
        if minimum == dLeft { return .left }
        return .right
    }

    // MARK: Taps

    private func handleTap(at vp: CGPoint) {
        guard let model else { return }
        let cp = toCanvas(vp)

        if model.isReadOnly {
            if model.tool == .select {
                switch hit(at: vp) {
                case .shape(let id), .connector(let id), .connectorLabel(let id, _):
                    model.select(id, toggle: addToSelection)
                case .none:
                    if !addToSelection { model.clearSelection() }
                default:
                    break
                }
            }
            needsDisplay = true
            return
        }

        if model.eyedropperActive {
            if let id = shapeHit(at: vp) {
                if model.eyedropperPick(shapeID: id) { needsDisplay = true; return }
            } else {
                model.eyedropperActive = false
            }
        }

        if model.textEditTarget != nil {
            model.commitTextEditing()
        }

        switch model.tool {
        case .text:
            let rect = CGRect(x: cp.x - 60, y: cp.y - 18, width: 120, height: 36)
            if let id = model.addShape(kind: .textBlock, frame: rect) {
                model.beginTextEditing(shapeID: id)
            }
            needsDisplay = true
            return
        case .shape, .connector, .hand:
            // D 形状模式在 mouseDown 中直接处理创建；这里不处理拖拽绘制形状。
            break
        case .select:
            break
        }

        if model.tool == .select {
            switch hit(at: vp) {
            case .shape(let id):
                model.select(id, toggle: addToSelection)
            case .connector(let id):
                // 连接线已经单选时：点击线段的起点 / 正中 / 终点三段之一 → 在对应位置添加或编辑标签。
                if connectorWasSoleSelectionOnMouseDown, !addToSelection,
                   let resolved = model.resolvedConnectors[id] {
                    let position = ConnectionResolver.labelPosition(for: cp, on: resolved)
                    model.select(id)
                    model.beginLabelEditing(connectorID: id, position: position)
                } else {
                    model.select(id, toggle: addToSelection)
                }
            case .connectorLabel(let id, let position):
                // 点击已有标签 → 直接进入该位置标签的文字编辑。
                model.select(id)
                model.beginLabelEditing(connectorID: id, position: position)
            case .none:
                if !addToSelection { model.clearSelection() }
            default:
                break
            }
        }
        needsDisplay = true
    }

    private func handleDoubleTap(at vp: CGPoint) {
        guard let model else { return }
        let cp = toCanvas(vp)
        if model.isReadOnly {
            switch hit(at: vp) {
            case .shape(let id):
                if model.document.group(withID: id) != nil { model.enterGroup(id) }
            case .none:
                model.zoomBy(1.5, anchorViewPoint: vp)
            default:
                break
            }
            needsDisplay = true
            return
        }
        switch hit(at: vp) {
        case .shape(let id):
            if model.document.group(withID: id) != nil {
                model.enterGroup(id)
            } else if model.document.shape(withID: id) != nil {
                model.beginTextEditing(shapeID: id)
            }
        case .connectorLabel(let id, let position):
            model.beginLabelEditing(connectorID: id, position: position)
        case .connector(let id):
            if let connector = model.document.connector(withID: id), case .orthogonalManual = connector.routing {
                // E5 加折点：手工正交折线双击添加折点
                model.select(id)
                model.addWaypoint(to: id, near: cp)
            } else {
                // E7 自动优化正交折线：双击按点击所在的三段位置添加 / 编辑文字标签
                let position: ConnectorLabelPosition
                if let resolved = model.resolvedConnectors[id] {
                    position = ConnectionResolver.labelPosition(for: cp, on: resolved)
                } else {
                    position = .middle
                }
                model.beginLabelEditing(connectorID: id, position: position)
            }
        case .none:
            model.zoomBy(1.5, anchorViewPoint: vp)
        default:
            break
        }
        needsDisplay = true
    }

    // MARK: Mouse events

    override func mouseDown(with event: NSEvent) {
        guard let model else { return }
        window?.makeFirstResponder(self)
        let vp = convert(event.locationInWindow, from: nil)
        lastClickCanvasPoint = toCanvas(vp)
        if event.clickCount == 2 {
            drag = .none
            model.snapGuides = []
            doubleClickHandled = true
            handleDoubleTap(at: vp)
            return
        }
        doubleClickHandled = false
        if model.textEditTarget != nil {
            model.commitTextEditing()
        }
        mouseDownPoint = vp
        didDrag = false
        duplicatedOnMouseDown = false
        selectionToggledOnMouseDown = false
        addToSelection = event.modifierFlags.contains(.shift)
        connectorWasSoleSelectionOnMouseDown = false
        if case .connector(let hitConnectorID) = hit(at: vp) {
            connectorWasSoleSelectionOnMouseDown = (model.selection == [hitConnectorID])
        }
        updateReadout(toCanvas(vp))
        if duplicateKeyHeld && model.isEditable {
            // 按住 D + 点击：在该位置创建形状（复制选中形状样式，并用连接线连到选中的形状）
            _ = model.duplicateClickCreate(at: toCanvas(vp))
            duplicatedOnMouseDown = true
            drag = .none
            needsDisplay = true
            return
        }
        beginDrag(at: vp)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let model else { return }
        let vp = convert(event.locationInWindow, from: nil)
        if let down = mouseDownPoint, !didDrag, hypot(vp.x - down.x, vp.y - down.y) > 3 {
            didDrag = true
        }
        updateReadout(toCanvas(vp))
        if didDrag {
            updateDrag(at: vp, canvasPoint: toCanvas(vp))
        }
        _ = model
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let model else { return }
        let vp = convert(event.locationInWindow, from: nil)
        let cp = toCanvas(vp)
        if doubleClickHandled {
            // 双击的抬起不再当成普通点击（否则会立刻 commit 掉刚进入的文字编辑，造成闪一下）
            doubleClickHandled = false
            drag = .none
            model.snapGuides = []
        } else if didDrag {
            endDrag(at: vp, canvasPoint: cp, cancelled: false)
        } else if duplicatedOnMouseDown {
            // 按住 D 点击已触发复制：保持新副本选中，不再把选中切回原对象
            drag = .none
            model.snapGuides = []
        } else if selectionToggledOnMouseDown {
            // Shift 点击加选已在 mouseDown 处理，抬起时不再重复切换（否则会加选又取消）
            drag = .none
            model.snapGuides = []
        } else {
            drag = .none
            model.snapGuides = []
            handleTap(at: vp)
        }
        mouseDownPoint = nil
        didDrag = false
        duplicatedOnMouseDown = false
        selectionToggledOnMouseDown = false
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        // 只更新左下角坐标读数（独立小视图），不触发整张画布重绘
        let vp = convert(event.locationInWindow, from: nil)
        updateReadout(toCanvas(vp))
    }

    override func mouseExited(with event: NSEvent) {
        readout.text = nil
    }

    override func scrollWheel(with event: NSEvent) {
        guard let model else {
            super.scrollWheel(with: event)
            return
        }
        if event.modifierFlags.contains(.command) {
            let factor = 1 + event.scrollingDeltaY * 0.01
            if factor > 0.1, factor.isFinite {
                model.zoomBy(factor, anchorViewPoint: convert(event.locationInWindow, from: nil))
            }
        } else {
            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            model.pan = CGPoint(x: model.pan.x - dx / model.zoom, y: model.pan.y - dy / model.zoom)
        }
        needsDisplay = true
    }

    override func magnify(with event: NSEvent) {
        guard let model else { return }
        let anchor = convert(event.locationInWindow, from: nil)
        let factor = 1 + event.magnification
        if factor > 0.1 {
            model.zoomBy(factor, anchorViewPoint: anchor)
        }
        needsDisplay = true
    }

    // MARK: Drag state machine

    private func beginDrag(at vp: CGPoint) {
        guard let model else { return }
        let cp = toCanvas(vp)
        if model.isReadOnly {
            switch model.tool {
            case .hand:
                drag = .panCanvas(lastViewPoint: vp)
            case .select:
                switch hit(at: vp) {
                case .shape(let id), .connector(let id), .connectorLabel(let id, _):
                    model.select(id, toggle: addToSelection)
                    selectionToggledOnMouseDown = true
                    drag = .none
                case .none:
                    drag = .marquee(startView: vp, currentView: vp)
                default:
                    drag = .none
                }
            default:
                drag = .none
            }
            return
        }
        switch model.tool {
        case .hand:
            drag = .panCanvas(lastViewPoint: vp)
            return
        case .select:
            switch hit(at: vp) {
            case .handle(let handle):
                startResize(handle: handle, at: cp)
            case .waypoint(let ref):
                model.selectedWaypoint = ref
                drag = .moveWaypoint(ref)
            case .shape(let id):
                if model.eyedropperActive {
                    if model.eyedropperPick(shapeID: id) { drag = .none; return }
                }
                if addToSelection {
                    model.select(id, toggle: true)
                    selectionToggledOnMouseDown = true
                    drag = .none
                    return
                }
                if !model.selection.contains(id) { model.select(id) }
                model.selectedWaypoint = nil
                let ids = DocumentEditing.topLevelSelection(model.selection, in: model.document)
                guard let bbox = DocumentEditing.boundingBox(of: ids, in: model.document, resolved: model.resolvedConnectors) else { return }
                let key = "drag-" + ids.map(\.uuidString).sorted().joined(separator: ",")
                drag = .moveSelection(ids: ids, startCanvas: cp, bbox: bbox, lastDelta: .zero, mergeKey: key)
            case .connector(let id):
                if addToSelection {
                    model.select(id, toggle: true)
                    selectionToggledOnMouseDown = true
                } else if !model.selection.contains(id) {
                    model.select(id)
                }
                drag = .none
            case .connectorLabel(let id, _):
                if addToSelection {
                    model.select(id, toggle: true)
                    selectionToggledOnMouseDown = true
                } else if !model.selection.contains(id) {
                    model.select(id)
                }
                drag = .none
            case .none:
                drag = .marquee(startView: vp, currentView: vp)
            }
        case .shape:
            // D 形状模式在 mouseDown 中直接创建形状，不进入拖拽绘制状态。
            drag = .none
        case .text:
            drag = .drawText(startCanvas: cp, currentCanvas: cp)
        case .connector:
            if let sourceID = shapeHit(at: vp) {
                drag = .drawConnector(sourceID: sourceID, startCanvas: cp, currentCanvas: cp, targetID: nil, targetSide: nil)
            } else {
                drag = .none
            }
        }
    }

    private func updateDrag(at vp: CGPoint, canvasPoint cp: CGPoint) {
        guard let model else { return }
        switch drag {
        case .panCanvas(let last):
            let dx = vp.x - last.x
            let dy = vp.y - last.y
            model.pan = CGPoint(x: model.pan.x - dx / model.zoom, y: model.pan.y - dy / model.zoom)
            drag = .panCanvas(lastViewPoint: vp)

        case .marquee(let start, _):
            drag = .marquee(startView: start, currentView: vp)

        case .moveSelection(let ids, let startCanvas, let bbox, let lastDelta, let mergeKey):
            let proposed = CGSize(width: cp.x - startCanvas.x, height: cp.y - startCanvas.y)
            let snap = snapMove(ids: ids, bbox: bbox, proposed: proposed)
            model.snapGuides = snap.guides
            let step = CGSize(width: snap.delta.width - lastDelta.width, height: snap.delta.height - lastDelta.height)
            if abs(step.width) > 0.001 || abs(step.height) > 0.001 {
                model.move(ids: ids, by: step, mergeKey: mergeKey)
            }
            drag = .moveSelection(ids: ids, startCanvas: startCanvas, bbox: bbox, lastDelta: snap.delta, mergeKey: mergeKey)

        case .resizeHandle(let handle, let shapeID, let scaleIDs, let originalBounds, let currentBounds, let startCanvas):
            let delta = CGSize(width: cp.x - startCanvas.x, height: cp.y - startCanvas.y)
            let newRect = resizedRect(from: originalBounds, handle: handle, delta: delta)
            if let shapeID {
                model.resizeShape(id: shapeID, to: newRect, mergeKey: "resize-\(shapeID.uuidString)")
            } else {
                model.scaleSelection(ids: scaleIDs, from: currentBounds, to: newRect, mergeKey: "scale-" + scaleIDs.map(\.uuidString).sorted().joined(separator: ","))
            }
            drag = .resizeHandle(handle: handle, shapeID: shapeID, scaleIDs: scaleIDs, originalBounds: originalBounds, currentBounds: newRect, startCanvas: startCanvas)

        case .moveWaypoint(let ref):
            model.moveWaypoint(of: ref.connectorID, at: ref.index - 1, to: cp)

        case .drawText(let startCanvas, _):
            drag = .drawText(startCanvas: startCanvas, currentCanvas: cp)

        case .drawConnector(let sourceID, let startCanvas, _, _, _):
            var targetID: UUID? = nil
            var targetSide: PortSide? = nil
            if let hitID = shapeHit(at: vp) {
                targetID = hitID
                if let target = model.document.shape(withID: hitID) {
                    if hitID == sourceID {
                        targetSide = sideNear(point: cp, in: target.frame)
                    } else {
                        let sourceCenter = model.document.shape(withID: sourceID)?.frame.center ?? startCanvas
                        targetSide = ConnectionResolver.nearestSide(of: target.frame, toward: sourceCenter)
                    }
                }
            }
            drag = .drawConnector(sourceID: sourceID, startCanvas: startCanvas, currentCanvas: cp, targetID: targetID, targetSide: targetSide)

        default:
            break
        }
    }

    private func endDrag(at vp: CGPoint, canvasPoint cp: CGPoint, cancelled: Bool) {
        guard let model else { drag = .none; return }
        defer {
            drag = .none
            model.snapGuides = []
        }
        guard !cancelled else { return }

        switch drag {
        case .marquee(let start, _):
            let a = toCanvas(start)
            let b = cp
            let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
            if rect.width < 4 && rect.height < 4 { return }
            let ids = marqueeSelection(in: rect, model: model)
            if !ids.isEmpty {
                model.setSelectionInDocumentOrder(ids)
            } else {
                model.clearSelection()
            }

        case .drawText(let startCanvas, _):
            var rect = CGRect(x: min(startCanvas.x, cp.x), y: min(startCanvas.y, cp.y), width: abs(cp.x - startCanvas.x), height: abs(cp.y - startCanvas.y))
            if rect.width < 8 && rect.height < 8 {
                let size = CGSize(width: 120, height: 36)
                rect = CGRect(x: startCanvas.x - size.width / 2, y: startCanvas.y - size.height / 2, width: size.width, height: size.height)
            }
            if let id = model.addShape(kind: .textBlock, frame: rect) {
                model.beginTextEditing(shapeID: id)
            }

        case .drawConnector(let sourceID, let startCanvas, _, let targetID, _):
            guard let targetID else { return }
            guard let source = model.document.shape(withID: sourceID), let target = model.document.shape(withID: targetID) else { return }
            let sourceSide: PortSide
            let targetSide: PortSide
            if sourceID == targetID {
                sourceSide = sideNear(point: startCanvas, in: source.frame)
                targetSide = sideNear(point: cp, in: target.frame)
            } else {
                sourceSide = ConnectionResolver.nearestSide(of: source.frame, toward: target.frame.center)
                targetSide = ConnectionResolver.nearestSide(of: target.frame, toward: source.frame.center)
            }
            model.addConnector(from: sourceID, sourceSide: sourceSide, to: targetID, targetSide: targetSide)

        default:
            break
        }
    }

    private func startResize(handle: HandleKind, at cp: CGPoint) {
        guard let model else { return }
        let ids = DocumentEditing.topLevelSelection(model.selection, in: model.document)
        let nonConnectors = ids.filter { model.document.connector(withID: $0) == nil }
        if nonConnectors.count == 1, let id = nonConnectors.first, let shape = model.document.shape(withID: id) {
            drag = .resizeHandle(handle: handle, shapeID: id, scaleIDs: [], originalBounds: shape.frame, currentBounds: shape.frame, startCanvas: cp)
        } else if let bbox = DocumentEditing.boundingBox(of: Set(nonConnectors), in: model.document, resolved: model.resolvedConnectors) {
            drag = .resizeHandle(handle: handle, shapeID: nil, scaleIDs: Set(nonConnectors), originalBounds: bbox, currentBounds: bbox, startCanvas: cp)
        }
    }

    private func resizedRect(from original: CGRect, handle: HandleKind, delta: CGSize) -> CGRect {
        var minX = original.minX, maxX = original.maxX, minY = original.minY, maxY = original.maxY
        switch handle {
        case .topLeft: minX += delta.width; minY += delta.height
        case .top: minY += delta.height
        case .topRight: maxX += delta.width; minY += delta.height
        case .right: maxX += delta.width
        case .bottomRight: maxX += delta.width; maxY += delta.height
        case .bottom: maxY += delta.height
        case .bottomLeft: minX += delta.width; maxY += delta.height
        case .left: minX += delta.width
        }
        let minSize: CGFloat = 12
        if maxX - minX < minSize {
            switch handle {
            case .topLeft, .bottomLeft, .left: minX = maxX - minSize
            default: maxX = minX + minSize
            }
        }
        if maxY - minY < minSize {
            switch handle {
            case .topLeft, .topRight, .top: minY = maxY - minSize
            default: maxY = minY + minSize
            }
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private func marqueeSelection(in rect: CGRect, model: EditorModel) -> Set<UUID> {
        let resolved = model.resolvedConnectors
        var found: Set<UUID> = []
        let candidates: [Graphic]
        if let containerID = model.groupStack.last, let group = model.document.group(withID: containerID) {
            candidates = group.children
        } else {
            var all: [Graphic] = []
            for layer in model.document.allLeafLayers() { all.append(contentsOf: layer.objects) }
            candidates = all
        }
        for graphic in candidates {
            switch graphic {
            case .shape(let shape):
                if shape.frame.intersects(rect) { found.insert(shape.id) }
            case .group(let group):
                if let f = DocumentEditing.frame(of: group.id, in: model.document, resolved: resolved), f.intersects(rect) {
                    found.insert(group.id)
                }
            case .connector(let connector):
                if let r = resolved[connector.id], let b = CGRect(bounding: r.points), b.intersects(rect) {
                    found.insert(connector.id)
                }
            }
        }
        return found
    }

    // MARK: Smart alignment guides & grid snapping (B4 / B5 / G10)

    private func snapMove(ids: Set<UUID>, bbox: CGRect, proposed: CGSize) -> (delta: CGSize, guides: [SnapGuide]) {
        guard let model else { return (proposed, []) }
        var movedShapeIDs: Set<UUID> = []
        for id in ids {
            if model.document.shape(withID: id) != nil { movedShapeIDs.insert(id) }
            else if model.document.group(withID: id) != nil { movedShapeIDs.formUnion(model.descendantShapeIDs(of: id)) }
        }
        let others = model.document.allShapes().filter { !movedShapeIDs.contains($0.id) }.map(\.frame)
        let threshold = 6 / model.zoom

        let movedMinX = bbox.minX + proposed.width
        let movedMidX = bbox.midX + proposed.width
        let movedMaxX = bbox.maxX + proposed.width
        let movedMinY = bbox.minY + proposed.height
        let movedMidY = bbox.midY + proposed.height
        let movedMaxY = bbox.maxY + proposed.height

        var dx: CGFloat = 0
        var xGuide: SnapGuide? = nil
        var bestX = threshold
        for o in others {
            for ov in [o.minX, o.midX, o.maxX] {
                for mv in [movedMinX, movedMidX, movedMaxX] {
                    let d = ov - mv
                    if abs(d) <= bestX {
                        bestX = abs(d)
                        dx = d
                        let y0 = min(o.minY, movedMinY + d)
                        let y1 = max(o.maxY, movedMaxY + d)
                        xGuide = SnapGuide(from: CGPoint(x: ov, y: y0), to: CGPoint(x: ov, y: y1))
                    }
                }
            }
        }
        if xGuide == nil, model.document.canvas.grid.isSnapEnabled {
            let g = CGFloat(model.document.canvas.grid.spacing)
            if g > 0 {
                let snapped = (movedMinX / g).rounded() * g
                dx = snapped - movedMinX
            }
        }

        var dy: CGFloat = 0
        var yGuide: SnapGuide? = nil
        var bestY = threshold
        for o in others {
            for ov in [o.minY, o.midY, o.maxY] {
                for mv in [movedMinY, movedMidY, movedMaxY] {
                    let d = ov - mv
                    if abs(d) <= bestY {
                        bestY = abs(d)
                        dy = d
                        let x0 = min(o.minX, movedMinX + d)
                        let x1 = max(o.maxX, movedMaxX + d)
                        yGuide = SnapGuide(from: CGPoint(x: x0, y: ov), to: CGPoint(x: x1, y: ov))
                    }
                }
            }
        }
        if yGuide == nil, model.document.canvas.grid.isSnapEnabled {
            let g = CGFloat(model.document.canvas.grid.spacing)
            if g > 0 {
                let snapped = (movedMinY / g).rounded() * g
                dy = snapped - movedMinY
            }
        }

        var guides: [SnapGuide] = []
        if let xGuide { guides.append(xGuide) }
        if let yGuide { guides.append(yGuide) }
        return (CGSize(width: proposed.width + dx, height: proposed.height + dy), guides)
    }

    // MARK: Keyboard shortcuts (I1–I4)

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let model else { return super.performKeyEquivalent(with: event) }
        if model.textEditTarget != nil { return super.performKeyEquivalent(with: event) }
        // 搜索框 / 属性面板文本输入正在编辑时，不抢走它们的快捷键。
        if let responder = window?.firstResponder, responder !== self, responder is NSText {
            return super.performKeyEquivalent(with: event)
        }
        let key = ShortcutKey.from(event: event)
        if let command = model.shortcuts.command(for: key) {
            if handleMomentaryToolKey(command, key: key, event: event, model: model) {
                return true
            }
            execute(command)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    /// 按住式工具快捷键（选择/连接线/文字/抓手 + D 形状模式）。
    /// 返回 true 表示该按键已被按住式逻辑消费；修饰键组合也走同一套语义。
    private func handleMomentaryToolKey(_ command: ShortcutCommand, key: ShortcutKey, event: NSEvent, model: EditorModel) -> Bool {
        if model.isReadOnly, command != .toolSelect, command != .toolHand {
            return true
        }
        if isToolCommand(command) {
            if !event.isARepeat {
                if momentaryTool == nil {
                    momentaryTool = command
                    momentaryKeyCode = event.keyCode
                }
                model.tool = toolMode(for: command)
            }
            needsDisplay = true
            return true
        }
        if command == .duplicate {
            if !event.isARepeat {
                duplicateKeyHeld = true
                duplicateKeyCode = event.keyCode
                model.tool = .shape
                model.resetShapeToolKind()
            }
            needsDisplay = true
            return true
        }
        return false
    }

    override func keyDown(with event: NSEvent) {
        guard let model else { super.keyDown(with: event); return }
        if model.textEditTarget != nil {
            handleKeyWhileEditingText(event, model: model)
            return
        }
        let key = ShortcutKey.from(event: event)
        // 形状模式（含按住 D）：↑/↓ 切换要绘制的形状种类，而不是移动选中对象。
        if model.tool == .shape, key.modifiers.isEmpty, key.input == "up" || key.input == "down" {
            model.stepShapeToolKind(by: key.input == "up" ? -1 : 1)
            needsDisplay = true
            return
        }
        // Shift + 方向键：每次移动 1 像素（不按 Shift 时仍为大步长）。
        if key.modifiers == [.shift] {
            switch key.input {
            case "up":
                model.nudgeSelection(dx: 0, dy: -EditorModel.fineNudgeStep)
                needsDisplay = true
                return
            case "down":
                model.nudgeSelection(dx: 0, dy: EditorModel.fineNudgeStep)
                needsDisplay = true
                return
            case "left":
                model.nudgeSelection(dx: -EditorModel.fineNudgeStep, dy: 0)
                needsDisplay = true
                return
            case "right":
                model.nudgeSelection(dx: EditorModel.fineNudgeStep, dy: 0)
                needsDisplay = true
                return
            default:
                break
            }
        }
        if key.modifiers.isEmpty {
            switch key.input {
            case "up":
                model.nudgeSelection(dx: 0, dy: -EditorModel.nudgeStep)
                needsDisplay = true
                return
            case "down":
                model.nudgeSelection(dx: 0, dy: EditorModel.nudgeStep)
                needsDisplay = true
                return
            case "left":
                model.nudgeSelection(dx: -EditorModel.nudgeStep, dy: 0)
                needsDisplay = true
                return
            case "right":
                model.nudgeSelection(dx: EditorModel.nudgeStep, dy: 0)
                needsDisplay = true
                return
            case "escape":
                if model.eyedropperActive {
                    model.eyedropperActive = false
                } else if !model.groupStack.isEmpty {
                    model.exitGroup()
                } else {
                    model.clearSelection()
                }
                needsDisplay = true
                return
            default:
                break
            }
        }
        if let command = model.shortcuts.command(for: key) {
            // 按住式模式切换：选择/连接线/文字/抓手及 D 形状模式，松开触发键回到选择模式。
            if handleMomentaryToolKey(command, key: key, event: event, model: model) {
                return
            }
            execute(command)
            return
        }
        // 选中单个形状 / 文本框时直接打字：立刻进入文字编辑弹层，并把输入的字符带进去。
        if let typed = printableTypedText(from: event), beginTypingOnSelectedShape(with: typed, model: model) {
            return
        }
        super.keyDown(with: event)
    }

    /// 提取可直接用于文字输入的字符（排除命令/控制/选项组合键以及功能键、控制字符）。
    private func printableTypedText(from event: NSEvent) -> String? {
        let blocked: NSEvent.ModifierFlags = [.command, .control, .option]
        guard event.modifierFlags.intersection(blocked).isEmpty else { return nil }
        guard let chars = event.characters, !chars.isEmpty else { return nil }
        for scalar in chars.unicodeScalars {
            if scalar.value < 32 || scalar.value == 127 { return nil }
            if scalar.value >= 0xF700 && scalar.value <= 0xF8FF { return nil }
        }
        return chars
    }

    /// 单选了可编辑文字的形状/文本框时直接打字：清空原有文字，以刚输入的字符作为开头进入文字编辑。
    private func beginTypingOnSelectedShape(with typed: String, model: EditorModel) -> Bool {
        guard model.isEditable, model.selection.count == 1 else { return false }
        if let shape = model.selectedShapes.first {
            if case .image = shape.kind { return false }
            model.beginTextEditing(shapeID: shape.id, initialText: typed)
            needsDisplay = true
            return true
        }
        if let connector = model.selectedConnectors.first {
            let position = model.preferredLabelPosition(for: connector)
            model.beginLabelEditing(connectorID: connector.id, position: position, initialText: typed)
            needsDisplay = true
            return true
        }
        return false
    }

    /// 文字编辑弹层已经打开、但输入框尚未拿到第一响应者（或焦点在画布上）时，
    /// 把按键直接写入编辑缓冲，保证立即进入并保持输入状态、不丢第一个字符。
    private func handleKeyWhileEditingText(_ event: NSEvent, model: EditorModel) {
        let key = ShortcutKey.from(event: event)
        if key.input == "escape" {
            model.cancelTextEditing()
            needsDisplay = true
            return
        }
        if key.input == "delete" {
            if model.textEditSelectAllOnFocus {
                model.textEditBuffer = ""
                model.textEditSelectAllOnFocus = false
            } else if !model.textEditBuffer.isEmpty {
                model.textEditBuffer.removeLast()
            }
            return
        }
        if key.input == "return" {
            if key.modifiers.contains(.command) {
                if model.textEditSelectAllOnFocus {
                    model.textEditBuffer = "\n"
                    model.textEditSelectAllOnFocus = false
                } else {
                    model.textEditBuffer += "\n"
                }
            } else {
                model.commitTextEditing()
                needsDisplay = true
            }
            return
        }
        if let typed = printableTypedText(from: event) {
            if model.textEditSelectAllOnFocus {
                model.textEditBuffer = typed
                model.textEditSelectAllOnFocus = false
            } else {
                model.textEditBuffer += typed
            }
            return
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        guard let model else { super.keyUp(with: event); return }
        if model.textEditTarget != nil { super.keyUp(with: event); return }
        if momentaryTool != nil, momentaryKeyCode == event.keyCode {
            momentaryTool = nil
            momentaryKeyCode = nil
            model.tool = .select
            needsDisplay = true
            return
        }
        if duplicateKeyHeld, duplicateKeyCode == event.keyCode {
            duplicateKeyHeld = false
            duplicateKeyCode = nil
            model.tool = .select
            model.resetShapeToolKind()
            needsDisplay = true
            return
        }
        super.keyUp(with: event)
    }

    override func flagsChanged(with event: NSEvent) {
        guard let model else { super.flagsChanged(with: event); return }
        if model.textEditTarget != nil { super.flagsChanged(with: event); return }
        let currentModifiers = ShortcutKey.from(event: event).modifiers
        if let momentary = momentaryTool,
           let boundKey = model.shortcuts.key(for: momentary),
           !boundKey.modifiers.isSubset(of: currentModifiers) {
            momentaryTool = nil
            momentaryKeyCode = nil
            model.tool = .select
            needsDisplay = true
        }
        if duplicateKeyHeld,
           let boundKey = model.shortcuts.key(for: .duplicate),
           !boundKey.modifiers.isSubset(of: currentModifiers) {
            duplicateKeyHeld = false
            duplicateKeyCode = nil
            model.tool = .select
            model.resetShapeToolKind()
            needsDisplay = true
        }
        super.flagsChanged(with: event)
    }

    private func execute(_ command: ShortcutCommand) {
        guard let model else { return }
        if model.isReadOnly {
            switch command {
            case .toolSelect, .toolHand, .copy, .selectAll, .zoomIn, .zoomOut, .zoomActualSize, .zoomToFit, .search, .toggleInspector:
                break
            default:
                return
            }
        }
        switch command {
        case .toolSelect: model.tool = .select
        case .toolConnector: model.tool = .connector
        case .toolText: model.tool = .text
        case .toolHand: model.tool = .hand
        case .duplicate: model.duplicateSelection()
        case .undo: model.undo()
        case .undoStep: model.undoStep()
        case .redo: model.redo()
        case .delete: model.deleteSelection()
        case .copy: model.copySelection()
        case .cut: model.cutSelection()
        case .paste: model.pasteFromPasteboard(at: lastClickCanvasPoint)
        case .selectAll: model.selectAll()
        case .group: model.groupShapeLikeSelection()
        case .ungroup: model.ungroupSelection()
        case .zoomIn: model.zoomIn()
        case .zoomOut: model.zoomOut()
        case .zoomActualSize: model.zoomActualSize()
        case .zoomToFit: model.zoomToFit()
        case .editText: model.beginTextEditingForSelection()
        case .bold: model.toggleBoldOnSelection()
        case .italic: model.toggleItalicOnSelection()
        case .underline: model.toggleUnderlineOnSelection()
        case .alignLeft: model.alignShapeLikeSelection(.left)
        case .alignCenterX: model.alignShapeLikeSelection(.centerX)
        case .alignRight: model.alignShapeLikeSelection(.right)
        case .alignTop: model.alignShapeLikeSelection(.top)
        case .alignCenterY: model.alignShapeLikeSelection(.centerY)
        case .alignBottom: model.alignShapeLikeSelection(.bottom)
        case .distributeHorizontal: model.distributeShapeLikeSelection(.horizontal)
        case .distributeVertical: model.distributeShapeLikeSelection(.vertical)
        case .layoutHierarchicalDown: model.autoLayoutHierarchical(direction: .topToBottom)
        case .layoutHierarchicalRight: model.autoLayoutHierarchical(direction: .leftToRight)
        case .layoutMindmap: model.autoLayoutRadial()
        case .layoutGrid: model.gridAlignSelection()
        case .autoRoute: model.autoRouteAll()
        case .autoConnect: model.autoConnectSelection()
        case .toggleInspector: model.toggleInspectorRequestToken &+= 1
        case .search: model.searchRequestToken &+= 1
        }
        needsDisplay = true
    }

    // MARK: Context menu (right click)

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let model else { return nil }
        let vp = convert(event.locationInWindow, from: nil)
        let result = hit(at: vp)
        switch result {
        case .shape(let id), .connector(let id), .connectorLabel(let id, _):
            if !model.selection.contains(id) {
                model.select(id)
                needsDisplay = true
            }
        default:
            break
        }
        return buildContextMenu(model: model, hit: result)
    }

    private func buildContextMenu(model: EditorModel, hit: HitResult) -> NSMenu? {
        let menu = NSMenu()
        menu.autoenablesItems = false

        func add(_ title: String, _ action: ContextAction, enabled: Bool = true, shortcut: ShortcutCommand? = nil) {
            let key = shortcut.flatMap { model.shortcuts.key(for: $0) }
            let item = NSMenuItem(
                title: title,
                action: #selector(handleContextMenuAction(_:)),
                keyEquivalent: key?.menuItemKey.keyEquivalent ?? ""
            )
            item.keyEquivalentModifierMask = key?.menuItemKey.modifiers ?? []
            item.target = self
            item.representedObject = action
            item.isEnabled = enabled
            menu.addItem(item)
        }
        func addWithShortcut(_ title: String, command: ShortcutCommand, _ action: ContextAction, enabled: Bool = true) {
            add(title, action, enabled: enabled, shortcut: command)
        }
        func separator() {
            menu.addItem(.separator())
        }

        let hasSelection = !model.selection.isEmpty
        if model.isReadOnly {
            if hasSelection {
                addWithShortcut("复制", command: .copy, .copy)
            } else {
                addWithShortcut("全选", command: .selectAll, .selectAll)
            }
            separator()
            addWithShortcut("缩放以适应内容", command: .zoomToFit, .zoomToFit)
            return menu.numberOfItems > 0 ? menu : nil
        }
        if hasSelection {
            if let shapeID = model.selection.first(where: { model.document.shape(withID: $0) != nil }) {
                add("编辑文字", .editText(shapeID), shortcut: .editText)
            }
            if let connectorID = model.selection.first(where: { model.document.connector(withID: $0) != nil }) {
                if let connector = model.document.connector(withID: connectorID) {
                    let ordered = ConnectorLabelPosition.orderedCases
                    let existing = ordered.filter { connector.label(at: $0) != nil }
                    for position in existing {
                        add("编辑\(position.shortTitle)标签", .editLabel(connectorID, position))
                    }
                    if case .connectorLabel(_, let hitPosition) = hit,
                       connector.label(at: hitPosition) != nil {
                        add("删除\(hitPosition.shortTitle)标签", .deleteLabel(connectorID, hitPosition))
                    } else if existing.isEmpty {
                        add("添加文字标签", .editLabel(connectorID, .middle))
                    } else if let missing = ordered.first(where: { connector.label(at: $0) == nil }) {
                        add("添加\(missing.title)标签", .editLabel(connectorID, missing))
                    }
                }
            }
            separator()
            addWithShortcut("复制", command: .copy, .copy)
            addWithShortcut("剪切", command: .cut, .cut)
            addWithShortcut("删除", command: .delete, .delete)
            let canCreateGroup = model.shapeLikeSelectionCount >= 2
            let canUngroupGroup = model.selection.count == 1 && model.selectedGroups.count == 1
            if canCreateGroup || canUngroupGroup {
                separator()
                if canCreateGroup {
                    addWithShortcut("创建分组", command: .group, .group)
                }
                if canUngroupGroup {
                    addWithShortcut("解散分组", command: .ungroup, .ungroup)
                }
            }
        } else {
            addWithShortcut("粘贴", command: .paste, .paste, enabled: model.canPaste)
            addWithShortcut("全选", command: .selectAll, .selectAll)
            separator()
            addWithShortcut("缩放以适应内容", command: .zoomToFit, .zoomToFit)
        }

        return menu.numberOfItems > 0 ? menu : nil
    }

    @objc private func handleContextMenuAction(_ sender: NSMenuItem) {
        guard let model, let action = sender.representedObject as? ContextAction else { return }
        switch action {
        case .editText(let id):
            model.beginTextEditing(shapeID: id)
        case .editLabel(let id, let position):
            model.beginLabelEditing(connectorID: id, position: position)
        case .deleteLabel(let id, let position):
            model.selection = [id]
            model.removeConnectorLabel(at: position)
        case .copy:
            model.copySelection()
        case .cut:
            model.cutSelection()
        case .delete:
            model.deleteSelection()
        case .group:
            model.groupShapeLikeSelection()
        case .ungroup:
            model.ungroupSelection()
        case .paste:
            model.pasteFromPasteboard(at: lastClickCanvasPoint)
        case .selectAll:
            model.selectAll()
        case .zoomToFit:
            model.zoomToFit()
        }
        needsDisplay = true
    }
}

// MARK: - Standard responder actions (menu bar / Edit menu routing)

extension CanvasNSView {
    @objc func copy(_ sender: Any?) {
        model?.copySelection()
        needsDisplay = true
    }

    @objc func cut(_ sender: Any?) {
        model?.cutSelection()
        needsDisplay = true
    }

    @objc func paste(_ sender: Any?) {
        model?.pasteFromPasteboard(at: lastClickCanvasPoint)
        needsDisplay = true
    }

    override func selectAll(_ sender: Any?) {
        model?.selectAll()
        needsDisplay = true
    }

    @objc func delete(_ sender: Any?) {
        model?.deleteSelection()
        needsDisplay = true
    }

    @objc func undo(_ sender: Any?) {
        model?.undo()
        needsDisplay = true
    }

    @objc func redo(_ sender: Any?) {
        model?.redo()
        needsDisplay = true
    }
}

// MARK: - Coordinate readout (B6 坐标显示，独立小视图避免整画布重绘)

private final class CoordinateReadoutView: NSView {
    var text: String? {
        didSet {
            if text != oldValue { needsDisplay = true }
        }
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let text, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let bg = CGRect(x: 0, y: 0, width: size.width + 12, height: size.height + 6)
        let path = CGPath(roundedRect: bg, cornerWidth: 4, cornerHeight: 4, transform: nil)
        ctx.setFillColor(NSColor.windowBackgroundColor.withAlphaComponent(0.85).cgColor)
        ctx.addPath(path)
        ctx.fillPath()
        (text as NSString).draw(at: CGPoint(x: 6, y: 3), withAttributes: attrs)
    }
}
