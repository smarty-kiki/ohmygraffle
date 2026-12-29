import XCTest
import CoreGraphics
import CoreText
import ImageIO
@testable import OhMyGraffleCore

final class RenderTests: XCTestCase {

    // MARK: - Helpers

    private struct RGBA {
        let r: Double
        let g: Double
        let b: Double
        let a: Double
    }

    private func makeDocument(_ graphics: [Graphic]) -> OmniDocument {
        var doc = OmniDocument.newDocument()
        doc.canvas.layers = [LayerNode.layer(name: "图层 1", objects: graphics)]
        return doc
    }

    /// Bitmap context set up the same way the app / PNGRenderer do: canvas coordinates, y grows downward.
    private func makeCanvasContext(width: Int, height: Int) -> CGContext {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        return context
    }

    private func makeImage(from context: CGContext) -> CGImage {
        context.makeImage()!
    }

    /// Cache of decoded RGBA buffers so sampling many pixels from one image is cheap.
    /// The image is retained in the cache entry so its address cannot be reused by a new image.
    private var pixelCache: [ObjectIdentifier: (image: CGImage, width: Int, height: Int, bytes: [UInt8])] = [:]

    /// Decode `image` into a top-down premultiplied RGBA buffer (row 0 = visual top row).
    private func decoded(_ image: CGImage) -> (width: Int, height: Int, bytes: [UInt8]) {
        let key = ObjectIdentifier(image)
        if let cached = pixelCache[key] { return (cached.width, cached.height, cached.bytes) }
        let width = image.width
        let height = image.height
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        buffer.withUnsafeMutableBytes { raw in
            let context = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            context.clear(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        pixelCache[key] = (image, width, height, buffer)
        return (width, height, buffer)
    }

    /// Read one pixel of `image`; (0, 0) is the visual top-left corner.
    private func pixel(in image: CGImage, x: Int, y: Int) -> RGBA {
        precondition(x >= 0 && x < image.width && y >= 0 && y < image.height, "pixel out of range")
        let buffer = decoded(image).bytes
        let offset = (y * image.width + x) * 4
        return RGBA(
            r: Double(buffer[offset]) / 255.0,
            g: Double(buffer[offset + 1]) / 255.0,
            b: Double(buffer[offset + 2]) / 255.0,
            a: Double(buffer[offset + 3]) / 255.0
        )
    }

    private func countOpaquePixels(in image: CGImage) -> Int {
        let buffer = decoded(image).bytes
        var count = 0
        for i in stride(from: 3, to: buffer.count, by: 4) where buffer[i] > 10 {
            count += 1
        }
        return count
    }

    private let red = RGBAColor(red: 1, green: 0, blue: 0)
    private let blue = RGBAColor(red: 0, green: 0, blue: 1)
    private let green = RGBAColor(red: 0, green: 1, blue: 0)

    /// Build a PNG (top half `top`, bottom half `bottom`) used as inline image data.
    private func makeTestPNG(width: Int, height: Int, top: RGBAColor, bottom: RGBAColor) -> Data {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        // Default y-up user space: higher y is the visual top of the image.
        let split = height / 2
        context.setFillColor(bottom.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: split))
        context.setFillColor(top.cgColor)
        context.fill(CGRect(x: 0, y: split, width: width, height: height - split))
        let image = context.makeImage()!
        let output = NSMutableData()
        let destination = CGImageDestinationCreateWithData(output as CFMutableData, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }

    // MARK: - Text measurement

    func testTextSizeChineseAndFontScaling() {
        let style14 = TextStyle(fontSize: 14)
        let style28 = TextStyle(fontSize: 28)

        let small = DocumentRenderer.textSize(for: "你好世界", style: style14)
        let large = DocumentRenderer.textSize(for: "你好世界", style: style28)

        XCTAssertGreaterThan(small.width, 0)
        XCTAssertGreaterThan(small.height, 0)
        XCTAssertGreaterThan(large.height, small.height)
        XCTAssertGreaterThan(large.width, small.width)

        // Empty string measures zero.
        XCTAssertEqual(DocumentRenderer.textSize(for: "", style: style14), .zero)

        // Explicit newline increases height.
        let single = DocumentRenderer.textSize(for: "你好", style: style14)
        let multi = DocumentRenderer.textSize(for: "你好\n世界", style: style14)
        XCTAssertGreaterThan(multi.height, single.height * 1.5)

        // Wrapping within maxWidth increases height compared to the unconstrained single line.
        let longText = "这是一段需要自动换行的比较长的中文文本内容"
        let natural = DocumentRenderer.textSize(for: longText, style: style14)
        let wrapped = DocumentRenderer.textSize(for: longText, style: style14, maxWidth: 80)
        XCTAssertGreaterThan(natural.width, 80)
        XCTAssertGreaterThan(wrapped.height, natural.height)
        XCTAssertLessThanOrEqual(wrapped.width, 85)

        // Sizes are ceil'ed.
        XCTAssertEqual(small.width, ceil(small.width))
        XCTAssertEqual(small.height, ceil(small.height))
    }

    func testFontTraitsApplied() {
        let regularStyle = TextStyle(fontName: "HelveticaNeue", fontSize: 16)
        let boldStyle = TextStyle(fontName: "HelveticaNeue", fontSize: 16, isBold: true)
        let italicStyle = TextStyle(fontName: "HelveticaNeue", fontSize: 16, isItalic: true)
        let boldItalicStyle = TextStyle(fontName: "HelveticaNeue", fontSize: 16, isBold: true, isItalic: true)

        let regular = DocumentRenderer.font(for: regularStyle)
        let bold = DocumentRenderer.font(for: boldStyle)
        let italic = DocumentRenderer.font(for: italicStyle)
        let boldItalic = DocumentRenderer.font(for: boldItalicStyle)

        XCTAssertFalse(CTFontGetSymbolicTraits(regular).contains(.boldTrait))
        XCTAssertFalse(CTFontGetSymbolicTraits(regular).contains(.italicTrait))
        XCTAssertTrue(CTFontGetSymbolicTraits(bold).contains(.boldTrait))
        XCTAssertTrue(CTFontGetSymbolicTraits(italic).contains(.italicTrait))
        XCTAssertTrue(CTFontGetSymbolicTraits(boldItalic).contains(.boldTrait))
        XCTAssertTrue(CTFontGetSymbolicTraits(boldItalic).contains(.italicTrait))

        XCTAssertEqual(Double(CTFontGetSize(boldItalic)), 16, accuracy: 0.01)
        XCTAssertEqual(regularStyle.ctFont, regular)

        // PingFang has no italic face — must fall back gracefully (still a usable font of the right size).
        let pingFangBoldItalic = DocumentRenderer.font(for: TextStyle(fontName: "PingFangSC-Regular", fontSize: 13, isBold: true, isItalic: true))
        XCTAssertEqual(Double(CTFontGetSize(pingFangBoldItalic)), 13, accuracy: 0.01)
        XCTAssertTrue(CTFontGetSymbolicTraits(pingFangBoldItalic).contains(.boldTrait))
    }

    func testAttributedStringAttributes() {
        let style = TextStyle(
            fontName: "HelveticaNeue",
            fontSize: 15,
            isBold: true,
            isItalic: true,
            isUnderlined: true,
            color: RGBAColor(red: 0.2, green: 0.4, blue: 0.6),
            horizontalAlignment: .right,
            verticalAlignment: .bottom
        )
        let attributed = DocumentRenderer.attributedString(for: "Underlined 文本", style: style)
        let attrs = attributed.attributes(at: 0, effectiveRange: nil)
        XCTAssertNotNil(attrs[NSAttributedString.Key(kCTFontAttributeName as String)])
        if let fontValue = attrs[NSAttributedString.Key(kCTFontAttributeName as String)] {
            let font = fontValue as! CTFont
            XCTAssertTrue(CTFontGetSymbolicTraits(font).contains(.boldTrait))
            XCTAssertTrue(CTFontGetSymbolicTraits(font).contains(.italicTrait))
            XCTAssertEqual(Double(CTFontGetSize(font)), 15, accuracy: 0.01)
        }
        let underline = attrs[NSAttributedString.Key(kCTUnderlineStyleAttributeName as String)] as? NSNumber
        XCTAssertEqual(underline?.intValue, 1)
        XCTAssertNotNil(attrs[NSAttributedString.Key(kCTForegroundColorAttributeName as String)])
        XCTAssertNotNil(attrs[NSAttributedString.Key(kCTParagraphStyleAttributeName as String)])
    }

    // MARK: - Bounds

    func testContentBoundsEmptyDocumentIsNil() {
        let empty = OmniDocument.newDocument()
        XCTAssertNil(DocumentRenderer.contentBounds(document: empty))
        XCTAssertNil(DocumentRenderer.bounds(of: [], document: empty))
        XCTAssertNil(DocumentRenderer.bounds(of: [UUID()], document: empty))
    }

    func testContentBoundsUnionOfTwoShapes() {
        let a = ShapeObject(kind: .rectangle, frame: CGRect(x: 10, y: 20, width: 100, height: 50), fill: .solid(red), stroke: StrokeStyle(width: 2))
        let b = ShapeObject(kind: .roundedRectangle, frame: CGRect(x: 300, y: 200, width: 80, height: 40), fill: .solid(blue), stroke: StrokeStyle(width: 4), cornerRadius: 10)
        let doc = makeDocument([.shape(a), .shape(b)])

        let expectedA = a.frame.expanded(by: 1)   // stroke 2 / 2
        let expectedB = b.frame.expanded(by: 2)   // stroke 4 / 2
        let expected = expectedA.union(expectedB)

        guard let bounds = DocumentRenderer.contentBounds(document: doc) else {
            return XCTFail("expected content bounds")
        }
        assertRectEqual(bounds, expected)

        // Single-id bounds (selection) — stroke expansion only.
        let selection = DocumentRenderer.bounds(of: [b.id], document: doc)
        XCTAssertNotNil(selection)
        if let selection { assertRectEqual(selection, expectedB) }

        // Unknown id → nil.
        XCTAssertNil(DocumentRenderer.bounds(of: [UUID()], document: doc))
    }

    func testShapeBoundsIncludeShadow() {
        let shadow = ShadowStyle(color: RGBAColor(red: 0, green: 0, blue: 0, alpha: 0.3), blur: 10, offsetX: 4, offsetY: -6)
        let shape = ShapeObject(
            kind: .diamond,
            frame: CGRect(x: 0, y: 0, width: 100, height: 60),
            fill: .solid(red),
            stroke: StrokeStyle(width: 2),
            shadow: shadow
        )
        let doc = makeDocument([.shape(shape)])
        let bounds = DocumentRenderer.contentBounds(document: doc)
        let expected = shape.frame.expanded(by: 1 + 5 + 6)
        XCTAssertNotNil(bounds)
        if let bounds { assertRectEqual(bounds, expected) }
    }

    func testGroupAndConnectorBounds() {
        let a = ShapeObject(kind: .rectangle, frame: CGRect(x: 20, y: 100, width: 80, height: 60), fill: .solid(red), stroke: nil)
        let b = ShapeObject(kind: .rectangle, frame: CGRect(x: 300, y: 100, width: 80, height: 60), fill: .solid(blue), stroke: nil)
        let connector = ConnectorObject(
            id: UUID(),
            source: ConnectorEndpoint(objectID: a.id, side: .right),
            target: ConnectorEndpoint(objectID: b.id, side: .left),
            routing: .orthogonalAuto,
            style: ConnectorStyle(stroke: StrokeStyle(color: .black, width: 2, dash: [], cornerRadius: 6), startArrow: .none, endArrow: .filled, opacity: 1),
            label: ConnectorLabel(text: "连接线", position: .middle)
        )
        let group = GroupObject(id: UUID(), children: [.shape(a), .connector(connector)])
        let doc = OmniDocument(canvas: Canvas(layers: [LayerNode.layer(name: "图层 1", objects: [.shape(b), .group(group)])]))

        let resolved = ConnectionResolver.resolve(document: doc)
        guard let r = resolved[connector.id] else { return XCTFail("connector not resolved") }

        let lineWidth: CGFloat = 2
        let arrowLen: CGFloat = max(9, lineWidth * 4)
        var expectedConnector = CGRect(bounding: r.points)!.expanded(by: lineWidth / 2 + arrowLen)
        let anchor = ConnectionResolver.labelAnchor(for: r, position: .middle)
        expectedConnector = expectedConnector.union(DocumentRenderer.labelBounds(for: connector.label!, anchor: anchor))

        // Connector-only bounds.
        guard let connectorBounds = DocumentRenderer.bounds(of: [connector.id], document: doc) else {
            return XCTFail("expected connector bounds")
        }
        assertRectEqual(connectorBounds, expectedConnector)

        // Group bounds = union of its shape and its connector.
        let expectedGroup = a.frame.union(expectedConnector)
        guard let groupBounds = DocumentRenderer.bounds(of: [group.id], document: doc) else {
            return XCTFail("expected group bounds")
        }
        assertRectEqual(groupBounds, expectedGroup)

        // Selecting a child id still resolves bounds inside the group.
        let childBounds = DocumentRenderer.bounds(of: [a.id], document: doc)
        XCTAssertNotNil(childBounds)
        if let childBounds { assertRectEqual(childBounds, a.frame) }

        // Whole-document bounds = b ∪ group.
        guard let all = DocumentRenderer.contentBounds(document: doc) else {
            return XCTFail("expected content bounds")
        }
        assertRectEqual(all, b.frame.union(expectedGroup))
    }

    func testConnectorBoundsExpansionWithoutArrows() {
        let a = ShapeObject(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 50, height: 50), fill: .solid(red), stroke: nil)
        let b = ShapeObject(kind: .rectangle, frame: CGRect(x: 200, y: 0, width: 50, height: 50), fill: .solid(blue), stroke: nil)
        var style = ConnectorStyle.default
        style.startArrow = .none
        style.endArrow = .none
        style.stroke.width = 3
        let connector = ConnectorObject(source: ConnectorEndpoint(objectID: a.id, side: .right), target: ConnectorEndpoint(objectID: b.id, side: .left), routing: .orthogonalAuto, style: style)
        let doc = makeDocument([.shape(a), .shape(b), .connector(connector)])
        let resolved = ConnectionResolver.resolve(document: doc)
        let r = resolved[connector.id]!
        // polyline bbox expanded by stroke.width/2 + arrowLength, where arrowLength = max(9, width * 4).
        let arrowLen: CGFloat = max(9, 3 * 4)
        let expected = CGRect(bounding: r.points)!.expanded(by: 1.5 + arrowLen)
        let bounds = DocumentRenderer.bounds(of: [connector.id], document: doc)
        XCTAssertNotNil(bounds)
        if let bounds { assertRectEqual(bounds, expected) }
        // The bounds must also fully contain the connector's endpoints.
        XCTAssertTrue(bounds?.contains(r.startPoint) ?? false)
        XCTAssertTrue(bounds?.contains(r.endPoint) ?? false)
    }

    // MARK: - PNG export

    func testPNGExportAllContentTransparent() {
        // Red rectangle at a known frame + a small distant blue rectangle to give the page margins.
        let redRect = ShapeObject(kind: .rectangle, frame: CGRect(x: 100, y: 50, width: 200, height: 100), fill: .solid(red), stroke: nil)
        let blueDot = ShapeObject(kind: .rectangle, frame: CGRect(x: 100, y: 400, width: 20, height: 20), fill: .solid(blue), stroke: nil)
        let doc = makeDocument([.shape(redRect), .shape(blueDot)])

        let options = PNGExportOptions(area: .allContent, background: .transparent, scale: 2)
        guard let data = PNGRenderer.renderPNGData(document: doc, options: options) else {
            return XCTFail("expected PNG data")
        }
        // PNG signature.
        XCTAssertEqual(Array(data.prefix(8)), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

        guard let image = PNGRenderer.renderCGImage(document: doc, options: options) else {
            return XCTFail("expected CGImage")
        }
        let bbox = DocumentRenderer.contentBounds(document: doc)!
        XCTAssertEqual(image.width, Int(ceil(bbox.width * 2)))
        XCTAssertEqual(image.height, Int(ceil(bbox.height * 2)))
        XCTAssertEqual(image.width, 400)
        XCTAssertEqual(image.height, 740)

        // Center of the red rectangle (canvas 200, 100) → pixel (200, 100).
        let center = pixel(in: image, x: 200, y: 100)
        XCTAssertGreaterThan(center.r, 0.7)
        XCTAssertLessThan(center.b, 0.3)
        XCTAssertEqual(center.a, 1, accuracy: 0.02)

        // Bottom-right corner of the bitmap lies outside both shapes → transparent.
        let corner = pixel(in: image, x: image.width - 1, y: image.height - 1)
        XCTAssertEqual(corner.a, 0, accuracy: 0.02)

        // Gap between the shapes → transparent.
        let gap = pixel(in: image, x: 300, y: 400)
        XCTAssertEqual(gap.a, 0, accuracy: 0.02)

        // Small blue rectangle near the bottom (canvas 110, 410) → pixel (20, 720): blue & opaque.
        // Also verifies the y-down canvas mapping (top of canvas = top of image).
        let dot = pixel(in: image, x: 20, y: 720)
        XCTAssertGreaterThan(dot.b, 0.7)
        XCTAssertLessThan(dot.r, 0.3)
        XCTAssertEqual(dot.a, 1, accuracy: 0.02)
    }

    func testPNGExportWhiteBackground() {
        let redRect = ShapeObject(kind: .rectangle, frame: CGRect(x: 100, y: 50, width: 200, height: 100), fill: .solid(red), stroke: nil)
        let blueDot = ShapeObject(kind: .rectangle, frame: CGRect(x: 100, y: 400, width: 20, height: 20), fill: .solid(blue), stroke: nil)
        let doc = makeDocument([.shape(redRect), .shape(blueDot)])

        let options = PNGExportOptions(area: .allContent, background: .white, scale: 2)
        guard let image = PNGRenderer.renderCGImage(document: doc, options: options) else {
            return XCTFail("expected CGImage")
        }

        let corner = pixel(in: image, x: image.width - 1, y: image.height - 1)
        XCTAssertEqual(corner.r, 1, accuracy: 0.02)
        XCTAssertEqual(corner.g, 1, accuracy: 0.02)
        XCTAssertEqual(corner.b, 1, accuracy: 0.02)
        XCTAssertEqual(corner.a, 1, accuracy: 0.02)

        let gap = pixel(in: image, x: 300, y: 400)
        XCTAssertEqual(gap.r, 1, accuracy: 0.02)
        XCTAssertEqual(gap.a, 1, accuracy: 0.02)

        let center = pixel(in: image, x: 200, y: 100)
        XCTAssertGreaterThan(center.r, 0.7)
        XCTAssertLessThan(center.b, 0.3)
        XCTAssertEqual(center.a, 1, accuracy: 0.02)
    }

    func testPNGExportSelectionOnlyDrawsSelectedGraphics() {
        let a = ShapeObject(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 100, height: 100), fill: .solid(red), stroke: nil)
        let b = ShapeObject(kind: .rectangle, frame: CGRect(x: 100, y: 0, width: 100, height: 100), fill: .solid(blue), stroke: nil)
        let c = ShapeObject(kind: .rectangle, frame: CGRect(x: 300, y: 300, width: 50, height: 50), fill: .solid(green), stroke: nil)
        let doc = makeDocument([.shape(a), .shape(b), .shape(c)])

        // Select only A → image is half the width of the full content and contains no blue.
        let onlyA = PNGExportOptions(area: .selection([a.id]), background: .transparent, scale: 2)
        guard let imageA = PNGRenderer.renderCGImage(document: doc, options: onlyA) else {
            return XCTFail("expected CGImage for selection A")
        }
        let fullBounds = DocumentRenderer.contentBounds(document: doc)!
        XCTAssertEqual(imageA.width, 200)
        XCTAssertEqual(imageA.height, 200)
        XCTAssertEqual(imageA.width, Int(ceil(a.frame.width * 2)))
        XCTAssertLessThan(imageA.width, Int(ceil(fullBounds.width * 2)))

        let centerA = pixel(in: imageA, x: 100, y: 100)
        XCTAssertGreaterThan(centerA.r, 0.7)
        XCTAssertLessThan(centerA.b, 0.3)
        XCTAssertEqual(centerA.a, 1, accuracy: 0.02)

        // Right edge of A's image is still red — B (which starts at x=100) must not be drawn.
        let nearRightEdge = pixel(in: imageA, x: imageA.width - 2, y: 100)
        XCTAssertGreaterThan(nearRightEdge.r, 0.7)
        XCTAssertLessThan(nearRightEdge.b, 0.3)

        // Select only B → center is blue.
        let onlyB = PNGExportOptions(area: .selection([b.id]), background: .transparent, scale: 2)
        guard let imageB = PNGRenderer.renderCGImage(document: doc, options: onlyB) else {
            return XCTFail("expected CGImage for selection B")
        }
        let centerB = pixel(in: imageB, x: 100, y: 100)
        XCTAssertGreaterThan(centerB.b, 0.7)
        XCTAssertLessThan(centerB.r, 0.3)

        // Select A and C → bounds span union, the spot where B was is transparent, A red, C green.
        let ac = PNGExportOptions(area: .selection([a.id, c.id]), background: .transparent, scale: 2)
        guard let imageAC = PNGRenderer.renderCGImage(document: doc, options: ac) else {
            return XCTFail("expected CGImage for selection A+C")
        }
        let bboxAC = a.frame.union(c.frame)
        XCTAssertEqual(imageAC.width, Int(ceil(bboxAC.width * 2)))
        XCTAssertEqual(imageAC.height, Int(ceil(bboxAC.height * 2)))
        // Where B used to be (canvas 150, 50) → pixel (300, 100): transparent.
        let whereBWas = pixel(in: imageAC, x: 300, y: 100)
        XCTAssertEqual(whereBWas.a, 0, accuracy: 0.02)
        // A at canvas (50, 50) → pixel (100, 100): red.
        let aPixel = pixel(in: imageAC, x: 100, y: 100)
        XCTAssertGreaterThan(aPixel.r, 0.7)
        XCTAssertLessThan(aPixel.g, 0.3)
        // C at canvas (325, 325) → pixel (650, 650): green.
        let cPixel = pixel(in: imageAC, x: 650, y: 650)
        XCTAssertGreaterThan(cPixel.g, 0.7)
        XCTAssertLessThan(cPixel.r, 0.3)
        XCTAssertEqual(cPixel.a, 1, accuracy: 0.02)

        // PNG data for a selection also works.
        let data = PNGRenderer.renderPNGData(document: doc, options: onlyA)
        XCTAssertNotNil(data)
        XCTAssertEqual(data.map { Array($0.prefix(4)) }, [0x89, 0x50, 0x4E, 0x47])
    }

    func testPNGExportSelectionOfGroupDrawsAllChildren() {
        let a = ShapeObject(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 50, height: 50), fill: .solid(red), stroke: nil)
        let b = ShapeObject(kind: .rectangle, frame: CGRect(x: 100, y: 100, width: 50, height: 50), fill: .solid(blue), stroke: nil)
        let group = GroupObject(id: UUID(), children: [.shape(a), .shape(b)])
        let doc = makeDocument([.group(group)])

        let options = PNGExportOptions(area: .selection([group.id]), background: .transparent, scale: 2)
        guard let image = PNGRenderer.renderCGImage(document: doc, options: options) else {
            return XCTFail("expected CGImage for group selection")
        }
        XCTAssertEqual(image.width, 300)   // 150 * 2
        XCTAssertEqual(image.height, 300)

        let aPixel = pixel(in: image, x: 50, y: 50)       // canvas (25, 25)
        XCTAssertGreaterThan(aPixel.r, 0.7)
        XCTAssertLessThan(aPixel.b, 0.3)
        let bPixel = pixel(in: image, x: 250, y: 250)     // canvas (125, 125)
        XCTAssertGreaterThan(bPixel.b, 0.7)
        XCTAssertLessThan(bPixel.r, 0.3)
        // Gap between the children stays transparent.
        let gap = pixel(in: image, x: 150, y: 30)
        XCTAssertEqual(gap.a, 0, accuracy: 0.02)

        // Selecting one child inside the group exports only that child.
        let childOnly = PNGExportOptions(area: .selection([b.id]), background: .transparent, scale: 2)
        guard let childImage = PNGRenderer.renderCGImage(document: doc, options: childOnly) else {
            return XCTFail("expected CGImage for child selection")
        }
        XCTAssertEqual(childImage.width, 100)
        XCTAssertEqual(childImage.height, 100)
        let childCenter = pixel(in: childImage, x: 50, y: 50)
        XCTAssertGreaterThan(childCenter.b, 0.7)
        XCTAssertLessThan(childCenter.r, 0.3)
    }

