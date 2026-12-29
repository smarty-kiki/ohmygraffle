import XCTest
@testable import OhMyGraffleCore

/// 跨模块集成测试：编辑 → D20 自动排列连接点 → 自动正交走线 → 自动布局 → .omnidraft 往返 → PNG 导出 → 搜索 → 撤销栈。
final class IntegrationFlowTests: XCTestCase {

    private func makeShape(_ doc: inout OmniDocument, x: CGFloat, y: CGFloat, w: CGFloat = 140, h: CGFloat = 80, text: String) -> ShapeObject {
        var shape = DocumentEditing.addShape(kind: .rectangle, frame: CGRect(x: x, y: y, width: w, height: h), in: &doc)
        doc.updateShape(id: shape.id) { $0.text = text }
        shape.text = text
        return shape
    }

    // MARK: D20 自动排列连接点

    func testAutoArrangedConnectionPointsOnSameEdge() {
        var doc = OmniDocument.newDocument()
        let a = makeShape(&doc, x: 0, y: 0, text: "A")
        // b、c、d 都放在 a 的下方（自动优化会按相对方向把连接边选为 a 的底边）
        let b = makeShape(&doc, x: 0, y: 300, text: "B")
        let c = makeShape(&doc, x: 200, y: 300, text: "C")
        let d = makeShape(&doc, x: 400, y: 300, text: "D")

        func connect(_ target: ShapeObject) -> UUID {
            let connector = DocumentEditing.addConnector(
                source: ConnectorEndpoint(objectID: a.id, side: .bottom),
                target: ConnectorEndpoint(objectID: target.id, side: .top),
                in: &doc,
                routing: .orthogonalAuto
            )!
            return connector.id
        }

        let c1 = connect(b)
        let resolved1 = ConnectionResolver.resolve(document: doc)[c1]!
        XCTAssertEqual(resolved1.startPoint.y, a.frame.maxY, accuracy: 0.01, "连接点落在底边上")
        XCTAssertEqual(resolved1.startPoint.x, a.frame.midX, accuracy: 0.01, "单条连接线在边中点")

        let c2 = connect(c)
        let c3 = connect(d)
        let resolved3 = ConnectionResolver.resolve(document: doc)
        let startXs = [c1, c2, c3].compactMap { resolved3[$0]?.startPoint.x }.sorted()
        XCTAssertEqual(startXs.count, 3)
        // 间距均匀（相邻差相等），且集中在边中部，不铺满整条边
        let gap1 = startXs[1] - startXs[0]
        let gap2 = startXs[2] - startXs[1]
        XCTAssertEqual(gap1, gap2, accuracy: 0.01)
        XCTAssertEqual(gap1, ConnectionPointCalculator.preferredSpacing, accuracy: 0.01)
        XCTAssertEqual(startXs[1], a.frame.midX, accuracy: 0.01, "整体以边中点居中")
        XCTAssertGreaterThan(startXs[0], a.frame.minX + ConnectionPointCalculator.edgeMargin - 0.01)
        XCTAssertLessThan(startXs[2], a.frame.maxX - ConnectionPointCalculator.edgeMargin + 0.01)
        // 所有端点都在底边
        for id in [c1, c2, c3] {
            XCTAssertEqual(resolved3[id]!.startPoint.y, a.frame.maxY, accuracy: 0.01)
        }
        // 自动正交路由：折线保持正交，首尾精确落在锚点
        for id in [c1, c2, c3] {
            let r = resolved3[id]!
            XCTAssertTrue(OrthogonalRouter.isOrthogonal(r.points))
            XCTAssertEqual(r.points.first!, r.startPoint)
            XCTAssertEqual(r.points.last!, r.endPoint)
        }

        // 删除一条后自动重排（回到 2 条）
        DocumentEditing.delete(ids: [c3], in: &doc)
        let resolved2 = ConnectionResolver.resolve(document: doc)
        let xs2 = [c1, c2].compactMap { resolved2[$0]?.startPoint.x }.sorted()
        XCTAssertEqual(xs2.count, 2)
        XCTAssertEqual(xs2[1] - xs2[0], ConnectionPointCalculator.preferredSpacing, accuracy: 0.01)
        XCTAssertEqual((xs2[0] + xs2[1]) / 2, a.frame.midX, accuracy: 0.01)

        // 换边：把形状 c 移到 a 的右侧 → 自动优化连接线应按两个形状的相对方向自动换边：
        // c2 的起点从底边改到右边、终点改到左边；底边只剩 c1（回到中点）
        DocumentEditing.move(ids: [c.id], by: CGSize(width: 320, height: -300), in: &doc)
        let resolvedAfterSideChange = ConnectionResolver.resolve(document: doc)
        XCTAssertEqual(resolvedAfterSideChange[c1]!.sourceSide, .bottom)
        XCTAssertEqual(resolvedAfterSideChange[c1]!.startPoint.x, a.frame.midX, accuracy: 0.01)
        XCTAssertEqual(resolvedAfterSideChange[c2]!.sourceSide, .right, "形状移到右侧后连接边自动换到右边")
        XCTAssertEqual(resolvedAfterSideChange[c2]!.targetSide, .left, "目标端自动换到左边")
        XCTAssertEqual(resolvedAfterSideChange[c2]!.startPoint.x, a.frame.maxX, accuracy: 0.01, "换边后连接点落在右边")
        XCTAssertEqual(resolvedAfterSideChange[c2]!.startPoint.y, a.frame.midY, accuracy: 0.01)
        XCTAssertEqual(resolvedAfterSideChange[c2]!.endPoint.x, doc.shape(withID: c.id)!.frame.minX, accuracy: 0.01, "终点落在 c 的左边")
        XCTAssertTrue(OrthogonalRouter.isOrthogonal(resolvedAfterSideChange[c2]!.points))

        // 多条线共享新边时仍按 D20 自动排布：把 b 也移到 a 的右侧（与 c 同右边）
        DocumentEditing.move(ids: [b.id], by: CGSize(width: 320, height: -300), in: &doc)
        let resolvedShared = ConnectionResolver.resolve(document: doc)
        XCTAssertEqual(resolvedShared[c1]!.sourceSide, .right)
        XCTAssertEqual(resolvedShared[c2]!.sourceSide, .right)
        let rightYs = [resolvedShared[c1]!.startPoint.y, resolvedShared[c2]!.startPoint.y].sorted()
        XCTAssertEqual(rightYs[1] - rightYs[0], ConnectionPointCalculator.preferredSpacing, accuracy: 0.01, "同边两条线间距均匀")
        XCTAssertEqual((rightYs[0] + rightYs[1]) / 2, a.frame.midY, accuracy: 0.01, "以右边中点居中")
    }

