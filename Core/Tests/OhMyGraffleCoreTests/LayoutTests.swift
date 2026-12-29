import XCTest
import CoreGraphics
@testable import OhMyGraffleCore

final class LayoutTests: XCTestCase {

    // MARK: - Helpers

    private func makeShape(id: UUID, x: CGFloat, y: CGFloat, w: CGFloat = 100, h: CGFloat = 60) -> ShapeObject {
        ShapeObject(id: id, kind: .rectangle, frame: CGRect(x: x, y: y, width: w, height: h))
    }

    private func makeDocument(_ shapes: [ShapeObject]) -> OmniDocument {
        var doc = OmniDocument.newDocument()
        doc.canvas.layers[0].objects = shapes.map { .shape($0) }
        return doc
    }

    @discardableResult
    private func addConnector(
        _ doc: inout OmniDocument,
        from: UUID,
        to: UUID,
        routing: ConnectorRouting = .orthogonalAuto,
        layerIndex: Int = 0
    ) -> UUID {
        let connector = ConnectorObject(
            source: ConnectorEndpoint(objectID: from, side: .bottom),
            target: ConnectorEndpoint(objectID: to, side: .top),
            routing: routing
        )
        doc.canvas.layers[layerIndex].objects.append(.connector(connector))
        return connector.id
    }

    private func boundingBoxCenter(_ frames: [CGRect]) -> CGPoint {
        var minX = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        for f in frames {
            minX = min(minX, f.minX)
            maxX = max(maxX, f.maxX)
            minY = min(minY, f.minY)
            maxY = max(maxY, f.maxY)
        }
        return CGPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
    }

    private func overlaps(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 0.01) -> Bool {
        let dx = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        let dy = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        return dx > tolerance && dy > tolerance
    }

    private func assertNoOverlaps(
        _ doc: OmniDocument,
        _ ids: [UUID],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let frames = ids.compactMap { doc.shape(withID: $0)?.frame }
        XCTAssertEqual(frames.count, ids.count, "missing shapes", file: file, line: line)
        for i in 0..<frames.count {
            for j in (i + 1)..<frames.count {
                XCTAssertFalse(
                    overlaps(frames[i], frames[j]),
                    "shapes \(i) and \(j) overlap: \(frames[i]) vs \(frames[j])",
                    file: file, line: line
                )
            }
        }
    }

    // MARK: - H1 hierarchicalLayout

    func testHierarchicalTopToBottomChainYIncreasesByRank() {
        let a = makeShape(id: UUID(), x: 400, y: 300)
        let b = makeShape(id: UUID(), x: 10, y: 10)
        let c = makeShape(id: UUID(), x: 250, y: 500)
        var doc = makeDocument([a, b, c])
        addConnector(&doc, from: a.id, to: b.id)
        addConnector(&doc, from: b.id, to: c.id)
        let originalCenter = boundingBoxCenter([a.frame, b.frame, c.frame])

        LayoutEngine.hierarchicalLayout(
            document: &doc,
            direction: .topToBottom,
            layerSpacing: 60,
            nodeSpacing: 40
        )

        let sa = doc.shape(withID: a.id)!
        let sb = doc.shape(withID: b.id)!
        let sc = doc.shape(withID: c.id)!

        // Chain flows top → bottom with one layer per rank.
        XCTAssertLessThan(sa.frame.minY, sb.frame.minY)
        XCTAssertLessThan(sb.frame.minY, sc.frame.minY)
        XCTAssertEqual(sb.frame.minY - sa.frame.maxY, 60, accuracy: 0.5)
        XCTAssertEqual(sc.frame.minY - sb.frame.maxY, 60, accuracy: 0.5)

        // Single-node rows are centered around the original scope bbox center.
        XCTAssertEqual(sa.frame.midX, originalCenter.x, accuracy: 0.5)
        XCTAssertEqual(sb.frame.midX, originalCenter.x, accuracy: 0.5)
        XCTAssertEqual(sc.frame.midX, originalCenter.x, accuracy: 0.5)
        let newCenter = boundingBoxCenter([sa.frame, sb.frame, sc.frame])
        XCTAssertEqual(newCenter.x, originalCenter.x, accuracy: 0.5)
        XCTAssertEqual(newCenter.y, originalCenter.y, accuracy: 0.5)

        // Sizes are unchanged.
        XCTAssertEqual(sa.frame.size.width, a.frame.width, accuracy: 0.001)
        XCTAssertEqual(sa.frame.size.height, a.frame.height, accuracy: 0.001)
        XCTAssertEqual(sb.frame.size.width, b.frame.width, accuracy: 0.001)
        XCTAssertEqual(sb.frame.size.height, b.frame.height, accuracy: 0.001)
        XCTAssertEqual(sc.frame.size.width, c.frame.width, accuracy: 0.001)
        XCTAssertEqual(sc.frame.size.height, c.frame.height, accuracy: 0.001)

        assertNoOverlaps(doc, [a.id, b.id, c.id])
    }