    func testPNGExportEmptyDocumentIsNil() {
        let empty = OmniDocument.newDocument()
        let options = PNGExportOptions(area: .allContent, background: .transparent, scale: 2)
        XCTAssertNil(PNGRenderer.renderCGImage(document: empty, options: options))
        XCTAssertNil(PNGRenderer.renderPNGData(document: empty, options: options))

        let shape = ShapeObject(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 10, height: 10), fill: .solid(red), stroke: nil)
        let doc = makeDocument([.shape(shape)])
        let unknownSelection = PNGExportOptions(area: .selection([UUID()]), background: .transparent, scale: 2)
        XCTAssertNil(PNGRenderer.renderCGImage(document: doc, options: unknownSelection))
        XCTAssertNil(PNGRenderer.renderPNGData(document: doc, options: unknownSelection))
    }

    func testPNGExportScaleOptionAndLayerGroups() {
        let shape = ShapeObject(kind: .rectangle, frame: CGRect(x: 10, y: 20, width: 40, height: 30), fill: .solid(red), stroke: nil)
        let doc = OmniDocument(canvas: Canvas(layers: [
            LayerNode.group(name: "组", children: [
                LayerNode.layer(name: "子层 1", objects: [.shape(shape)])
            ])
        ]))
        let options = PNGExportOptions(area: .allContent, background: .transparent, scale: 1)
        guard let image = PNGRenderer.renderCGImage(document: doc, options: options) else {
            return XCTFail("expected CGImage")
        }
        XCTAssertEqual(image.width, 40)
        XCTAssertEqual(image.height, 30)
        let center = pixel(in: image, x: 20, y: 15)
        XCTAssertGreaterThan(center.r, 0.7)
        XCTAssertEqual(center.a, 1, accuracy: 0.02)
    }

    // MARK: - Direct drawing

    func testDocumentRendererManualBitmapContextDoesNotCrash() {
        let rect = ShapeObject(kind: .rectangle, frame: CGRect(x: 10, y: 10, width: 80, height: 40), text: "矩形", fill: .solid(red), stroke: StrokeStyle(width: 1.5))
        let rounded = ShapeObject(kind: .roundedRectangle, frame: CGRect(x: 110, y: 10, width: 80, height: 40), text: "圆角", fill: .solid(RGBAColor(red: 0.9, green: 0.9, blue: 0.2)), stroke: StrokeStyle(width: 1.5), shadow: ShadowStyle())
        let diamond = ShapeObject(kind: .diamond, frame: CGRect(x: 10, y: 70, width: 80, height: 60), text: "菱形", fill: .solid(RGBAColor(red: 0.2, green: 0.8, blue: 0.3)))
        let textBlock = ShapeObject(kind: .textBlock, frame: CGRect(x: 110, y: 70, width: 120, height: 60), text: "文字块\n第二行", textStyle: .defaultTextBlock, fill: .none, stroke: nil)
        let doc = makeDocument([.shape(rect), .shape(rounded), .shape(diamond), .shape(textBlock)])

        let context = makeCanvasContext(width: 320, height: 220)
        XCTAssertNoThrow(DocumentRenderer.draw(document: doc, in: context))
        let image = makeImage(from: context)

        // Rectangle interior is red.
        let rectCenter = pixel(in: image, x: 50, y: 30)
        XCTAssertGreaterThan(rectCenter.r, 0.7)
        XCTAssertLessThan(rectCenter.b, 0.3)
        XCTAssertEqual(rectCenter.a, 1, accuracy: 0.02)
        // Rounded rectangle interior is yellow-ish.
        let roundedCenter = pixel(in: image, x: 150, y: 30)
        XCTAssertGreaterThan(roundedCenter.r, 0.6)
        XCTAssertGreaterThan(roundedCenter.g, 0.6)
        XCTAssertLessThan(roundedCenter.b, 0.4)
        // Diamond center is green.
        let diamondCenter = pixel(in: image, x: 50, y: 100)
        XCTAssertGreaterThan(diamondCenter.g, 0.6)
        XCTAssertLessThan(diamondCenter.b, 0.6)
        // Everything transparent far away from content.
        let outside = pixel(in: image, x: 300, y: 210)
        XCTAssertEqual(outside.a, 0, accuracy: 0.02)
    }

    func testTextIsDrawnUprightInYDownContext() {
        // "L" is asymmetric vertically: the horizontal bar sits at the bottom of the glyph.
        // If text were drawn upside down (or mirrored), the wide strokes would be at the top.
        let style = TextStyle(fontName: "HelveticaNeue", fontSize: 64, color: .black, horizontalAlignment: .left, verticalAlignment: .top)
        let block = ShapeObject(kind: .textBlock, frame: CGRect(x: 10, y: 10, width: 180, height: 100), text: "L", textStyle: style, fill: .none, stroke: nil)
        let doc = makeDocument([.shape(block)])

        let context = makeCanvasContext(width: 200, height: 120)
        DocumentRenderer.draw(document: doc, in: context)
        let image = makeImage(from: context)

        var inkRows: [(y: Int, minX: Int, maxX: Int)] = []
        for y in 0..<image.height {
            var rowMin = image.width, rowMax = -1
            for x in 0..<image.width {
                if pixel(in: image, x: x, y: y).a > 0.3 {
                    rowMin = min(rowMin, x)
                    rowMax = max(rowMax, x)
                }
            }
            if rowMax >= 0 { inkRows.append((y, rowMin, rowMax)) }
        }
        XCTAssertGreaterThan(inkRows.count, 30, "expected visible glyph ink")

        let topSlice = inkRows.prefix(inkRows.count / 4)
        let bottomSlice = inkRows.suffix(inkRows.count / 6)
        let topWidth = topSlice.map { $0.maxX - $0.minX }.max() ?? 0
        let bottomWidth = bottomSlice.map { $0.maxX - $0.minX }.max() ?? 0
        XCTAssertGreaterThan(bottomWidth, topWidth * 2, "glyph appears vertically flipped")

        // With left alignment ink starts near the left inset (frame.minX + 4).
        let minInkX = inkRows.map { $0.minX }.min() ?? 0
        XCTAssertLessThan(minInkX, 30)
        XCTAssertGreaterThan(minInkX, 10)
    }

    func testTextHorizontalAndVerticalAlignment() {
        let style = TextStyle(fontName: "HelveticaNeue", fontSize: 12, horizontalAlignment: .center, verticalAlignment: .middle)
        let text = "Hello World"
        let measured = DocumentRenderer.textSize(for: text, style: style, maxWidth: 200)

        func inkBounds(alignment: TextStyle) -> CGRect {
            let shape = ShapeObject(kind: .textBlock, frame: CGRect(x: 10, y: 10, width: 200, height: 100), text: text, textStyle: alignment, fill: .none, stroke: nil)
            let context = makeCanvasContext(width: 220, height: 120)
            DocumentRenderer.drawShape(shape, in: context)
            let image = makeImage(from: context)
            var minX = image.width, maxX = -1, minY = image.height, maxY = -1
            for y in 0..<image.height {
                for x in 0..<image.width where pixel(in: image, x: x, y: y).a > 0.3 {
                    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                }
            }
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        }

        var leftStyle = style; leftStyle.horizontalAlignment = .left; leftStyle.verticalAlignment = .top
        var rightStyle = style; rightStyle.horizontalAlignment = .right; rightStyle.verticalAlignment = .bottom
        let leftInk = inkBounds(alignment: leftStyle)
        let centerInk = inkBounds(alignment: style)
        let rightInk = inkBounds(alignment: rightStyle)

        XCTAssertTrue(leftInk.insetBy(dx: -2, dy: -2).contains(CGPoint(x: leftInk.minX, y: leftInk.minY)))
        // Horizontal: left-aligned ink starts left of centered ink, which starts left of right-aligned ink.
        XCTAssertLessThan(leftInk.minX, centerInk.minX)
        XCTAssertLessThan(centerInk.minX, rightInk.minX)
        // Centered ink is roughly centered inside the frame (frame x 14..206 because of the 4pt inset).
        let centerMid = centerInk.midX
        XCTAssertEqual(Double(centerMid), Double(10 + 100), accuracy: 4)
        // Vertical: top-aligned ink sits above centered ink, which sits above bottom-aligned ink.
        XCTAssertLessThan(leftInk.minY, centerInk.minY)
        XCTAssertLessThan(centerInk.minY, rightInk.minY)
        XCTAssertGreaterThan(measured.width, 0)
    }

    func testConnectorLabelBoundsAndDrawing() {
        let label = ConnectorLabel(text: "标签 Label", position: .middle)
        let anchor = CGPoint(x: 120, y: 80)
        let bounds = DocumentRenderer.labelBounds(for: label, anchor: anchor)
        let textSize = DocumentRenderer.textSize(for: label.text, style: label.textStyle, maxWidth: nil)

        XCTAssertEqual(bounds.width, textSize.width + 8, accuracy: 0.001)
        XCTAssertEqual(bounds.height, textSize.height + 4, accuracy: 0.001)
        XCTAssertEqual(bounds.midX, anchor.x, accuracy: 0.001)
        XCTAssertEqual(bounds.midY, anchor.y, accuracy: 0.001)
        XCTAssertGreaterThan(bounds.width, 8)
        XCTAssertGreaterThan(bounds.height, 4)

        // Empty label still yields a small non-empty plate.
        let emptyLabel = ConnectorLabel(text: "", position: .middle)
        let emptyBounds = DocumentRenderer.labelBounds(for: emptyLabel, anchor: anchor)
        XCTAssertEqual(emptyBounds.width, 8, accuracy: 0.001)
        XCTAssertEqual(emptyBounds.height, 4, accuracy: 0.001)

        // Drawing produces visible pixels (plate + text), centered on the anchor.
        let context = makeCanvasContext(width: 240, height: 160)
        DocumentRenderer.drawConnectorLabel(label, anchor: anchor, in: context)
        let image = makeImage(from: context)
        let nonEmpty = countOpaquePixels(in: image)
        XCTAssertGreaterThan(nonEmpty, 100)

        var minX = image.width, maxX = -1, minY = image.height, maxY = -1
        for y in 0..<image.height {
            for x in 0..<image.width where pixel(in: image, x: x, y: y).a > 0.05 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        let inkBounds = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        XCTAssertEqual(Double(inkBounds.midX), Double(anchor.x), accuracy: 2)
        XCTAssertEqual(Double(inkBounds.midY), Double(anchor.y), accuracy: 2)
        // Plate is white-ish and covers the anchor center region.
        let platePixel = pixel(in: image, x: Int(anchor.x), y: Int(bounds.minY) + 1)
        XCTAssertGreaterThan(platePixel.a, 0.5)
    }

    func testConnectorWithRoundedCornersArrowsAndLabelDraws() {
        let a = ShapeObject(kind: .rectangle, frame: CGRect(x: 20, y: 100, width: 80, height: 60), fill: .solid(RGBAColor(white: 0.95)), stroke: StrokeStyle(width: 1))
        let b = ShapeObject(kind: .rectangle, frame: CGRect(x: 300, y: 100, width: 80, height: 60), fill: .solid(RGBAColor(white: 0.95)), stroke: StrokeStyle(width: 1))
        let connector = ConnectorObject(
            source: ConnectorEndpoint(objectID: a.id, side: .right),
            target: ConnectorEndpoint(objectID: b.id, side: .left),
            routing: .orthogonalAuto,
            style: ConnectorStyle(
                stroke: StrokeStyle(color: RGBAColor(red: 0.2, green: 0.2, blue: 0.2), width: 2, dash: [6, 3], cornerRadius: 8),
                startArrow: .filled,
                endArrow: .filled,
                opacity: 1
            ),
            label: ConnectorLabel(text: "关系", position: .middle)
        )
        let doc = makeDocument([.shape(a), .shape(b), .connector(connector)])
        let resolved = ConnectionResolver.resolve(document: doc)
        guard let r = resolved[connector.id] else { return XCTFail("connector not resolved") }
        XCTAssertGreaterThanOrEqual(r.points.count, 2)

        let context = makeCanvasContext(width: 420, height: 280)
        XCTAssertNoThrow(DocumentRenderer.drawConnector(connector, resolved: r, in: context))
        let image = makeImage(from: context)
        XCTAssertGreaterThan(countOpaquePixels(in: image), 500)

        // Filled arrowheads: the endpoint at the target's left edge is dark.
        let endTip = r.endPoint
        let arrowSample = pixel(in: image, x: Int(endTip.x) - 2, y: Int(endTip.y))
        XCTAssertLessThan(arrowSample.r, 0.5)
        XCTAssertGreaterThan(arrowSample.a, 0.5)

        // Start arrowhead: the endpoint at the source's right edge is dark.
        let startTip = r.startPoint
        let startSample = pixel(in: image, x: Int(startTip.x) + 2, y: Int(startTip.y))
        XCTAssertLessThan(startSample.r, 0.5)
        XCTAssertGreaterThan(startSample.a, 0.5)

        // Label plate exists around the label anchor.
        let anchor = ConnectionResolver.labelAnchor(for: r, position: .middle)
        let labelBox = DocumentRenderer.labelBounds(for: connector.label!, anchor: anchor)
        let plateSample = pixel(in: image, x: Int(labelBox.minX) + 2, y: Int(labelBox.midY))
        XCTAssertGreaterThan(plateSample.a, 0.5)
    }

    func testConnectorWithoutArrowsStillDrawsLine() {
        let a = ShapeObject(kind: .rectangle, frame: CGRect(x: 10, y: 10, width: 40, height: 40), fill: .solid(red), stroke: nil)
        let b = ShapeObject(kind: .rectangle, frame: CGRect(x: 200, y: 10, width: 40, height: 40), fill: .solid(blue), stroke: nil)
        let connector = ConnectorObject(
            source: ConnectorEndpoint(objectID: a.id, side: .right),
            target: ConnectorEndpoint(objectID: b.id, side: .left),
            routing: .orthogonalAuto,
            style: ConnectorStyle(stroke: StrokeStyle(color: .black, width: 4, dash: []), startArrow: .none, endArrow: .none, opacity: 1)
        )
        let doc = makeDocument([.shape(a), .shape(b), .connector(connector)])
        let resolved = ConnectionResolver.resolve(document: doc)
        let r = resolved[connector.id]!
        let context = makeCanvasContext(width: 260, height: 80)
        DocumentRenderer.drawConnector(connector, resolved: r, in: context)
        let image = makeImage(from: context)
        let mid = PolylineMath.pointAlong(r.points, distance: r.polylineLength / 2)
        let midPixel = pixel(in: image, x: Int(mid.x), y: Int(mid.y))
        XCTAssertLessThan(midPixel.r, 0.3)
        XCTAssertEqual(midPixel.a, 1, accuracy: 0.05)
    }

    // MARK: - Shape kinds

    func testSwimlaneDrawingHorizontalAndVertical() {
        let headerColor = RGBAColor(red: 0.2, green: 0.6, blue: 0.9)
        var horizontal = ShapeObject.makeDefault(kind: .swimlane(.horizontal), frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        horizontal.swimlaneHeaderSize = 30
        horizontal.swimlaneHeaderFill = .solid(headerColor)
        horizontal.fill = .solid(.white)
        horizontal.stroke = nil
        horizontal.text = "泳道"

        let context = makeCanvasContext(width: 200, height: 100)
        XCTAssertNoThrow(DocumentRenderer.drawShape(horizontal, in: context))
        let horizontalImage = makeImage(from: context)

        // Horizontal: top strip (y < 30) has the header fill; body (y > 30) is white.
        let headerPixel = pixel(in: horizontalImage, x: 10, y: 10)
        XCTAssertGreaterThan(headerPixel.b, 0.7)
        XCTAssertLessThan(headerPixel.r, 0.5)
        let bodyPixel = pixel(in: horizontalImage, x: 10, y: 80)
        XCTAssertGreaterThan(bodyPixel.r, 0.95)
        XCTAssertGreaterThan(bodyPixel.g, 0.95)
        XCTAssertEqual(bodyPixel.a, 1, accuracy: 0.02)

        // Title text is in the header band (some dark ink pixels near the header center).
        var headerInk = 0
        for y in 4..<28 {
            for x in 40..<160 {
                let p = pixel(in: horizontalImage, x: x, y: y)
                if p.r < 0.5 && p.g < 0.5 && p.b < 0.6 { headerInk += 1 }
            }
        }
        XCTAssertGreaterThan(headerInk, 10, "expected swimlane title text inside header band")

        // Vertical: left strip (x < 30) has the header fill; body to the right is white.
        var vertical = ShapeObject.makeDefault(kind: .swimlane(.vertical), frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        vertical.swimlaneHeaderSize = 30
        vertical.swimlaneHeaderFill = .solid(headerColor)
        vertical.fill = .solid(.white)
        vertical.stroke = nil
        vertical.text = ""

        let vContext = makeCanvasContext(width: 200, height: 100)
        XCTAssertNoThrow(DocumentRenderer.drawShape(vertical, in: vContext))
        let verticalImage = makeImage(from: vContext)

        let vHeader = pixel(in: verticalImage, x: 10, y: 50)
        XCTAssertGreaterThan(vHeader.b, 0.7)
        XCTAssertLessThan(vHeader.r, 0.5)
        let vBody = pixel(in: verticalImage, x: 100, y: 50)
        XCTAssertGreaterThan(vBody.r, 0.95)
        XCTAssertGreaterThan(vBody.g, 0.95)
    }

    func testRoundedRectangleDiamondAndTextBlockDrawing() {
        let rounded = ShapeObject(kind: .roundedRectangle, frame: CGRect(x: 0, y: 0, width: 100, height: 100), fill: .solid(red), stroke: nil, cornerRadius: 40)
        let diamond = ShapeObject(kind: .diamond, frame: CGRect(x: 0, y: 0, width: 100, height: 100), fill: .solid(blue), stroke: StrokeStyle(width: 2))

        let roundedContext = makeCanvasContext(width: 100, height: 100)
        XCTAssertNoThrow(DocumentRenderer.drawShape(rounded, in: roundedContext))
        let roundedImage = makeImage(from: roundedContext)
        let roundedCenter = pixel(in: roundedImage, x: 50, y: 50)
        XCTAssertGreaterThan(roundedCenter.r, 0.7)
        // Corner is clipped away by the large corner radius → transparent.
        let roundedCorner = pixel(in: roundedImage, x: 1, y: 1)
        XCTAssertEqual(roundedCorner.a, 0, accuracy: 0.05)
        // Mid-edge is filled.
        let roundedEdge = pixel(in: roundedImage, x: 50, y: 2)
        XCTAssertGreaterThan(roundedEdge.r, 0.7)

        let diamondContext = makeCanvasContext(width: 104, height: 104)
        diamondContext.translateBy(x: 2, y: 2) // keep the 2pt stroke inside the bitmap
        XCTAssertNoThrow(DocumentRenderer.drawShape(diamond, in: diamondContext))
        let diamondImage = makeImage(from: diamondContext)
        let diamondCenter = pixel(in: diamondImage, x: 52, y: 52)
        XCTAssertGreaterThan(diamondCenter.b, 0.7)
        // Diamond corners are empty.
        let diamondCorner = pixel(in: diamondImage, x: 6, y: 6)
        XCTAssertEqual(diamondCorner.a, 0, accuracy: 0.05)

        // Text block: no fill / stroke, only text ink.
        let textBlock = ShapeObject(kind: .textBlock, frame: CGRect(x: 10, y: 10, width: 120, height: 40), text: "文字", fill: .none, stroke: nil)
        let textContext = makeCanvasContext(width: 140, height: 60)
        XCTAssertNoThrow(DocumentRenderer.drawShape(textBlock, in: textContext))
        let textImage = makeImage(from: textContext)
        let ink = countOpaquePixels(in: textImage)
        XCTAssertGreaterThan(ink, 20)
        let backgroundColor = pixel(in: textImage, x: 135, y: 55)
        XCTAssertEqual(backgroundColor.a, 0, accuracy: 0.02)
    }

    func testImageShapeIsDecodedAspectFitAndUpright() {
        // 10x10 image: top half red, bottom half blue.
        let png = makeTestPNG(width: 10, height: 10, top: red, bottom: blue)
        let imageShape = ShapeObject(kind: .image, frame: CGRect(x: 0, y: 0, width: 100, height: 100), fill: .none, stroke: nil, imageData: png)
        let doc = makeDocument([.shape(imageShape)])

        let options = PNGExportOptions(area: .allContent, background: .transparent, scale: 2)
        guard let image = PNGRenderer.renderCGImage(document: doc, options: options) else {
            return XCTFail("expected CGImage")
        }
        XCTAssertEqual(image.width, 200)
        XCTAssertEqual(image.height, 200)
        // Top quarter is red, bottom quarter is blue → image upright in the y-down canvas.
        let topPixel = pixel(in: image, x: 100, y: 50)
        XCTAssertGreaterThan(topPixel.r, 0.7)
        XCTAssertLessThan(topPixel.b, 0.3)
        let bottomPixel = pixel(in: image, x: 100, y: 150)
        XCTAssertGreaterThan(bottomPixel.b, 0.7)
        XCTAssertLessThan(bottomPixel.r, 0.3)

        // Aspect fit: a 20x10 image in a 100x100 frame is centered vertically with transparent bands above/below.
        let widePNG = makeTestPNG(width: 20, height: 10, top: red, bottom: blue)
        let wideShape = ShapeObject(kind: .image, frame: CGRect(x: 0, y: 0, width: 100, height: 100), fill: .none, stroke: nil, imageData: widePNG)
        let wideContext = makeCanvasContext(width: 100, height: 100)
        XCTAssertNoThrow(DocumentRenderer.drawShape(wideShape, in: wideContext))
        let wideImage = makeImage(from: wideContext)
        // Band above the fitted image (y < 25) is transparent; the image spans y 25..75.
        let band = pixel(in: wideImage, x: 50, y: 5)
        XCTAssertEqual(band.a, 0, accuracy: 0.02)
        let fittedTop = pixel(in: wideImage, x: 50, y: 35)
        XCTAssertGreaterThan(fittedTop.r, 0.7)
        let fittedBottom = pixel(in: wideImage, x: 50, y: 65)
        XCTAssertGreaterThan(fittedBottom.b, 0.7)

        // Rounded image shape clips corners.
        var clipped = imageShape
        clipped.cornerRadius = 40
        let clippedContext = makeCanvasContext(width: 100, height: 100)
        XCTAssertNoThrow(DocumentRenderer.drawShape(clipped, in: clippedContext))
        let clippedImage = makeImage(from: clippedContext)
        let corner = pixel(in: clippedImage, x: 1, y: 1)
        XCTAssertEqual(corner.a, 0, accuracy: 0.05)
        let center = pixel(in: clippedImage, x: 50, y: 50)
        XCTAssertEqual(center.a, 1, accuracy: 0.05)

        // Invalid image data does not crash and simply draws nothing.
        let broken = ShapeObject(kind: .image, frame: CGRect(x: 0, y: 0, width: 50, height: 50), fill: .none, stroke: nil, imageData: Data([1, 2, 3, 4]))
        let brokenContext = makeCanvasContext(width: 60, height: 60)
        XCTAssertNoThrow(DocumentRenderer.drawShape(broken, in: brokenContext))
        XCTAssertEqual(countOpaquePixels(in: makeImage(from: brokenContext)), 0)
    }

    func testShapeOpacityAndShadowRendering() {
        // Opacity 0.5 over transparent background → half-alpha fill.
        let translucent = ShapeObject(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 60, height: 60), fill: .solid(red), stroke: nil, opacity: 0.5)
        let context = makeCanvasContext(width: 60, height: 60)
        DocumentRenderer.drawShape(translucent, in: context)
        let image = makeImage(from: context)
        let center = pixel(in: image, x: 30, y: 30)
        XCTAssertEqual(center.a, 0.5, accuracy: 0.03)

        // Shadow: pixels just outside the frame (below the rectangle, offset 0, 4, blur 4) are tinted.
        let shadowed = ShapeObject(
            kind: .rectangle,
            frame: CGRect(x: 20, y: 20, width: 60, height: 40),
            fill: .solid(red),
            stroke: nil,
            shadow: ShadowStyle(color: RGBAColor(red: 0, green: 0, blue: 0, alpha: 0.8), blur: 4, offsetX: 0, offsetY: 6)
        )
        let shadowContext = makeCanvasContext(width: 140, height: 100)
        DocumentRenderer.drawShape(shadowed, in: shadowContext)
        let shadowImage = makeImage(from: shadowContext)
        let shadowPixel = pixel(in: shadowImage, x: 50, y: 64)   // just below the rect bottom (y=60..62)
        XCTAssertGreaterThan(shadowPixel.a, 0.1, "expected shadow below the shape")
        XCTAssertLessThan(shadowPixel.r, 0.9)
        // Above the rectangle there is no shadow (positive offsetY).
        let abovePixel = pixel(in: shadowImage, x: 50, y: 10)
        XCTAssertEqual(abovePixel.a, 0, accuracy: 0.02)
        // The fill itself stays fully opaque.
        let fillPixel = pixel(in: shadowImage, x: 50, y: 40)
        XCTAssertEqual(fillPixel.a, 1, accuracy: 0.02)
        XCTAssertGreaterThan(fillPixel.r, 0.7)

        // PNG export at 2x keeps the shadow in the same canvas-space position and extent.
        let shadowDoc = makeDocument([.shape(shadowed)])
        guard let exported = PNGRenderer.renderCGImage(document: shadowDoc, options: PNGExportOptions(area: .allContent, background: .transparent, scale: 2)) else {
            return XCTFail("expected CGImage")
        }
        let bbox = DocumentRenderer.contentBounds(document: shadowDoc)!
        let belowX = Int((50 - bbox.minX) * 2)
        let belowY = Int((63 - bbox.minY) * 2)
        let exportedShadow = pixel(in: exported, x: belowX, y: belowY)
        XCTAssertGreaterThan(exportedShadow.a, 0.1, "expected shadow below the shape in 2x PNG export")
        XCTAssertLessThan(exportedShadow.r, 0.9)
        let aboveY = Int((16 - bbox.minY) * 2)
        let exportedAbove = pixel(in: exported, x: belowX, y: aboveY)
        XCTAssertEqual(exportedAbove.a, 0, accuracy: 0.02)
    }

    func testDashedStrokeAndCornerRadiusOnShapes() {
        let dashed = ShapeObject(
            kind: .rectangle,
            frame: CGRect(x: 10, y: 10, width: 80, height: 60),
            fill: .none,
            stroke: StrokeStyle(color: .black, width: 2, dash: [8, 6], cornerRadius: 0)
        )
        let context = makeCanvasContext(width: 100, height: 80)
        XCTAssertNoThrow(DocumentRenderer.drawShape(dashed, in: context))
        let image = makeImage(from: context)
        // Walk along the top edge (y = 10): with an 8/6 dash there must be both ink and gaps.
        var inked = 0, gaps = 0
        for x in 12..<88 {
            let p = pixel(in: image, x: x, y: 10)
            if p.a > 0.5 { inked += 1 } else if p.a < 0.05 { gaps += 1 }
        }
        XCTAssertGreaterThan(inked, 10)
        XCTAssertGreaterThan(gaps, 10)
        // Interior is transparent (fill none).
        let interior = pixel(in: image, x: 50, y: 40)
        XCTAssertEqual(interior.a, 0, accuracy: 0.02)
    }

    // MARK: - Assertion helper

    private func assertRectEqual(_ a: CGRect, _ b: CGRect, accuracy: CGFloat = 0.01, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(Double(a.minX), Double(b.minX), accuracy: Double(accuracy), "minX", file: file, line: line)
        XCTAssertEqual(Double(a.minY), Double(b.minY), accuracy: Double(accuracy), "minY", file: file, line: line)
        XCTAssertEqual(Double(a.maxX), Double(b.maxX), accuracy: Double(accuracy), "maxX", file: file, line: line)
        XCTAssertEqual(Double(a.maxY), Double(b.maxY), accuracy: Double(accuracy), "maxY", file: file, line: line)
    }
}
