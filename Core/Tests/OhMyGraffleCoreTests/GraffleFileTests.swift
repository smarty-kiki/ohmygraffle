import XCTest
import CoreGraphics
@testable import OhMyGraffleCore

final class GraffleFileTests: XCTestCase {

    // MARK: - ZipArchive

    func testZipArchiveRoundTripStoredAndDeflated() throws {
        let small = Data("hello".utf8)
        let large = Data(String(repeating: "ohmygraffle ", count: 2000).utf8)
        let entries = [
            ZipEntry(name: "data.plist", data: small),
            ZipEntry(name: "preview.jpeg", data: large),
            ZipEntry(name: "中文/图片.png", data: Data([0, 1, 2, 3, 255]))
        ]
        let archive = ZipArchive.archive(entries: entries)
        let parsed = try ZipArchive.unarchive(archive)
        XCTAssertEqual(parsed.map(\.name), entries.map(\.name))
        for (expected, actual) in zip(entries, parsed) {
            XCTAssertEqual(actual.data, expected.data)
        }
        // Large repetitive payload should be deflated (method 8) => archive much smaller.
        XCTAssertLessThan(archive.count, large.count / 2)
    }

    func testZipArchiveRejectsGarbage() {
        XCTAssertThrowsError(try ZipArchive.unarchive(Data("not a zip".utf8)))
        XCTAssertThrowsError(try ZipArchive.unarchive(Data()))
    }

    // MARK: - OmniGraffle package structure

    func testEncoderWritesOmniGraffleSchema() throws {
        let s1 = ShapeObject(kind: .rectangle, frame: CGRect(x: 100, y: 80, width: 140, height: 60), text: "开始",
                             textStyle: TextStyle(fontName: "PingFangSC-Semibold", fontSize: 16, isBold: true, color: RGBAColor(red: 1, green: 1, blue: 1)),
                             fill: .solid(RGBAColor(red: 0.2, green: 0.4, blue: 0.9)), stroke: StrokeStyle(color: .black, width: 2, dash: [6, 4], cornerRadius: 0))
        let s2 = ShapeObject(kind: .diamond, frame: CGRect(x: 400, y: 200, width: 120, height: 90), text: "判断", shadow: ShadowStyle())
        let s3 = ShapeObject(kind: .roundedRectangle, frame: CGRect(x: 700, y: 80, width: 140, height: 60), text: "结束", cornerRadius: 14)
        let c1 = ConnectorObject(
            source: ConnectorEndpoint(objectID: s1.id, side: .bottom),
            target: ConnectorEndpoint(objectID: s2.id, side: .top),
            routing: .orthogonalManual(waypoints: [CGPoint(x: 170, y: 190), CGPoint(x: 460, y: 190)]),
            style: ConnectorStyle(stroke: StrokeStyle(color: RGBAColor(red: 0.3, green: 0.3, blue: 0.35), width: 2, dash: [6, 4], cornerRadius: 6), startArrow: .none, endArrow: .filled),
            label: ConnectorLabel(text: "是", position: .middle)
        )
        let c2 = ConnectorObject(
            source: ConnectorEndpoint(objectID: s2.id, side: .right),
            target: ConnectorEndpoint(objectID: s3.id, side: .left),
            routing: .orthogonalAuto,
            style: ConnectorStyle(stroke: StrokeStyle(color: .black, width: 1.5), startArrow: .filled, endArrow: .none)
        )
        let doc = OmniDocument(canvas: Canvas(layers: [.layer(name: "主流程", objects: [.shape(s1), .shape(s2), .shape(s3), .connector(c1), .connector(c2)])]))

        let data = try OmnidraftFile.encode(doc)
        let entries = try ZipArchive.unarchive(data)
        let map = Dictionary(uniqueKeysWithValues: entries.map { ($0.name, $0.data) })
        let plistData = try XCTUnwrap(map["data.plist"])
        let root = try XCTUnwrap(PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any])
        XCTAssertEqual(root["FileType"] as? String, "zipped")
        XCTAssertEqual(root["GraphDocumentVersion"] as? Int, 16)
        XCTAssertEqual((root["ApplicationVersion"] as? [String])?.first, "com.omnigroup.OmniGraffle7.MacAppStore")
        // OmniGraffle 7.26 expects these top-level flags as "YES"/"NO" strings (bools crash it).
        XCTAssertEqual(root["GuidesVisible"] as? String, "YES")
        XCTAssertEqual(root["ReadOnly"] as? String, "NO")
        XCTAssertEqual(root["SmartAlignmentGuidesActive"] as? String, "YES")