    func testHierarchicalDiamondSameRow() {
        let a = makeShape(id: UUID(), x: 0, y: 0)
        let b = makeShape(id: UUID(), x: 500, y: 400)
        let c = makeShape(id: UUID(), x: -300, y: 800)
        let d = makeShape(id: UUID(), x: 100, y: -200)
        var doc = makeDocument([a, b, c, d])
        addConnector(&doc, from: a.id, to: b.id)
        addConnector(&doc, from: a.id, to: c.id)
        addConnector(&doc, from: b.id, to: d.id)
        addConnector(&doc, from: c.id, to: d.id)
        let originalCenter = boundingBoxCenter([a.frame, b.frame, c.frame, d.frame])

        LayoutEngine.hierarchicalLayout(
            document: &doc,
            direction: .topToBottom,
            layerSpacing: 60,
            nodeSpacing: 40
        )

        let sa = doc.shape(withID: a.id)!
        let sb = doc.shape(withID: b.id)!
        let sc = doc.shape(withID: c.id)!
        let sd = doc.shape(withID: d.id)!

        // b and c share rank 1 → same row.
        XCTAssertEqual(sb.frame.minY, sc.frame.minY, accuracy: 0.5)
        XCTAssertEqual(sb.frame.midY, sc.frame.midY, accuracy: 0.5)

        // a above, d below, with layerSpacing gaps.
        XCTAssertEqual(sb.frame.minY - sa.frame.maxY, 60, accuracy: 0.5)
        XCTAssertEqual(sc.frame.minY - sa.frame.maxY, 60, accuracy: 0.5)
        XCTAssertEqual(sd.frame.minY - sb.frame.maxY, 60, accuracy: 0.5)

        // b and c separated horizontally by nodeSpacing; row centered on the scope center.
        let left = min(sb.frame.minX, sc.frame.minX)
        let right = max(sb.frame.minX, sc.frame.minX)
        XCTAssertEqual(right - left - 100, 40, accuracy: 0.5)
        XCTAssertEqual((left + right + 100) / 2, originalCenter.x, accuracy: 0.5)

        // Single-node rows centered too.
        XCTAssertEqual(sa.frame.midX, originalCenter.x, accuracy: 0.5)
        XCTAssertEqual(sd.frame.midX, originalCenter.x, accuracy: 0.5)

        assertNoOverlaps(doc, [a.id, b.id, c.id, d.id])
    }

    func testHierarchicalVaryingSizesNoOverlaps() {
        let a = makeShape(id: UUID(), x: 0, y: 0, w: 160, h: 50)
        let b = makeShape(id: UUID(), x: 300, y: 100, w: 80, h: 90)
        let c = makeShape(id: UUID(), x: 500, y: -100, w: 120, h: 40)
        let d = makeShape(id: UUID(), x: 100, y: 400, w: 100, h: 70)
        let e = makeShape(id: UUID(), x: -200, y: 600, w: 200, h: 30)
        let f = makeShape(id: UUID(), x: 600, y: 800, w: 60, h: 60)
        var doc = makeDocument([a, b, c, d, e, f])
        addConnector(&doc, from: a.id, to: b.id)
        addConnector(&doc, from: a.id, to: c.id)
        addConnector(&doc, from: b.id, to: d.id)
        addConnector(&doc, from: c.id, to: d.id)
        addConnector(&doc, from: a.id, to: d.id)
        addConnector(&doc, from: d.id, to: e.id)
        addConnector(&doc, from: c.id, to: f.id)
        addConnector(&doc, from: b.id, to: f.id)

        LayoutEngine.hierarchicalLayout(
            document: &doc,
            direction: .topToBottom,
            layerSpacing: 60,
            nodeSpacing: 40
        )

        let sa = doc.shape(withID: a.id)!
        let sb = doc.shape(withID: b.id)!
        let sc = doc.shape(withID: c.id)!
        let sd = doc.shape(withID: d.id)!
        let se = doc.shape(withID: e.id)!
        let sf = doc.shape(withID: f.id)!

        // Ranks: a=0; b,c=1; d,f=2; e=3.
        XCTAssertEqual(sb.frame.minY, sc.frame.minY, accuracy: 0.5)
        XCTAssertEqual(sd.frame.minY, sf.frame.minY, accuracy: 0.5)
        XCTAssertEqual(sb.frame.minY - sa.frame.maxY, 60, accuracy: 0.5)
        XCTAssertEqual(sd.frame.minY - max(sb.frame.maxY, sc.frame.maxY), 60, accuracy: 0.5)
        XCTAssertEqual(se.frame.minY - max(sd.frame.maxY, sf.frame.maxY), 60, accuracy: 0.5)

        // Horizontal gaps inside a row equal nodeSpacing.
        let bcGap = sb.frame.minX < sc.frame.minX
            ? sc.frame.minX - sb.frame.maxX
            : sb.frame.minX - sc.frame.maxX
        XCTAssertEqual(bcGap, 40, accuracy: 0.5)
        let dfGap = sd.frame.minX < sf.frame.minX
            ? sf.frame.minX - sd.frame.maxX
            : sd.frame.minX - sf.frame.maxX
        XCTAssertEqual(dfGap, 40, accuracy: 0.5)

        // Sizes unchanged.
        for (before, after) in [(a, sa), (b, sb), (c, sc), (d, sd), (e, se), (f, sf)] {
            XCTAssertEqual(after.frame.width, before.frame.width, accuracy: 0.001)
            XCTAssertEqual(after.frame.height, before.frame.height, accuracy: 0.001)
        }

        assertNoOverlaps(doc, [a.id, b.id, c.id, d.id, e.id, f.id])
    }

