import Foundation
import CoreGraphics
import ImageIO
#if canImport(AppKit)
import AppKit
#endif

/// Reads and writes the OmniGraffle `.graffle` package format.
///
/// A `.graffle` file is a ZIP archive containing:
/// - `data.plist`: binary property list describing sheets, layers and graphics
/// - `preview.jpeg`: preview image shown by Finder / QuickLook
/// - optional `image<N>.png`: embedded image data referenced by `ImageID`
///
/// Our own saved files additionally carry an `ohmygraffle.json` snapshot entry so that our richer
/// model (layers, custom routing, connector labels, swimlanes, ...) round-trips losslessly; OmniGraffle
/// ignores that extra entry. Files saved by OmniGraffle itself (or re-saved by it) have no snapshot, so
/// they are imported from `data.plist` on a best-effort basis (unsupported features are ignored).
enum OmniGraffleArchive {

    static let snapshotEntryName = "ohmygraffle.json"
    static let dataEntryName = "data.plist"
    static let previewEntryName = "preview.jpeg"

    // MARK: - Number / geometry formatting

    static func num(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        if abs(value - value.rounded()) < 1e-9 {
            return String(Int(value.rounded()))
        }
        var text = String(format: "%.4f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        if text == "-0" { text = "0" }
        return text
    }

    static func pointString(_ p: CGPoint) -> String {
        "{\(num(Double(p.x))), \(num(Double(p.y)))}"
    }

    static func boundsString(_ rect: CGRect) -> String {
        let r = rect.standardized
        return "{{\(num(Double(r.minX))), \(num(Double(r.minY)))}, {\(num(Double(r.width))), \(num(Double(r.height)))}}"
    }

    static let numberRegex: NSRegularExpression = {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: "[-+]?(?:\\d+\\.?\\d*|\\.\\d+)(?:[eE][-+]?\\d+)?")
    }()

    static func parseNumbers(_ text: String) -> [Double] {
        let ns = text as NSString
        let matches = numberRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        return matches.compactMap { Double(ns.substring(with: $0.range)) }
    }

    static func parsePoint(_ text: String) -> CGPoint? {
        let nums = parseNumbers(text)
        guard nums.count >= 2 else { return nil }
        return CGPoint(x: nums[0], y: nums[1])
    }

    static func parseBounds(_ any: Any?) -> CGRect? {
        let text: String
        if let s = any as? String { text = s }
        else { return nil }
        let nums = parseNumbers(text)
        guard nums.count >= 4 else { return nil }
        return CGRect(x: nums[0], y: nums[1], width: nums[2], height: nums[3])
    }

    // MARK: - Color helpers

    static func colorDict(_ color: RGBAColor) -> [String: Any] {
        var dict: [String: Any] = [
            "r": color.red,
            "g": color.green,
            "b": color.blue,
            "space": "srgb"
        ]
        if color.alpha < 0.999 {
            dict["a"] = color.alpha
        }
        return dict
    }