        let sheet = try XCTUnwrap((root["Sheets"] as? [[String: Any]])?.first)
        XCTAssertEqual((sheet["Layers"] as? [[String: Any]])?.first?["Name"] as? String, "主流程")
        let graphics = try XCTUnwrap(sheet["GraphicsList"] as? [[String: Any]])
        let shapes = graphics.filter { ($0["Class"] as? String) == "ShapedGraphic" }
        let lines = graphics.filter { ($0["Class"] as? String) == "LineGraphic" }
        // 3 shapes + 1 label text shape.
        XCTAssertEqual(shapes.count, 4)
        XCTAssertEqual(lines.count, 2)

        // Rect with text, fill, stroke, dash pattern and magnets for attached connector.
        let rect = try XCTUnwrap(shapes.first { ($0["Shape"] as? String) == nil && ($0["Bounds"] as? String) == "{{100, 80}, {140, 60}}" })
        XCTAssertNotNil(rect["Bounds"] as? String)
        let style = try XCTUnwrap(rect["Style"] as? [String: Any])
        XCTAssertNotNil((style["fill"] as? [String: Any])?["Color"])
        let stroke = try XCTUnwrap(style["stroke"] as? [String: Any])
        XCTAssertEqual(stroke["Pattern"] as? Int, 1)
        XCTAssertEqual(stroke["Width"] as? Double, 2)
        XCTAssertNotNil((rect["FontInfo"] as? [String: Any])?["Font"])
        XCTAssertTrue(((rect["Text"] as? [String: Any])?["Text"] as? String)?.contains("rtf") == true)
        XCTAssertNotNil(rect["Magnets"] as? [String])

        let diamond = try XCTUnwrap(shapes.first { ($0["Shape"] as? String) == "Diamond" })
        XCTAssertEqual((diamond["Style"] as? [String: Any])?["shadow"] as? [String: Any] != nil, true)

        let roundRect = try XCTUnwrap(shapes.first { ($0["Shape"] as? String) == "RoundRect" })
        let rrStroke = try XCTUnwrap((roundRect["Style"] as? [String: Any])?["stroke"] as? [String: Any])
        XCTAssertEqual(rrStroke["CornerRadius"] as? Double, 14)

        // Line with waypoints, arrows, dash pattern, and head/tail magnet info.
        let line = try XCTUnwrap(lines.first { ($0["Points"] as? [String])?.count == 4 })
        XCTAssertEqual((line["LogicalPath"] as? [String: Any])?["elements"] as? [[String: Any]] != nil, true)
        XCTAssertNotNil((line["Tail"] as? [String: Any])?["ID"])
        XCTAssertNotNil((line["Head"] as? [String: Any])?["ID"])
        XCTAssertNotNil((line["Head"] as? [String: Any])?["Info"])
        let lineStroke = try XCTUnwrap((line["Style"] as? [String: Any])?["stroke"] as? [String: Any])
        XCTAssertEqual(lineStroke["HeadArrow"] as? String, "FilledArrow")
        XCTAssertNil(lineStroke["TailArrow"])
        XCTAssertEqual(lineStroke["Pattern"] as? Int, 1)
        XCTAssertEqual(lineStroke["CornerRadius"] as? Double, 6)

        let otherLine = try XCTUnwrap(lines.first { ($0["Points"] as? [String])?.count != 4 })
        let otherStroke = try XCTUnwrap((otherLine["Style"] as? [String: Any])?["stroke"] as? [String: Any])
        XCTAssertEqual(otherStroke["TailArrow"] as? String, "FilledArrow")

        // Rich model survives our own roundtrip exactly (snapshot entry).
        XCTAssertEqual(try OmnidraftFile.decode(data), doc)