    func testHierarchicalLeftToRightIncreasesX() {
        let a = makeShape(id: UUID(), x: 0, y: 0)
        let b = makeShape(id: UUID(), x: 500, y: 400)
        let c = makeShape(id: UUID(), x: -300, y: 800)
        let d = makeShape(id: UUID(), x: 100, y: -200)
        var doc = makeDocument([a, b, c, d])
        addConnector(&doc, from: a.id, to: b.id)
        addConnector(&doc, from: a.id, to: c.id)
        addConnector(&doc, from: b.id, to: d.id)
        addConnector(&doc, from: c.id, to: d.id)
        let originalCenter = boundingBoxCenter([a.frame, b.frame, c.frame, d.frame])

        LayoutEngine.hierarchicalLayout(
            document: &doc,
            direction: .leftToRight,
            layerSpacing: 60,
            nodeSpacing: 40
        )

        let sa = doc.shape(withID: a.id)!
        let sb = doc.shape(withID: b.id)!
        let sc = doc.shape(withID: c.id)!
        let sd = doc.shape(withID: d.id)!

        // a left column < (b, c) middle column < d right column.
        XCTAssertLessThan(sa.frame.maxX, sb.frame.minX)
        XCTAssertLessThan(sb.frame.minX, sd.frame.minX)
        XCTAssertEqual(sb.frame.minX, sc.frame.minX, accuracy: 0.5)
        XCTAssertEqual(sb.frame.minX - sa.frame.maxX, 60, accuracy: 0.5)
        XCTAssertEqual(sc.frame.minX - sa.frame.maxX, 60, accuracy: 0.5)
        XCTAssertEqual(sd.frame.minX - max(sb.frame.maxX, sc.frame.maxX), 60, accuracy: 0.5)

        // b and c stacked vertically with nodeSpacing gap, column centered around center.y.
        let top = min(sb.frame.minY, sc.frame.minY)
        let bottom = max(sb.frame.minY, sc.frame.minY)
        XCTAssertEqual(bottom - top - 60, 40, accuracy: 0.5)
        XCTAssertEqual((top + bottom + 60) / 2, originalCenter.y, accuracy: 0.5)
        XCTAssertEqual(sa.frame.midY, originalCenter.y, accuracy: 0.5)
        XCTAssertEqual(sd.frame.midY, originalCenter.y, accuracy: 0.5)

        assertNoOverlaps(doc, [a.id, b.id, c.id, d.id])
    }

    func testHierarchicalDeterministicRepeatedRuns() {
        let ids = (0..<6).map { _ in UUID() }
        func buildDocument() -> OmniDocument {
            let shapes = [
                makeShape(id: ids[0], x: 0, y: 0),
                makeShape(id: ids[1], x: 300, y: 100),
                makeShape(id: ids[2], x: -200, y: 200),
                makeShape(id: ids[3], x: 500, y: 500),
                makeShape(id: ids[4], x: 100, y: -300),
                makeShape(id: ids[5], x: 700, y: 200)
            ]
            var doc = makeDocument(shapes)
            addConnector(&doc, from: ids[0], to: ids[1])
            addConnector(&doc, from: ids[0], to: ids[2])
            addConnector(&doc, from: ids[1], to: ids[3])
            addConnector(&doc, from: ids[2], to: ids[3])
            addConnector(&doc, from: ids[2], to: ids[4])
            addConnector(&doc, from: ids[4], to: ids[5])
            addConnector(&doc, from: ids[1], to: ids[5])
            return doc
        }

        var doc1 = buildDocument()
        var doc2 = buildDocument()
        LayoutEngine.hierarchicalLayout(document: &doc1, direction: .leftToRight, layerSpacing: 50, nodeSpacing: 30)
        LayoutEngine.hierarchicalLayout(document: &doc2, direction: .leftToRight, layerSpacing: 50, nodeSpacing: 30)

        for id in ids {
            let f1 = doc1.shape(withID: id)!.frame
            let f2 = doc2.shape(withID: id)!.frame
            XCTAssertEqual(f1.minX, f2.minX, accuracy: 0.001)
            XCTAssertEqual(f1.minY, f2.minY, accuracy: 0.001)
            XCTAssertEqual(f1.width, f2.width, accuracy: 0.001)
            XCTAssertEqual(f1.height, f2.height, accuracy: 0.001)
        }

        // Running again on the already-laid-out document is stable as well.
        var doc3 = doc1
        LayoutEngine.hierarchicalLayout(document: &doc3, direction: .leftToRight, layerSpacing: 50, nodeSpacing: 30)
        for id in ids {
            let f1 = doc1.shape(withID: id)!.frame
            let f3 = doc3.shape(withID: id)!.frame
            XCTAssertEqual(f1.minX, f3.minX, accuracy: 0.001)
            XCTAssertEqual(f1.minY, f3.minY, accuracy: 0.001)
        }
    }

