import Foundation
import CoreGraphics
import CoreText
import ImageIO

/// Cross-platform (iOS + macOS) CoreGraphics/CoreText renderer for `OmniDocument`.
/// Used by both the on-screen canvas (app) and the PNG exporter.
///
/// Coordinate convention: every drawing routine expects the caller's `CGContext` to be in
/// **UIKit-style orientation** — canvas coordinates grow to the right and **downward**
/// (top-left origin). Text and images are flipped locally so they appear upright in that space.
public enum DocumentRenderer {

    // MARK: - Bounds

    /// Canvas-coordinate bounds of all renderable content (shapes, connectors, labels, strokes, shadows), or nil when empty.
    public static func contentBounds(document: OmniDocument, resolved: [UUID: ResolvedConnector]? = nil) -> CGRect? {
        let resolvedMap = resolved ?? ConnectionResolver.resolve(document: document)
        var result = CGRect.null
        for layer in document.allLeafLayers() {
            for graphic in layer.objects {
                if let rect = graphicContentBounds(graphic, resolved: resolvedMap) {
                    result = result.unionNonEmpty(rect)
                }
            }
        }
        return result.isNull ? nil : result
    }

    /// Bounds of the given graphic ids. For `area == .selection` export (A2.1).
    /// A group id includes all of its descendants (including nested groups).
    public static func bounds(of ids: Set<UUID>, document: OmniDocument, resolved: [UUID: ResolvedConnector]? = nil) -> CGRect? {
        guard !ids.isEmpty else { return nil }
        let resolvedMap = resolved ?? ConnectionResolver.resolve(document: document)
        var result = CGRect.null

        func visit(_ graphics: [Graphic]) {
            for graphic in graphics {
                switch graphic {
                case .group(let group):
                    if ids.contains(group.id) {
                        if let rect = groupContentBounds(group, resolved: resolvedMap) {
                            result = result.unionNonEmpty(rect)
                        }
                    } else {
                        visit(group.children)
                    }
                case .shape, .connector:
                    if ids.contains(graphic.id), let rect = graphicContentBounds(graphic, resolved: resolvedMap) {
                        result = result.unionNonEmpty(rect)
                    }
                }
            }
        }

        for layer in document.allLeafLayers() {
            visit(layer.objects)
        }
        return result.isNull ? nil : result
    }

    /// Bounds contributed by one graphic (recursing into groups).
    private static func graphicContentBounds(_ graphic: Graphic, resolved: [UUID: ResolvedConnector]) -> CGRect? {
        switch graphic {
        case .shape(let shape):
            return shapeContentBounds(shape)
        case .connector(let connector):
            guard let resolvedConnector = resolved[connector.id] else { return nil }
            return connectorContentBounds(connector, resolved: resolvedConnector)
        case .group(let group):
            return groupContentBounds(group, resolved: resolved)
        }
    }

    private static func groupContentBounds(_ group: GroupObject, resolved: [UUID: ResolvedConnector]) -> CGRect? {
        var result = CGRect.null
        func visit(_ graphics: [Graphic]) {
            for graphic in graphics {
                if let rect = graphicContentBounds(graphic, resolved: resolved) {
                    result = result.unionNonEmpty(rect)
                }
            }
        }
        visit(group.children)
        return result.isNull ? nil : result
    }

    /// Frame expanded by half the stroke width plus the shadow's blur and offset reach.
    private static func shapeContentBounds(_ shape: ShapeObject) -> CGRect {
        var rect = shape.frame.standardized
        var expansion = max(0, CGFloat(shape.stroke?.width ?? 0)) / 2
        if let shadow = shape.shadow {
            let blur = max(0, CGFloat(shadow.blur)) / 2
            let offset = max(abs(CGFloat(shadow.offsetX)), abs(CGFloat(shadow.offsetY)))
            expansion += blur + offset
        }
        if expansion > 0 {
            rect = rect.expanded(by: expansion)
        }
        return rect
    }

