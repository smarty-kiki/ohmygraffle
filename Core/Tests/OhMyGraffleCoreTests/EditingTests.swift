import XCTest
import CoreGraphics
@testable import OhMyGraffleCore

final class EditingTests: XCTestCase {

    // MARK: - Helpers

    private func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: x, y: y, width: w, height: h)
    }

    private func assertRect(
        _ actual: CGRect,
        _ expected: CGRect,
        accuracy: CGFloat = 0.0001,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(actual.minX, expected.minX, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.minY, expected.minY, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.width, expected.width, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.height, expected.height, accuracy: accuracy, file: file, line: line)
    }

    // MARK: - Frames & selection

    func testFrameAndBoundingBox() {
        var doc = OmniDocument.newDocument()
        let a = DocumentEditing.addShape(kind: .rectangle, frame: rect(10, 20, 100, 50), in: &doc)
        let b = DocumentEditing.addShape(kind: .diamond, frame: rect(200, 100, 50, 50), in: &doc)

        assertRect(DocumentEditing.frame(of: a.id, in: doc)!, rect(10, 20, 100, 50))
        assertRect(DocumentEditing.frame(of: b.id, in: doc)!, rect(200, 100, 50, 50))
        XCTAssertNil(DocumentEditing.frame(of: UUID(), in: doc))

        let union = DocumentEditing.boundingBox(of: [a.id, b.id], in: doc)!
        assertRect(union, rect(10, 20, 240, 130))
        XCTAssertNil(DocumentEditing.boundingBox(of: [], in: doc))
        XCTAssertNil(DocumentEditing.boundingBox(of: [UUID()], in: doc))

        // Group frame = recursive union of children.
        let gid = DocumentEditing.groupGraphics(ids: [a.id, b.id], in: &doc)!
        assertRect(DocumentEditing.frame(of: gid, in: doc)!, rect(10, 20, 240, 130))
        assertRect(DocumentEditing.boundingBox(of: [gid], in: doc)!, rect(10, 20, 240, 130))

        // Connector frame = bbox of resolved polyline.
        var doc2 = OmniDocument.newDocument()
        let s1 = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 100, 60), in: &doc2)
        let s2 = DocumentEditing.addShape(kind: .rectangle, frame: rect(300, 0, 100, 60), in: &doc2)
        let c = DocumentEditing.addConnector(from: s1.id, to: s2.id, in: &doc2)!
        let resolved = ConnectionResolver.resolve(document: doc2)
        let expected = CGRect(bounding: resolved[c.id]!.points)!
        assertRect(DocumentEditing.frame(of: c.id, in: doc2, resolved: resolved)!, expected)
        assertRect(DocumentEditing.frame(of: c.id, in: doc2)!, expected)
        // Connector bounding box matches too.
        let box = DocumentEditing.boundingBox(of: [s1.id, c.id], in: doc2, resolved: resolved)!
        let expectedUnion = rect(0, 0, 100, 60).union(expected)
        assertRect(box, expectedUnion)
    }

    func testTopLevelSelection() {
        var doc = OmniDocument.newDocument()
        let a = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 20, 20), in: &doc)
        let b = DocumentEditing.addShape(kind: .rectangle, frame: rect(30, 0, 20, 20), in: &doc)
        let c = DocumentEditing.addShape(kind: .rectangle, frame: rect(60, 0, 20, 20), in: &doc)
        let g1 = DocumentEditing.groupGraphics(ids: [a.id, b.id], in: &doc)!
        let g2 = DocumentEditing.groupGraphics(ids: [g1, c.id], in: &doc)!
        let d = DocumentEditing.addShape(kind: .rectangle, frame: rect(120, 0, 20, 20), in: &doc)
        let unknown = UUID()

        XCTAssertEqual(DocumentEditing.topLevelSelection([g2, g1, a.id, d.id], in: doc), [g2, d.id])
        XCTAssertEqual(DocumentEditing.topLevelSelection([g1, a.id, d.id], in: doc), [g1, d.id])
        XCTAssertEqual(DocumentEditing.topLevelSelection([a.id, d.id], in: doc), [a.id, d.id])
        XCTAssertEqual(DocumentEditing.topLevelSelection([], in: doc), [])
        XCTAssertEqual(DocumentEditing.topLevelSelection([unknown], in: doc), [unknown])
    }

    // MARK: - Layers

    func testEnsureEditableLayerAutoCreates() {
        var empty = OmniDocument(canvas: Canvas(layers: []))
        let firstID = DocumentEditing.ensureEditableLayer(in: &empty)
        XCTAssertEqual(empty.canvas.layers.count, 1)
        XCTAssertEqual(empty.canvas.layers[0].id, firstID)
        XCTAssertEqual(empty.canvas.layers[0].name, "图层 1")
        XCTAssertNil(empty.canvas.layers[0].children)
        XCTAssertEqual(empty.allLeafLayers().count, 1)
        // Calling again returns the existing leaf layer.
        XCTAssertEqual(DocumentEditing.ensureEditableLayer(in: &empty), firstID)

        // Only empty groups exist -> a new leaf layer is appended at root.
        let emptyGroup = LayerNode.group(name: "空组", children: [])
        var grouped = OmniDocument(canvas: Canvas(layers: [emptyGroup]))
        let created = DocumentEditing.ensureEditableLayer(in: &grouped)
        XCTAssertEqual(grouped.canvas.layers.count, 2)
        XCTAssertEqual(grouped.canvas.layers[1].id, created)
        XCTAssertNil(grouped.canvas.layers[1].children)

        // Default document already has a leaf layer.
        var doc = OmniDocument.newDocument()
        XCTAssertEqual(DocumentEditing.ensureEditableLayer(in: &doc), doc.canvas.layers[0].id)
        XCTAssertEqual(doc.canvas.layers.count, 1)
    }

    // MARK: - Creation

    func testAddShapeAndImage() {
        var doc = OmniDocument.newDocument()
        let layerID = doc.allLeafLayers()[0].id

        let s1 = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 100, 60), in: &doc)
        XCTAssertEqual(doc.allLeafLayers()[0].objects.count, 1)
        XCTAssertEqual(doc.allLeafLayers()[0].objects[0].id, s1.id)
        XCTAssertEqual(doc.shape(withID: s1.id)?.kind, .rectangle)
        XCTAssertEqual(doc.shape(withID: s1.id)?.frame, rect(0, 0, 100, 60))

        // Defaults by kind.
        let text = DocumentEditing.addShape(kind: .textBlock, frame: rect(5, 5, 80, 30), in: &doc)
        XCTAssertEqual(text.text, "文本")
        XCTAssertEqual(text.fill, .none)
        XCTAssertNil(text.stroke)
        XCTAssertEqual(text.kind, .textBlock)
        let rounded = DocumentEditing.addShape(kind: .roundedRectangle, frame: rect(0, 0, 40, 40), in: &doc)
        XCTAssertEqual(rounded.cornerRadius, 10)
        let diamond = DocumentEditing.addShape(kind: .diamond, frame: rect(0, 0, 40, 40), in: &doc)
        XCTAssertEqual(diamond.kind, .diamond)
        let lane = DocumentEditing.addShape(kind: .swimlane(.horizontal), frame: rect(0, 0, 200, 120), in: &doc)
        XCTAssertEqual(lane.swimlaneHeaderSize, 36)
        XCTAssertEqual(lane.text, "泳道")

        // Explicit insertion index clamps; 0 inserts before existing objects.
        let first = ShapeObject(kind: .rectangle, frame: rect(1, 1, 10, 10))
        let inserted = DocumentEditing.addShape(first, to: &doc, layerID: layerID, at: 0)
        XCTAssertEqual(doc.allLeafLayers()[0].objects.first?.id, inserted.id)
        let clampedShape = DocumentEditing.addShape(ShapeObject(kind: .rectangle, frame: rect(2, 2, 10, 10)), to: &doc, layerID: layerID, at: 9999)
        XCTAssertEqual(doc.allLeafLayers()[0].objects.last?.id, clampedShape.id)

        // Invalid layer id falls back to the first leaf layer.
        let secondLayer = LayerNode.layer(name: "图层 2")
        doc.canvas.layers.append(secondLayer)
        let preCount = doc.allLeafLayers()[0].objects.count
        let fallback = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 10, 10), in: &doc, layerID: UUID())
        XCTAssertEqual(doc.allLeafLayers()[0].objects.count, preCount + 1)
        XCTAssertTrue(doc.allLeafLayers()[0].objects.contains { $0.id == fallback.id })

        // Group layer id falls back to the first leaf layer.
        let groupLayer = LayerNode.group(name: "层组", children: [LayerNode.layer(name: "子图层")])
        doc.canvas.layers.append(groupLayer)
        let groupFallback = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 10, 10), in: &doc, layerID: groupLayer.id)
        XCTAssertTrue(doc.allLeafLayers()[0].objects.contains { $0.id == groupFallback.id })

        // Explicit valid leaf layer -> goes into that layer.
        let target = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 10, 10), in: &doc, layerID: secondLayer.id)
        XCTAssertEqual(doc.allLeafLayers()[1].objects.map { $0.id }, [target.id])

        // Add into a leaf layer nested inside a layer group.
        let nestedLeafID = groupLayer.children![0].id
        let nested = DocumentEditing.addShape(kind: .diamond, frame: rect(0, 0, 20, 20), in: &doc, layerID: nestedLeafID)
        XCTAssertEqual(doc.allLeafLayers().first(where: { $0.id == nestedLeafID })?.objects.map { $0.id }, [nested.id])

        // Image.
        let data = Data([1, 2, 3, 4])
        let image = DocumentEditing.addImage(data: data, frame: rect(20, 20, 64, 64), in: &doc)
        XCTAssertEqual(image.kind, .image)
        XCTAssertEqual(image.imageData, data)
        XCTAssertEqual(image.fill, .none)
        XCTAssertNil(image.stroke)
        XCTAssertEqual(doc.shape(withID: image.id)?.imageData, data)
    }

    func testAddConnectorSuggestedSides() {
        var doc = OmniDocument.newDocument()
        let center = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 100, 100), in: &doc)
        let right = DocumentEditing.addShape(kind: .rectangle, frame: rect(300, 0, 100, 100), in: &doc)
        let left = DocumentEditing.addShape(kind: .rectangle, frame: rect(-300, 0, 100, 100), in: &doc)
        let below = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 250, 100, 100), in: &doc)
        let above = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, -250, 100, 100), in: &doc)

        let toRight = DocumentEditing.suggestedSides(from: center.id, to: right.id, in: doc)
        XCTAssertEqual(toRight.source, .right)
        XCTAssertEqual(toRight.target, .left)
        let toLeft = DocumentEditing.suggestedSides(from: center.id, to: left.id, in: doc)
        XCTAssertEqual(toLeft.source, .left)
        XCTAssertEqual(toLeft.target, .right)
        let toBelow = DocumentEditing.suggestedSides(from: center.id, to: below.id, in: doc)
        XCTAssertEqual(toBelow.source, .bottom)
        XCTAssertEqual(toBelow.target, .top)
        let toAbove = DocumentEditing.suggestedSides(from: center.id, to: above.id, in: doc)
        XCTAssertEqual(toAbove.source, .top)
        XCTAssertEqual(toAbove.target, .bottom)
        // Self loop.
        let selfSides = DocumentEditing.suggestedSides(from: center.id, to: center.id, in: doc)
        XCTAssertEqual(selfSides.source, .right)
        XCTAssertEqual(selfSides.target, .bottom)

        guard let connector = DocumentEditing.addConnector(from: center.id, to: right.id, in: &doc) else {
            XCTFail("connector not created")
            return
        }
        XCTAssertEqual(connector.source.objectID, center.id)
        XCTAssertEqual(connector.source.side, .right)
        XCTAssertEqual(connector.target.objectID, right.id)
        XCTAssertEqual(connector.target.side, .left)
        XCTAssertEqual(connector.routing, .orthogonalAuto)
        // Appended last (top) in the source shape's leaf layer.
        XCTAssertEqual(doc.allLeafLayers()[0].objects.last?.id, connector.id)
        XCTAssertEqual(doc.connector(withID: connector.id), connector)

        // Missing shapes.
        XCTAssertNil(DocumentEditing.addConnector(from: center.id, to: UUID(), in: &doc))
        XCTAssertNil(DocumentEditing.addConnector(from: UUID(), to: center.id, in: &doc))
        XCTAssertNil(DocumentEditing.addConnector(
            source: ConnectorEndpoint(objectID: center.id, side: .top),
            target: ConnectorEndpoint(objectID: UUID(), side: .top),
            in: &doc
        ))

        // Explicit endpoints, manual routing.
        let manual = ConnectorRouting.orthogonalManual(waypoints: [CGPoint(x: 150, y: 30)])
        let explicit = DocumentEditing.addConnector(
            source: ConnectorEndpoint(objectID: center.id, side: .top),
            target: ConnectorEndpoint(objectID: below.id, side: .left),
            in: &doc,
            routing: manual
        )!
        XCTAssertEqual(explicit.source.side, .top)
        XCTAssertEqual(explicit.target.side, .left)
        XCTAssertEqual(explicit.routing, manual)
        XCTAssertEqual(doc.allLeafLayers()[0].objects.last?.id, explicit.id)
        XCTAssertEqual(doc.allConnectors().count, 2)

        // Connector between shapes nested inside a group still goes to the containing leaf layer.
        let gid = DocumentEditing.groupGraphics(ids: [left.id, above.id], in: &doc)!
        XCTAssertNotNil(gid)
        let fromGroupChild = DocumentEditing.addConnector(from: left.id, to: above.id, in: &doc)!
        XCTAssertEqual(doc.layerID(containing: fromGroupChild.id), doc.allLeafLayers()[0].id)
        XCTAssertEqual(doc.allConnectors().count, 3)
    }

    // MARK: - Move / resize / scale

    func testMoveShapeGroupAndConnector() {
        var doc = OmniDocument.newDocument()
        let a = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 100, 60), in: &doc)
        let b = DocumentEditing.addShape(kind: .rectangle, frame: rect(200, 0, 100, 60), in: &doc)

        DocumentEditing.move(ids: [a.id], by: CGSize(width: 15, height: -25), in: &doc)
        assertRect(doc.shape(withID: a.id)!.frame, rect(15, -25, 100, 60))
        assertRect(doc.shape(withID: b.id)!.frame, rect(200, 0, 100, 60))

        // Move group: all descendants translate.
        let gid = DocumentEditing.groupGraphics(ids: [a.id, b.id], in: &doc)!
        DocumentEditing.move(ids: [gid], by: CGSize(width: 10, height: 20), in: &doc)
        assertRect(doc.shape(withID: a.id)!.frame, rect(25, -5, 100, 60))
        assertRect(doc.shape(withID: b.id)!.frame, rect(210, 20, 100, 60))
        assertRect(DocumentEditing.frame(of: gid, in: doc)!, rect(25, -5, 285, 85))

        // Selecting group + child moves only once (top-level normalization).
        DocumentEditing.move(ids: [gid, a.id], by: CGSize(width: 5, height: 5), in: &doc)
        assertRect(doc.shape(withID: a.id)!.frame, rect(30, 0, 100, 60))
        assertRect(doc.shape(withID: b.id)!.frame, rect(215, 25, 100, 60))

        // Nested group.
        var doc2 = OmniDocument.newDocument()
        let c = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 50, 50), in: &doc2)
        let d = DocumentEditing.addShape(kind: .rectangle, frame: rect(100, 100, 50, 50), in: &doc2)
        let inner = DocumentEditing.groupGraphics(ids: [c.id, d.id], in: &doc2)!
        let e = DocumentEditing.addShape(kind: .rectangle, frame: rect(-100, -100, 50, 50), in: &doc2)
        let outer = DocumentEditing.groupGraphics(ids: [inner, e.id], in: &doc2)!
        DocumentEditing.move(ids: [outer], by: CGSize(width: -3, height: 7), in: &doc2)
        assertRect(doc2.shape(withID: c.id)!.frame, rect(-3, 7, 50, 50))
        assertRect(doc2.shape(withID: d.id)!.frame, rect(97, 107, 50, 50))
        assertRect(doc2.shape(withID: e.id)!.frame, rect(-103, -93, 50, 50))

        // Manual connector waypoints move with the connector; auto connectors have no stored waypoints.
        var doc3 = OmniDocument.newDocument()
        let s1 = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 100, 60), in: &doc3)
        let s2 = DocumentEditing.addShape(kind: .rectangle, frame: rect(300, 0, 100, 60), in: &doc3)
        let manual = DocumentEditing.addConnector(
            from: s1.id,
            to: s2.id,
            in: &doc3,
            routing: .orthogonalManual(waypoints: [CGPoint(x: 150, y: 0), CGPoint(x: 150, y: 30)])
        )!
        let auto = DocumentEditing.addConnector(from: s1.id, to: s2.id, in: &doc3)!
        DocumentEditing.move(ids: [manual.id, auto.id], by: CGSize(width: 7, height: 9), in: &doc3)
        XCTAssertEqual(
            doc3.connector(withID: manual.id)!.routing,
            .orthogonalManual(waypoints: [CGPoint(x: 157, y: 9), CGPoint(x: 157, y: 39)])
        )
        XCTAssertEqual(doc3.connector(withID: auto.id)!.routing, .orthogonalAuto)
        assertRect(doc3.shape(withID: s1.id)!.frame, rect(0, 0, 100, 60))
        // Unknown id: no-op.
        DocumentEditing.move(ids: [UUID()], by: CGSize(width: 5, height: 5), in: &doc3)
        assertRect(doc3.shape(withID: s2.id)!.frame, rect(300, 0, 100, 60))
    }

    func testResizeAndScaleSelection() {
        var doc = OmniDocument.newDocument()
        let a = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 100, 100), in: &doc)
        // Negative sizes are normalized.
        DocumentEditing.resizeShape(id: a.id, to: rect(10, 10, -50, -30), in: &doc)
        assertRect(doc.shape(withID: a.id)!.frame, rect(-40, -20, 50, 30))
        DocumentEditing.resizeShape(id: a.id, to: rect(0, 0, 80, 40), in: &doc)
        assertRect(doc.shape(withID: a.id)!.frame, rect(0, 0, 80, 40))
        DocumentEditing.resizeShape(id: UUID(), to: rect(0, 0, 10, 10), in: &doc)

        // Scale shapes (position + size).
        var doc2 = OmniDocument.newDocument()
        let s1 = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 100, 100), in: &doc2)
        let s2 = DocumentEditing.addShape(kind: .rectangle, frame: rect(100, 100, 100, 100), in: &doc2)
        DocumentEditing.scaleSelection(ids: [s1.id, s2.id], from: rect(0, 0, 200, 200), to: rect(40, 20, 400, 400), in: &doc2)
        assertRect(doc2.shape(withID: s1.id)!.frame, rect(40, 20, 200, 200))
        assertRect(doc2.shape(withID: s2.id)!.frame, rect(240, 220, 200, 200))

        // Scale group recursively; selecting group + child applies once.
        var doc3 = OmniDocument.newDocument()
        let g1 = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 50, 50), in: &doc3)
        let g2 = DocumentEditing.addShape(kind: .rectangle, frame: rect(50, 50, 50, 50), in: &doc3)
        let gid = DocumentEditing.groupGraphics(ids: [g1.id, g2.id], in: &doc3)!
        DocumentEditing.scaleSelection(ids: [gid, g1.id], from: rect(0, 0, 100, 100), to: rect(0, 0, 200, 300), in: &doc3)
        assertRect(doc3.shape(withID: g1.id)!.frame, rect(0, 0, 100, 150))
        assertRect(doc3.shape(withID: g2.id)!.frame, rect(100, 150, 100, 150))

        // Manual waypoints scale; zero old dimension is guarded with scale 1.
        var doc4 = OmniDocument.newDocument()
        let p1 = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 100, 100), in: &doc4)
        let p2 = DocumentEditing.addShape(kind: .rectangle, frame: rect(200, 0, 100, 100), in: &doc4)
        let conn = DocumentEditing.addConnector(
            from: p1.id,
            to: p2.id,
            in: &doc4,
            routing: .orthogonalManual(waypoints: [CGPoint(x: 150, y: 50)])
        )!
        DocumentEditing.scaleSelection(ids: [conn.id], from: rect(0, 0, 0, 100), to: rect(0, 0, 100, 200), in: &doc4)
        XCTAssertEqual(
            doc4.connector(withID: conn.id)!.routing,
            .orthogonalManual(waypoints: [CGPoint(x: 150, y: 100)])
        )
        // Empty selection: no-op.
        DocumentEditing.scaleSelection(ids: [], from: rect(0, 0, 10, 10), to: rect(0, 0, 20, 20), in: &doc4)
        assertRect(doc4.shape(withID: p1.id)!.frame, rect(0, 0, 100, 100))
    }

    // MARK: - Duplicate / delete / copy-paste

    func testDuplicateWithInternalConnectorRewiring() {
        var doc = OmniDocument.newDocument()
        let a = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 100, 60), in: &doc)
        let b = DocumentEditing.addShape(kind: .rectangle, frame: rect(300, 0, 100, 60), in: &doc)
        let conn = DocumentEditing.addConnector(
            from: a.id,
            to: b.id,
            in: &doc,
            routing: .orthogonalManual(waypoints: [CGPoint(x: 150, y: 0)])
        )!

        let newIDs = DocumentEditing.duplicate(ids: [a.id, b.id, conn.id], in: &doc, offset: CGSize(width: 24, height: 24))
        XCTAssertEqual(newIDs.count, 3)
        XCTAssertFalse(newIDs.contains(a.id))
        XCTAssertEqual(doc.allShapes().count, 4)
        XCTAssertEqual(doc.allConnectors().count, 2)

        let newShapes = newIDs.compactMap { doc.shape(withID: $0) }
        let newConns = newIDs.compactMap { doc.connector(withID: $0) }
        XCTAssertEqual(newShapes.count, 2)
        XCTAssertEqual(newConns.count, 1)
        let copyA = newShapes.first { abs($0.frame.minX - 24) < 0.001 && abs($0.frame.minY - 24) < 0.001 }!
        let copyB = newShapes.first { abs($0.frame.minX - 324) < 0.001 && abs($0.frame.minY - 24) < 0.001 }!
        assertRect(copyA.frame, rect(24, 24, 100, 60))
        assertRect(copyB.frame, rect(324, 24, 100, 60))
        let copiedConn = newConns[0]
        XCTAssertEqual(copiedConn.source.objectID, copyA.id)
        XCTAssertEqual(copiedConn.target.objectID, copyB.id)
        XCTAssertEqual(copiedConn.source.side, conn.source.side)
        XCTAssertEqual(copiedConn.target.side, conn.target.side)
        XCTAssertEqual(copiedConn.routing, .orthogonalManual(waypoints: [CGPoint(x: 174, y: 24)]))

        // Copies are inserted right after the last original in the same layer.
        let layerIDsOrder = doc.allLeafLayers()[0].objects.map { $0.id }
        XCTAssertEqual(Array(layerIDsOrder.prefix(3)), [a.id, b.id, conn.id])

        // Duplicate only one end + the connector: connector copy keeps original endpoint refs.
        var doc2 = OmniDocument.newDocument()
        let p = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 100, 60), in: &doc2)
        let q = DocumentEditing.addShape(kind: .rectangle, frame: rect(300, 0, 100, 60), in: &doc2)
        let link = DocumentEditing.addConnector(from: p.id, to: q.id, in: &doc2)!
        let partial = DocumentEditing.duplicate(ids: [p.id, link.id], in: &doc2)
        XCTAssertEqual(partial.count, 2)
        XCTAssertEqual(doc2.allShapes().count, 3)
        XCTAssertEqual(doc2.allConnectors().count, 2)
        let copiedLink = doc2.allConnectors().first { $0.id != link.id }!
        XCTAssertEqual(copiedLink.source.objectID, p.id)
        XCTAssertEqual(copiedLink.target.objectID, q.id)
        let copiedP = doc2.allShapes().first { $0.id != p.id && $0.id != q.id }!
        assertRect(copiedP.frame, rect(24, 24, 100, 60))

        // Duplicate a group: only the new group id is returned, children get fresh ids.
        var doc3 = OmniDocument.newDocument()
        let x = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 40, 40), in: &doc3)
        let y = DocumentEditing.addShape(kind: .rectangle, frame: rect(60, 0, 40, 40), in: &doc3)
        let gid = DocumentEditing.groupGraphics(ids: [x.id, y.id], in: &doc3)!
        let dupGroupIDs = DocumentEditing.duplicate(ids: [gid], in: &doc3, offset: CGSize(width: 10, height: 10))
        XCTAssertEqual(dupGroupIDs.count, 1)
        let newGroupID = dupGroupIDs.first!
        XCTAssertNotEqual(newGroupID, gid)
        let newGroup = doc3.group(withID: newGroupID)!
        XCTAssertEqual(newGroup.children.count, 2)
        let newChildIDs = newGroup.children.map { $0.id }
        XCTAssertFalse(newChildIDs.contains(x.id))
        XCTAssertFalse(newChildIDs.contains(y.id))
        let newChildShapes = newGroup.children.compactMap { $0.shape }
        XCTAssertEqual(newChildShapes.map { $0.frame.minX }.sorted(), [10, 70])
        XCTAssertEqual(newChildShapes.map { $0.frame.minY }, [10, 10])
        // Original group untouched.
        XCTAssertEqual(doc3.group(withID: gid)!.children.map { $0.id }, [x.id, y.id])
        XCTAssertEqual(doc3.group(withID: gid)!.children.count, 2)

        // Selecting a group plus its child duplicates only the group.
        let again = DocumentEditing.duplicate(ids: [gid, x.id], in: &doc3)
        XCTAssertEqual(again.count, 1)
        XCTAssertEqual(doc3.allGraphicsRecursive().compactMap { $0.group }.count, 3)

        // Duplicating a group that contains a connector rewires the connector inside the copy.
        var doc4 = OmniDocument.newDocument()
        let m = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 40, 40), in: &doc4)
        let n = DocumentEditing.addShape(kind: .rectangle, frame: rect(100, 0, 40, 40), in: &doc4)
        let mn = DocumentEditing.addConnector(from: m.id, to: n.id, in: &doc4)!
        let g = DocumentEditing.groupGraphics(ids: [m.id, n.id, mn.id], in: &doc4)!
        let dupWithConnector = DocumentEditing.duplicate(ids: [g], in: &doc4, offset: CGSize(width: 10, height: 10))
        let copiedGroupID = dupWithConnector.first!
        let copiedGroup = doc4.group(withID: copiedGroupID)!
        XCTAssertEqual(copiedGroup.children.count, 3)
        let copiedInnerConnectors = copiedGroup.children.compactMap { $0.connector }
        XCTAssertEqual(copiedInnerConnectors.count, 1)
        let copiedInnerShapes = copiedGroup.children.compactMap { $0.shape }
        let copiedM = copiedInnerShapes.first { abs($0.frame.minX - 10) < 0.001 }!
        let copiedN = copiedInnerShapes.first { abs($0.frame.minX - 110) < 0.001 }!
        XCTAssertEqual(copiedInnerConnectors[0].source.objectID, copiedM.id)
        XCTAssertEqual(copiedInnerConnectors[0].target.objectID, copiedN.id)
        XCTAssertEqual(copiedInnerConnectors[0].id != mn.id, true)

        // Nothing to duplicate.
        XCTAssertTrue(DocumentEditing.duplicate(ids: [], in: &doc4).isEmpty)
        XCTAssertTrue(DocumentEditing.duplicate(ids: [UUID()], in: &doc4).isEmpty)
    }

    func testDeleteRemovesAttachedConnectors() {
        var doc = OmniDocument.newDocument()
        let a = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 100, 60), in: &doc)
        let b = DocumentEditing.addShape(kind: .rectangle, frame: rect(300, 0, 100, 60), in: &doc)
        let c = DocumentEditing.addShape(kind: .rectangle, frame: rect(600, 0, 100, 60), in: &doc)
        let ab = DocumentEditing.addConnector(from: a.id, to: b.id, in: &doc)!
        let bc = DocumentEditing.addConnector(from: b.id, to: c.id, in: &doc)!

        DocumentEditing.delete(ids: [a.id], in: &doc)
        XCTAssertNil(doc.shape(withID: a.id))
        XCTAssertNil(doc.connector(withID: ab.id))
        XCTAssertNotNil(doc.shape(withID: b.id))
        XCTAssertNotNil(doc.connector(withID: bc.id))
        XCTAssertEqual(doc.allConnectors().count, 1)

        // Deleting a group removes connectors attached to nested shapes too.
        var doc2 = OmniDocument.newDocument()
        let g1 = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 50, 50), in: &doc2)
        let g2 = DocumentEditing.addShape(kind: .rectangle, frame: rect(100, 0, 50, 50), in: &doc2)
        let outside = DocumentEditing.addShape(kind: .rectangle, frame: rect(400, 0, 50, 50), in: &doc2)
        let innerConn = DocumentEditing.addConnector(from: g1.id, to: g2.id, in: &doc2)!
        let outerConn = DocumentEditing.addConnector(from: g2.id, to: outside.id, in: &doc2)!
        let groupID = DocumentEditing.groupGraphics(ids: [g1.id, g2.id, innerConn.id], in: &doc2)!
        XCTAssertEqual(doc2.allConnectors().count, 2)
        XCTAssertEqual(doc2.group(withID: groupID)?.children.count, 3)

        DocumentEditing.delete(ids: [groupID], in: &doc2)
        XCTAssertNil(doc2.graphic(withID: groupID))
        XCTAssertNil(doc2.shape(withID: g1.id))
        XCTAssertNil(doc2.shape(withID: g2.id))
        XCTAssertNil(doc2.connector(withID: innerConn.id))
        XCTAssertNil(doc2.connector(withID: outerConn.id))
        XCTAssertNotNil(doc2.shape(withID: outside.id))
        XCTAssertEqual(doc2.allConnectors().count, 0)
        XCTAssertEqual(doc2.allShapes().count, 1)

        // Deleting a group plus a selected child behaves like deleting the group.
        var doc2b = OmniDocument.newDocument()
        let h1 = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 30, 30), in: &doc2b)
        let h2 = DocumentEditing.addShape(kind: .rectangle, frame: rect(40, 0, 30, 30), in: &doc2b)
        let hg = DocumentEditing.groupGraphics(ids: [h1.id, h2.id], in: &doc2b)!
        DocumentEditing.delete(ids: [hg, h1.id], in: &doc2b)
        XCTAssertTrue(doc2b.allShapes().isEmpty)

        // Deleting only a connector keeps shapes.
        var doc3 = OmniDocument.newDocument()
        let p = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 50, 50), in: &doc3)
        let q = DocumentEditing.addShape(kind: .rectangle, frame: rect(100, 0, 50, 50), in: &doc3)
        let pq = DocumentEditing.addConnector(from: p.id, to: q.id, in: &doc3)!
        DocumentEditing.delete(ids: [pq.id], in: &doc3)
        XCTAssertNil(doc3.connector(withID: pq.id))
        XCTAssertNotNil(doc3.shape(withID: p.id))
        XCTAssertNotNil(doc3.shape(withID: q.id))

        // Unknown ids are ignored.
        DocumentEditing.delete(ids: [UUID()], in: &doc3)
        XCTAssertEqual(doc3.allShapes().count, 2)

        // Deleting a shape inside a group (group not selected) also cleans up connectors.
        var doc4 = OmniDocument.newDocument()
        let k1 = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 30, 30), in: &doc4)
        let k2 = DocumentEditing.addShape(kind: .rectangle, frame: rect(40, 0, 30, 30), in: &doc4)
        let k3 = DocumentEditing.addShape(kind: .rectangle, frame: rect(80, 0, 30, 30), in: &doc4)
        let k3k2 = DocumentEditing.addConnector(from: k3.id, to: k2.id, in: &doc4)!
        let kg = DocumentEditing.groupGraphics(ids: [k1.id, k2.id], in: &doc4)!
        DocumentEditing.delete(ids: [k2.id], in: &doc4)
        XCTAssertNil(doc4.shape(withID: k2.id))
        XCTAssertNil(doc4.connector(withID: k3k2.id))
        XCTAssertEqual(doc4.group(withID: kg)?.children.map { $0.id }, [k1.id])
        XCTAssertNotNil(doc4.shape(withID: k3.id))
    }

    func testCopyPasteRoundtrip() {
        var doc = OmniDocument.newDocument()
        let a = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 100, 60), in: &doc)
        let b = DocumentEditing.addShape(kind: .rectangle, frame: rect(300, 0, 100, 60), in: &doc)
        let c = DocumentEditing.addShape(kind: .rectangle, frame: rect(600, 0, 100, 60), in: &doc)
        let ab = DocumentEditing.addConnector(
            from: a.id,
            to: b.id,
            in: &doc,
            routing: .orthogonalManual(waypoints: [CGPoint(x: 150, y: 0)])
        )!
        let bc = DocumentEditing.addConnector(from: b.id, to: c.id, in: &doc)!

        XCTAssertNil(DocumentEditing.copyPayload(of: [], in: doc))
        XCTAssertNil(DocumentEditing.copyPayload(of: [UUID()], in: doc))

        let payload = DocumentEditing.copyPayload(of: [a.id, b.id, ab.id], in: doc)!
        let pasted = DocumentEditing.paste(payload: payload, into: &doc, offset: CGSize(width: 30, height: 40))
        XCTAssertEqual(pasted.count, 3)
        XCTAssertEqual(doc.allShapes().count, 5)
        XCTAssertEqual(doc.allConnectors().count, 3) // ab, bc, pasted ab

        let pastedShapes = pasted.compactMap { doc.shape(withID: $0) }
        XCTAssertEqual(pastedShapes.count, 2)
        let pastedConnectors = pasted.compactMap { doc.connector(withID: $0) }
        XCTAssertEqual(pastedConnectors.count, 1)

        let copyA = pastedShapes.first { abs($0.frame.minX - 30) < 0.001 && abs($0.frame.minY - 40) < 0.001 }!
        let copyB = pastedShapes.first { abs($0.frame.minX - 330) < 0.001 && abs($0.frame.minY - 40) < 0.001 }!
        assertRect(copyA.frame, rect(30, 40, 100, 60))
        assertRect(copyB.frame, rect(330, 40, 100, 60))
        let copiedConn = pastedConnectors[0]
        XCTAssertEqual(copiedConn.source.objectID, copyA.id)
        XCTAssertEqual(copiedConn.target.objectID, copyB.id)
        XCTAssertEqual(copiedConn.source.side, ab.source.side)
        XCTAssertEqual(copiedConn.target.side, ab.target.side)
        XCTAssertEqual(copiedConn.routing, .orthogonalManual(waypoints: [CGPoint(x: 180, y: 40)]))
        // Pasted objects appended to the first editable (leaf) layer.
        XCTAssertEqual(Set(doc.allLeafLayers()[0].objects.suffix(3).map { $0.id }), pasted)
        // Original connector unchanged.
        XCTAssertEqual(doc.connector(withID: ab.id)?.source.objectID, a.id)
        XCTAssertEqual(doc.connector(withID: bc.id)?.target.objectID, c.id)

        // External endpoint (target shape outside selection) stays on the original shape when it still exists.
        let partialPayload = DocumentEditing.copyPayload(of: [a.id, ab.id], in: doc)!
        let partialPasted = DocumentEditing.paste(payload: partialPayload, into: &doc, offset: CGSize(width: 5, height: 5))
        XCTAssertEqual(partialPasted.count, 2)
        let partialConn = partialPasted.compactMap { doc.connector(withID: $0) }.first!
        let partialShape = partialPasted.compactMap { doc.shape(withID: $0) }.first!
        assertRect(partialShape.frame, rect(5, 5, 100, 60))
        XCTAssertEqual(partialConn.source.objectID, partialShape.id)
        XCTAssertEqual(partialConn.target.objectID, b.id)
        XCTAssertEqual(partialConn.routing, .orthogonalManual(waypoints: [CGPoint(x: 155, y: 5)]))

        // External endpoint missing from the document -> connector dropped on paste.
        var doc2 = OmniDocument.newDocument()
        let s1 = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 100, 60), in: &doc2)
        let s2 = DocumentEditing.addShape(kind: .rectangle, frame: rect(300, 0, 100, 60), in: &doc2)
        let link = DocumentEditing.addConnector(from: s1.id, to: s2.id, in: &doc2)!
        let p2 = DocumentEditing.copyPayload(of: [s1.id, link.id], in: doc2)!
        // Remove s2 (and its attached connector) from the document.
        DocumentEditing.delete(ids: [s2.id], in: &doc2)
        XCTAssertNil(doc2.connector(withID: link.id))
        let pasted2 = DocumentEditing.paste(payload: p2, into: &doc2, offset: CGSize(width: 10, height: 10))
        XCTAssertEqual(pasted2.count, 1) // only the shape copy; connector dropped
        XCTAssertEqual(doc2.allShapes().count, 2)
        XCTAssertEqual(doc2.allConnectors().count, 0)
        XCTAssertNotNil(pasted2.compactMap { doc2.shape(withID: $0) }.first)

        // Invalid payload.
        XCTAssertTrue(DocumentEditing.paste(payload: Data("not json".utf8), into: &doc2).isEmpty)

        // Pasting into an empty-layer document creates an editable layer.
        var empty = OmniDocument(canvas: Canvas(layers: []))
        let pastedEmpty = DocumentEditing.paste(payload: payload, into: &empty)
        XCTAssertEqual(pastedEmpty.count, 3)
        XCTAssertEqual(empty.allLeafLayers().count, 1)
        XCTAssertEqual(empty.allConnectors().count, 1)
    }

    // MARK: - Grouping

    func testGroupUngroupNested() {
        var doc = OmniDocument.newDocument()
        let a = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 50, 50), in: &doc)
        let b = DocumentEditing.addShape(kind: .rectangle, frame: rect(100, 0, 50, 50), in: &doc)
        let c = DocumentEditing.addShape(kind: .rectangle, frame: rect(200, 0, 50, 50), in: &doc)

        // Empty selection / unknown ids -> nil.
        XCTAssertNil(DocumentEditing.groupGraphics(ids: [], in: &doc))
        XCTAssertNil(DocumentEditing.groupGraphics(ids: [UUID()], in: &doc))

        let inner = DocumentEditing.groupGraphics(ids: [a.id, b.id], in: &doc)!
        XCTAssertEqual(doc.allLeafLayers()[0].objects.map { $0.id }, [inner, c.id])
        XCTAssertEqual(doc.group(withID: inner)?.children.map { $0.id }, [a.id, b.id])
        assertRect(DocumentEditing.frame(of: inner, in: doc)!, rect(0, 0, 150, 50))

        let outer = DocumentEditing.groupGraphics(ids: [inner, c.id], in: &doc)!
        XCTAssertEqual(doc.allLeafLayers()[0].objects.map { $0.id }, [outer])
        let outerGroup = doc.group(withID: outer)!
        XCTAssertEqual(outerGroup.children.map { $0.id }, [inner, c.id])
        XCTAssertEqual(outerGroup.children[0].group?.children.map { $0.id }, [a.id, b.id])
        assertRect(DocumentEditing.frame(of: outer, in: doc)!, rect(0, 0, 250, 50))

        // Ungroup outer: children take its place at the same index.
        let revealed = DocumentEditing.ungroup(groupID: outer, in: &doc)
        XCTAssertEqual(revealed, [inner, c.id])
        XCTAssertEqual(doc.allLeafLayers()[0].objects.map { $0.id }, [inner, c.id])
        XCTAssertNil(doc.graphic(withID: outer))

        // Ungroup inner.
        let revealedInner = DocumentEditing.ungroup(groupID: inner, in: &doc)
        XCTAssertEqual(revealedInner, [a.id, b.id])
        XCTAssertEqual(doc.allLeafLayers()[0].objects.map { $0.id }, [a.id, b.id, c.id])
        XCTAssertNil(doc.graphic(withID: inner))

        // Ungroup non-group / unknown returns empty.
        XCTAssertTrue(DocumentEditing.ungroup(groupID: a.id, in: &doc).isEmpty)
        XCTAssertTrue(DocumentEditing.ungroup(groupID: UUID(), in: &doc).isEmpty)

        // Ungroup a group nested inside another group.
        let n1 = DocumentEditing.groupGraphics(ids: [a.id, b.id], in: &doc)!
        let n2 = DocumentEditing.groupGraphics(ids: [n1, c.id], in: &doc)!
        let innerRevealed = DocumentEditing.ungroup(groupID: n1, in: &doc)
        XCTAssertEqual(innerRevealed, [a.id, b.id])
        XCTAssertEqual(doc.group(withID: n2)?.children.map { $0.id }, [a.id, b.id, c.id])
        XCTAssertEqual(doc.allLeafLayers()[0].objects.map { $0.id }, [n2])
        XCTAssertNil(doc.graphic(withID: n1))

        // Grouping graphics across layers moves them into the first layer.
        var doc2 = OmniDocument.newDocument()
        let firstLayerID = doc2.allLeafLayers()[0].id
        let secondLayer = LayerNode.layer(name: "图层 2")
        doc2.canvas.layers.append(secondLayer)
        let p = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 20, 20), in: &doc2, layerID: firstLayerID)
        let q = DocumentEditing.addShape(kind: .rectangle, frame: rect(40, 0, 20, 20), in: &doc2, layerID: secondLayer.id)
        let crossGroup = DocumentEditing.groupGraphics(ids: [p.id, q.id], in: &doc2)!
        XCTAssertEqual(doc2.group(withID: crossGroup)?.children.map { $0.id }, [p.id, q.id])
        XCTAssertEqual(doc2.allLeafLayers().first(where: { $0.id == firstLayerID })?.objects.map { $0.id }, [crossGroup])
        XCTAssertEqual(doc2.allLeafLayers().first(where: { $0.id == secondLayer.id })?.objects.count, 0)

        // Group inserted at the position of the topmost removed item, preserving relative order.
        var doc3 = OmniDocument.newDocument()
        let o1 = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 10, 10), in: &doc3)
        let o2 = DocumentEditing.addShape(kind: .rectangle, frame: rect(20, 0, 10, 10), in: &doc3)
        let o3 = DocumentEditing.addShape(kind: .rectangle, frame: rect(40, 0, 10, 10), in: &doc3)
        let o4 = DocumentEditing.addShape(kind: .rectangle, frame: rect(60, 0, 10, 10), in: &doc3)
        let o5 = DocumentEditing.addShape(kind: .rectangle, frame: rect(80, 0, 10, 10), in: &doc3)
        let mid = DocumentEditing.groupGraphics(ids: [o4.id, o2.id], in: &doc3)!
        XCTAssertEqual(doc3.allLeafLayers()[0].objects.map { $0.id }, [o1.id, o3.id, mid, o5.id])
        XCTAssertEqual(doc3.group(withID: mid)?.children.map { $0.id }, [o2.id, o4.id])
    }

    // MARK: - Align / distribute

    func testAlignAllModes() {
        func makeDoc() -> (OmniDocument, [UUID]) {
            var doc = OmniDocument.newDocument()
            let a = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 100, 50), in: &doc)
            let b = DocumentEditing.addShape(kind: .rectangle, frame: rect(200, 100, 60, 80), in: &doc)
            let c = DocumentEditing.addShape(kind: .rectangle, frame: rect(50, 300, 80, 40), in: &doc)
            return (doc, [a.id, b.id, c.id])
        }

        // left: all minX = bbox.minX = 0
        var (docL, idsL) = makeDoc()
        DocumentEditing.align(ids: Set(idsL), mode: .left, in: &docL)
        assertRect(docL.shape(withID: idsL[0])!.frame, rect(0, 0, 100, 50))
        assertRect(docL.shape(withID: idsL[1])!.frame, rect(0, 100, 60, 80))
        assertRect(docL.shape(withID: idsL[2])!.frame, rect(0, 300, 80, 40))

        // right: all maxX = bbox.maxX = 260
        var (docR, idsR) = makeDoc()
        DocumentEditing.align(ids: Set(idsR), mode: .right, in: &docR)
        assertRect(docR.shape(withID: idsR[0])!.frame, rect(160, 0, 100, 50))
        assertRect(docR.shape(withID: idsR[1])!.frame, rect(200, 100, 60, 80))
        assertRect(docR.shape(withID: idsR[2])!.frame, rect(180, 300, 80, 40))

        // top: all minY = bbox.minY = 0
        var (docT, idsT) = makeDoc()
        DocumentEditing.align(ids: Set(idsT), mode: .top, in: &docT)
        assertRect(docT.shape(withID: idsT[0])!.frame, rect(0, 0, 100, 50))
        assertRect(docT.shape(withID: idsT[1])!.frame, rect(200, 0, 60, 80))
        assertRect(docT.shape(withID: idsT[2])!.frame, rect(50, 0, 80, 40))

        // bottom: all maxY = bbox.maxY = 340
        var (docB, idsB) = makeDoc()
        DocumentEditing.align(ids: Set(idsB), mode: .bottom, in: &docB)
        assertRect(docB.shape(withID: idsB[0])!.frame, rect(0, 290, 100, 50))
        assertRect(docB.shape(withID: idsB[1])!.frame, rect(200, 260, 60, 80))
        assertRect(docB.shape(withID: idsB[2])!.frame, rect(50, 300, 80, 40))

        // centerX: all midX = bbox.midX = 130
        var (docCX, idsCX) = makeDoc()
        DocumentEditing.align(ids: Set(idsCX), mode: .centerX, in: &docCX)
        assertRect(docCX.shape(withID: idsCX[0])!.frame, rect(80, 0, 100, 50))
        assertRect(docCX.shape(withID: idsCX[1])!.frame, rect(100, 100, 60, 80))
        assertRect(docCX.shape(withID: idsCX[2])!.frame, rect(90, 300, 80, 40))

        // centerY: all midY = bbox.midY = 170
        var (docCY, idsCY) = makeDoc()
        DocumentEditing.align(ids: Set(idsCY), mode: .centerY, in: &docCY)
        assertRect(docCY.shape(withID: idsCY[0])!.frame, rect(0, 145, 100, 50))
        assertRect(docCY.shape(withID: idsCY[1])!.frame, rect(200, 130, 60, 80))
        assertRect(docCY.shape(withID: idsCY[2])!.frame, rect(50, 150, 80, 40))

        // Fewer than 2 items: no-op.
        var (docSingle, idsSingle) = makeDoc()
        DocumentEditing.align(ids: [idsSingle[1]], mode: .right, in: &docSingle)
        assertRect(docSingle.shape(withID: idsSingle[1])!.frame, rect(200, 100, 60, 80))

        // Align a group with another shape (group moves as a unit).
        var docG = OmniDocument.newDocument()
        let ga = DocumentEditing.addShape(kind: .rectangle, frame: rect(100, 0, 50, 50), in: &docG)
        let gb = DocumentEditing.addShape(kind: .rectangle, frame: rect(200, 0, 50, 50), in: &docG)
        let other = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 500, 50, 50), in: &docG)
        let group = DocumentEditing.groupGraphics(ids: [ga.id, gb.id], in: &docG)!
        DocumentEditing.align(ids: [group, other.id], mode: .left, in: &docG)
        assertRect(docG.shape(withID: ga.id)!.frame, rect(0, 0, 50, 50))
        assertRect(docG.shape(withID: gb.id)!.frame, rect(100, 0, 50, 50))
        assertRect(docG.shape(withID: other.id)!.frame, rect(0, 500, 50, 50))
    }

    func testDistributeHorizontalAndVertical() {
        var doc = OmniDocument.newDocument()
        let a = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 10, 20, 10), in: &doc)
        let b = DocumentEditing.addShape(kind: .rectangle, frame: rect(30, 20, 40, 10), in: &doc)
        let c = DocumentEditing.addShape(kind: .rectangle, frame: rect(250, 30, 60, 10), in: &doc)
        // span = 310, sizes 20+40+60=120, gap = (310-120)/2 = 95
        DocumentEditing.distribute(ids: [a.id, b.id, c.id], axis: .horizontal, in: &doc)
        assertRect(doc.shape(withID: a.id)!.frame, rect(0, 10, 20, 10))
        assertRect(doc.shape(withID: b.id)!.frame, rect(115, 20, 40, 10))
        assertRect(doc.shape(withID: c.id)!.frame, rect(250, 30, 60, 10))

        // Vertical, ids given out of order: span 260, sizes 20+40+60=120, gap 70.
        var doc2 = OmniDocument.newDocument()
        let v1 = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 10, 20), in: &doc2)
        let v2 = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 50, 10, 40), in: &doc2)
        let v3 = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 200, 10, 60), in: &doc2)
        DocumentEditing.distribute(ids: [v3.id, v1.id, v2.id], axis: .vertical, in: &doc2)
        assertRect(doc2.shape(withID: v1.id)!.frame, rect(0, 0, 10, 20))
        assertRect(doc2.shape(withID: v2.id)!.frame, rect(0, 90, 10, 40))
        assertRect(doc2.shape(withID: v3.id)!.frame, rect(0, 200, 10, 60))

        // Fewer than 3 items: no-op.
        var doc3 = OmniDocument.newDocument()
        let p = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 10, 10), in: &doc3)
        let q = DocumentEditing.addShape(kind: .rectangle, frame: rect(100, 0, 10, 10), in: &doc3)
        DocumentEditing.distribute(ids: [p.id, q.id], axis: .horizontal, in: &doc3)
        assertRect(doc3.shape(withID: p.id)!.frame, rect(0, 0, 10, 10))
        assertRect(doc3.shape(withID: q.id)!.frame, rect(100, 0, 10, 10))

        // Distribute a group along with shapes (group bounds are used, children move as unit).
        var doc4 = OmniDocument.newDocument()
        let g1 = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 20, 20), in: &doc4)
        let g2 = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 20, 20), in: &doc4)
        let mid = DocumentEditing.addShape(kind: .rectangle, frame: rect(60, 0, 20, 20), in: &doc4)
        let last = DocumentEditing.addShape(kind: .rectangle, frame: rect(200, 0, 20, 20), in: &doc4)
        let group = DocumentEditing.groupGraphics(ids: [g1.id, g2.id], in: &doc4)!
        // group frame: (0,0,20,20); items: group(0..20), mid(60..80), last(200..220)
        // span 220, sum sizes 60, gap 80 -> mid newMin = 0 + 20 + 80 = 100; mid delta +40
        DocumentEditing.distribute(ids: [group, mid.id, last.id], axis: .horizontal, in: &doc4)
        assertRect(DocumentEditing.frame(of: group, in: doc4)!, rect(0, 0, 20, 20))
        assertRect(doc4.shape(withID: mid.id)!.frame, rect(100, 0, 20, 20))
        assertRect(doc4.shape(withID: last.id)!.frame, rect(200, 0, 20, 20))
    }

    // MARK: - Z-order

    // MARK: - Bulk updates

    func testBulkUpdates() {
        var doc = OmniDocument.newDocument()
        let a = DocumentEditing.addShape(kind: .rectangle, frame: rect(0, 0, 100, 60), in: &doc)
        let b = DocumentEditing.addShape(kind: .rectangle, frame: rect(300, 0, 100, 60), in: &doc)
        let conn = DocumentEditing.addConnector(from: a.id, to: b.id, in: &doc)!
        let fill = FillStyle.solid(RGBAColor(red: 1, green: 0, blue: 0))

        DocumentEditing.updateShapes(ids: [a.id, b.id, conn.id, UUID()], in: &doc) { shape in
            shape.fill = fill
            shape.text = "已改"
            shape.opacity = 0.5
        }
        XCTAssertEqual(doc.shape(withID: a.id)?.fill, fill)
        XCTAssertEqual(doc.shape(withID: a.id)?.text, "已改")
        XCTAssertEqual(doc.shape(withID: a.id)?.opacity, 0.5)
        XCTAssertEqual(doc.shape(withID: b.id)?.text, "已改")
        XCTAssertEqual(doc.shape(withID: b.id)?.fill, fill)
        XCTAssertNil(doc.connector(withID: conn.id)?.label)

        let label = ConnectorLabel(text: "连线", position: .nearStart)
        let stroke = StrokeStyle(color: .black, width: 4, dash: [4, 2], cornerRadius: 6)
        DocumentEditing.updateConnectors(ids: [conn.id, a.id, UUID()], in: &doc) { connector in
            connector.label = label
            connector.style.stroke = stroke
            connector.style.startArrow = .filled
        }
        XCTAssertEqual(doc.connector(withID: conn.id)?.label, label)
        XCTAssertEqual(doc.connector(withID: conn.id)?.style.stroke, stroke)
        XCTAssertEqual(doc.connector(withID: conn.id)?.style.startArrow, .filled)
        XCTAssertEqual(doc.shape(withID: a.id)?.fill, fill)
        XCTAssertEqual(doc.shape(withID: a.id)?.text, "已改")
    }

    func testReorderSelectedGraphicsToExplicitOrder() {
        var doc = OmniDocument.newDocument()
        let a = DocumentEditing.addShape(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 40, height: 40), in: &doc)
        let b = DocumentEditing.addShape(kind: .rectangle, frame: CGRect(x: 60, y: 0, width: 40, height: 40), in: &doc)
        let c = DocumentEditing.addShape(kind: .rectangle, frame: CGRect(x: 120, y: 0, width: 40, height: 40), in: &doc)
        let d = DocumentEditing.addShape(kind: .rectangle, frame: CGRect(x: 180, y: 0, width: 40, height: 40), in: &doc)
        XCTAssertEqual(doc.allLeafLayers()[0].objects.map(\.id), [a.id, b.id, c.id, d.id])

        // Reorder selected {a, c} so c is below a: selected slots keep their positions.
        DocumentEditing.reorder(ids: [a.id, c.id], toOrder: [c.id, a.id], in: &doc)
        XCTAssertEqual(doc.allLeafLayers()[0].objects.map(\.id), [c.id, b.id, a.id, d.id])

        // Reverse again to restore.
        DocumentEditing.reorder(ids: [a.id, c.id], toOrder: [a.id, c.id], in: &doc)
        XCTAssertEqual(doc.allLeafLayers()[0].objects.map(\.id), [a.id, b.id, c.id, d.id])
    }
}