    func testHierarchicalCycleTerminates() {
        // 2-cycle a → b → a.
        let a = makeShape(id: UUID(), x: 0, y: 0)
        let b = makeShape(id: UUID(), x: 300, y: 300)
        var doc = makeDocument([a, b])
        addConnector(&doc, from: a.id, to: b.id)
        addConnector(&doc, from: b.id, to: a.id)

        LayoutEngine.hierarchicalLayout(document: &doc, direction: .topToBottom, layerSpacing: 60, nodeSpacing: 40)

        let sa = doc.shape(withID: a.id)!
        let sb = doc.shape(withID: b.id)!
        XCTAssertEqual(sb.frame.minY - sa.frame.maxY, 60, accuracy: 0.5)
        assertNoOverlaps(doc, [a.id, b.id])

        // 3-cycle a → b → c → a.
        let x = makeShape(id: UUID(), x: 0, y: 0)
        let y = makeShape(id: UUID(), x: 100, y: 100)
        let z = makeShape(id: UUID(), x: 200, y: 200)
        var doc2 = makeDocument([x, y, z])
        addConnector(&doc2, from: x.id, to: y.id)
        addConnector(&doc2, from: y.id, to: z.id)
        addConnector(&doc2, from: z.id, to: x.id)

        LayoutEngine.hierarchicalLayout(document: &doc2, direction: .topToBottom, layerSpacing: 60, nodeSpacing: 40)

        let sx = doc2.shape(withID: x.id)!
        let sy = doc2.shape(withID: y.id)!
        let sz = doc2.shape(withID: z.id)!
        XCTAssertLessThan(sx.frame.minY, sy.frame.minY)
        XCTAssertLessThan(sy.frame.minY, sz.frame.minY)
        assertNoOverlaps(doc2, [x.id, y.id, z.id])
    }

    func testHierarchicalRespectsScope() {
        let a = makeShape(id: UUID(), x: 0, y: 0)
        let b = makeShape(id: UUID(), x: 400, y: 50)
        let c = makeShape(id: UUID(), x: 800, y: 500)
        var doc = makeDocument([a, b, c])
        addConnector(&doc, from: a.id, to: b.id)
        addConnector(&doc, from: b.id, to: c.id)

        LayoutEngine.hierarchicalLayout(
            document: &doc,
            shapeIDs: [a.id, b.id],
            direction: .topToBottom,
            layerSpacing: 60,
            nodeSpacing: 40
        )

        let sa = doc.shape(withID: a.id)!
        let sb = doc.shape(withID: b.id)!
        let sc = doc.shape(withID: c.id)!
        XCTAssertEqual(sb.frame.minY - sa.frame.maxY, 60, accuracy: 0.5)
        // Out-of-scope shape is untouched.
        XCTAssertEqual(sc.frame, c.frame)
        assertNoOverlaps(doc, [a.id, b.id])
    }

    // MARK: - H4 思维导图（左右展开）

    func testMindmapRootCenterAndBranchSides() {
        let root = makeShape(id: UUID(), x: 0, y: 0)
        let child1 = makeShape(id: UUID(), x: 400, y: 50)
        let child2 = makeShape(id: UUID(), x: -300, y: 200)
        let child3 = makeShape(id: UUID(), x: 50, y: 500)
        let lonely = makeShape(id: UUID(), x: 700, y: 700) // unreachable → also a root branch
        let all = [root, child1, child2, child3, lonely]
        var doc = makeDocument(all)
        addConnector(&doc, from: root.id, to: child1.id)
        addConnector(&doc, from: root.id, to: child2.id)
        addConnector(&doc, from: child3.id, to: root.id) // undirected edge still a branch
        let originalCenter = boundingBoxCenter(all.map(\.frame))

        LayoutEngine.radialLayout(document: &doc, rootID: root.id, ringSpacing: 80, nodeSpacing: 40)

        let sr = doc.shape(withID: root.id)!
        XCTAssertEqual(sr.frame.center.x, originalCenter.x, accuracy: 0.5)
        XCTAssertEqual(sr.frame.center.y, originalCenter.y, accuracy: 0.5)
        XCTAssertEqual(sr.frame.size, root.frame.size)

        // 4 branches → first two on the right, last two on the left, stacked top-to-bottom.
        let rightX = originalCenter.x + 50 + 80 + 50
        let leftX = originalCenter.x - 50 - 80 - 50
        let c1 = doc.shape(withID: child1.id)!
        let c2 = doc.shape(withID: child2.id)!
        let c3 = doc.shape(withID: child3.id)!
        let cl = doc.shape(withID: lonely.id)!
        XCTAssertEqual(c1.frame.center.x, rightX, accuracy: 0.5)
        XCTAssertEqual(c2.frame.center.x, rightX, accuracy: 0.5)
        XCTAssertEqual(c3.frame.center.x, leftX, accuracy: 0.5)
        XCTAssertEqual(cl.frame.center.x, leftX, accuracy: 0.5)
        XCTAssertLessThan(c1.frame.midY, c2.frame.midY)
        XCTAssertLessThan(c3.frame.midY, cl.frame.midY)
        XCTAssertEqual(c1.frame.center.y, c3.frame.center.y, accuracy: 0.5)
        XCTAssertEqual(c2.frame.center.y, cl.frame.center.y, accuracy: 0.5)
        assertNoOverlaps(doc, [root.id, child1.id, child2.id, child3.id, lonely.id])
        for s in [child1, child2, child3, lonely] {
            XCTAssertEqual(doc.shape(withID: s.id)!.frame.size, s.frame.size)
        }
    }

