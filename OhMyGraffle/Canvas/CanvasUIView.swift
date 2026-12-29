import SwiftUI
import UIKit
import OhMyGraffleCore

// MARK: - SwiftUI wrapper

struct CanvasContainer: UIViewRepresentable {
    let model: EditorModel
    let shortcutRevision: Int
    let editingActive: Bool

    func makeUIView(context: Context) -> CanvasUIView {
        let view = CanvasUIView()
        view.model = model
        view.shortcutRevision = shortcutRevision
        view.updateEditingState(editing: editingActive)
        return view
    }

    func updateUIView(_ uiView: CanvasUIView, context: Context) {
        uiView.model = model
        uiView.updateEditingState(editing: editingActive)
        uiView.applyShortcutRevision(shortcutRevision)
        uiView.setNeedsDisplay()
    }
}

// MARK: - Canvas view

final class CanvasUIView: UIView {

    weak var model: EditorModel? {
        didSet { setNeedsDisplay() }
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
        case none
    }

    private enum DragMode {
        case none
        case panCanvas(lastViewPoint: CGPoint)
        case marquee(startView: CGPoint, currentView: CGPoint)
        case moveSelection(ids: Set<UUID>, startCanvas: CGPoint, bbox: CGRect, lastDelta: CGSize, mergeKey: String)
        case resizeHandle(handle: HandleKind, shapeID: UUID?, scaleIDs: Set<UUID>, originalBounds: CGRect, currentBounds: CGRect, startCanvas: CGPoint)
        case moveWaypoint(WaypointRef)
        case drawShape(kind: ShapeKind, startCanvas: CGPoint, currentCanvas: CGPoint)
        case drawConnector(sourceID: UUID, startCanvas: CGPoint, currentCanvas: CGPoint, targetID: UUID?, targetSide: PortSide?)
    }

    private var drag: DragMode = .none
    private var pointerCanvas: CGPoint?
    var shortcutRevision: Int = 0
    private var lastShortcutRevision: Int = 0
    private var wasEditing = false
    private var activePinchScale: CGFloat = 1

    // MARK: Init

    override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        backgroundColor = .white
        isOpaque = true
        isMultipleTouchEnabled = true
        contentMode = .redraw