    private static func connectorContentBounds(_ connector: ConnectorObject, resolved: ResolvedConnector) -> CGRect? {
        var result = CGRect.null

        if let polylineBox = CGRect(bounding: resolved.points) {
            let strokeWidth = max(0, CGFloat(connector.style.stroke.width))
            let expansion = strokeWidth / 2 + arrowLength(lineWidth: connectorLineWidth(connector))
            result = result.unionNonEmpty(polylineBox.expanded(by: expansion))
        }

        for label in connector.labels where !label.text.isEmpty {
            let anchor = ConnectionResolver.labelAnchor(for: resolved, position: label.position)
            result = result.unionNonEmpty(labelBounds(for: label, anchor: anchor))
        }

        return result.isNull ? nil : result
    }

    // MARK: - Drawing

    /// Draw the whole document into `context` in **canvas coordinates**.
    /// The caller sets up the CTM (translation / scale) before calling.
    /// Order: leaf layers in document order; inside a layer, graphics in array order (later = on top).
    public static func draw(document: OmniDocument, in context: CGContext, resolved: [UUID: ResolvedConnector]? = nil) {
        draw(document: document, in: context, resolved: resolved, includingOnly: nil)
    }

    /// Draw the document into `context`, optionally restricted to a subset of graphics (A2.1 selection export).
    /// - When `ids` is `nil`, everything is drawn.
    /// - When `ids` is non-nil, shapes and connectors are drawn only if their id is in `ids`.
    ///   A group whose id is in `ids` is drawn entirely; otherwise only its selected descendants are drawn.
    public static func draw(
        document: OmniDocument,
        in context: CGContext,
        resolved: [UUID: ResolvedConnector]? = nil,
        includingOnly ids: Set<UUID>?
    ) {
        let resolvedMap = resolved ?? ConnectionResolver.resolve(document: document)
        for layer in document.allLeafLayers() {
            drawGraphics(layer.objects, in: context, resolved: resolvedMap, includingOnly: ids)
        }
    }

    private static func drawGraphics(
        _ graphics: [Graphic],
        in context: CGContext,
        resolved: [UUID: ResolvedConnector],
        includingOnly ids: Set<UUID>?
    ) {
        for graphic in graphics {
            switch graphic {
            case .shape(let shape):
                if let ids, !ids.contains(shape.id) { continue }
                drawShape(shape, in: context)
            case .connector(let connector):
                if let ids, !ids.contains(connector.id) { continue }
                if let resolvedConnector = resolved[connector.id] {
                    drawConnector(connector, resolved: resolvedConnector, in: context)
                }
            case .group(let group):
                if let ids, !ids.contains(group.id) {
                    drawGraphics(group.children, in: context, resolved: resolved, includingOnly: ids)
                } else {
                    drawGraphics(group.children, in: context, resolved: resolved, includingOnly: nil)
                }
            }
        }
    }

    /// Draw one shape (rectangle / roundedRectangle / diamond / textBlock / swimlane / image) with fill, stroke,
    /// corner radius, opacity, shadow, and its text.
    public static func drawShape(_ shape: ShapeObject, in context: CGContext) {
        let frame = shape.frame.standardized
        guard frame.width > 0, frame.height > 0 else { return }

        context.saveGState()
        defer { context.restoreGState() }
        context.setAlpha(CGFloat(clampUnit(shape.opacity)))

        switch shape.kind {
        case .swimlane(let orientation):
            drawSwimlane(shape, frame: frame, orientation: orientation, in: context)
        case .image:
            drawImageShape(shape, frame: frame, in: context)
        case .rectangle, .roundedRectangle, .diamond, .textBlock:
            let path = shapePath(kind: shape.kind, frame: frame, cornerRadius: CGFloat(max(0, shape.cornerRadius)))
            fillShape(path: path, shape: shape, in: context)
            strokeShape(path: path, stroke: shape.stroke, in: context)
            if !shape.text.isEmpty {
                let textRect = CGRect(x: frame.minX + 4, y: frame.minY, width: frame.width - 8, height: frame.height)
                if textRect.width > 0 {
                    drawText(shape.text, style: shape.textStyle, in: textRect, in: context)
                }
            }
        }
    }