    func testMindmapDefaultsToEarliestCreatedShapeAsRoot() {
        let other = makeShape(id: UUID(), x: 0, y: 0)
        let hub = makeShape(id: UUID(), x: 200, y: 200)
        let leaf1 = makeShape(id: UUID(), x: 400, y: 0)
        let leaf2 = makeShape(id: UUID(), x: 400, y: 400)
        let all = [other, hub, leaf1, leaf2]
        var doc = makeDocument(all)
        addConnector(&doc, from: other.id, to: leaf1.id)
        addConnector(&doc, from: hub.id, to: leaf1.id)
        addConnector(&doc, from: hub.id, to: leaf2.id)
        let originalCenter = boundingBoxCenter(all.map(\.frame))

        // No rootID: earliest shape in document order (`other`) becomes the center,
        // even though `hub` has a larger out-degree.
        LayoutEngine.radialLayout(document: &doc, ringSpacing: 80, nodeSpacing: 40)

        let so = doc.shape(withID: other.id)!
        XCTAssertEqual(so.frame.center.x, originalCenter.x, accuracy: 0.5)
        XCTAssertEqual(so.frame.center.y, originalCenter.y, accuracy: 0.5)

        // Tree from `other`: leaf1 (depth1) → hub (depth2) → leaf2 (depth3), all on the right.
        let sLeaf1 = doc.shape(withID: leaf1.id)!
        let sh = doc.shape(withID: hub.id)!
        let sLeaf2 = doc.shape(withID: leaf2.id)!
        XCTAssertGreaterThan(sLeaf1.frame.center.x, so.frame.maxX)
        XCTAssertGreaterThan(sh.frame.center.x, sLeaf1.frame.maxX)
        XCTAssertGreaterThan(sLeaf2.frame.center.x, sh.frame.maxX)
        assertNoOverlaps(doc, [other.id, hub.id, leaf1.id, leaf2.id])
    }

    func testMindmapSplitsRootChildrenRightThenLeft() {
        let expectedSides: [[String]] = [
            ["R"],
            ["R", "L"],
            ["R", "R", "L"],
            ["R", "R", "L", "L"]
        ]
        for sides in expectedSides {
            let root = makeShape(id: UUID(), x: 0, y: 0)
            let children = sides.enumerated().map { i, _ in
                makeShape(id: UUID(), x: 500, y: CGFloat(i) * 150)
            }
            var doc = makeDocument([root] + children)
            for child in children {
                addConnector(&doc, from: root.id, to: child.id)
            }
            LayoutEngine.radialLayout(document: &doc, ringSpacing: 80, nodeSpacing: 40)
            let sr = doc.shape(withID: root.id)!
            var rightYs: [CGFloat] = []
            var leftYs: [CGFloat] = []
            for (i, child) in children.enumerated() {
                let sf = doc.shape(withID: child.id)!
                if sides[i] == "R" {
                    XCTAssertGreaterThan(sf.frame.center.x, sr.frame.maxX, "case n=\(sides.count) child \(i)")
                    rightYs.append(sf.frame.center.y)
                } else {
                    XCTAssertLessThan(sf.frame.center.x, sr.frame.minX, "case n=\(sides.count) child \(i)")
                    leftYs.append(sf.frame.center.y)
                }
            }
            XCTAssertEqual(rightYs, rightYs.sorted(), "right branches keep order top-to-bottom")
            XCTAssertEqual(leftYs, leftYs.sorted(), "left branches keep order top-to-bottom")
            assertNoOverlaps(doc, [root.id] + children.map(\.id))
        }
    }