        // Semantic import of the stripped package (as if saved by OmniGraffle) preserves the essentials.
        let semantic = try OmnidraftFile.decode(ZipArchive.archive(entries: entries.filter { $0.name != "ohmygraffle.json" }))
        let importedShapes = semantic.allShapes()
        let importedConnectors = semantic.allConnectors()
        XCTAssertEqual(importedShapes.count, 4) // 3 shapes + connector label exported as a text shape
        XCTAssertTrue(importedShapes.contains { $0.text == "是" })
        XCTAssertEqual(importedConnectors.count, 2)
        let importedRect = try XCTUnwrap(importedShapes.first { $0.text == "开始" })
        XCTAssertEqual(importedRect.fill, .solid(RGBAColor(red: 0.2, green: 0.4, blue: 0.9)))
        XCTAssertEqual(importedRect.stroke?.width, 2)
        XCTAssertEqual(importedRect.stroke?.dash, [6, 4])
        XCTAssertTrue(importedRect.textStyle.isBold)
        let importedDiamond = try XCTUnwrap(importedShapes.first { $0.kind == .diamond })
        XCTAssertEqual(importedDiamond.text, "判断")
        XCTAssertNotNil(importedDiamond.shadow)
        let importedRound = try XCTUnwrap(importedShapes.first { $0.kind == .roundedRectangle })
        XCTAssertEqual(importedRound.cornerRadius, 14)
        let importedLine = try XCTUnwrap(importedConnectors.first { $0.routing.waypoints.count == 2 })
        XCTAssertEqual(importedLine.source.side, .bottom)
        XCTAssertEqual(importedLine.target.side, .top)
        XCTAssertEqual(importedLine.style.endArrow, .filled)
        XCTAssertEqual(importedLine.style.startArrow, .none)
        XCTAssertEqual(importedLine.style.stroke.cornerRadius, 6)
    }

    func testZOrderIsReversedBetweenModelAndOmniGraffleList() throws {
        let bottom = ShapeObject(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 100, height: 100), text: "bottom")
        let top = ShapeObject(kind: .rectangle, frame: CGRect(x: 20, y: 20, width: 100, height: 100), text: "top")
        let doc = OmniDocument(canvas: Canvas(layers: [.layer(name: "图层 1", objects: [.shape(bottom), .shape(top)])]))
        let data = try OmnidraftFile.encode(doc)
        let entries = try ZipArchive.unarchive(data)
        let plistData = try XCTUnwrap(entries.first { $0.name == "data.plist" }?.data)
        let root = try XCTUnwrap(PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any])
        let sheet = try XCTUnwrap((root["Sheets"] as? [[String: Any]])?.first)
        let list = try XCTUnwrap(sheet["GraphicsList"] as? [[String: Any]])
        XCTAssertEqual(list.compactMap { $0["Bounds"] as? String }, ["{{20, 20}, {100, 100}}", "{{0, 0}, {100, 100}}"],
                       "OmniGraffle GraphicsList is front-to-back: topmost shape first")
        let semantic = try OmnidraftFile.decode(ZipArchive.archive(entries: entries.filter { $0.name != "ohmygraffle.json" }))
        XCTAssertEqual(semantic.allShapes().map(\.text), ["bottom", "top"], "Imported order restores back-to-front model order")
    }

    func testImageShapeExportsImageEntry() throws {
        // 4x4 PNG-ish data already PNG -> kept as is.
        let pngHeader = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0])
        let shape = ShapeObject(kind: .image, frame: CGRect(x: 10, y: 10, width: 80, height: 60), imageData: pngHeader)
        let doc = OmniDocument(canvas: Canvas(layers: [.layer(name: "图层 1", objects: [.shape(shape)])]))
        let data = try OmnidraftFile.encode(doc)
        let entries = try ZipArchive.unarchive(data)
        let map = Dictionary(uniqueKeysWithValues: entries.map { ($0.name, $0.data) })
        XCTAssertEqual(map["image1.png"], pngHeader)
        let root = try XCTUnwrap(PropertyListSerialization.propertyList(from: try XCTUnwrap(map["data.plist"]), options: [], format: nil) as? [String: Any])
        XCTAssertEqual(root["ImageCounter"] as? Int, 1)
        let sheet = try XCTUnwrap((root["Sheets"] as? [[String: Any]])?.first)
        let shapeDict = try XCTUnwrap((sheet["GraphicsList"] as? [[String: Any]])?.first)
        XCTAssertEqual(shapeDict["ImageID"] as? Int, 1)

        // Semantic decode restores image shape + bytes.
        let semantic = try OmnidraftFile.decode(ZipArchive.archive(entries: entries.filter { $0.name != "ohmygraffle.json" }))
        let imported = try XCTUnwrap(semantic.allShapes().first)
        XCTAssertEqual(imported.kind, .image)
        XCTAssertEqual(imported.imageData, pngHeader)
    }

    func testImportEditedOmniGraffleFileDropsSnapshotAndUsesPlist() throws {
        // Simulate OmniGraffle re-saving: snapshot removed, plist edited (extra shape added).
        let s1 = ShapeObject(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 100, height: 50), text: "A")
        let s2 = ShapeObject(kind: .diamond, frame: CGRect(x: 200, y: 100, width: 80, height: 80), text: "B")
        let c = ConnectorObject(source: ConnectorEndpoint(objectID: s1.id, side: .right), target: ConnectorEndpoint(objectID: s2.id, side: .left))
        let doc = OmniDocument(canvas: Canvas(layers: [.layer(name: "图层 1", objects: [.shape(s1), .shape(s2), .connector(c)])]))
        var entries = try ZipArchive.unarchive(try OmnidraftFile.encode(doc))
        entries.removeAll { $0.name == "ohmygraffle.json" }
        let decoded = try OmnidraftFile.decode(ZipArchive.archive(entries: entries))
        XCTAssertEqual(decoded.allShapes().count, 2)
        XCTAssertEqual(decoded.allConnectors().count, 1)
        XCTAssertTrue(decoded.allShapes().contains { $0.kind == .diamond })
    }

    func testDecodeRejectsMissingDataPlist() {
        let zip = ZipArchive.archive(entries: [ZipEntry(name: "preview.jpeg", data: Data([1, 2, 3]))])
        XCTAssertThrowsError(try OmnidraftFile.decode(zip)) { error in
            guard case OmnidraftError.invalidData = error else {
                return XCTFail("Expected invalidData, got \(error)")
            }
        }
    }

    func testDecodeRejectsCorruptDataPlist() {
        // Valid plist but not a dictionary.
        let wrongRoot = ZipArchive.archive(entries: [ZipEntry(name: "data.plist", data: Data("garbage".utf8))])
        XCTAssertThrowsError(try OmnidraftFile.decode(wrongRoot)) { error in
            guard case OmnidraftError.invalidData = error else {
                return XCTFail("Expected invalidData, got \(error)")
            }
        }
        // Unparseable bytes.
        let garbage = ZipArchive.archive(entries: [ZipEntry(name: "data.plist", data: Data([0x00, 0x01, 0xFF, 0x7F]))])
        XCTAssertThrowsError(try OmnidraftFile.decode(garbage)) { error in
            guard case OmnidraftError.malformedJSON = error else {
                return XCTFail("Expected malformedJSON, got \(error)")
            }
        }
    }

    // MARK: - Real OmniGraffle files (best-effort import)

    func testImportRealOmniGraffleFile() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [
            home.appendingPathComponent("Documents/擂饭/归因图.graffle"),
            home.appendingPathComponent("Documents/金粒门/系统关联图.graffle")
        ]
        guard let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            throw XCTSkip("No real OmniGraffle sample file available on this machine")
        }
        let data = try Data(contentsOf: url)
        let doc = try OmnidraftFile.decode(data)
        let shapes = doc.allShapes()
        let connectors = doc.allConnectors()
        XCTAssertGreaterThan(shapes.count, 1, "Expected real OmniGraffle shapes to import")
        XCTAssertGreaterThan(connectors.count, 0, "Expected real OmniGraffle lines to import")
        XCTAssertTrue(shapes.contains { !$0.text.isEmpty }, "Expected text to be extracted from RTF")
        XCTAssertTrue(shapes.allSatisfy { $0.frame.width > 0 && $0.frame.height > 0 })
        for connector in connectors {
            XCTAssertNotNil(doc.shape(withID: connector.source.objectID))
            XCTAssertNotNil(doc.shape(withID: connector.target.objectID))
        }
    }

    // MARK: - Multiple connector labels (three formal positions)

    func testConnectorSupportsThreeIndependentLabels() throws {
        let s1 = ShapeObject(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 100, height: 60), text: "A")
        let s2 = ShapeObject(kind: .rectangle, frame: CGRect(x: 300, y: 0, width: 100, height: 60), text: "B")
        var connector = ConnectorObject(
            source: ConnectorEndpoint(objectID: s1.id, side: .right),
            target: ConnectorEndpoint(objectID: s2.id, side: .left),
            routing: .orthogonalManual(waypoints: []),
            style: .default
        )
        connector.setLabel(ConnectorLabel(text: "起点标签", position: .nearStart), at: .nearStart)
        connector.setLabel(ConnectorLabel(text: "正中标签", position: .middle), at: .middle)
        connector.setLabel(ConnectorLabel(text: "终点标签", position: .nearEnd), at: .nearEnd)
        XCTAssertEqual(connector.labels.map(\.position), [.nearStart, .middle, .nearEnd])
        XCTAssertEqual(connector.labels.map(\.text), ["起点标签", "正中标签", "终点标签"])

        // Removing one position keeps the other two.
        var partial = connector
        partial.setLabel(nil, at: .middle)
        XCTAssertEqual(partial.labels.map(\.text), ["起点标签", "终点标签"])
        XCTAssertNil(partial.label(at: .middle))

        let doc = OmniDocument(canvas: Canvas(layers: [.layer(name: "图层 1", objects: [.shape(s1), .shape(s2), .connector(connector)])]))
        let data = try OmnidraftFile.encode(doc)
        let decoded = try OmnidraftFile.decode(data)
        XCTAssertEqual(decoded, doc)
        XCTAssertEqual(decoded.allConnectors().first?.labels.count, 3)

        // Search finds each label independently, in canonical position order.
        let hits = DocumentSearch.search("标签", in: doc).filter(\.isConnectorLabel)
        XCTAssertEqual(hits.map(\.matchedText), ["起点标签", "正中标签", "终点标签"])

        // Click position → nearest of the three thirds of the polyline.
        let resolved = try XCTUnwrap(ConnectionResolver.resolve(document: doc)[connector.id])
        let total = resolved.polylineLength
        XCTAssertEqual(ConnectionResolver.labelPosition(for: PolylineMath.pointAlong(resolved.points, distance: total * 0.1), on: resolved), .nearStart)
        XCTAssertEqual(ConnectionResolver.labelPosition(for: PolylineMath.pointAlong(resolved.points, distance: total * 0.5), on: resolved), .middle)
        XCTAssertEqual(ConnectionResolver.labelPosition(for: PolylineMath.pointAlong(resolved.points, distance: total * 0.9), on: resolved), .nearEnd)

        // Content bounds include all three label plates.
        let bounds = try XCTUnwrap(DocumentRenderer.contentBounds(document: doc))
        for position in ConnectorLabelPosition.orderedCases {
            let label = try XCTUnwrap(connector.label(at: position))
            let anchor = ConnectionResolver.labelAnchor(for: resolved, position: position)
            let plate = DocumentRenderer.labelBounds(for: label, anchor: anchor)
            XCTAssertTrue(bounds.contains(CGPoint(x: plate.midX, y: plate.midY)), "bounds should include \(position)")
        }

        // Legacy single-label payload (`label` key) still decodes.
        let encoded = try JSONEncoder().encode(connector)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let labelObjects = try XCTUnwrap(object["labels"] as? [[String: Any]])
        object["label"] = labelObjects[1]
        object.removeValue(forKey: "labels")
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        let legacy = try JSONDecoder().decode(ConnectorObject.self, from: legacyData)
        XCTAssertEqual(legacy.labels.map(\.text), ["正中标签"])
    }
}