    /// Draw one connector polyline: stroke (dash, corner radius, opacity), start/end arrows (none / filled),
    /// and its label if present (at one of the three formal anchor positions, E7).
    public static func drawConnector(_ connector: ConnectorObject, resolved: ResolvedConnector, in context: CGContext) {
        let style = connector.style
        let lineWidth = connectorLineWidth(connector)
        let points = resolved.points

        context.saveGState()
        defer { context.restoreGState() }
        context.setAlpha(CGFloat(clampUnit(style.opacity)))

        if points.count >= 2 {
            let hasStartArrow = style.startArrow == .filled
            let hasEndArrow = style.endArrow == .filled
            let arrowLen = arrowLength(lineWidth: lineWidth)

            // Trim the stroked polyline under filled arrows so the round line cap does not poke
            // out past the arrow tip; the arrow tips stay exactly on the resolved endpoints.
            var strokePoints = points
            var startTrim: CGFloat = hasStartArrow ? arrowLen : 0
            var endTrim: CGFloat = hasEndArrow ? arrowLen : 0
            if points.count == 2 {
                let segLen = points[0].distance(to: points[1])
                if startTrim + endTrim > segLen {
                    startTrim = min(startTrim, segLen / 2)
                    endTrim = min(endTrim, segLen / 2)
                }
            }
            strokePoints = trimPolyline(strokePoints, fromStart: startTrim, fromEnd: endTrim)

            let cornerRadius = CGFloat(max(0, style.stroke.cornerRadius))
            let path: CGPath
            if cornerRadius > 0 {
                path = roundedPolylinePath(points: strokePoints, radius: cornerRadius)
            } else {
                path = sharpPolylinePath(points: strokePoints)
            }

            context.saveGState()
            context.addPath(path)
            context.setStrokeColor(style.stroke.color.cgColor)
            context.setLineWidth(lineWidth)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            applyDash(style.stroke.dash, to: context)
            context.strokePath()
            context.restoreGState()

            if hasEndArrow {
                let tip = points[points.count - 1]
                let direction = connectorEndDirection(points)
                drawArrow(tip: tip, direction: direction, lineWidth: lineWidth, color: style.stroke.color, in: context)
            }
            if hasStartArrow {
                let tip = points[0]
                let direction = connectorStartDirection(points)
                drawArrow(tip: tip, direction: direction, lineWidth: lineWidth, color: style.stroke.color, in: context)
            }
        }

        for label in connector.labels where !label.text.isEmpty {
            let anchor = ConnectionResolver.labelAnchor(for: resolved, position: label.position)
            drawConnectorLabel(label, anchor: anchor, in: context)
        }
    }

    /// Draw a connector label centered on `anchor` with a solid background plate for legibility.
    public static func drawConnectorLabel(_ label: ConnectorLabel, anchor: CGPoint, in context: CGContext) {
        let rect = labelBounds(for: label, anchor: anchor)
        let radius = min(3, min(rect.width, rect.height) / 2)
        let plate = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

        context.saveGState()
        defer { context.restoreGState() }

        // Plate: white with alpha 0.92.
        context.addPath(plate)
        context.setFillColor(RGBAColor(white: 1, alpha: 0.92).cgColor)
        context.fillPath()

        // Thin light-gray border.
        context.addPath(plate)
        context.setStrokeColor(RGBAColor(white: 0.78, alpha: 1).cgColor)
        context.setLineWidth(0.5)
        context.strokePath()

        if !label.text.isEmpty {
            drawText(label.text, style: label.textStyle, in: rect.insetBy(dx: 2, dy: 2), in: context)
        }
    }