    func testMindmapSubtreeStaysOnItsSideAndExpandsOutward() {
        let root = makeShape(id: UUID(), x: 0, y: 0)
        let rightBranch = makeShape(id: UUID(), x: 200, y: 0)
        let leftBranch = makeShape(id: UUID(), x: -200, y: 0)
        let rightGrand = makeShape(id: UUID(), x: 400, y: 0)
        let leftGrand = makeShape(id: UUID(), x: -400, y: 0)
        var doc = makeDocument([root, rightBranch, leftBranch, rightGrand, leftGrand])
        addConnector(&doc, from: root.id, to: rightBranch.id)
        addConnector(&doc, from: root.id, to: leftBranch.id)
        addConnector(&doc, from: rightBranch.id, to: rightGrand.id)
        addConnector(&doc, from: leftBranch.id, to: leftGrand.id)

        LayoutEngine.radialLayout(document: &doc, ringSpacing: 80, nodeSpacing: 40)
        let sr = doc.shape(withID: root.id)!
        let rb = doc.shape(withID: rightBranch.id)!
        let lb = doc.shape(withID: leftBranch.id)!
        let rg = doc.shape(withID: rightGrand.id)!
        let lg = doc.shape(withID: leftGrand.id)!
        XCTAssertGreaterThan(rb.frame.center.x, sr.frame.maxX)
        XCTAssertGreaterThan(rg.frame.center.x, rb.frame.maxX, "right subtree continues right")
        XCTAssertLessThan(lb.frame.center.x, sr.frame.minX)
        XCTAssertLessThan(lg.frame.center.x, lb.frame.minX, "left subtree continues left")
        // Two direct children → first right, second left; single-child subtrees align vertically with the root.
        XCTAssertEqual(rb.frame.center.y, sr.frame.center.y, accuracy: 0.5)
        XCTAssertEqual(lb.frame.center.y, sr.frame.center.y, accuracy: 0.5)
        XCTAssertEqual(rg.frame.center.y, sr.frame.center.y, accuracy: 0.5)
        XCTAssertEqual(lg.frame.center.y, sr.frame.center.y, accuracy: 0.5)
        assertNoOverlaps(doc, [root.id, rightBranch.id, leftBranch.id, rightGrand.id, leftGrand.id])
    }

    // MARK: - H5 autoConnect

    func testAutoConnectCreatesConnectorsWithSides() {
        let a = makeShape(id: UUID(), x: 0, y: 0)
        let b = makeShape(id: UUID(), x: 300, y: 0)
        let c = makeShape(id: UUID(), x: 600, y: 200)
        var doc = makeDocument([a, b, c])
        let routing = ConnectorRouting.orthogonalManual(waypoints: [CGPoint(x: 1, y: 2)])

        let ids = LayoutEngine.autoConnect(document: &doc, shapeIDs: [a.id, b.id, c.id], routing: routing)

        XCTAssertEqual(ids.count, 2)
        let connectors = doc.allConnectors()
        XCTAssertEqual(connectors.count, 2)
        XCTAssertEqual(ids, connectors.map(\.id))

        let first = doc.connector(withID: ids[0])!
        XCTAssertEqual(first.source.objectID, a.id)
        XCTAssertEqual(first.target.objectID, b.id)
        XCTAssertEqual(first.source.side, .right)
        XCTAssertEqual(first.target.side, .left)
        XCTAssertEqual(first.routing, routing)

        let second = doc.connector(withID: ids[1])!
        XCTAssertEqual(second.source.objectID, b.id)
        XCTAssertEqual(second.target.objectID, c.id)
        XCTAssertEqual(second.source.side, .bottom)
        XCTAssertEqual(second.target.side, .top)
        XCTAssertEqual(second.routing, routing)

        // New connectors live in the leaf layer containing the first shape.
        XCTAssertEqual(doc.layerID(containing: ids[0]), doc.layerID(containing: a.id))
        XCTAssertEqual(doc.layerID(containing: ids[1]), doc.layerID(containing: b.id))
    }

    func testAutoConnectSkipsInvalidAndDuplicateConsecutiveIDs() {
        let a = makeShape(id: UUID(), x: 0, y: 0)
        let b = makeShape(id: UUID(), x: 300, y: 0)
        let c = makeShape(id: UUID(), x: 600, y: 0)
        var doc = makeDocument([a, b, c])
        let missing = UUID()

        // (a,a) skipped, (a,b) created, (b,missing) and (missing,c) skipped.
        let ids = LayoutEngine.autoConnect(document: &doc, shapeIDs: [a.id, a.id, b.id, missing, c.id])

        XCTAssertEqual(ids.count, 1)
        XCTAssertEqual(doc.allConnectors().count, 1)
        XCTAssertEqual(doc.allConnectors()[0].source.objectID, a.id)
        XCTAssertEqual(doc.allConnectors()[0].target.objectID, b.id)

        XCTAssertTrue(LayoutEngine.autoConnect(document: &doc, shapeIDs: [a.id]).isEmpty)
        XCTAssertTrue(LayoutEngine.autoConnect(document: &doc, shapeIDs: []).isEmpty)
    }