    static func doubleValue(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) }
        return nil
    }

    static func intValue(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s) }
        return nil
    }

    static func boolString(_ any: Any?) -> String? {
        if let s = any as? String { return s }
        if let b = any as? Bool { return b ? "YES" : "NO" }
        if let n = any as? NSNumber { return n.boolValue ? "YES" : "NO" }
        return nil
    }

    static func parseColor(_ any: Any?) -> RGBAColor? {
        guard let dict = any as? [String: Any] else { return nil }
        if let r = doubleValue(dict["r"]), let g = doubleValue(dict["g"]), let b = doubleValue(dict["b"]) {
            let a = doubleValue(dict["a"]) ?? 1
            return RGBAColor(red: r, green: g, blue: b, alpha: a)
        }
        if let w = doubleValue(dict["w"]) {
            let a = doubleValue(dict["a"]) ?? 1
            return RGBAColor(white: w, alpha: a)
        }
        return nil
    }

    // MARK: - RTF text (AppKit; plain fallback elsewhere)

    static func rtfString(text: String, style: TextStyle) -> String {
        #if canImport(AppKit)
        let fontSize = CGFloat(max(1, style.fontSize))
        var font = NSFont(name: style.fontName, size: fontSize)
            ?? NSFont.systemFont(ofSize: fontSize)
        let manager = NSFontManager.shared
        let traits = manager.traits(of: font)
        if style.isBold && !traits.contains(.boldFontMask) {
            font = manager.convert(font, toHaveTrait: .boldFontMask)
        }
        if style.isItalic && !manager.traits(of: font).contains(.italicFontMask) {
            font = manager.convert(font, toHaveTrait: .italicFontMask)
        }
        let paragraph = NSMutableParagraphStyle()
        switch style.horizontalAlignment {
        case .left: paragraph.alignment = .left
        case .center: paragraph.alignment = .center
        case .right: paragraph.alignment = .right
        }
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor(srgbRed: CGFloat(style.color.red), green: CGFloat(style.color.green), blue: CGFloat(style.color.blue), alpha: CGFloat(style.color.alpha)),
            .paragraphStyle: paragraph
        ]
        if style.isUnderlined {
            attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        let attributed = NSAttributedString(string: text, attributes: attributes)
        let range = NSRange(location: 0, length: attributed.length)
        if let data = try? attributed.data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            if let string = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) {
                return string
            }
        }
        return fallbackRTF(text: text)
        #else
        return fallbackRTF(text: text)
        #endif
    }

    static func fallbackRTF(text: String) -> String {
        var escaped = ""
        for ch in text.unicodeScalars {
            if ch == "\\" || ch == "{" || ch == "}" {
                escaped.append("\\")
                escaped.append(Character(ch))
            } else if ch.value > 127 {
                escaped += "\\u\(Int(ch.value > 32767 ? ch.value - 65536 : ch.value))?"
            } else if ch == "\n" {
                escaped += "\\par "
            } else {
                escaped.append(Character(ch))
            }
        }
        return "{\\rtf1\\ansi\\deff0 {\\fonttbl\\f0 PingFangSC-Regular;} \(escaped)}"
    }

    struct RTFInfo {
        var text: String = ""
        var fontName: String?
        var fontSize: Double?
        var color: RGBAColor?
        var isBold = false
        var isItalic = false
        var isUnderlined = false
        var horizontalAlignment: TextHorizontalAlignment?
    }

    static func parseRTF(_ rtf: String) -> RTFInfo {
        #if canImport(AppKit)
        guard let data = rtf.data(using: .utf8) ?? rtf.data(using: .ascii) else {
            return RTFInfo(text: rtf)
        }
        if let attributed = try? NSAttributedString(
            data: data,
            options: [.documentType: NSAttributedString.DocumentType.rtf],
            documentAttributes: nil
        ) {
            var info = RTFInfo(text: attributed.string)
            let length = attributed.length
            let probe = length > 0 ? 0 : NSNotFound
            if probe != NSNotFound, let font = attributed.attribute(.font, at: probe, effectiveRange: nil) as? NSFont {
                info.fontName = font.fontName
                info.fontSize = Double(font.pointSize)
                let traits = NSFontManager.shared.traits(of: font)
                info.isBold = traits.contains(.boldFontMask)
                info.isItalic = traits.contains(.italicFontMask)
            }
            if probe != NSNotFound, let color = attributed.attribute(.foregroundColor, at: probe, effectiveRange: nil) as? NSColor {
                if let rgb = color.usingColorSpace(.sRGB) {
                    info.color = RGBAColor(
                        red: Double(rgb.redComponent),
                        green: Double(rgb.greenComponent),
                        blue: Double(rgb.blueComponent),
                        alpha: Double(rgb.alphaComponent)
                    )
                }
            }
            if probe != NSNotFound, let underline = attributed.attribute(.underlineStyle, at: probe, effectiveRange: nil) as? Int {
                info.isUnderlined = underline != 0
            }
            if probe != NSNotFound, let paragraph = attributed.attribute(.paragraphStyle, at: probe, effectiveRange: nil) as? NSParagraphStyle {
                switch paragraph.alignment {
                case .left: info.horizontalAlignment = .left
                case .center: info.horizontalAlignment = .center
                case .right: info.horizontalAlignment = .right
                default: break
                }
            }
            return info
        }
        #endif
        return RTFInfo(text: stripRTF(rtf))
    }

    /// Very small RTF-to-plain-text fallback (non-AppKit platforms only).
    static func stripRTF(_ rtf: String) -> String {
        var result = ""
        var i = rtf.startIndex
        while i < rtf.endIndex {
            let ch = rtf[i]
            if ch == "\\" {
                let next = rtf.index(after: i)
                guard next < rtf.endIndex else { break }
                let n = rtf[next]
                if n == "\\" || n == "{" || n == "}" {
                    result.append(n)
                    i = rtf.index(after: next)
                    continue
                }
                if n == "'" {
                    let hexStart = rtf.index(after: next)
                    let hexEnd = rtf.index(hexStart, offsetBy: 2, limitedBy: rtf.endIndex) ?? rtf.endIndex
                    if let byte = UInt8(rtf[hexStart..<hexEnd], radix: 16) {
                        result.append(Character(UnicodeScalar(byte)))
                    }
                    i = hexEnd
                    continue
                }
                var j = next
                while j < rtf.endIndex, rtf[j].isLetter || rtf[j] == "-" || rtf[j].isNumber {
                    j = rtf.index(after: j)
                }
                let word = String(rtf[next..<j])
                if word == "par" || word == "line" { result.append("\n") }
                if j < rtf.endIndex, rtf[j] == " " {
                    i = rtf.index(after: j)
                } else {
                    i = j
                }
                continue
            }
            if ch == "{" || ch == "}" {
                i = rtf.index(after: i)
                continue
            }
            result.append(ch)
            i = rtf.index(after: i)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Style helpers

    static func textDict(text: String, style: TextStyle) -> [String: Any] {
        [
            "Text": rtfString(text: text, style: style),
            "TextAlongPathGlyphAnchor": "center"
        ]
    }

    static func fontInfoDict(style: TextStyle) -> [String: Any] {
        [
            "Font": style.fontName,
            "Size": style.fontSize,
            "Color": colorDict(style.color)
        ]
    }

    static func arrowString(_ arrow: ArrowStyle) -> String? {
        switch arrow {
        case .none: return nil
        case .filled: return "FilledArrow"
        }
    }

    static func parseArrow(_ any: Any?) -> ArrowStyle {
        guard let s = any as? String else { return .none }
        if s.isEmpty || s == "None" || s == "NoArrow" || s == "NO" { return .none }
        return .filled
    }

    static func styleDict(for shape: ShapeObject, imageID: Int?) -> [String: Any] {
        var style: [String: Any] = [:]

        // Fill
        switch shape.fill {
        case .none:
            style["fill"] = ["Draws": "NO"]
        case .solid(let color):
            style["fill"] = ["Color": colorDict(color)]
        }

        // Stroke
        let corner: Double
        if case .roundedRectangle = shape.kind {
            corner = shape.cornerRadius > 0 ? shape.cornerRadius : 10
        } else {
            corner = shape.cornerRadius
        }
        if imageID != nil {
            style["stroke"] = ["Draws": "NO"]
            style["fill"] = ["Draws": "NO"]
            style["shadow"] = ["Draws": "NO"]
        } else if let stroke = shape.stroke {
            var strokeDict: [String: Any] = [
                "Color": colorDict(stroke.color),
                "Width": stroke.width,
                "CornerRadius": corner,
                "Cap": 2,
                "Legacy": false
            ]
            if !stroke.dash.isEmpty {
                strokeDict["Pattern"] = 1
            }
            style["stroke"] = strokeDict
        } else {
            var strokeDict: [String: Any] = [
                "Draws": "NO",
                "Width": 0.0
            ]
            if corner > 0 { strokeDict["CornerRadius"] = corner }
            style["stroke"] = strokeDict
        }

        // Shadow
        if let shadow = shape.shadow, imageID == nil {
            style["shadow"] = [
                "Draws": "YES",
                "Blur": shadow.blur,
                "OffsetX": shadow.offsetX,
                "OffsetY": shadow.offsetY
            ]
        } else {
            style["shadow"] = ["Draws": "NO"]
        }
        return style
    }

    static func styleDict(for connector: ConnectorObject) -> [String: Any] {
        let stroke = connector.style.stroke
        var strokeDict: [String: Any] = [
            "Color": colorDict(stroke.color),
            "Width": stroke.width,
            "CornerRadius": stroke.cornerRadius,
            "Cap": 2,
            "Legacy": false
        ]
        if let head = arrowString(connector.style.endArrow) { strokeDict["HeadArrow"] = head }
        if let tail = arrowString(connector.style.startArrow) { strokeDict["TailArrow"] = tail }
        if !stroke.dash.isEmpty { strokeDict["Pattern"] = 1 }
        return [
            "fill": ["Draws": "NO"],
            "shadow": ["Draws": "NO"],
            "stroke": strokeDict
        ]
    }

    // MARK: - Encoding

    private struct EncodeContext {
        var nextID: Int
        var imageCounter = 0
        var images: [String: Data] = [:]
        var resolved: [UUID: ResolvedConnector] = [:]
        /// Per-shape normalized magnet coordinates `(fx, fy)` relative to the shape center (±0.5 = edge).
        var magnets: [UUID: [CGPoint]] = [:]
        var shapeFrames: [UUID: CGRect] = [:]
        var shapeIDs: [UUID: Int] = [:]
    }

    private static func flattenGraphics(_ document: OmniDocument) -> [Graphic] {
        var result: [Graphic] = []
        func visit(_ graphics: [Graphic]) {
            for g in graphics {
                result.append(g)
                if case .group(let group) = g {
                    visit(group.children)
                }
            }
        }
        for layer in document.allLeafLayers() {
            visit(layer.objects)
        }
        return result
    }

    private static func magnetIndex(for point: CGPoint, on frame: CGRect, magnets: [CGPoint]) -> Int? {
        let rect = frame.standardized
        guard rect.width > 0.001, rect.height > 0.001 else { return nil }
        let fx = Double((point.x - rect.midX) / rect.width)
        let fy = Double((point.y - rect.midY) / rect.height)
        var best: (index: Int, distance: Double)?
        for (index, m) in magnets.enumerated() {
            let d = abs(m.x - fx) + abs(m.y - fy)
            if best == nil || d < best!.distance {
                best = (index, d)
            }
        }
        guard let best, best.distance < 0.02 else { return nil }
        return best.index + 1 // OmniGraffle magnet Info is 1-based.
    }

    /// Encode `document` into an OmniGraffle-compatible `data.plist`, collecting embedded images.
    static func encodePlist(document: OmniDocument, images: inout [String: Data]) throws -> Data {
        let flat = flattenGraphics(document)
        // Assign sequential IDs deterministically.
        var idMap: [UUID: Int] = [:]
        var counter = 1
        for g in flat {
            idMap[g.id] = counter
            counter += 1
        }

        var ctx = EncodeContext(nextID: counter)
        ctx.shapeIDs = idMap
        ctx.resolved = ConnectionResolver.resolve(document: document)
        for shape in document.allShapes() {
            ctx.shapeFrames[shape.id] = shape.frame.standardized
        }
        for connector in document.allConnectors() {
            guard let resolved = ctx.resolved[connector.id] else { continue }
            for (shapeID, point) in [(connector.source.objectID, resolved.startPoint), (connector.target.objectID, resolved.endPoint)] {
                guard let frame = ctx.shapeFrames[shapeID], frame.width > 0.001, frame.height > 0.001 else { continue }
                let fx = Double((point.x - frame.midX) / frame.width)
                let fy = Double((point.y - frame.midY) / frame.height)
                let clamped = CGPoint(x: max(-0.5, min(0.5, fx)), y: max(-0.5, min(0.5, fy)))
                var list = ctx.magnets[shapeID] ?? []
                let exists = list.contains { abs($0.x - clamped.x) < 0.002 && abs($0.y - clamped.y) < 0.002 }
                if !exists {
                    list.append(clamped)
                    ctx.magnets[shapeID] = list
                }
            }
        }

        // OmniGraffle stores GraphicsList front-to-back (first = topmost) while our model
        // stores objects back-to-front (last = topmost), so the export is reversed.
        var graphicsList: [[String: Any]] = []
        for layer in document.allLeafLayers().reversed() {
            graphicsList.append(contentsOf: encodeGraphics(layer.objects, idMap: idMap, ctx: &ctx))
        }

        // Connector labels as standalone text shapes so OmniGraffle displays them too.
        // They are topmost, so they go at the front of the front-to-back list.
        var labelShapes: [[String: Any]] = []
        for connector in document.allConnectors() {
            guard let resolved = ctx.resolved[connector.id] else { continue }
            for label in connector.labels where !label.text.isEmpty {
                let anchor = ConnectionResolver.labelAnchor(for: resolved, position: label.position)
                let bounds = DocumentRenderer.labelBounds(for: label, anchor: anchor)
                let labelID = ctx.nextID
                ctx.nextID += 1
                let dict: [String: Any] = [
                    "Class": "ShapedGraphic",
                    "ID": labelID,
                    "Bounds": boundsString(bounds),
                    "Style": [
                        "fill": ["Draws": "NO"],
                        "stroke": ["Draws": "NO"],
                        "shadow": ["Draws": "NO"]
                    ],
                    "Text": textDict(text: label.text, style: label.textStyle),
                    "FontInfo": fontInfoDict(style: label.textStyle)
                ]
                labelShapes.append(dict)
            }
        }
        graphicsList.insert(contentsOf: labelShapes, at: 0)

        // Canvas bounds.
        var content = CGRect.null
        for shape in document.allShapes() {
            content = content.union(shape.frame.standardized)
        }
        for (_, resolved) in ctx.resolved {
            if let box = CGRect(bounding: resolved.points) {
                content = content.union(box)
            }
        }
        let canvasOrigin: CGPoint
        let canvasSize: CGSize
        if content.isNull {
            canvasOrigin = CGPoint(x: -541, y: -289)
            canvasSize = CGSize(width: 1083, height: 578)
        } else {
            let margin: CGFloat = 100
            canvasOrigin = CGPoint(x: floor(content.minX - margin), y: floor(content.minY - margin))
            canvasSize = CGSize(
                width: max(1083, ceil(content.width + 2 * margin)),
                height: max(578, ceil(content.height + 2 * margin))
            )
        }
        let backgroundBounds = CGRect(
            x: canvasOrigin.x - 5000,
            y: canvasOrigin.y - 5000,
            width: canvasSize.width + 10000,
            height: canvasSize.height + 10000
        )

        let layerName = document.allLeafLayers().first?.name ?? "Layer 1"
        let sheet: [String: Any] = [
            "UniqueID": 1,
            "SheetTitle": "Canvas 1",
            "CanvasSize": "{\(num(Double(canvasSize.width))), \(num(Double(canvasSize.height)))}",
            "CanvasDimensionsOrigin": pointString(canvasOrigin),
            "CanvasOrigin": "{0, 0}",
            "BaseZoom": 0,
            "AutoAdjust": 15,
            "VPages": 1,
            "HPages": 1,
            "RowAlign": 2,
            "ColumnAlign": 1,
            "RowSpacing": 36.0,
            "ColumnSpacing": 36.0,
            "KeepToScale": false,
            "AutosizingMargin": 72,
            "CanvasSizingMode": 2,
            "DisplayScale": "1 in = 1 in",
            "VisibleVoidKey": 1.0,
            "PrintOnePage": false,
            "Orientation": 2,
            "GridInfo": [String: Any](),
            "LayoutInfo": [
                "layoutEngine": "dot",
                "neatoSeparation": 0.0,
                "neatoLineLength": 0.2,
                "circoSeparation": 0.0,
                "circoMinDist": 18.0,
                "twopiSeparation": 0.0,
                "Animate": "NO"
            ],
            "ActiveLayerIndex": 0,
            "Layers": [[
                "Name": layerName,
                "View": true,
                "Lock": false,
                "Print": true,
                "Artboards": false
            ]],
            "BackgroundGraphic": [
                "Class": "GraffleShapes.CanvasBackgroundGraphic",
                "ID": 0,
                "Bounds": boundsString(backgroundBounds),
                "Style": [
                    "shadow": ["Draws": "NO"],
                    "stroke": ["Draws": "NO"]
                ],
                "Text": ["TextAlongPathGlyphAnchor": "center"]
            ],
            "GraphicsList": graphicsList
        ]

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss +0000"
        let now = formatter.string(from: Date())

        let root: [String: Any] = [
            "ApplicationVersion": ["com.omnigroup.OmniGraffle7.MacAppStore", "205.58.4"],
            "GraphDocumentVersion": 16,
            "FileType": "zipped",
            "Creator": "ohmygraffle",
            "Modifier": "ohmygraffle",
            "CreationDate": now,
            "ModificationDate": now,
            "ImageCounter": ctx.imageCounter,
            "Sheets": [sheet],
            "MasterSheets": [[String: Any]](),
            // NOTE: OmniGraffle stores these top-level flags as "YES"/"NO" strings
            // (real booleans here make OmniGraffle 7.26 crash while decoding).
            "ReadOnly": "NO",
            "UseEntirePage": "NO",
            "PageBreaks": "NO",
            "GuidesVisible": "YES",
            "GuidesLocked": "NO",
            "SmartAlignmentGuidesActive": "YES",
            "SmartDistanceGuidesActive": "NO",
            "OriginVisible": "NO",
            "NotesVisible": "NO",
            "LinksVisible": "NO",
            "MagnetsVisible": "NO",
            "MovementHandleVisible": "NO"
        ]

        images = ctx.images
        return try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
    }

    private static func encodeGraphics(_ graphics: [Graphic], idMap: [UUID: Int], ctx: inout EncodeContext) -> [[String: Any]] {
        var result: [[String: Any]] = []
        // Front-to-back for OmniGraffle: reverse our back-to-front order.
        for g in graphics.reversed() {
            switch g {
            case .shape(let shape):
                result.append(encodeShape(shape, id: idMap[shape.id] ?? 0, ctx: &ctx))
            case .group(let group):
                let children = encodeGraphics(group.children, idMap: idMap, ctx: &ctx)
                result.append([
                    "Class": "Group",
                    "ID": idMap[group.id] ?? 0,
                    "Style": [
                        "fill": ["Draws": "NO"],
                        "shadow": ["Draws": "NO"],
                        "stroke": ["Draws": "NO"]
                    ],
                    "Graphics": children,
                    "isSubgraph": false
                ])
            case .connector(let connector):
                if let raw = encodeConnector(connector, id: idMap[connector.id] ?? 0, ctx: &ctx) {
                    result.append(raw)
                }
            }
        }
        return result
    }

    private static func encodeShape(_ shape: ShapeObject, id: Int, ctx: inout EncodeContext) -> [String: Any] {
        var imageID: Int?
        if case .image = shape.kind {
            if let data = shape.imageData, !data.isEmpty, let png = ensurePNG(data) {
                ctx.imageCounter += 1
                imageID = ctx.imageCounter
                ctx.images["image\(ctx.imageCounter).png"] = png
            }
        }

        var dict: [String: Any] = [
            "Class": "ShapedGraphic",
            "ID": id,
            "Bounds": boundsString(shape.frame),
            "Style": styleDict(for: shape, imageID: imageID)
        ]

        switch shape.kind {
        case .roundedRectangle:
            dict["Shape"] = "RoundRect"
        case .diamond:
            dict["Shape"] = "Diamond"
        case .image:
            if let imageID {
                dict["ImageID"] = imageID
                dict["ManualSizeImage"] = "NO"
                dict["Scaling"] = 1
                dict["StretchImage"] = true
            }
        case .rectangle, .textBlock, .swimlane:
            break
        }

        if let magnets = ctx.magnets[shape.id], !magnets.isEmpty {
            dict["Magnets"] = magnets.map { "{\(num($0.x)), \(num($0.y))}" }
        }

        if !shape.text.isEmpty {
            dict["Text"] = textDict(text: shape.text, style: shape.textStyle)
            dict["FontInfo"] = fontInfoDict(style: shape.textStyle)
        }
        return dict
    }

    private static func encodeConnector(_ connector: ConnectorObject, id: Int, ctx: inout EncodeContext) -> [String: Any]? {
        guard let resolved = ctx.resolved[connector.id], resolved.points.count >= 2 else { return nil }
        let points = resolved.points
        let pointStrings = points.map { pointString($0) }
        var elements: [[String: Any]] = []
        for (index, p) in points.enumerated() {
            elements.append([
                "element": index == 0 ? "MOVETO" : "LINETO",
                "point": pointString(p)
            ])
        }
        var tail: [String: Any] = ["ID": ctx.shapeIDs[connector.source.objectID] ?? 0]
        var head: [String: Any] = ["ID": ctx.shapeIDs[connector.target.objectID] ?? 0]
        if let srcFrame = ctx.shapeFrames[connector.source.objectID],
           let magnets = ctx.magnets[connector.source.objectID],
           let idx = magnetIndex(for: resolved.startPoint, on: srcFrame, magnets: magnets) {
            tail["Info"] = idx
        }
        if let dstFrame = ctx.shapeFrames[connector.target.objectID],
           let magnets = ctx.magnets[connector.target.objectID],
           let idx = magnetIndex(for: resolved.endPoint, on: dstFrame, magnets: magnets) {
            head["Info"] = idx
        }
        return [
            "Class": "LineGraphic",
            "ID": id,
            "Points": pointStrings,
            "LogicalPath": ["elements": elements],
            "Tail": tail,
            "Head": head,
            "Style": styleDict(for: connector),
            "AllowLabelDrop": false
        ]
    }

    // MARK: - Image helper

    /// Return PNG bytes for an image payload (re-encodes non-PNG data via ImageIO).
    static func ensurePNG(_ data: Data) -> Data? {
        // PNG signature.
        if data.count >= 8, Array(data.prefix(8)) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] {
            return data
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output as CFMutableData, "public.png" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    // MARK: - Preview

    static func previewJPEG(document: OmniDocument, maxDimension: CGFloat = 1024) -> Data? {
        let resolved = ConnectionResolver.resolve(document: document)
        guard let raw = DocumentRenderer.contentBounds(document: document, resolved: resolved) else { return nil }
        let bounds = raw.standardized
        guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0 else { return nil }
        let longest = max(bounds.width, bounds.height)
        let scale = min(2, maxDimension / longest)
        let pixelWidth = max(1, Int(ceil(bounds.width * scale)))
        let pixelHeight = max(1, Int(ceil(bounds.height * scale)))

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(RGBAColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        context.translateBy(x: 0, y: CGFloat(pixelHeight))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -bounds.minX, y: -bounds.minY)
        context.setShouldAntialias(true)
        context.interpolationQuality = .high
        DocumentRenderer.draw(document: document, in: context, resolved: resolved)
        guard let image = context.makeImage() else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output as CFMutableData, "public.jpeg" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    // MARK: - Decoding

    struct DecodeParser {
        let entries: [String: Data]
        var idMap: [Int: UUID] = [:]
        var magnets: [Int: [CGPoint]] = [:]
        var pendingLines: [[String: Any]] = []

        mutating func parse(_ list: [[String: Any]]) -> [Graphic] {
            var result: [Graphic] = []
            // OmniGraffle GraphicsList is front-to-back (first = topmost); our model is back-to-front.
            for raw in list.reversed() {
                let cls = raw["Class"] as? String ?? ""
                switch cls {
                case "ShapedGraphic":
                    let omniID = OmniGraffleArchive.intValue(raw["ID"])
                    if let shape = parseShape(raw) {
                        if let omniID { idMap[omniID] = shape.id }
                        result.append(.shape(shape))
                    }
                case "Group":
                    let childrenRaw = raw["Graphics"] as? [[String: Any]] ?? []
                    let children = parse(childrenRaw)
                    let group = GroupObject(children: children)
                    if let omniID = OmniGraffleArchive.intValue(raw["ID"]) { idMap[omniID] = group.id }
                    result.append(.group(group))
                case "LineGraphic":
                    pendingLines.append(raw)
                default:
                    // Unsupported classes (tables, custom shapes, ...) are ignored.
                    continue
                }
            }
            return result
        }

        mutating func parseLines() -> [Graphic] {
            var result: [Graphic] = []
            for raw in pendingLines {
                if let connector = parseLine(raw) {
                    result.append(.connector(connector))
                }
            }
            return result
        }

        private func imageEntry(for imageID: Int) -> Data? {
            let prefix = "image\(imageID)."
            return entries.first { $0.key.hasPrefix(prefix) }?.value
        }

        private mutating func parseShape(_ raw: [String: Any]) -> ShapeObject? {
            guard let frame = OmniGraffleArchive.parseBounds(raw["Bounds"]) else { return nil }
            let omniID = OmniGraffleArchive.intValue(raw["ID"]) ?? 0
            if let rawMagnets = raw["Magnets"] as? [String] {
                let parsed = rawMagnets.compactMap { OmniGraffleArchive.parsePoint($0) }
                if !parsed.isEmpty { magnets[omniID] = parsed }
            }

            let style = raw["Style"] as? [String: Any] ?? [:]
            let fillDict = style["fill"] as? [String: Any]
            let strokeDict = style["stroke"] as? [String: Any]

            var kind: ShapeKind = .rectangle
            var imageData: Data?
            if let imageID = OmniGraffleArchive.intValue(raw["ImageID"]), let data = imageEntry(for: imageID), !data.isEmpty {
                kind = .image
                imageData = data
            } else {
                switch (raw["Shape"] as? String) ?? "" {
                case "Diamond":
                    kind = .diamond
                case "RoundRect":
                    kind = .roundedRectangle
                case "Circle", "Oval", "Ellipse":
                    kind = .roundedRectangle
                default:
                    kind = .rectangle
                }
            }

            // Fill
            let fill: FillStyle
            if let fillDict {
                if OmniGraffleArchive.boolString(fillDict["Draws"]) == "NO" {
                    fill = .none
                } else if let color = OmniGraffleArchive.parseColor(fillDict["Color"]) {
                    fill = .solid(color)
                } else {
                    fill = .solid(.white)
                }
            } else {
                fill = kind == .image ? .none : .solid(.white)
            }

            // Stroke
            let stroke: StrokeStyle?
            if kind == .image {
                stroke = nil
            } else if let strokeDict {
                if OmniGraffleArchive.boolString(strokeDict["Draws"]) == "NO" {
                    stroke = nil
                } else if let color = OmniGraffleArchive.parseColor(strokeDict["Color"]) {
                    var dash: [Double] = []
                    if let pattern = OmniGraffleArchive.intValue(strokeDict["Pattern"]), pattern != 0 { dash = [6, 4] }
                    stroke = StrokeStyle(
                        color: color,
                        width: max(0.01, OmniGraffleArchive.doubleValue(strokeDict["Width"]) ?? 1),
                        dash: dash,
                        cornerRadius: OmniGraffleArchive.doubleValue(strokeDict["CornerRadius"]) ?? 0
                    )
                } else if OmniGraffleArchive.boolString(strokeDict["Draws"]) == "YES" {
                    stroke = StrokeStyle(width: max(0.01, OmniGraffleArchive.doubleValue(strokeDict["Width"]) ?? 1))
                } else {
                    stroke = nil
                }
            } else {
                stroke = StrokeStyle()
            }

            // Corner radius (from stroke dictionary even if stroke isn't drawn).
            var cornerRadius = OmniGraffleArchive.doubleValue(strokeDict?["CornerRadius"]) ?? 0
            if case .roundedRectangle = kind {
                if cornerRadius <= 0 {
                    if let shapeName = raw["Shape"] as? String, shapeName == "Circle" || shapeName == "Oval" || shapeName == "Ellipse" {
                        cornerRadius = Double(min(frame.width, frame.height)) / 2
                    } else {
                        cornerRadius = 10
                    }
                }
            }

            // Shadow
            var shadow: ShadowStyle?
            if let shadowDict = style["shadow"] as? [String: Any] {
                let draws = OmniGraffleArchive.boolString(shadowDict["Draws"])
                let beneath = OmniGraffleArchive.boolString(shadowDict["Beneath"])
                if draws == "NO" {
                    shadow = nil
                } else if draws == "YES" || beneath == "YES" || shadowDict["Blur"] != nil {
                    shadow = ShadowStyle()
                }
            }

            // Text
            var text = ""
            var textStyle: TextStyle = kind == .image ? .defaultShapeText : (kind == .textBlock ? .defaultTextBlock : .defaultShapeText)
            if let textDict = raw["Text"] as? [String: Any], let rtf = textDict["Text"] as? String {
                let info = OmniGraffleArchive.parseRTF(rtf)
                text = info.text
                if let fontName = info.fontName { textStyle.fontName = fontName }
                if let fontSize = info.fontSize, fontSize > 0 { textStyle.fontSize = fontSize }
                if let color = info.color { textStyle.color = color }
                textStyle.isBold = info.isBold
                textStyle.isItalic = info.isItalic
                textStyle.isUnderlined = info.isUnderlined
                if let horizontal = info.horizontalAlignment {
                    textStyle.horizontalAlignment = horizontal
                }
            }
            if let fontInfo = raw["FontInfo"] as? [String: Any] {
                if let font = fontInfo["Font"] as? String, !font.isEmpty { textStyle.fontName = font }
                if let size = OmniGraffleArchive.doubleValue(fontInfo["Size"]), size > 0 { textStyle.fontSize = size }
                if let color = OmniGraffleArchive.parseColor(fontInfo["Color"]) { textStyle.color = color }
            }

            // Text block detection: no visible fill/stroke, no explicit non-rect shape, has text.
            if kind == .rectangle, (raw["Shape"] as? String) == nil, !text.isEmpty,
               fill == .none, stroke == nil {
                kind = .textBlock
                textStyle.verticalAlignment = .top
            }

            // Invisible empty rectangles carry no meaning for our simplified model.
            if kind == .rectangle, fill == .none, stroke == nil, text.isEmpty, imageData == nil {
                return nil
            }

            return ShapeObject(
                kind: kind,
                frame: frame,
                text: text,
                textStyle: textStyle,
                fill: fill,
                stroke: stroke,
                shadow: shadow,
                opacity: 1,
                cornerRadius: cornerRadius,
                imageData: imageData
            )
        }

        private func sideForMagnet(info: Int?, shapeOmniID: Int) -> PortSide? {
            guard let info, info > 0, let list = magnets[shapeOmniID], info <= list.count else { return nil }
            let m = list[info - 1]
            return sideForNormalizedPoint(m)
        }

        private func sideForNormalizedPoint(_ m: CGPoint) -> PortSide {
            let fx = Double(m.x)
            let fy = Double(m.y)
            let ax = abs(fx)
            let ay = abs(fy)
            if ay >= ax {
                return fy < 0 ? .top : .bottom
            } else {
                return fx < 0 ? .left : .right
            }
        }

        private func sideFromPoints(_ points: [CGPoint], isSource: Bool) -> PortSide? {
            guard points.count >= 2 else { return nil }
            if isSource {
                let a = points[0]
                let b = points[1]
                let dx = b.x - a.x
                let dy = b.y - a.y
                if abs(dx) >= abs(dy) {
                    return dx >= 0 ? .right : .left
                }
                return dy >= 0 ? .bottom : .top
            } else {
                let a = points[points.count - 2]
                let b = points[points.count - 1]
                let dx = b.x - a.x
                let dy = b.y - a.y
                if abs(dx) >= abs(dy) {
                    return dx >= 0 ? .left : .right
                }
                return dy >= 0 ? .top : .bottom
            }
        }

        private func parseLine(_ raw: [String: Any]) -> ConnectorObject? {
            guard let tail = raw["Tail"] as? [String: Any],
                  let head = raw["Head"] as? [String: Any],
                  let srcOmni = OmniGraffleArchive.intValue(tail["ID"]),
                  let dstOmni = OmniGraffleArchive.intValue(head["ID"]),
                  let srcUUID = idMap[srcOmni],
                  let dstUUID = idMap[dstOmni] else {
                return nil
            }
            let points = (raw["Points"] as? [String])?.compactMap { OmniGraffleArchive.parsePoint($0) } ?? []
            let style = raw["Style"] as? [String: Any] ?? [:]
            let strokeDict = style["stroke"] as? [String: Any] ?? [:]
            let color = OmniGraffleArchive.parseColor(strokeDict["Color"]) ?? RGBAColor(red: 0.24, green: 0.24, blue: 0.26)
            let width = max(0.01, OmniGraffleArchive.doubleValue(strokeDict["Width"]) ?? 1.5)
            var dash: [Double] = []
            if let pattern = OmniGraffleArchive.intValue(strokeDict["Pattern"]), pattern != 0 { dash = [6, 4] }
            let corner = OmniGraffleArchive.doubleValue(strokeDict["CornerRadius"]) ?? 0
            let startArrow = OmniGraffleArchive.parseArrow(strokeDict["TailArrow"])
            let endArrow = OmniGraffleArchive.parseArrow(strokeDict["HeadArrow"])

            let tailInfo = OmniGraffleArchive.intValue(tail["Info"])
            let headInfo = OmniGraffleArchive.intValue(head["Info"])
            let sourceSide = sideForMagnet(info: tailInfo, shapeOmniID: srcOmni)
                ?? sideFromPoints(points, isSource: true)
                ?? .right
            let targetSide = sideForMagnet(info: headInfo, shapeOmniID: dstOmni)
                ?? sideFromPoints(points, isSource: false)
                ?? .left

            let interior: [CGPoint] = points.count > 2 ? Array(points[1..<(points.count - 1)]) : []
            let hasMagnetInfo = tailInfo != nil || headInfo != nil
            let routing: ConnectorRouting
            if !interior.isEmpty || hasMagnetInfo {
                routing = .orthogonalManual(waypoints: interior)
            } else {
                routing = .orthogonalAuto
            }

            return ConnectorObject(
                source: ConnectorEndpoint(objectID: srcUUID, side: sourceSide),
                target: ConnectorEndpoint(objectID: dstUUID, side: targetSide),
                routing: routing,
                style: ConnectorStyle(
                    stroke: StrokeStyle(color: color, width: width, dash: dash, cornerRadius: corner),
                    startArrow: startArrow,
                    endArrow: endArrow,
                    opacity: 1
                ),
                label: nil
            )
        }
    }

    private static func extractGraphics(from sheet: [String: Any]) -> [[String: Any]] {
        if let list = sheet["GraphicsList"] as? [[String: Any]], !list.isEmpty {
            return list
        }
        var combined: [[String: Any]] = []
        if let layers = sheet["Layers"] as? [[String: Any]] {
            for layer in layers {
                if let list = layer["GraphicsList"] as? [[String: Any]] {
                    combined.append(contentsOf: list)
                }
            }
        }
        return combined
    }

    /// Parse an OmniGraffle `data.plist` (best-effort: unsupported features are ignored).
    static func decodePlist(_ data: Data, entries: [String: Data]) throws -> OmniDocument {
        let rootAny: Any
        do {
            rootAny = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        } catch {
            throw OmnidraftError.malformedJSON("data.plist 解析失败：\(error.localizedDescription)")
        }
        guard let root = rootAny as? [String: Any] else {
            throw OmnidraftError.invalidData("data.plist 根节点无效")
        }
        guard let sheets = root["Sheets"] as? [[String: Any]], let sheet = sheets.first else {
            throw OmnidraftError.invalidData("data.plist 缺少 Sheets")
        }
        let rawGraphics = extractGraphics(from: sheet)
        var parser = DecodeParser(entries: entries)
        var graphics = parser.parse(rawGraphics)
        graphics.append(contentsOf: parser.parseLines())

        let layerName = ((sheet["Layers"] as? [[String: Any]])?.first?["Name"] as? String) ?? "图层 1"
        let safeName = layerName.isEmpty ? "图层 1" : layerName
        let document = OmniDocument(canvas: Canvas(layers: [LayerNode.layer(name: safeName, objects: graphics)]))
        return document
    }
}