    /// Draw wrapped/centered/vertically-aligned text inside `rect`.
    public static func drawText(_ text: String, style: TextStyle, in rect: CGRect, in context: CGContext) {
        guard !text.isEmpty, rect.width > 0, rect.height > 0 else { return }

        let measured = textSize(for: text, style: style, maxWidth: rect.width)
        guard measured.height > 0 else { return }

        let textHeight = min(measured.height, rect.height)
        let yOffset: CGFloat
        switch style.verticalAlignment {
        case .top:
            yOffset = 0
        case .middle:
            yOffset = (rect.height - textHeight) / 2
        case .bottom:
            yOffset = rect.height - textHeight
        }

        let drawRect = CGRect(x: rect.minX, y: rect.minY + yOffset, width: rect.width, height: textHeight)
        guard drawRect.width > 0, drawRect.height > 0 else { return }

        let attributed = attributedString(for: text, style: style)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)

        context.saveGState()
        defer { context.restoreGState() }

        // The context is y-down (UIKit-style). Flip locally around the draw rect so CoreText lays
        // the frame out with its top edge at `drawRect.minY` and glyphs upright on screen.
        context.textMatrix = .identity
        context.translateBy(x: drawRect.minX, y: drawRect.maxY)
        context.scaleBy(x: 1, y: -1)

        let path = CGPath(rect: CGRect(x: 0, y: 0, width: drawRect.width, height: drawRect.height), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
        CTFrameDraw(frame, context)
    }

    // MARK: - Measurement