    func testAutoConnectAppendsToLeafLayerContainingFirstShape() {
        let a = makeShape(id: UUID(), x: 0, y: 0)
        let b = makeShape(id: UUID(), x: 300, y: 0)
        var doc = makeDocument([]) // start with an empty layer 0
        doc.canvas.layers.append(LayerNode.layer(name: "图层 2", objects: [.shape(a)]))
        doc.canvas.layers[0].objects = [.shape(b)]

        let ids = LayoutEngine.autoConnect(document: &doc, shapeIDs: [a.id, b.id])
        XCTAssertEqual(ids.count, 1)
        XCTAssertTrue(doc.canvas.layers[1].objects.contains { $0.isConnector })
        XCTAssertFalse(doc.canvas.layers[0].objects.contains { $0.isConnector })
    }

    // MARK: - H2 autoRouteAll

    func testAutoRouteAllClearsManualWaypoints() {
        let a = makeShape(id: UUID(), x: 0, y: 0)
        let b = makeShape(id: UUID(), x: 300, y: 0)
        var doc = makeDocument([a, b])
        addConnector(&doc, from: a.id, to: b.id, routing: .orthogonalManual(waypoints: [CGPoint(x: 10, y: 10), CGPoint(x: 20, y: 20)]))
        addConnector(&doc, from: b.id, to: a.id, routing: .orthogonalManual(waypoints: [CGPoint(x: 5, y: 5)]))
        addConnector(&doc, from: a.id, to: b.id, routing: .orthogonalAuto)

        LayoutEngine.autoRouteAll(document: &doc)

        XCTAssertEqual(doc.allConnectors().count, 3)
        for connector in doc.allConnectors() {
            XCTAssertEqual(connector.routing, .orthogonalAuto)
            XCTAssertTrue(connector.routing.isAuto)
            XCTAssertTrue(connector.routing.waypoints.isEmpty)
        }
    }

    func testAutoRouteAllRespectsConnectorSubset() {
        let a = makeShape(id: UUID(), x: 0, y: 0)
        let b = makeShape(id: UUID(), x: 300, y: 0)
        var doc = makeDocument([a, b])
        let manualWaypoints = [CGPoint(x: 10, y: 10)]
        let first = addConnector(&doc, from: a.id, to: b.id, routing: .orthogonalManual(waypoints: manualWaypoints))
        let second = addConnector(&doc, from: b.id, to: a.id, routing: .orthogonalManual(waypoints: [CGPoint(x: 30, y: 30)]))

        LayoutEngine.autoRouteAll(document: &doc, connectorIDs: [first])

        XCTAssertEqual(doc.connector(withID: first)?.routing, .orthogonalAuto)
        XCTAssertEqual(doc.connector(withID: second)?.routing, .orthogonalManual(waypoints: [CGPoint(x: 30, y: 30)]))
    }

    // MARK: - H3 网格布局

    func testGridAlignSizesByTextAndFillsRegionAsGrid() {
        let style = TextStyle()
        let text = "方块"
        let short1 = ShapeObject(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 50, height: 30), text: text, textStyle: style)
        let short2 = ShapeObject(kind: .rectangle, frame: CGRect(x: 320, y: 20, width: 50, height: 30), text: text, textStyle: style)
        let short3 = ShapeObject(kind: .rectangle, frame: CGRect(x: 10, y: 220, width: 50, height: 30), text: text, textStyle: style)
        let short4 = ShapeObject(kind: .rectangle, frame: CGRect(x: 300, y: 210, width: 50, height: 30), text: text, textStyle: style)
        // 原区域为 (0,0) – (370,250)。
        var doc = makeDocument([short1, short2, short3, short4])

        LayoutEngine.gridAlign(document: &doc, shapeIDs: [short1.id, short2.id, short3.id, short4.id])

        let a1 = doc.shape(withID: short1.id)!
        let a2 = doc.shape(withID: short2.id)!
        let a3 = doc.shape(withID: short3.id)!
        let a4 = doc.shape(withID: short4.id)!

        // 所有形状按文字得到相同的推荐尺寸，且保持原文字单行不换行。
        let size = a1.frame.size
        for s in [a2, a3, a4] {
            XCTAssertEqual(s.frame.size.width, size.width, accuracy: 0.5)
            XCTAssertEqual(s.frame.size.height, size.height, accuracy: 0.5)
        }
        let single = DocumentRenderer.textSize(for: text, style: style, maxWidth: nil)
        let measured = DocumentRenderer.textSize(for: text, style: style, maxWidth: size.width - 8)
        XCTAssertLessThanOrEqual(measured.height, single.height * 1.5, "short text must stay on one line")
        XCTAssertGreaterThanOrEqual(size.width - 8, single.width)
        // 不是把形状放大去填满区域，而是保留文字所需尺寸。
        XCTAssertLessThan(size.width, 370 / 2)
        XCTAssertLessThan(size.height, 250 / 2)