    // MARK: 端到端：编辑 → 布局 → 保存/打开 → 导出 → 搜索

    func testEndToEndFlow() throws {
        var doc = OmniDocument.newDocument()
        let a = makeShape(&doc, x: 0, y: 0, text: "开始")
        let b = makeShape(&doc, x: 260, y: 40, text: "处理")
        let c = makeShape(&doc, x: 520, y: 0, text: "结束")

        _ = DocumentEditing.addConnector(source: ConnectorEndpoint(objectID: a.id, side: .bottom), target: ConnectorEndpoint(objectID: b.id, side: .top), in: &doc, routing: .orthogonalAuto)
        _ = DocumentEditing.addConnector(source: ConnectorEndpoint(objectID: b.id, side: .bottom), target: ConnectorEndpoint(objectID: c.id, side: .top), in: &doc, routing: .orthogonalAuto)

        // H1 层级布局：a 在 b 上方，b 在 c 上方，互不重叠
        LayoutEngine.hierarchicalLayout(document: &doc, shapeIDs: nil)
        let fa = doc.shape(withID: a.id)!.frame
        let fb = doc.shape(withID: b.id)!.frame
        let fc = doc.shape(withID: c.id)!.frame
        XCTAssertLessThan(fa.maxY, fb.minY)
        XCTAssertLessThan(fb.maxY, fc.minY)
        XCTAssertFalse(fa.intersects(fb))
        XCTAssertFalse(fb.intersects(fc))

        // 给第一条连接线加文字标签（E7 三个正式位置）
        if let firstConnector = doc.allConnectors().first {
            doc.updateConnector(id: firstConnector.id) { connector in
                connector.label = ConnectorLabel(text: "是", position: .middle)
            }
        }

        // .omnidraft 往返
        let data = try OmnidraftFile.encode(doc)
        let decoded = try OmnidraftFile.decode(data)
        XCTAssertEqual(decoded, doc)

        // PNG 导出（整图，透明背景，2x）
        let png = PNGRenderer.renderPNGData(document: decoded, options: PNGExportOptions(area: .allContent, background: .transparent, scale: 2))
        XCTAssertNotNil(png)
        if let png {
            XCTAssertEqual(Array(png.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        }

        // 搜索命中形状文字与连接线标签
        let shapeHits = DocumentSearch.search("处理", in: decoded)
        XCTAssertEqual(shapeHits.first?.objectID, b.id)
        let labelHits = DocumentSearch.search("是", in: decoded)
        XCTAssertTrue(labelHits.contains { $0.isConnectorLabel })
    }

    // MARK: 撤销栈（A6）：20 次移动合并 / 逐步撤销 / 重做

    func testUndoCoalescingWithDocument() {
        var doc = OmniDocument.newDocument()
        let shape = makeShape(&doc, x: 0, y: 0, text: "节点")
        var history = UndoHistory(initial: doc)
        let start = doc
        var t = Date(timeIntervalSince1970: 1_000)
        for _ in 0..<20 {
            t = t.addingTimeInterval(0.1)
            var next = history.current
            DocumentEditing.move(ids: [shape.id], by: CGSize(width: 10, height: 0), in: &next)
            history.record(next, kind: "nudge", mergeKey: "nudge-\(shape.id.uuidString)", date: t)
            doc = next
        }
        XCTAssertEqual(doc.shape(withID: shape.id)!.frame.minX, 200, accuracy: 0.01)

        // ⌘Z：一次撤销全部 20 次
        let afterUndoGroup = history.undoGroup()
        XCTAssertEqual(afterUndoGroup, start)
        // ⌘⇧Z：重做恢复 20 次
        let afterRedo = history.redo()
        XCTAssertEqual(afterRedo, doc)

        // 再逐步撤销 3 次：每次只退 10
        XCTAssertEqual(history.undoStep(), { var d = doc; DocumentEditing.move(ids: [shape.id], by: CGSize(width: -10, height: 0), in: &d); return d }())
        XCTAssertEqual(history.undoStep(), { var d = doc; DocumentEditing.move(ids: [shape.id], by: CGSize(width: -20, height: 0), in: &d); return d }())
        XCTAssertEqual(history.undoStep(), { var d = doc; DocumentEditing.move(ids: [shape.id], by: CGSize(width: -30, height: 0), in: &d); return d }())
        XCTAssertEqual(history.undoGroup(), start, "逐步撤销 3 步后 ⌘Z 撤销该组合并组剩余部分")
    }
}