    /// Measure text size. When `maxWidth` is non-nil, text wraps within that width.
    public static func textSize(for text: String, style: TextStyle, maxWidth: CGFloat? = nil) -> CGSize {
        guard !text.isEmpty else { return .zero }

        let widthLimit: CGFloat
        if let maxWidth {
            guard maxWidth.isFinite, maxWidth > 0 else { return .zero }
            widthLimit = maxWidth
        } else {
            // Natural (single-line-ish) width; explicit newlines still break lines.
            widthLimit = 10_000
        }

        let attributed = attributedString(for: text, style: style)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        var fitRange = CFRange(location: 0, length: 0)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: 0),
            nil,
            CGSize(width: widthLimit, height: 1_000_000),
            &fitRange
        )
        guard suggested.width.isFinite, suggested.height.isFinite else { return .zero }
        return CGSize(width: max(0, ceil(suggested.width)), height: max(0, ceil(suggested.height)))
    }

    /// Bounding rect of a connector label centered on `anchor` (used for hit-testing & bounds).
    public static func labelBounds(for label: ConnectorLabel, anchor: CGPoint) -> CGRect {
        let size = textSize(for: label.text, style: label.textStyle, maxWidth: nil)
        let width = size.width + 8   // 4pt horizontal padding each side
        let height = size.height + 4 // 2pt vertical padding each side
        return CGRect(x: anchor.x - width / 2, y: anchor.y - height / 2, width: width, height: height)
    }

    // MARK: - Text helpers (internal)

    /// Build the CoreText attributed string used for both measurement and drawing.
    static func attributedString(for text: String, style: TextStyle) -> NSAttributedString {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font(for: style),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): style.color.cgColor,
            NSAttributedString.Key(kCTUnderlineStyleAttributeName as String): NSNumber(value: style.isUnderlined ? CTUnderlineStyle.single.rawValue : 0),
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraphStyle(for: style.horizontalAlignment)
        ]
        return NSAttributedString(string: text, attributes: attributes)
    }

    private static func paragraphStyle(for alignment: TextHorizontalAlignment) -> CTParagraphStyle {
        var ctAlignment: CTTextAlignment
        switch alignment {
        case .left: ctAlignment = .left
        case .center: ctAlignment = .center
        case .right: ctAlignment = .right
        }
        var lineBreakMode: CTLineBreakMode = .byWordWrapping

        return withUnsafePointer(to: &ctAlignment) { alignmentPtr in
            withUnsafePointer(to: &lineBreakMode) { lineBreakPtr in
                var settings = [
                    CTParagraphStyleSetting(
                        spec: .alignment,
                        valueSize: MemoryLayout<CTTextAlignment>.size,
                        value: UnsafeRawPointer(alignmentPtr)
                    ),
                    CTParagraphStyleSetting(
                        spec: .lineBreakMode,
                        valueSize: MemoryLayout<CTLineBreakMode>.size,
                        value: UnsafeRawPointer(lineBreakPtr)
                    )
                ]
                return CTParagraphStyleCreate(&settings, settings.count)
            }
        }
    }

    // MARK: - Shape drawing helpers

    private static func drawSwimlane(_ shape: ShapeObject, frame: CGRect, orientation: SwimlaneOrientation, in context: CGContext) {
        let cornerRadius = CGFloat(max(0, shape.cornerRadius))
        let bodyPath = CGPath(
            roundedRect: frame,
            cornerWidth: min(cornerRadius, min(frame.width, frame.height) / 2),
            cornerHeight: min(cornerRadius, min(frame.width, frame.height) / 2),
            transform: nil
        )

        // Body fill (with shadow) and stroke.
        fillShape(path: bodyPath, shape: shape, in: context)
        strokeShape(path: bodyPath, stroke: shape.stroke, in: context)

        // Header band.
        let headerSize = CGFloat(max(0, shape.swimlaneHeaderSize))
        let headerRect: CGRect
        switch orientation {
        case .horizontal:
            let h = min(headerSize, frame.height)
            headerRect = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: h)
        case .vertical:
            let w = min(headerSize, frame.width)
            headerRect = CGRect(x: frame.minX, y: frame.minY, width: w, height: frame.height)
        }
        guard headerRect.width > 0, headerRect.height > 0 else { return }

        let headerPath = headerBandPath(frame: frame, headerRect: headerRect, orientation: orientation, cornerRadius: cornerRadius)
        if let headerFill = shape.swimlaneHeaderFill.color {
            context.saveGState()
            context.addPath(headerPath)
            context.setFillColor(headerFill.cgColor)
            context.fillPath()
            context.restoreGState()
        }
        strokeShape(path: headerPath, stroke: shape.stroke, in: context)

        // Title text lives in the header band only; the body carries no text.
        if !shape.text.isEmpty {
            let textRect = CGRect(x: headerRect.minX + 4, y: headerRect.minY, width: headerRect.width - 8, height: headerRect.height)
            if textRect.width > 0 {
                drawText(shape.text, style: shape.textStyle, in: textRect, in: context)
            }
        }
    }

    /// Outline of the swimlane header band with the outer corners rounded to match the body.
    private static func headerBandPath(frame: CGRect, headerRect: CGRect, orientation: SwimlaneOrientation, cornerRadius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        switch orientation {
        case .horizontal:
            let top = frame.minY
            let bottom = frame.minY + headerRect.height
            let r = min(cornerRadius, headerRect.height / 2, frame.width / 2)
            path.move(to: CGPoint(x: frame.minX + r, y: top))
            path.addLine(to: CGPoint(x: frame.maxX - r, y: top))
            if r > 0 {
                path.addQuadCurve(to: CGPoint(x: frame.maxX, y: top + r), control: CGPoint(x: frame.maxX, y: top))
            }
            path.addLine(to: CGPoint(x: frame.maxX, y: bottom))
            path.addLine(to: CGPoint(x: frame.minX, y: bottom))
            if r > 0 {
                path.addLine(to: CGPoint(x: frame.minX, y: top + r))
                path.addQuadCurve(to: CGPoint(x: frame.minX + r, y: top), control: CGPoint(x: frame.minX, y: top))
            } else {
                path.addLine(to: CGPoint(x: frame.minX, y: top))
            }
            path.closeSubpath()
        case .vertical:
            let left = frame.minX
            let right = frame.minX + headerRect.width
            let r = min(cornerRadius, headerRect.width / 2, frame.height / 2)
            path.move(to: CGPoint(x: left + r, y: frame.minY))
            path.addLine(to: CGPoint(x: right, y: frame.minY))
            path.addLine(to: CGPoint(x: right, y: frame.maxY))
            path.addLine(to: CGPoint(x: left + r, y: frame.maxY))
            if r > 0 {
                path.addQuadCurve(to: CGPoint(x: left, y: frame.maxY - r), control: CGPoint(x: left, y: frame.maxY))
                path.addLine(to: CGPoint(x: left, y: frame.minY + r))
                path.addQuadCurve(to: CGPoint(x: left + r, y: frame.minY), control: CGPoint(x: left, y: frame.minY))
            } else {
                path.addLine(to: CGPoint(x: left, y: frame.minY))
            }
            path.closeSubpath()
        }
        return path
    }

    private static func drawImageShape(_ shape: ShapeObject, frame: CGRect, in context: CGContext) {
        let cornerRadius = CGFloat(max(0, shape.cornerRadius))
        let framePath = shapePath(kind: .rectangle, frame: frame, cornerRadius: cornerRadius)

        // Fill (usually .none for images; honoured if set).
        fillShape(path: framePath, shape: shape, in: context)

        if let data = shape.imageData, let image = decodeImage(from: data), image.width > 0, image.height > 0 {
            let drawRect = aspectFitRect(imageSize: CGSize(width: image.width, height: image.height), in: frame)
            context.saveGState()
            if cornerRadius > 0 {
                context.addPath(framePath)
                context.clip()
            }
            // Flip locally around the image rect: the context is y-down while CGContextDrawImage
            // places the image's top row at maxY of the target rect in user space.
            context.translateBy(x: drawRect.minX, y: drawRect.maxY)
            context.scaleBy(x: 1, y: -1)
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: drawRect.width, height: drawRect.height))
            context.restoreGState()
        }

        strokeShape(path: framePath, stroke: shape.stroke, in: context)
    }

    private static func decodeImage(from data: Data) -> CGImage? {
        guard !data.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func aspectFitRect(imageSize: CGSize, in frame: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return frame }
        let factor = min(frame.width / imageSize.width, frame.height / imageSize.height)
        let width = imageSize.width * factor
        let height = imageSize.height * factor
        return CGRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height)
    }

    /// Path for a basic shape kind in canvas coordinates (y-down).
    private static func shapePath(kind: ShapeKind, frame: CGRect, cornerRadius: CGFloat) -> CGPath {
        switch kind {
        case .diamond:
            let path = CGMutablePath()
            path.move(to: CGPoint(x: frame.midX, y: frame.minY))     // top
            path.addLine(to: CGPoint(x: frame.maxX, y: frame.midY))  // right
            path.addLine(to: CGPoint(x: frame.midX, y: frame.maxY))  // bottom
            path.addLine(to: CGPoint(x: frame.minX, y: frame.midY))  // left
            path.closeSubpath()
            return path
        case .rectangle, .roundedRectangle, .textBlock, .swimlane, .image:
            let radius = min(max(0, cornerRadius), min(frame.width, frame.height) / 2)
            return CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
    }

    /// Fill `path` with the shape's fill colour, applying the shape's shadow to the fill only.
    private static func fillShape(path: CGPath, shape: ShapeObject, in context: CGContext) {
        guard let fillColor = shape.fill.color else { return }
        context.saveGState()
        if let shadow = shape.shadow {
            // CGContext shadow offsets/blur are expressed in base-space device pixels (not user
            // space), so map the canvas-space shadow through the current CTM's linear part:
            // this keeps the shadow direction/size identical at any zoom or export scale.
            let ctm = context.ctm
            let dx = CGFloat(shadow.offsetX)
            let dy = CGFloat(shadow.offsetY)
            let baseOffset = CGSize(
                width: dx * ctm.a + dy * ctm.c,
                height: dx * ctm.b + dy * ctm.d
            )
            let determinant = abs(ctm.a * ctm.d - ctm.b * ctm.c)
            let baseScale = determinant > 0 ? sqrt(determinant) : 1
            context.setShadow(
                offset: baseOffset,
                blur: CGFloat(max(0, shadow.blur)) * baseScale,
                color: shadow.color.cgColor
            )
        }
        context.addPath(path)
        context.setFillColor(fillColor.cgColor)
        context.fillPath()
        context.restoreGState()
    }

    /// Stroke `path` with the style's colour, width, round caps and dash pattern.
    private static func strokeShape(path: CGPath, stroke: StrokeStyle?, in context: CGContext) {
        guard let stroke, stroke.width > 0 else { return }
        context.saveGState()
        context.addPath(path)
        context.setStrokeColor(stroke.color.cgColor)
        context.setLineWidth(CGFloat(stroke.width))
        context.setLineCap(.round)
        context.setLineJoin(.round)
        applyDash(stroke.dash, to: context)
        context.strokePath()
        context.restoreGState()
    }

    private static func applyDash(_ dash: [Double], to context: CGContext) {
        let lengths = dash.map { CGFloat(max(0, $0)) }
        if lengths.contains(where: { $0 > 0 }) {
            context.setLineDash(phase: 0, lengths: lengths)
        } else {
            context.setLineDash(phase: 0, lengths: [])
        }
    }

    // MARK: - Connector drawing helpers

    private static func connectorLineWidth(_ connector: ConnectorObject) -> CGFloat {
        max(1, CGFloat(connector.style.stroke.width))
    }

    private static func arrowLength(lineWidth: CGFloat) -> CGFloat {
        max(9, lineWidth * 4)
    }

    private static func arrowHalfWidth(lineWidth: CGFloat) -> CGFloat {
        max(4.5, lineWidth * 2.2)
    }

    private static func sharpPolylinePath(points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        return path
    }

    /// Polyline with rounded corners: each bend is replaced by a quad curve whose radius is clamped
    /// to half of the adjacent segment lengths.
    private static func roundedPolylinePath(points: [CGPoint], radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first, points.count > 1 else { return path }
        guard points.count > 2 else {
            path.move(to: first)
            path.addLine(to: points[1])
            return path
        }

        path.move(to: first)
        for i in 1..<(points.count - 1) {
            let previous = points[i - 1]
            let current = points[i]
            let next = points[i + 1]
            let incoming = current.distance(to: previous)
            let outgoing = current.distance(to: next)
            let r = min(radius, incoming / 2, outgoing / 2)
            if r <= 0.01 || incoming < 0.0001 || outgoing < 0.0001 {
                path.addLine(to: current)
                continue
            }
            let entry = CGPoint(
                x: current.x + (previous.x - current.x) * (r / incoming),
                y: current.y + (previous.y - current.y) * (r / incoming)
            )
            let exit = CGPoint(
                x: current.x + (next.x - current.x) * (r / outgoing),
                y: current.y + (next.y - current.y) * (r / outgoing)
            )
            path.addLine(to: entry)
            path.addQuadCurve(to: exit, control: current)
        }
        path.addLine(to: points[points.count - 1])
        return path
    }

    /// Shorten the polyline at its ends by the given distances (clamped to segment length).
    private static func trimPolyline(_ points: [CGPoint], fromStart startTrim: CGFloat, fromEnd endTrim: CGFloat) -> [CGPoint] {
        guard points.count >= 2 else { return points }
        var result = points
        if startTrim > 0 {
            let a = result[0]
            let b = result[1]
            let length = a.distance(to: b)
            if length > 0.0001 {
                let t = min(startTrim, length) / length
                result[0] = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            }
        }
        if endTrim > 0 {
            let a = result[result.count - 1]
            let b = result[result.count - 2]
            let length = a.distance(to: b)
            if length > 0.0001 {
                let t = min(endTrim, length) / length
                result[result.count - 1] = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            }
        }
        return result
    }

    /// Unit direction of travel at the end of the polyline (skips degenerate trailing segments).
    private static func connectorEndDirection(_ points: [CGPoint]) -> CGVector {
        guard points.count >= 2 else { return CGVector(dx: 1, dy: 0) }
        for i in stride(from: points.count - 1, through: 1, by: -1) {
            let vector = CGVector(dx: points[i].x - points[i - 1].x, dy: points[i].y - points[i - 1].y)
            if vector.length > 0.0001 { return vector.normalized }
        }
        return CGVector(dx: 1, dy: 0)
    }

    /// Unit direction pointing outward at the start of the polyline (reversed along the first segment).
    private static func connectorStartDirection(_ points: [CGPoint]) -> CGVector {
        guard points.count >= 2 else { return CGVector(dx: -1, dy: 0) }
        for i in 0..<(points.count - 1) {
            let vector = CGVector(dx: points[i].x - points[i + 1].x, dy: points[i].y - points[i + 1].y)
            if vector.length > 0.0001 { return vector.normalized }
        }
        return CGVector(dx: -1, dy: 0)
    }

    private static func drawArrow(tip: CGPoint, direction: CGVector, lineWidth: CGFloat, color: RGBAColor, in context: CGContext) {
        let dir = direction.normalized
        guard dir.length > 0.5 else { return }

        let length = arrowLength(lineWidth: lineWidth)
        let halfWidth = arrowHalfWidth(lineWidth: lineWidth)
        let base = CGPoint(x: tip.x - dir.dx * length, y: tip.y - dir.dy * length)
        let perpendicular = CGVector(dx: -dir.dy, dy: dir.dx)
        let wingA = CGPoint(x: base.x + perpendicular.dx * halfWidth, y: base.y + perpendicular.dy * halfWidth)
        let wingB = CGPoint(x: base.x - perpendicular.dx * halfWidth, y: base.y - perpendicular.dy * halfWidth)

        let path = CGMutablePath()
        path.move(to: tip)
        path.addLine(to: wingA)
        path.addLine(to: wingB)
        path.closeSubpath()

        context.saveGState()
        context.addPath(path)
        context.setFillColor(color.cgColor)
        context.fillPath()
        context.restoreGState()
    }

    // MARK: - Small numeric helpers

    private static func clampUnit(_ value: Double) -> Double {
        guard value.isFinite else { return value.isNaN ? 1 : (value > 0 ? 1 : 0) }
        return min(max(value, 0), 1)
    }
}

/// App-side helper: resolve `CTFont` for a `TextStyle` (font name + bold/italic traits).
public extension TextStyle {
    var ctFont: CTFont {
        DocumentRenderer.font(for: self)
    }
}

public extension DocumentRenderer {
    static func font(for style: TextStyle) -> CTFont {
        let size = CGFloat(max(1, style.fontSize))
        let base = CTFontCreateWithName(style.fontName as CFString, size, nil)
        guard style.isBold || style.isItalic else { return base }

        var traits: CTFontSymbolicTraits = []
        if style.isBold { traits.insert(.boldTrait) }
        if style.isItalic { traits.insert(.italicTrait) }

        // Try the combined traits first (e.g. bold + italic).
        if let combined = CTFontCreateCopyWithSymbolicTraits(base, size, nil, traits, traits) {
            return combined
        }
        // Fallback: apply each trait on its own so a missing face for one trait does not lose the other.
        var font = base
        if style.isBold, let bold = CTFontCreateCopyWithSymbolicTraits(font, size, nil, .boldTrait, .boldTrait) {
            font = bold
        }
        if style.isItalic, let italic = CTFontCreateCopyWithSymbolicTraits(font, size, nil, .italicTrait, .italicTrait) {
            font = italic
        }
        return font
    }
}