        // 4 个形状 → 2×2 网格，按原阅读顺序填充（左上、右上、左下、右下）。
        XCTAssertEqual(a1.frame.origin.x, 0, accuracy: 0.5)
        XCTAssertEqual(a1.frame.origin.y, 0, accuracy: 0.5)
        XCTAssertEqual(a2.frame.origin.x, 370 - size.width, accuracy: 0.5)
        XCTAssertEqual(a2.frame.origin.y, 0, accuracy: 0.5)
        XCTAssertEqual(a3.frame.origin.x, 0, accuracy: 0.5)
        XCTAssertEqual(a3.frame.origin.y, 250 - size.height, accuracy: 0.5)
        XCTAssertEqual(a4.frame.origin.x, 370 - size.width, accuracy: 0.5)
        XCTAssertEqual(a4.frame.origin.y, 250 - size.height, accuracy: 0.5)

        // 间距由区域剩余空间平均得到，横向与纵向分别相等。
        let gapX = a2.frame.minX - a1.frame.maxX
        let gapY = a3.frame.minY - a1.frame.maxY
        XCTAssertEqual(gapX, 370 - size.width * 2, accuracy: 0.5)
        XCTAssertEqual(gapY, 250 - size.height * 2, accuracy: 0.5)
        XCTAssertGreaterThan(gapX, 0)
        XCTAssertGreaterThan(gapY, 0)
        assertNoOverlaps(doc, [short1.id, short2.id, short3.id, short4.id])
    }

    func testGridAlignLongTextWrapsToExactlyTwoLines() {
        let style = TextStyle()
        let longText = "这是一段超过七个字的长文字"
        XCTAssertGreaterThan(longText.count, 6)
        let a = ShapeObject(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 50, height: 30), text: longText, textStyle: style)
        let b = ShapeObject(kind: .rectangle, frame: CGRect(x: 200, y: 120, width: 50, height: 30), text: "短", textStyle: style)
        var doc = makeDocument([a, b])

        LayoutEngine.gridAlign(document: &doc, shapeIDs: [a.id, b.id])
        let sa = doc.shape(withID: a.id)!
        let sb = doc.shape(withID: b.id)!

        let single = DocumentRenderer.textSize(for: longText, style: style, maxWidth: nil)
        let measured = DocumentRenderer.textSize(for: longText, style: style, maxWidth: sa.frame.width - 8)
        XCTAssertGreaterThan(measured.height, single.height * 1.3, "long text should wrap")
        XCTAssertLessThanOrEqual(measured.height, single.height * 2 + 1, "long text should wrap to at most two lines")
        XCTAssertGreaterThan(sa.frame.height, measured.height, "height should include padding")
        XCTAssertLessThan(sa.frame.width, single.width, "long text shape should be narrower than a single line")
        XCTAssertGreaterThan(sa.frame.width, 44)

        // Every shape gets the same size, determined by the longest-text shape.
        XCTAssertEqual(sb.frame.size.width, sa.frame.size.width, accuracy: 0.5)
        XCTAssertEqual(sb.frame.size.height, sa.frame.size.height, accuracy: 0.5)

        // Short one-character text stays on a single line.
        let shortSingle = DocumentRenderer.textSize(for: "短", style: style, maxWidth: nil)
        let shortMeasured = DocumentRenderer.textSize(for: "短", style: style, maxWidth: sb.frame.width - 8)
        XCTAssertLessThanOrEqual(shortMeasured.height, shortSingle.height * 1.5)
    }

    func testGridAlignUsesLongestTextShapeSizeForEveryShape() {
        let style = TextStyle()
        let shortShape = ShapeObject(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 40, height: 24), text: "短", textStyle: style)
        let mediumShape = ShapeObject(kind: .rectangle, frame: CGRect(x: 200, y: 10, width: 40, height: 24), text: "一二三四五", textStyle: style)
        let longText = "一二三四五六七八九十"
        let longShape = ShapeObject(kind: .rectangle, frame: CGRect(x: 120, y: 180, width: 40, height: 24), text: longText, textStyle: style)
        var doc = makeDocument([shortShape, mediumShape, longShape])

        let expected = LayoutEngine.gridAlignedSize(for: longShape)
        XCTAssertNotNil(expected)
        LayoutEngine.gridAlign(document: &doc, shapeIDs: [shortShape.id, mediumShape.id, longShape.id])

        let a = doc.shape(withID: shortShape.id)!
        let b = doc.shape(withID: mediumShape.id)!
        let c = doc.shape(withID: longShape.id)!
        for shape in [a, b, c] {
            XCTAssertEqual(shape.frame.size.width, expected!.width, accuracy: 0.5, "all shapes share the longest-text size")
            XCTAssertEqual(shape.frame.size.height, expected!.height, accuracy: 0.5, "all shapes share the longest-text size")
        }
        // 3 shapes → 2×2 grid, no overlaps.
        assertNoOverlaps(doc, [shortShape.id, mediumShape.id, longShape.id])
    }

    func testGridAlignNoOpForSingleShape() {
        let s = makeShape(id: UUID(), x: 42, y: 17)
        var doc = makeDocument([s])
        LayoutEngine.gridAlign(document: &doc, shapeIDs: [s.id])
        XCTAssertEqual(doc.shape(withID: s.id)!.frame, s.frame)
    }
}