        let single = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap(_:)))
        let double = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        double.numberOfTapsRequired = 2
        single.require(toFail: double)
        addGestureRecognizer(single)
        addGestureRecognizer(double)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinch.delegate = self
        addGestureRecognizer(pinch)

        let twoPan = UIPanGestureRecognizer(target: self, action: #selector(handleTwoFingerPan(_:)))
        twoPan.minimumNumberOfTouches = 2
        twoPan.maximumNumberOfTouches = 2
        twoPan.delegate = self
        addGestureRecognizer(twoPan)

        let onePan = UIPanGestureRecognizer(target: self, action: #selector(handleOneFingerPan(_:)))
        onePan.minimumNumberOfTouches = 1
        onePan.maximumNumberOfTouches = 1
        onePan.delegate = self
        addGestureRecognizer(onePan)

        let menu = UIContextMenuInteraction(delegate: self)
        addInteraction(menu)
    }

    override var canBecomeFirstResponder: Bool { true }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let model, bounds.size.width > 0, bounds.size.height > 0, model.viewSize != bounds.size {
            model.updateViewSize(bounds.size)
        }
    }

    func updateEditingState(editing: Bool) {
        if editing && !wasEditing {
            wasEditing = true
            if isFirstResponder { resignFirstResponder() }
        } else if !editing && wasEditing {
            wasEditing = false
            if window != nil { becomeFirstResponder() }
        } else if !editing && !wasEditing && window != nil && !isFirstResponder {
            becomeFirstResponder()
        }
    }

    func applyShortcutRevision(_ revision: Int) {
        guard revision != lastShortcutRevision else { return }
        lastShortcutRevision = revision
        if isFirstResponder {
            resignFirstResponder()
            becomeFirstResponder()
        }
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

    // MARK: Drawing

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), let model else { return }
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
        drawDragPreview(ctx, model: model, resolved: resolved)
        drawSnapGuides(ctx, model: model)
        drawRulers(ctx, model: model)
        drawCoordinateReadout(ctx, model: model)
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
        let blue = UIColor.systemBlue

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
                if case .orthogonalManual(let waypoints) = connector.routing {
                    for (i, p) in waypoints.enumerated() {
                        let vp = toView(p)
                        let isSelected = model.selectedWaypoint == WaypointRef(connectorID: id, index: i + 1)
                        let handle = CGRect(x: vp.x - 6, y: vp.y - 6, width: 12, height: 12)
                        ctx.setFillColor((isSelected ? blue : UIColor.white).cgColor)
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
        if let bounds = selectionHandleBounds(resolved: resolved), bounds.width > 0, bounds.height > 0 {
            let vr = viewRect(bounds)
            if model.selection.count > 1 || model.selectedGroups.isEmpty == false {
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
                let path = UIBezierPath(roundedRect: r, cornerRadius: 2).cgPath
                ctx.setFillColor(UIColor.white.cgColor)
                ctx.addPath(path)
                ctx.fillPath()
                ctx.setStrokeColor(blue.cgColor)
                ctx.setLineWidth(1.5)
                ctx.addPath(path)
                ctx.strokePath()
            }
        }
    }

    private func drawDragPreview(_ ctx: CGContext, model: EditorModel, resolved: [UUID: ResolvedConnector]) {
        switch drag {
        case .marquee(let start, let current):
            let r = CGRect(x: min(start.x, current.x), y: min(start.y, current.y), width: abs(current.x - start.x), height: abs(current.y - start.y))
            ctx.setFillColor(UIColor.systemBlue.withAlphaComponent(0.08).cgColor)
            ctx.fill(r)
            ctx.setStrokeColor(UIColor.systemBlue.cgColor)
            ctx.setLineWidth(1)
            ctx.stroke(r)

        case .drawShape(let kind, let startCanvas, let currentCanvas):
            let a = toView(startCanvas)
            let b = toView(currentCanvas)
            let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: max(2, abs(b.x - a.x)), height: max(2, abs(b.y - a.y)))
            ctx.saveGState()
            ctx.setFillColor(UIColor.systemBlue.withAlphaComponent(0.1).cgColor)
            ctx.fill(r)
            ctx.setStrokeColor(UIColor.systemBlue.cgColor)
            ctx.setLineWidth(1.5)
            ctx.setLineDash(phase: 0, lengths: [5, 4])
            ctx.stroke(r)
            ctx.restoreGState()
            _ = kind

        case .drawConnector(let sourceID, _, let currentCanvas, let targetID, let targetSide):
            // Highlight source shape
            if let source = model.document.shape(withID: sourceID) {
                let vr = viewRect(source.frame)
                ctx.setStrokeColor(UIColor.systemBlue.cgColor)
                ctx.setLineWidth(2)
                ctx.stroke(vr)
                // Preview line from start touch point to current pointer
                let startView = toView(currentCanvas)
                _ = startView
                let srcAnchor = source.frame.center
                let from = toView(srcAnchor)
                let to = toView(currentCanvas)
                ctx.saveGState()
                ctx.setStrokeColor(UIColor.systemBlue.withAlphaComponent(0.8).cgColor)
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
                ctx.setStrokeColor(UIColor.systemGreen.cgColor)
                ctx.setLineWidth(2.5)
                ctx.stroke(vr)
                // Connection point candidates on target sides
                for side in PortSide.allCases {
                    let anchor = ConnectionPointCalculator.anchors(in: target.frame, side: side, count: 1)[0]
                    let vp = toView(anchor)
                    let dot = CGRect(x: vp.x - 4, y: vp.y - 4, width: 8, height: 8)
                    ctx.setFillColor((side == targetSide ? UIColor.systemGreen : UIColor.white).cgColor)
                    ctx.fillEllipse(in: dot)
                    ctx.setStrokeColor(UIColor.systemGreen.cgColor)
                    ctx.setLineWidth(1.5)
                    ctx.strokeEllipse(in: dot)
                }
            }

        default:
            break
        }
        _ = resolved
    }

    private func drawSnapGuides(_ ctx: CGContext, model: EditorModel) {
        guard !model.snapGuides.isEmpty else { return }
        ctx.saveGState()
        ctx.setStrokeColor(UIColor.systemPink.cgColor)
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

        ctx.setFillColor(UIColor.systemBackground.withAlphaComponent(0.92).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: bounds.width, height: thickness))
        ctx.fill(CGRect(x: 0, y: 0, width: thickness, height: bounds.height))

        let candidates: [CGFloat] = [5, 10, 20, 50, 100, 200, 500, 1000, 2000, 5000]
        var step: CGFloat = 10000
        for c in candidates where c * zoom >= 44 {
            step = c
            break
        }

        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 9),
            .foregroundColor: UIColor.secondaryLabel
        ]
        ctx.setStrokeColor(UIColor.separator.cgColor)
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

        ctx.setStrokeColor(UIColor.separator.cgColor)
        ctx.move(to: CGPoint(x: 0, y: thickness))
        ctx.addLine(to: CGPoint(x: bounds.width, y: thickness))
        ctx.move(to: CGPoint(x: thickness, y: 0))
        ctx.addLine(to: CGPoint(x: thickness, y: bounds.height))
        ctx.strokePath()
    }

    private func drawCoordinateReadout(_ ctx: CGContext, model: EditorModel) {
        guard let p = pointerCanvas else { return }
        let text = String(format: "x: %.0f   y: %.0f", p.x, p.y)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: UIColor.secondaryLabel
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let origin = CGPoint(x: 28, y: bounds.height - size.height - 10)
        let bg = CGRect(x: origin.x - 6, y: origin.y - 3, width: size.width + 12, height: size.height + 6)
        ctx.setFillColor(UIColor.systemBackground.withAlphaComponent(0.85).cgColor)
        ctx.addPath(UIBezierPath(roundedRect: bg, cornerRadius: 4).cgPath)
        ctx.fillPath()
        (text as NSString).draw(at: origin, withAttributes: attrs)
    }

    // MARK: Hit testing

    private func hit(at viewPoint: CGPoint) -> HitResult {
        guard let model else { return .none }

        // 1. Resize handles (view space)
        if let bounds = selectionHandleBounds(resolved: model.resolvedConnectors), bounds.width > 0, bounds.height > 0 {
            let vr = viewRect(bounds)
            for kind in HandleKind.allCases {
                let p = CGPoint(x: vr.minX + vr.width * kind.unit.x, y: vr.minY + vr.height * kind.unit.y)
                if p.distance(to: viewPoint) <= 16 {
                    return .handle(kind)
                }
            }
        }

        // 2. Waypoint handles of selected manual connectors
        let resolved = model.resolvedConnectors
        for id in model.selection {
            guard let connector = model.document.connector(withID: id),
                  case .orthogonalManual(let waypoints) = connector.routing else { continue }
            for (i, p) in waypoints.enumerated() {
                if toView(p).distance(to: viewPoint) <= 14 {
                    return .waypoint(WaypointRef(connectorID: id, index: i + 1))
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
                    if let inner = hit(in: group.children.reversed(), at: canvasPoint, viewPoint: viewPoint, resolved: resolved, model: model) {
                        return inner
                    }
                } else if let frame = DocumentEditing.frame(of: group.id, in: model.document, resolved: resolved),
                          frame.expanded(by: 2 / model.zoom).contains(canvasPoint) {
                    return .shape(group.id)
                }
            case .connector(let connector):
                guard let r = resolved[connector.id] else { continue }
                let tolerance = max(8, 10 / model.zoom)
                if PolylineMath.distance(from: canvasPoint, toPolyline: r.points) <= tolerance {
                    return .connector(connector.id)
                }
                if let label = connector.label {
                    let anchor = ConnectionResolver.labelAnchor(for: r, position: label.position)
                    let lb = DocumentRenderer.labelBounds(for: label, anchor: anchor).expanded(by: 4 / model.zoom)
                    if lb.contains(canvasPoint) {
                        return .connector(connector.id)
                    }
                }
            }
        }
        return .none
    }

    private func hit(in list: ReversedCollection<[Graphic]>, at canvasPoint: CGPoint, viewPoint: CGPoint, resolved: [UUID: ResolvedConnector], model: EditorModel) -> HitResult? {
        for graphic in list {
            switch graphic {
            case .shape(let shape):
                if shape.frame.expanded(by: 2 / model.zoom).contains(canvasPoint) { return .shape(shape.id) }
            case .group(let group):
                if model.groupStack.contains(group.id) {
                    if let inner = hit(in: group.children.reversed(), at: canvasPoint, viewPoint: viewPoint, resolved: resolved, model: model) { return inner }
                } else if let frame = DocumentEditing.frame(of: group.id, in: model.document, resolved: resolved), frame.expanded(by: 2 / model.zoom).contains(canvasPoint) {
                    return .shape(group.id)
                }
            case .connector(let connector):
                guard let r = resolved[connector.id] else { continue }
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

    @objc private func handleSingleTap(_ gesture: UITapGestureRecognizer) {
        guard let model else { return }
        let vp = gesture.location(in: self)
        let cp = toCanvas(vp)

        if model.eyedropperActive {
            if let id = shapeHit(at: vp) {
                if model.eyedropperPick(shapeID: id) { setNeedsDisplay(); return }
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
            setNeedsDisplay()
            return
        case .shape:
            switch hit(at: vp) {
            case .shape(let id), .connector(let id):
                model.select(id)
            case .none:
                let size: CGSize
                switch model.shapeToolKind {
                case .swimlaneHorizontal, .swimlaneVertical: size = CGSize(width: 280, height: 180)
                default: size = CGSize(width: 140, height: 64)
                }
                let rect = CGRect(x: cp.x - size.width / 2, y: cp.y - size.height / 2, width: size.width, height: size.height)
                model.addShape(kind: model.shapeToolKind.shapeKind, frame: rect)
            default: break
            }
            setNeedsDisplay()
            return
        case .connector, .hand:
            break
        case .select:
            break
        }

        if model.tool == .select {
            switch hit(at: vp) {
            case .shape(let id):
                model.select(id)
            case .connector(let id):
                model.select(id)
            case .none:
                model.clearSelection()
            default:
                break
            }
        }
        setNeedsDisplay()
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        guard let model else { return }
        let vp = gesture.location(in: self)
        switch hit(at: vp) {
        case .shape(let id):
            if model.document.group(withID: id) != nil {
                model.enterGroup(id)
            } else if model.document.shape(withID: id) != nil {
                model.beginTextEditing(shapeID: id)
            }
        case .connector(let id):
            model.beginLabelEditing(connectorID: id)
        case .none:
            model.zoomBy(1.5, anchorViewPoint: vp)
        default:
            break
        }
        setNeedsDisplay()
    }

    // MARK: Pinch / pan gestures

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        guard let model else { return }
        switch gesture.state {
        case .began, .changed:
            let anchor = gesture.location(in: self)
            let factor = gesture.scale
            gesture.scale = 1
            if factor.isFinite && factor > 0 {
                model.zoomBy(factor, anchorViewPoint: anchor)
                setNeedsDisplay()
            }
        default:
            break
        }
    }

    @objc private func handleTwoFingerPan(_ gesture: UIPanGestureRecognizer) {
        guard let model else { return }
        let t = gesture.translation(in: self)
        gesture.setTranslation(.zero, in: self)
        model.pan = CGPoint(x: model.pan.x - t.x / model.zoom, y: model.pan.y - t.y / model.zoom)
        setNeedsDisplay()
    }

    // MARK: One finger pan (editing gestures)

    @objc private func handleOneFingerPan(_ gesture: UIPanGestureRecognizer) {
        guard let model else { return }
        let vp = gesture.location(in: self)
        switch gesture.state {
        case .began:
            if model.textEditTarget != nil {
                model.commitTextEditing()
            }
            pointerCanvas = toCanvas(vp)
            beginDrag(at: vp)
        case .changed:
            let cp = toCanvas(vp)
            pointerCanvas = cp
            updateDrag(at: vp, canvasPoint: cp)
        case .ended:
            let cp = toCanvas(vp)
            endDrag(at: vp, canvasPoint: cp, cancelled: false)
        case .cancelled, .failed:
            let cp = toCanvas(vp)
            endDrag(at: vp, canvasPoint: cp, cancelled: true)
        default:
            break
        }
        setNeedsDisplay()
    }

    private func beginDrag(at vp: CGPoint) {
        guard let model else { return }
        let cp = toCanvas(vp)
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
                if !model.selection.contains(id) { model.select(id) }
                model.selectedWaypoint = nil
                let ids = DocumentEditing.topLevelSelection(model.selection, in: model.document)
                guard let bbox = DocumentEditing.boundingBox(of: ids, in: model.document, resolved: model.resolvedConnectors) else { return }
                let key = "drag-" + ids.map(\.uuidString).sorted().joined(separator: ",")
                drag = .moveSelection(ids: ids, startCanvas: cp, bbox: bbox, lastDelta: .zero, mergeKey: key)
            case .connector(let id):
                if !model.selection.contains(id) { model.select(id) }
                drag = .none
            case .none:
                drag = .marquee(startView: vp, currentView: vp)
            }
        case .shape:
            drag = .drawShape(kind: model.shapeToolKind.shapeKind, startCanvas: cp, currentCanvas: cp)
        case .text:
            drag = .drawShape(kind: .textBlock, startCanvas: cp, currentCanvas: cp)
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
            var newRect = resizedRect(from: originalBounds, handle: handle, delta: delta)
            if let shapeID {
                model.resizeShape(id: shapeID, to: newRect, mergeKey: "resize-\(shapeID.uuidString)")
            } else {
                model.scaleSelection(ids: scaleIDs, from: currentBounds, to: newRect, mergeKey: "scale-" + scaleIDs.map(\.uuidString).sorted().joined(separator: ","))
            }
            drag = .resizeHandle(handle: handle, shapeID: shapeID, scaleIDs: scaleIDs, originalBounds: originalBounds, currentBounds: newRect, startCanvas: startCanvas)

        case .moveWaypoint(let ref):
            model.moveWaypoint(of: ref.connectorID, at: ref.index - 1, to: cp)

        case .drawShape(let kind, let startCanvas, _):
            drag = .drawShape(kind: kind, startCanvas: startCanvas, currentCanvas: cp)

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
            pointerCanvas = nil
        }
        guard !cancelled else { return }

        switch drag {
        case .marquee(let start, let current):
            let a = toCanvas(start)
            let b = cp
            let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
            if rect.width < 4 && rect.height < 4 { return }
            let ids = marqueeSelection(in: rect, model: model)
            if !ids.isEmpty {
                model.selection = ids
            } else {
                model.clearSelection()
            }

        case .drawShape(let kind, let startCanvas, _):
            var rect = CGRect(x: min(startCanvas.x, cp.x), y: min(startCanvas.y, cp.y), width: abs(cp.x - startCanvas.x), height: abs(cp.y - startCanvas.y))
            if rect.width < 8 && rect.height < 8 {
                // Tap-like drag: default size centered at start.
                let size: CGSize
                switch kind {
                case .textBlock: size = CGSize(width: 120, height: 36)
                case .swimlane: size = CGSize(width: 280, height: 180)
                case .image: size = CGSize(width: 160, height: 120)
                default: size = CGSize(width: 140, height: 64)
                }
                rect = CGRect(x: startCanvas.x - size.width / 2, y: startCanvas.y - size.height / 2, width: size.width, height: size.height)
            }
            if let id = model.addShape(kind: kind, frame: rect) {
                if case .textBlock = kind {
                    model.beginTextEditing(shapeID: id)
                }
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

    override var keyCommands: [UIKeyCommand]? {
        guard let model else { return nil }
        if model.textEditTarget != nil { return nil }
        var commands: [UIKeyCommand] = []

        for command in ShortcutCommand.allCases {
            let key = model.shortcuts.key(for: command)
            commands.append(makeKeyCommand(key: key, title: command.title))
            for alias in command.aliases {
                commands.append(makeKeyCommand(key: alias, title: command.title))
            }
        }

        // Arrow keys nudge (fixed)
        for input in [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow, UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow] {
            let cmd = UIKeyCommand(title: "方向键移动", action: #selector(handleArrowKey(_:)), input: input, modifierFlags: [])
            cmd.wantsPriorityOverSystemBehavior = true
            commands.append(cmd)
        }
        // Backspace alias for delete
        let backspace = UIKeyCommand(title: "删除", action: #selector(handleShortcutKey(_:)), input: "\u{8}", modifierFlags: [])
        commands.append(backspace)
        // Escape: exit group / clear selection
        let escape = UIKeyCommand(title: "返回上一层 / 取消选择", action: #selector(handleEscapeKey(_:)), input: UIKeyCommand.inputEscape, modifierFlags: [])
        commands.append(escape)

        return commands
    }

    private func makeKeyCommand(key: ShortcutKey, title: String) -> UIKeyCommand {
        let command = UIKeyCommand(title: title, action: #selector(handleShortcutKey(_:)), input: key.uiInput, modifierFlags: key.uiFlags)
        command.discoverabilityTitle = "\(title)  \(key.display)"
        return command
    }

    @objc private func handleShortcutKey(_ sender: UIKeyCommand) {
        guard let model, let input = sender.input else { return }
        let key = ShortcutKey.fromUIKit(input: input, flags: sender.modifierFlags)
        guard let command = model.shortcuts.command(for: key) else { return }
        execute(command)
    }

    @objc private func handleArrowKey(_ sender: UIKeyCommand) {
        guard let model else { return }
        let step = EditorModel.nudgeStep
        switch sender.input {
        case UIKeyCommand.inputUpArrow: model.nudgeSelection(dx: 0, dy: -step)
        case UIKeyCommand.inputDownArrow: model.nudgeSelection(dx: 0, dy: step)
        case UIKeyCommand.inputLeftArrow: model.nudgeSelection(dx: -step, dy: 0)
        case UIKeyCommand.inputRightArrow: model.nudgeSelection(dx: step, dy: 0)
        default: break
        }
        setNeedsDisplay()
    }

    @objc private func handleEscapeKey(_ sender: UIKeyCommand) {
        guard let model else { return }
        if !model.groupStack.isEmpty {
            model.exitGroup()
        } else {
            model.clearSelection()
        }
        setNeedsDisplay()
    }

    private func execute(_ command: ShortcutCommand) {
        guard let model else { return }
        switch command {
        case .toolSelect: model.tool = .select
        case .toolShape: model.tool = .shape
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
        case .paste: model.paste()
        case .selectAll: model.selectAll()
        case .group: model.groupSelection()
        case .ungroup: model.ungroupSelection()
        case .zoomIn: model.zoomIn()
        case .zoomOut: model.zoomOut()
        case .zoomActualSize: model.zoomActualSize()
        case .zoomToFit: model.zoomToFit()
        case .bringForward: model.reorderSelection(.bringForward)
        case .sendBackward: model.reorderSelection(.sendBackward)
        case .bringToFront: model.reorderSelection(.bringToFront)
        case .sendToBack: model.reorderSelection(.sendToBack)
        }
        setNeedsDisplay()
    }
}

// MARK: - Gesture simultaneous recognition

extension CanvasUIView: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        let pair = [gestureRecognizer, otherGestureRecognizer]
        let isPinch = pair.contains { $0 is UIPinchGestureRecognizer }
        let panCount = pair.filter { $0 is UIPanGestureRecognizer }.count
        if isPinch && panCount == 1 {
            if let pan = pair.compactMap({ $0 as? UIPanGestureRecognizer }).first {
                return pan.minimumNumberOfTouches >= 2
            }
        }
        return false
    }
}

// MARK: - Context menu (long press / right click)

extension CanvasUIView: UIContextMenuInteractionDelegate {
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let model else { return nil }
        let result = hit(at: location)
        switch result {
        case .shape(let id), .connector(let id):
            if !model.selection.contains(id) { model.select(id) }
        default:
            break
        }
        let actions = buildContextMenuActions(model: model, hit: result)
        guard !actions.isEmpty else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            UIMenu(title: "", children: actions)
        }
    }

    private func buildContextMenuActions(model: EditorModel, hit: HitResult) -> [UIMenuElement] {
        var items: [UIMenuElement] = []
        let hasSelection = !model.selection.isEmpty

        if hasSelection {
            if let shapeID = model.selection.first(where: { model.document.shape(withID: $0) != nil }) {
                items.append(UIAction(title: "编辑文字", image: UIImage(systemName: "pencil")) { [weak self] _ in
                    model.beginTextEditing(shapeID: shapeID)
                    self?.window?.endEditing(true)
                })
            }
            if let connectorID = model.selection.first(where: { model.document.connector(withID: $0) != nil }) {
                if let connector = model.document.connector(withID: connectorID) {
                    if connector.label == nil {
                        items.append(UIAction(title: "添加文字标签", image: UIImage(systemName: "tag")) { _ in
                            model.beginLabelEditing(connectorID: connectorID)
                        })
                    } else {
                        items.append(UIAction(title: "编辑文字标签", image: UIImage(systemName: "tag")) { _ in
                            model.beginLabelEditing(connectorID: connectorID)
                        })
                        items.append(UIAction(title: "删除文字标签", image: UIImage(systemName: "tag.slash")) { _ in
                            model.selection = [connectorID]
                            model.removeConnectorLabel()
                        })
                    }
                }
            }
            items.append(UIAction(title: "复制克隆  D", image: UIImage(systemName: "plus.square.on.square")) { _ in
                model.duplicateSelection()
            })
            items.append(UIAction(title: "复制", image: UIImage(systemName: "doc.on.doc")) { _ in model.copySelection() })
            items.append(UIAction(title: "剪切", image: UIImage(systemName: "scissors")) { _ in model.cutSelection() })
            items.append(UIAction(title: "删除", image: UIImage(systemName: "trash")) { _ in model.deleteSelection() })

            if model.editableShapeIDs.isEmpty == false {
                items.append(UIAction(title: "复制样式", image: UIImage(systemName: "paintbrush")) { _ in model.copyStyle() })
                if model.canPasteStyle {
                    items.append(UIAction(title: "粘贴样式", image: UIImage(systemName: "paintbrush.pointed")) { _ in model.pasteStyle() })
                }
            }
            if model.selectedConnectors.isEmpty == false, model.canPasteStyle {
                items.append(UIAction(title: "粘贴样式", image: UIImage(systemName: "paintbrush.pointed")) { _ in model.pasteStyle() })
            }

            items.append(UIAction(title: "创建分组", image: UIImage(systemName: "square.on.square.dashed")) { _ in model.groupSelection() })
            if model.canUngroup {
                items.append(UIAction(title: "解散分组", image: UIImage(systemName: "square.on.square")) { _ in model.ungroupSelection() })
            }
            items.append(UIAction(title: "置顶", image: UIImage(systemName: "square.3.layers.3d.top.filled")) { _ in model.reorderSelection(.bringToFront) })
            items.append(UIAction(title: "置底", image: UIImage(systemName: "square.3.layers.3d.bottom.filled")) { _ in model.reorderSelection(.sendToBack) })
        } else {
            if model.canPaste {
                items.append(UIAction(title: "粘贴", image: UIImage(systemName: "doc.on.clipboard")) { _ in model.paste() })
            }
            items.append(UIAction(title: "全选", image: UIImage(systemName: "checkmark.circle")) { _ in model.selectAll() })
            items.append(UIAction(title: "缩放以适应内容", image: UIImage(systemName: "arrow.up.left.and.arrow.down.right")) { _ in model.zoomToFit() })
        }
        return items
    }
}
