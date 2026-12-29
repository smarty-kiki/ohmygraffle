import XCTest
import CoreGraphics
@testable import OhMyGraffleCore

final class UndoIOFileSearchTests: XCTestCase {

    // MARK: - A6 UndoHistory

    private let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

    /// 20 merged moves (same mergeKey, advancing dates each within the 1.5s window) collapse into
    /// one undo group: ⌘Z once restores the initial state, ⌘⇧Z redoes the final state.
    func testTwentyMergedMovesUndoGroupOnceThenRedo() {
        var history = UndoHistory(initial: 0)
        for i in 1...20 {
            // 0.1s between consecutive events: the whole run spans 2.0s (> one window), but each
            // event is within `window` of the group's latest timestamp, so all 20 merge.
            history.record(i, kind: "move", mergeKey: "move:shapeA", date: baseDate.addingTimeInterval(Double(i) * 0.1))
        }

        XCTAssertEqual(history.current, 20)
        XCTAssertEqual(history.recordedStepCount, 20)
        XCTAssertEqual(history.undoDepth, 20)
        XCTAssertTrue(history.canUndo)
        XCTAssertTrue(history.canUndoStep)
        XCTAssertFalse(history.canRedo, "Recording a new edit must clear redo")

        XCTAssertEqual(history.undoGroup(), 0)
        XCTAssertEqual(history.current, 0, "One ⌘Z undoes all 20 merged moves")
        XCTAssertFalse(history.canUndo)
        XCTAssertFalse(history.canUndoStep)
        XCTAssertTrue(history.canRedo)

        XCTAssertEqual(history.redo(), 20)
        XCTAssertEqual(history.current, 20)
        XCTAssertFalse(history.canRedo)
        XCTAssertTrue(history.canUndo)

        // Redo stack is now empty; a second redo is a no-op.
        XCTAssertNil(history.redo())
        XCTAssertEqual(history.current, 20)
    }

    /// Stepwise undo: 20 moves, ⌘⌥Z ×3 lands on the state after 17 moves; redo replays one step.
    func testStepwiseUndoAndRedo() {
        var history = UndoHistory(initial: 0)
        for i in 1...20 {
            history.record(i, kind: "move", mergeKey: "move:shapeA", date: baseDate.addingTimeInterval(Double(i) * 0.1))
        }

        XCTAssertEqual(history.undoStep(), 19)
        XCTAssertEqual(history.undoStep(), 18)
        XCTAssertEqual(history.undoStep(), 17)
        XCTAssertEqual(history.current, 17, "After three ⌘⌥Z the state equals the state after 17 moves")
        XCTAssertEqual(history.undoDepth, 17)
        XCTAssertTrue(history.canUndo)
        XCTAssertTrue(history.canRedo)

        XCTAssertEqual(history.redo(), 18)
        XCTAssertEqual(history.current, 18)
        XCTAssertEqual(history.undoDepth, 18)

        // Keep redoing to the end: 19, 20, then nothing left.
        XCTAssertEqual(history.redo(), 19)
        XCTAssertEqual(history.redo(), 20)
        XCTAssertNil(history.redo())
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.current, 20)
    }

    /// A different mergeKey breaks the group.
    func testDifferentMergeKeyStartsNewGroup() {
        var history = UndoHistory(initial: 0)
        history.record(1, kind: "move", mergeKey: "move:A", date: baseDate)
        history.record(2, kind: "move", mergeKey: "move:A", date: baseDate.addingTimeInterval(0.2))
        history.record(3, kind: "move", mergeKey: "move:A", date: baseDate.addingTimeInterval(0.4))
        history.record(4, kind: "move", mergeKey: "move:B", date: baseDate.addingTimeInterval(0.6))
        history.record(5, kind: "move", mergeKey: "move:B", date: baseDate.addingTimeInterval(0.8))

        XCTAssertEqual(history.recordedStepCount, 5, "Steps are kept individually; grouping is separate")

        // First ⌘Z undoes only group B.
        XCTAssertEqual(history.undoGroup(), 3)
        XCTAssertEqual(history.current, 3)
        // Second ⌘Z undoes group A.
        XCTAssertEqual(history.undoGroup(), 0)
        XCTAssertNil(history.undoGroup())

        // Redo replays group A then group B.
        XCTAssertEqual(history.redo(), 3)
        XCTAssertEqual(history.redo(), 5)
        XCTAssertNil(history.redo())
    }

    /// Exceeding the time window starts a new group (measured from the group's latest timestamp).
    func testWindowExpiryStartsNewGroup() {
        var history = UndoHistory(initial: 0)
        history.record(1, kind: "move", mergeKey: "move:A", date: baseDate)
        history.record(2, kind: "move", mergeKey: "move:A", date: baseDate.addingTimeInterval(0.5)) // merged, lastTimestamp = +0.5
        // 2.0s after the previous event (> 1.5s default window) -> new group.
        history.record(3, kind: "move", mergeKey: "move:A", date: baseDate.addingTimeInterval(2.5))

        XCTAssertEqual(history.undoGroup(), 2)
        XCTAssertEqual(history.undoGroup(), 0)
        XCTAssertNil(history.undoGroup())

        // Custom window, and the boundary itself is inclusive (<= window merges).
        var tight = UndoHistory(initial: 0)
        tight.record(1, kind: "move", mergeKey: "k", date: baseDate, window: 0.5)
        tight.record(2, kind: "move", mergeKey: "k", date: baseDate.addingTimeInterval(0.5), window: 0.5)
        tight.record(3, kind: "move", mergeKey: "k", date: baseDate.addingTimeInterval(1.01), window: 0.5)
        XCTAssertEqual(tight.undoGroup(), 2, "Step 3 is 0.51s after step 2, outside the 0.5s window")
        XCTAssertEqual(tight.undoGroup(), 0, "Steps 1 and 2 merged (0.5s == window)")
    }

    /// mergeKey == nil never merges, and also closes any open merge group.
    func testNilMergeKeyNeverMerges() {
        var history = UndoHistory(initial: 0)
        for i in 1...5 {
            history.record(i, kind: "resize", mergeKey: nil, date: baseDate.addingTimeInterval(Double(i) * 0.01))
        }
        XCTAssertEqual(history.recordedStepCount, 5)

        for expected in stride(from: 4, through: 0, by: -1) {
            XCTAssertEqual(history.undoGroup(), expected)
        }
        XCTAssertNil(history.undoGroup())

        // A nil-key step breaks merging between same-key steps on either side.
        var mixed = UndoHistory(initial: 0)
        mixed.record(1, kind: "move", mergeKey: "k", date: baseDate)
        mixed.record(2, kind: "move", mergeKey: nil, date: baseDate.addingTimeInterval(0.1))
        mixed.record(3, kind: "move", mergeKey: "k", date: baseDate.addingTimeInterval(0.2))
        XCTAssertEqual(mixed.undoGroup(), 2, "Only the trailing step (2 -> 3)")
        XCTAssertEqual(mixed.undoGroup(), 1, "Only the nil-key step (1 -> 2)")
        XCTAssertEqual(mixed.undoGroup(), 0, "The leading step (0 -> 1)")
    }

    /// A new record after undo discards the redo branch and clears redo.
    func testNewRecordAfterUndoClearsRedoBranch() {
        var history = UndoHistory(initial: 0)
        for i in 1...5 {
            history.record(i, kind: "move", mergeKey: "move:A", date: baseDate.addingTimeInterval(Double(i) * 0.1))
        }
        XCTAssertEqual(history.undoStep(), 4)
        XCTAssertEqual(history.undoStep(), 3)
        XCTAssertTrue(history.canRedo)

        // New edit from state 3: the branch to states 4 and 5 must be discarded.
        history.record(100, kind: "move", mergeKey: "move:A", date: baseDate.addingTimeInterval(1.0))
        XCTAssertFalse(history.canRedo)
        XCTAssertNil(history.redo())
        XCTAssertEqual(history.current, 100)
        XCTAssertEqual(history.undoDepth, 4)
        XCTAssertEqual(history.recordedStepCount, 4)

        // Undo the new edit (its own group, since undo closed the previous group).
        XCTAssertEqual(history.undoGroup(), 3)
        // Undo the original merged group.
        XCTAssertEqual(history.undoGroup(), 0)

        // Redo replays the original group then the new edit; the discarded branch never returns.
        XCTAssertEqual(history.redo(), 3)
        XCTAssertEqual(history.redo(), 100)
        XCTAssertNil(history.redo())
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.current, 100)
    }

    /// ⌘Z after a few ⌘⌥Z steps undoes the remaining steps of the same merged group.
    func testUndoGroupAfterPartialStepwiseUndo() {
        var history = UndoHistory(initial: 0)
        for i in 1...20 {
            history.record(i, kind: "move", mergeKey: "move:A", date: baseDate.addingTimeInterval(Double(i) * 0.1))
        }

        XCTAssertEqual(history.undoStep(), 19)
        XCTAssertEqual(history.undoStep(), 18)
        XCTAssertEqual(history.undoStep(), 17)
        XCTAssertEqual(history.current, 17)

        // The remaining 17 steps of the same group are undone in one ⌘Z.
        XCTAssertEqual(history.undoGroup(), 0)
        XCTAssertEqual(history.current, 0)
        XCTAssertFalse(history.canUndo)
        XCTAssertTrue(history.canRedo)

        // Redo first brings back the 17-step remainder, then the three stepwise-undone steps.
        XCTAssertEqual(history.redo(), 17)
        XCTAssertEqual(history.redo(), 18)
        XCTAssertEqual(history.redo(), 19)
        XCTAssertEqual(history.redo(), 20)
        XCTAssertNil(history.redo())
        XCTAssertFalse(history.canRedo)
    }

    /// ⌘Z after stepwise undo stops at the boundary of the merged group.
    func testUndoGroupAfterStepwiseRespectsGroupBoundary() {
        var history = UndoHistory(initial: 0)
        for i in 1...3 {
            history.record(i, kind: "move", mergeKey: "move:A", date: baseDate.addingTimeInterval(Double(i) * 0.1))
        }
        for i in 4...8 {
            history.record(i, kind: "move", mergeKey: "move:B", date: baseDate.addingTimeInterval(Double(i) * 0.1))
        }

        XCTAssertEqual(history.undoStep(), 7)
        XCTAssertEqual(history.undoStep(), 6)

        XCTAssertEqual(history.undoGroup(), 3, "Undoes only the remaining steps of group B (4..6)")
        XCTAssertEqual(history.undoGroup(), 0, "Then group A")
        XCTAssertNil(history.undoGroup())

        XCTAssertEqual(history.redo(), 3)
        XCTAssertEqual(history.redo(), 6)
        XCTAssertEqual(history.redo(), 7)
        XCTAssertEqual(history.redo(), 8)
        XCTAssertNil(history.redo())
    }

    /// Undo/redo close the open merge group: recording again with the same key must not merge
    /// into a group that was already undone/redone.
    func testUndoClosesOpenMergeGroup() {
        var history = UndoHistory(initial: 0)
        history.record(1, kind: "move", mergeKey: "k", date: baseDate)
        history.record(2, kind: "move", mergeKey: "k", date: baseDate.addingTimeInterval(0.1))
        XCTAssertEqual(history.undoStep(), 1)

        history.record(3, kind: "move", mergeKey: "k", date: baseDate.addingTimeInterval(0.2))
        XCTAssertEqual(history.recordedStepCount, 2)
        XCTAssertEqual(history.undoGroup(), 1, "Undoes only the step recorded after the undo")
        XCTAssertEqual(history.undoGroup(), 0)
    }

    /// An empty history returns nil from every undo/redo operation.
    func testEmptyHistoryReturnsNil() {
        var history = UndoHistory(initial: "start")
        XCTAssertFalse(history.canUndo)
        XCTAssertFalse(history.canUndoStep)
        XCTAssertFalse(history.canRedo)
        XCTAssertNil(history.undoGroup())
        XCTAssertNil(history.undoStep())
        XCTAssertNil(history.redo())
        XCTAssertEqual(history.current, "start")
    }

    /// reset(to:) clears steps, cursor, redo batches and any open merge group.
    func testResetClearsEverything() {
        var history = UndoHistory(initial: 0)
        for i in 1...4 {
            history.record(i, kind: "move", mergeKey: "move:A", date: baseDate.addingTimeInterval(Double(i) * 0.1))
        }
        history.undoGroup()
        history.record(9, kind: "edit", mergeKey: "k", date: baseDate.addingTimeInterval(1))
        history.undoStep()
        XCTAssertTrue(history.canRedo)

        history.reset(to: 42)
        XCTAssertEqual(history.current, 42)
        XCTAssertFalse(history.canUndo)
        XCTAssertFalse(history.canUndoStep)
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.undoDepth, 0)
        XCTAssertEqual(history.recordedStepCount, 0)
        XCTAssertNil(history.undoGroup())
        XCTAssertNil(history.undoStep())
        XCTAssertNil(history.redo())
        XCTAssertEqual(history.current, 42)

        // A fresh history starting from 42 merges only its own steps.
        history.record(43, kind: "move", mergeKey: "move:A", date: baseDate.addingTimeInterval(0.5))
        history.record(44, kind: "move", mergeKey: "move:A", date: baseDate.addingTimeInterval(0.6))
        XCTAssertEqual(history.undoDepth, 2)
        XCTAssertEqual(history.undoGroup(), 42)
        XCTAssertEqual(history.redo(), 44)
    }

    /// End-to-end with real OmniDocument snapshots: 20 merged moves then group undo / redo.
    func testMergedMovesWithOmniDocumentSnapshots() {
        var doc = OmniDocument.newDocument()
        let shape = ShapeObject(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 100, height: 60))
        doc.canvas.layers[0].objects.append(.shape(shape))
        let initialDoc = doc

        var history = UndoHistory(initial: initialDoc)
        for step in 1...20 {
            doc.updateShape(id: shape.id) { $0.frame.origin.x = CGFloat(step) * 10 }
            history.record(doc, kind: "move", mergeKey: "move:\(shape.id.uuidString)", date: baseDate.addingTimeInterval(Double(step) * 0.05))
        }
        let finalDoc = doc
        XCTAssertEqual(history.current.shape(withID: shape.id)?.frame.origin.x, 200)

        XCTAssertEqual(history.undoGroup(), initialDoc)
        XCTAssertEqual(history.current.shape(withID: shape.id)?.frame.origin.x, 0)
        XCTAssertFalse(history.canUndo)
        XCTAssertTrue(history.canRedo)

        XCTAssertEqual(history.redo(), finalDoc)
        XCTAssertEqual(history.current.shape(withID: shape.id)?.frame.origin.x, 200)
    }

    // MARK: - A1 OmnidraftFile

    private enum RichIDs {
        static let startShape = UUID(uuidString: "A0000000-0000-0000-0000-000000000001")!
        static let rounded = UUID(uuidString: "A0000000-0000-0000-0000-000000000002")!
        static let diamond = UUID(uuidString: "A0000000-0000-0000-0000-000000000003")!
        static let textBlock = UUID(uuidString: "A0000000-0000-0000-0000-000000000004")!
        static let swimlane = UUID(uuidString: "A0000000-0000-0000-0000-000000000005")!
        static let image = UUID(uuidString: "A0000000-0000-0000-0000-000000000006")!
        static let innerShape = UUID(uuidString: "A0000000-0000-0000-0000-000000000007")!
        static let manualConnector = UUID(uuidString: "B0000000-0000-0000-0000-000000000001")!
        static let autoConnector = UUID(uuidString: "B0000000-0000-0000-0000-000000000002")!
        static let loopConnector = UUID(uuidString: "B0000000-0000-0000-0000-000000000003")!
        static let imageBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x01, 0x02, 0x7F, 0x80, 0xFE, 0xFF])
        static let manualWaypoints = [CGPoint(x: 240, y: 100), CGPoint(x: 240, y: 220)]
    }

    private func makeRichDocument() -> OmniDocument {
        let startShape = ShapeObject(
            id: RichIDs.startShape,
            kind: .rectangle,
            frame: CGRect(x: 40, y: 60, width: 160, height: 80),
            text: "开始 Start",
            textStyle: TextStyle(
                fontName: "PingFangSC-Semibold",
                fontSize: 18,
                isBold: true,
                isItalic: true,
                isUnderlined: true,
                color: RGBAColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 0.9),
                horizontalAlignment: .left,
                verticalAlignment: .top
            ),
            fill: .solid(RGBAColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 0.85)),
            stroke: StrokeStyle(color: RGBAColor(red: 0.05, green: 0.05, blue: 0.1), width: 2.5, dash: [6, 3], cornerRadius: 4),
            shadow: ShadowStyle(color: RGBAColor(red: 0, green: 0, blue: 0, alpha: 0.3), blur: 8, offsetX: 2, offsetY: 3),
            opacity: 0.9,
            cornerRadius: 8
        )

        let rounded = ShapeObject(
            id: RichIDs.rounded,
            kind: .roundedRectangle,
            frame: CGRect(x: 300, y: 60, width: 140, height: 80),
            text: "圆角矩形",
            textStyle: TextStyle(
                fontName: "HelveticaNeue",
                fontSize: 14,
                isItalic: true,
                isUnderlined: true,
                color: .white,
                horizontalAlignment: .right,
                verticalAlignment: .bottom
            ),
            fill: .none,
            stroke: StrokeStyle(color: RGBAColor(red: 0.8, green: 0.2, blue: 0.2), width: 1, dash: [], cornerRadius: 2),
            cornerRadius: 12
        )

        let diamond = ShapeObject(
            id: RichIDs.diamond,
            kind: .diamond,
            frame: CGRect(x: 520, y: 40, width: 120, height: 120),
            text: "判断？",
            textStyle: TextStyle(fontName: "PingFangSC-Regular", fontSize: 16, isBold: true),
            fill: .solid(RGBAColor(red: 1, green: 0.95, blue: 0.8)),
            stroke: StrokeStyle(color: .black, width: 1.5)
        )

        let textBlock = ShapeObject(
            id: RichIDs.textBlock,
            kind: .textBlock,
            frame: CGRect(x: -220, y: -140, width: 180, height: 60),
            text: "纯文字块\n第二行 line 2",
            textStyle: TextStyle(
                fontName: "CourierNewPSMT",
                fontSize: 12,
                isUnderlined: false,
                color: RGBAColor(red: 0.2, green: 0.2, blue: 0.2),
                horizontalAlignment: .right,
                verticalAlignment: .bottom
            ),
            fill: .none,
            stroke: nil,
            opacity: 1,
            cornerRadius: 0
        )

        let swimlane = ShapeObject(
            id: RichIDs.swimlane,
            kind: .swimlane(.horizontal),
            frame: CGRect(x: 0, y: 300, width: 480, height: 200),
            text: "泳道 Lane",
            textStyle: TextStyle(fontName: "PingFangSC-Medium", fontSize: 15),
            fill: .solid(RGBAColor(red: 0.97, green: 0.98, blue: 1.0)),
            stroke: StrokeStyle(color: RGBAColor(red: 0.3, green: 0.35, blue: 0.5), width: 1.2),
            cornerRadius: 2,
            swimlaneHeaderSize: 44,
            swimlaneHeaderFill: .solid(RGBAColor(red: 0.85, green: 0.9, blue: 1.0))
        )

        let image = ShapeObject(
            id: RichIDs.image,
            kind: .image,
            frame: CGRect(x: -300, y: 300, width: 120, height: 90),
            text: "",
            fill: .none,
            stroke: nil,
            opacity: 0.75,
            imageData: RichIDs.imageBytes
        )

        let innerShape = ShapeObject(
            id: RichIDs.innerShape,
            kind: .roundedRectangle,
            frame: CGRect(x: 700, y: 60, width: 120, height: 60),
            text: "组内形状",
            fill: .solid(RGBAColor(red: 0.9, green: 0.95, blue: 0.9)),
            stroke: StrokeStyle(color: RGBAColor(red: 0.2, green: 0.5, blue: 0.3), width: 1),
            cornerRadius: 6
        )

        let manualConnector = ConnectorObject(
            id: RichIDs.manualConnector,
            source: ConnectorEndpoint(objectID: RichIDs.startShape, side: .right),
            target: ConnectorEndpoint(objectID: RichIDs.rounded, side: .left),
            routing: .orthogonalManual(waypoints: RichIDs.manualWaypoints),
            style: ConnectorStyle(
                stroke: StrokeStyle(color: RGBAColor(red: 0.4, green: 0.1, blue: 0.5), width: 2.5, dash: [8, 4], cornerRadius: 6),
                startArrow: .filled,
                endArrow: .none,
                opacity: 0.7
            ),
            label: ConnectorLabel(
                text: "是 Yes",
                position: .middle,
                textStyle: TextStyle(
                    fontName: "PingFangSC-Semibold",
                    fontSize: 13,
                    isBold: true,
                    color: RGBAColor(red: 0.4, green: 0.1, blue: 0.5),
                    horizontalAlignment: .center,
                    verticalAlignment: .middle
                )
            )
        )

        let autoConnector = ConnectorObject(
            id: RichIDs.autoConnector,
            source: ConnectorEndpoint(objectID: RichIDs.rounded, side: .bottom),
            target: ConnectorEndpoint(objectID: RichIDs.diamond, side: .top),
            routing: .orthogonalAuto,
            style: ConnectorStyle(
                stroke: StrokeStyle(color: RGBAColor(red: 0.2, green: 0.2, blue: 0.2), width: 1.5),
                startArrow: .none,
                endArrow: .filled
            ),
            label: ConnectorLabel(text: "否 No", position: .nearStart, textStyle: .defaultConnectorLabel)
        )

        let loopConnector = ConnectorObject(
            id: RichIDs.loopConnector,
            source: ConnectorEndpoint(objectID: RichIDs.diamond, side: .right),
            target: ConnectorEndpoint(objectID: RichIDs.diamond, side: .right),
            routing: .orthogonalAuto,
            style: .default,
            label: nil
        )

        let mainLayer = LayerNode.layer(
            id: UUID(uuidString: "C0000000-0000-0000-0000-000000000001")!,
            name: "主图层",
            objects: [
                .shape(startShape),
                .connector(manualConnector),
                .shape(rounded),
                .connector(autoConnector),
                .group(GroupObject(
                    id: UUID(uuidString: "D0000000-0000-0000-0000-000000000001")!,
                    children: [
                        .shape(diamond),
                        .connector(loopConnector),
                        .group(GroupObject(
                            id: UUID(uuidString: "D0000000-0000-0000-0000-000000000002")!,
                            children: [.shape(innerShape)]
                        ))
                    ]
                ))
            ]
        )

        let layerGroup = LayerNode.group(
            id: UUID(uuidString: "C0000000-0000-0000-0000-000000000002")!,
            name: "图层组",
            children: [
                LayerNode.layer(
                    id: UUID(uuidString: "C0000000-0000-0000-0000-000000000003")!,
                    name: "子图层 A",
                    objects: [.shape(swimlane)]
                ),
                LayerNode.group(
                    id: UUID(uuidString: "C0000000-0000-0000-0000-000000000004")!,
                    name: "嵌套图层组",
                    children: [
                        LayerNode.layer(
                            id: UUID(uuidString: "C0000000-0000-0000-0000-000000000005")!,
                            name: "子图层 B",
                            objects: [.shape(textBlock), .shape(image)]
                        )
                    ]
                )
            ]
        )

        let canvas = Canvas(
            layers: [mainLayer, layerGroup],
            backgroundColor: RGBAColor(red: 0.98, green: 0.97, blue: 0.95),
            grid: GridStyle(
                isVisible: false,
                isSnapEnabled: true,
                spacing: 25,
                color: RGBAColor(red: 0.8, green: 0.8, blue: 0.85),
                lineWidth: 0.75
            )
        )
        return OmniDocument(canvas: canvas)
    }

    // MARK: Roundtrip

    func testRoundtripPreservesRichDocument() throws {
        let original = makeRichDocument()
        let data = try OmnidraftFile.encode(original)
        let decoded = try OmnidraftFile.decode(data)

        // Full structural equality (ids, frames, styles, text, labels, imageData, layer tree...).
        XCTAssertEqual(decoded, original)

        XCTAssertEqual(decoded.version, original.version)
        XCTAssertEqual(decoded.canvas.backgroundColor, original.canvas.backgroundColor)
        XCTAssertEqual(decoded.canvas.grid, original.canvas.grid)

        // Layer tree: leaf layer + group layer containing a leaf layer and a nested layer group.
        XCTAssertEqual(decoded.canvas.layers.count, 2)
        XCTAssertEqual(decoded.canvas.layers[0].name, "主图层")
        XCTAssertFalse(decoded.canvas.layers[0].isGroup)
        XCTAssertTrue(decoded.canvas.layers[1].isGroup)
        let groupChildren = try XCTUnwrap(decoded.canvas.layers[1].children)
        XCTAssertEqual(groupChildren.count, 2)
        XCTAssertEqual(groupChildren[0].name, "子图层 A")
        XCTAssertNil(groupChildren[0].children)
        XCTAssertEqual(groupChildren[0].objects.count, 1)
        let nestedChildren = try XCTUnwrap(groupChildren[1].children)
        XCTAssertEqual(nestedChildren.count, 1)
        XCTAssertEqual(nestedChildren[0].name, "子图层 B")
        XCTAssertEqual(nestedChildren[0].objects.count, 2)

        // Group graphic nesting (group inside group).
        let mainObjects = decoded.canvas.layers[0].objects
        XCTAssertEqual(mainObjects.count, 5)
        guard case .group(let outerGroup)? = mainObjects.last else {
            return XCTFail("Expected trailing group graphic")
        }
        XCTAssertEqual(outerGroup.children.count, 3)
        guard case .group(let innerGroup) = outerGroup.children[2] else {
            return XCTFail("Expected nested group graphic")
        }
        XCTAssertEqual(innerGroup.children.first?.shape?.text, "组内形状")

        // Shapes: all kinds, text styles, image bytes, swimlane header.
        let shapes = decoded.allShapes()
        XCTAssertEqual(shapes.count, 7)
        let start = try XCTUnwrap(shapes.first { $0.id == RichIDs.startShape })
        XCTAssertEqual(start.kind, .rectangle)
        XCTAssertEqual(start.text, "开始 Start")
        XCTAssertEqual(start.textStyle.fontName, "PingFangSC-Semibold")
        XCTAssertEqual(start.textStyle.fontSize, 18)
        XCTAssertTrue(start.textStyle.isBold)
        XCTAssertTrue(start.textStyle.isItalic)
        XCTAssertTrue(start.textStyle.isUnderlined)
        XCTAssertEqual(start.textStyle.color, RGBAColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 0.9))
        XCTAssertEqual(start.textStyle.horizontalAlignment, .left)
        XCTAssertEqual(start.textStyle.verticalAlignment, .top)
        XCTAssertEqual(start.fill, .solid(RGBAColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 0.85)))
        XCTAssertEqual(start.stroke?.dash, [6, 3])
        XCTAssertEqual(start.stroke?.cornerRadius, 4)
        XCTAssertEqual(start.shadow?.blur, 8)
        XCTAssertEqual(start.opacity, 0.9)
        XCTAssertEqual(start.cornerRadius, 8)

        let rounded = try XCTUnwrap(shapes.first { $0.id == RichIDs.rounded })
        XCTAssertEqual(rounded.kind, .roundedRectangle)
        XCTAssertEqual(rounded.fill, .none)
        XCTAssertEqual(rounded.textStyle.fontName, "HelveticaNeue")
        XCTAssertTrue(rounded.textStyle.isItalic)
        XCTAssertTrue(rounded.textStyle.isUnderlined)
        XCTAssertEqual(rounded.textStyle.horizontalAlignment, .right)
        XCTAssertEqual(rounded.textStyle.verticalAlignment, .bottom)

        XCTAssertEqual(try XCTUnwrap(shapes.first { $0.id == RichIDs.diamond }).kind, .diamond)
        let textBlock = try XCTUnwrap(shapes.first { $0.id == RichIDs.textBlock })
        XCTAssertEqual(textBlock.kind, .textBlock)
        XCTAssertEqual(textBlock.text, "纯文字块\n第二行 line 2")
        XCTAssertEqual(textBlock.textStyle.fontName, "CourierNewPSMT")

        let swimlane = try XCTUnwrap(shapes.first { $0.id == RichIDs.swimlane })
        XCTAssertEqual(swimlane.kind, .swimlane(.horizontal))
        XCTAssertEqual(swimlane.swimlaneHeaderSize, 44)
        XCTAssertEqual(swimlane.swimlaneHeaderFill, .solid(RGBAColor(red: 0.85, green: 0.9, blue: 1.0)))

        let image = try XCTUnwrap(shapes.first { $0.id == RichIDs.image })
        XCTAssertEqual(image.kind, .image)
        XCTAssertEqual(image.imageData, RichIDs.imageBytes, "imageData bytes must survive verbatim")
        XCTAssertEqual(image.opacity, 0.75)

        // Connectors: manual waypoints, label, arrows, dashed stroke, corner radius.
        let manual = try XCTUnwrap(decoded.connector(withID: RichIDs.manualConnector))
        XCTAssertEqual(manual.source, ConnectorEndpoint(objectID: RichIDs.startShape, side: .right))
        XCTAssertEqual(manual.target, ConnectorEndpoint(objectID: RichIDs.rounded, side: .left))
        XCTAssertEqual(manual.routing, .orthogonalManual(waypoints: RichIDs.manualWaypoints))
        XCTAssertEqual(manual.style.startArrow, .filled)
        XCTAssertEqual(manual.style.endArrow, .none)
        XCTAssertEqual(manual.style.opacity, 0.7)
        XCTAssertEqual(manual.style.stroke.dash, [8, 4])
        XCTAssertEqual(manual.style.stroke.cornerRadius, 6)
        XCTAssertEqual(manual.label?.text, "是 Yes")
        XCTAssertEqual(manual.label?.position, .middle)
        XCTAssertEqual(manual.label?.textStyle.fontSize, 13)
        XCTAssertEqual(manual.label?.textStyle.isBold, true)

        let auto = try XCTUnwrap(decoded.connector(withID: RichIDs.autoConnector))
        XCTAssertEqual(auto.routing, .orthogonalAuto)
        XCTAssertEqual(auto.source, ConnectorEndpoint(objectID: RichIDs.rounded, side: .bottom))
        XCTAssertEqual(auto.target, ConnectorEndpoint(objectID: RichIDs.diamond, side: .top))
        XCTAssertEqual(auto.style.startArrow, .none)
        XCTAssertEqual(auto.style.endArrow, .filled)
        XCTAssertEqual(auto.label?.text, "否 No")
        XCTAssertEqual(auto.label?.position, .nearStart)

        let loop = try XCTUnwrap(decoded.connector(withID: RichIDs.loopConnector))
        XCTAssertNil(loop.label)
        XCTAssertEqual(loop.source, loop.target)
        XCTAssertTrue(loop.isSelfLoop)
    }

    func testRoundtripEmptyDocument() throws {
        let document = OmniDocument.newDocument()
        let data = try OmnidraftFile.encode(document)
        XCTAssertEqual(try OmnidraftFile.decode(data), document)
    }

    // MARK: OmniGraffle-compatible package

    func testEncodeProducesOmniGraffleZipPackage() throws {
        let document = makeRichDocument()
        let data = try OmnidraftFile.encode(document)
        // ZIP magic "PK\u{03}\u{04}".
        XCTAssertEqual(Array(data.prefix(4)), [0x50, 0x4B, 0x03, 0x04])

        let entries = try ZipArchive.unarchive(data)
        let byName = Dictionary(uniqueKeysWithValues: entries.map { ($0.name, $0.data) })
        let plistData = try XCTUnwrap(byName["data.plist"], "Package must contain data.plist")
        XCTAssertNotNil(byName["preview.jpeg"], "Package must contain preview.jpeg")
        XCTAssertNotNil(byName["ohmygraffle.json"], "Package must carry the lossless snapshot entry")

        let root = try XCTUnwrap(PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any])
        XCTAssertEqual(root["FileType"] as? String, "zipped")
        XCTAssertEqual(root["GraphDocumentVersion"] as? Int, 16)
        XCTAssertNotNil(root["ApplicationVersion"] as? [String])
        let sheets = try XCTUnwrap(root["Sheets"] as? [[String: Any]])
        XCTAssertEqual(sheets.count, 1)
        let sheet = sheets[0]
        XCTAssertNotNil(sheet["CanvasSize"] as? String)
        XCTAssertNotNil(sheet["CanvasDimensionsOrigin"] as? String)
        let layers = try XCTUnwrap(sheet["Layers"] as? [[String: Any]])
        XCTAssertEqual(layers.count, 1)
        let graphics = try XCTUnwrap(sheet["GraphicsList"] as? [[String: Any]])
        XCTAssertFalse(graphics.isEmpty)
        let classes = Set(graphics.compactMap { $0["Class"] as? String })
        XCTAssertTrue(classes.contains("ShapedGraphic"))
        XCTAssertTrue(classes.contains("LineGraphic"))

        // Re-decoding our own file (via snapshot) is lossless.
        XCTAssertEqual(try OmnidraftFile.decode(data), document)

        // Re-decoding a stripped package (no snapshot) semantically parses data.plist.
        let stripped = ZipArchive.archive(entries: entries.filter { $0.name != "ohmygraffle.json" })
        let imported = try OmnidraftFile.decode(stripped)
        XCTAssertFalse(imported.allShapes().isEmpty)
        XCTAssertFalse(imported.allConnectors().isEmpty)
        XCTAssertTrue(imported.allShapes().contains { $0.kind == .diamond })
        XCTAssertTrue(imported.allShapes().contains { $0.kind == .roundedRectangle })
        XCTAssertTrue(imported.allShapes().contains { $0.kind == .textBlock })
        XCTAssertTrue(imported.allShapes().contains { $0.kind == .image && $0.imageData != nil })
    }

    // MARK: Error handling

    /// Build a legacy ohmygraffle JSON container (`{format, version, document}`), optional mutation.
    private func legacyContainerData(_ mutate: (inout [String: Any]) -> Void = { _ in }) throws -> Data {
        let document = makeRichDocument()
        let encodedDocument = try JSONEncoder().encode(document)
        let documentObject = try JSONSerialization.jsonObject(with: encodedDocument)
        var object: [String: Any] = [
            "format": OmnidraftFile.formatIdentifier,
            "version": OmnidraftFile.currentVersion,
            "document": documentObject
        ]
        mutate(&object)
        return try JSONSerialization.data(withJSONObject: object)
    }

    func testDecodeLegacyJSONContainerStillWorks() throws {
        let data = try legacyContainerData()
        XCTAssertEqual(try OmnidraftFile.decode(data), makeRichDocument())
    }

    func testDecodeWrongFormatThrowsInvalidData() throws {
        let data = try legacyContainerData { $0["format"] = "com.example.other" }
        XCTAssertThrowsError(try OmnidraftFile.decode(data)) { error in
            XCTAssertEqual(error as? OmnidraftError, .invalidData("format=com.example.other"))
        }
    }

    func testDecodeFutureVersionThrowsUnsupportedVersion() throws {
        let future = OmnidraftFile.currentVersion + 3
        let data = try legacyContainerData { $0["version"] = future }
        XCTAssertThrowsError(try OmnidraftFile.decode(data)) { error in
            XCTAssertEqual(error as? OmnidraftError, .unsupportedVersion(future))
        }
    }

    func testDecodeNonPositiveVersionThrowsInvalidData() throws {
        let data = try legacyContainerData { $0["version"] = 0 }
        XCTAssertThrowsError(try OmnidraftFile.decode(data)) { error in
            XCTAssertEqual(error as? OmnidraftError, .invalidData("version=0"))
        }
    }

    func testDecodeGarbageThrowsMalformedJSON() {
        let inputs: [Data] = [
            Data("这不是 JSON".utf8),
            Data("{".utf8),
            Data("[]".utf8),
            Data("{}".utf8),
            Data("null".utf8),
            Data("{\"format\": 42, \"version\": 1, \"document\": {}}".utf8),
            Data("{\"format\": \"ohmygraffle.omnidraft\", \"version\": \"one\", \"document\": {}}".utf8)
        ]
        for data in inputs {
            XCTAssertThrowsError(try OmnidraftFile.decode(data), "input: \(String(decoding: data, as: UTF8.self))") { error in
                guard let omnidraftError = error as? OmnidraftError, case .malformedJSON = omnidraftError else {
                    return XCTFail("Expected malformedJSON, got \(error)")
                }
            }
        }
    }

    func testDecodeEmptyDataThrowsInvalidData() {
        XCTAssertThrowsError(try OmnidraftFile.decode(Data())) { error in
            XCTAssertEqual(error as? OmnidraftError, .invalidData("空文件"))
        }
    }

    func testErrorDescriptionsAreLocalized() {
        XCTAssertNotNil(OmnidraftError.invalidData("x").errorDescription)
        XCTAssertNotNil(OmnidraftError.malformedJSON("x").errorDescription)
        XCTAssertNotNil(OmnidraftError.unsupportedVersion(9).errorDescription)
    }

    // MARK: - K4 DocumentSearch

    private struct Fixture {
        let document: OmniDocument
        let s1: UUID
        let s2: UUID
        let s3: UUID
        let s4: UUID
        let s5: UUID
        let s6: UUID
        let s7: UUID
        let c1: UUID
        let c2: UUID
        let c3: UUID
        let c4: UUID

        var allShapeIDs: [UUID] { [s1, s2, s3, s4, s5, s6, s7] }
        var allConnectorIDs: [UUID] { [c1, c2, c3, c4] }
    }

    private func makeFixture() -> Fixture {
        let s1 = UUID(uuidString: "E0000000-0000-0000-0000-000000000001")!
        let s2 = UUID(uuidString: "E0000000-0000-0000-0000-000000000002")!
        let s3 = UUID(uuidString: "E0000000-0000-0000-0000-000000000003")!
        let s4 = UUID(uuidString: "E0000000-0000-0000-0000-000000000004")!
        let s5 = UUID(uuidString: "E0000000-0000-0000-0000-000000000005")!
        let s6 = UUID(uuidString: "E0000000-0000-0000-0000-000000000006")!
        let s7 = UUID(uuidString: "E0000000-0000-0000-0000-000000000007")!
        let c1 = UUID(uuidString: "F0000000-0000-0000-0000-000000000001")!
        let c2 = UUID(uuidString: "F0000000-0000-0000-0000-000000000002")!
        let c3 = UUID(uuidString: "F0000000-0000-0000-0000-000000000003")!
        let c4 = UUID(uuidString: "F0000000-0000-0000-0000-000000000004")!

        let helloWorld = ShapeObject(id: s1, kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 120, height: 60), text: "Hello World")
        let helloThere = ShapeObject(id: s2, kind: .roundedRectangle, frame: CGRect(x: 200, y: 0, width: 120, height: 60), text: "hello there")
        let chinese = ShapeObject(id: s3, kind: .diamond, frame: CGRect(x: 400, y: 0, width: 120, height: 120), text: "你好，世界")
        let dataOverview = ShapeObject(id: s4, kind: .textBlock, frame: CGRect(x: 400, y: 200, width: 160, height: 60), text: "数据 概览")
        let cafe = ShapeObject(id: s5, kind: .textBlock, frame: CGRect(x: 600, y: 200, width: 160, height: 60), text: "Café 菜单")
        let nestedLayerShape = ShapeObject(id: s6, kind: .rectangle, frame: CGRect(x: 0, y: 400, width: 120, height: 60), text: "hello nested layer")
        let blank = ShapeObject(id: s7, kind: .rectangle, frame: CGRect(x: 0, y: 500, width: 40, height: 40), text: "   ")

        let connector1 = ConnectorObject(
            id: c1,
            source: ConnectorEndpoint(objectID: s1, side: .right),
            target: ConnectorEndpoint(objectID: s2, side: .left),
            routing: .orthogonalAuto,
            label: ConnectorLabel(text: "数据流", position: .middle)
        )
        let connector2 = ConnectorObject(
            id: c2,
            source: ConnectorEndpoint(objectID: s2, side: .right),
            target: ConnectorEndpoint(objectID: s3, side: .left),
            routing: .orthogonalAuto,
            label: ConnectorLabel(text: "Hello Label", position: .nearStart, textStyle: .defaultConnectorLabel)
        )
        let connector3 = ConnectorObject(
            id: c3,
            source: ConnectorEndpoint(objectID: s1, side: .bottom),
            target: ConnectorEndpoint(objectID: s3, side: .top),
            routing: .orthogonalAuto,
            label: nil
        )
        let connector4 = ConnectorObject(
            id: c4,
            source: ConnectorEndpoint(objectID: s2, side: .bottom),
            target: ConnectorEndpoint(objectID: s4, side: .top),
            routing: .orthogonalAuto,
            label: ConnectorLabel(
                text: "数据 边",
                position: .nearEnd,
                textStyle: TextStyle(fontName: "PingFangSC-Regular", fontSize: 16, horizontalAlignment: .center, verticalAlignment: .middle)
            )
        )

        let layerA = LayerNode.layer(name: "流程", objects: [
            .shape(helloWorld),
            .connector(connector1),
            .shape(helloThere),
            .connector(connector2),
            .connector(connector3),
            .group(GroupObject(children: [
                .shape(chinese),
                .group(GroupObject(children: [
                    .shape(dataOverview),
                    .shape(cafe),
                    .connector(connector4)
                ]))
            ]))
        ])
        let layerGroup = LayerNode.group(name: "分组图层", children: [
            LayerNode.layer(name: "嵌套图层", objects: [.shape(nestedLayerShape)])
        ])
        let layerC = LayerNode.layer(name: "空白层", objects: [.shape(blank)])

        let document = OmniDocument(canvas: Canvas(layers: [layerA, layerGroup, layerC]))
        return Fixture(
            document: document,
            s1: s1, s2: s2, s3: s3, s4: s4, s5: s5, s6: s6, s7: s7,
            c1: c1, c2: c2, c3: c3, c4: c4
        )
    }

    // MARK: Shapes

    func testSearchMatchesShapeTextCaseInsensitiveInDocumentOrder() {
        let fx = makeFixture()
        let hits = DocumentSearch.search("HELLO", in: fx.document)

        // Shapes first (document order, incl. nested group + layer group), then connector labels.
        XCTAssertEqual(hits.map(\.objectID), [fx.s1, fx.s2, fx.s6, fx.c2])
        XCTAssertEqual(hits.map(\.matchedText), ["Hello World", "hello there", "hello nested layer", "Hello Label"])
        XCTAssertEqual(hits.map(\.isConnectorLabel), [false, false, false, true])
        XCTAssertEqual(hits[0].anchorRect, CGRect(x: 0, y: 0, width: 120, height: 60))
        XCTAssertEqual(hits[1].anchorRect, CGRect(x: 200, y: 0, width: 120, height: 60))
        XCTAssertEqual(hits[2].anchorRect, CGRect(x: 0, y: 400, width: 120, height: 60))
    }

    func testSearchMatchesChineseShapeText() {
        let fx = makeFixture()
        let hits = DocumentSearch.search("世界", in: fx.document)

        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.objectID, fx.s3)
        XCTAssertEqual(hits.first?.matchedText, "你好，世界")
        XCTAssertEqual(hits.first?.isConnectorLabel, false)
        XCTAssertEqual(hits.first?.anchorRect, CGRect(x: 400, y: 0, width: 120, height: 120))
    }

    func testSearchIsDiacriticInsensitive() {
        let fx = makeFixture()
        let hits = DocumentSearch.search("cafe", in: fx.document)
        XCTAssertEqual(hits.map(\.objectID), [fx.s5])
        XCTAssertEqual(hits.first?.matchedText, "Café 菜单")
        XCTAssertEqual(hits.first?.isConnectorLabel, false)
    }

    // MARK: Connector labels

    func testSearchConnectorLabelsInDocumentOrderAfterShapes() {
        let fx = makeFixture()
        // Leading/trailing whitespace in the query is ignored.
        let hits = DocumentSearch.search("  数据 \n", in: fx.document)

        XCTAssertEqual(hits.map(\.objectID), [fx.s4, fx.c1, fx.c4])
        XCTAssertEqual(hits.map(\.matchedText), ["数据 概览", "数据流", "数据 边"])
        XCTAssertEqual(hits.map(\.isConnectorLabel), [false, true, true])
        // The unlabeled connector c3 never matches.
        XCTAssertFalse(hits.contains { $0.objectID == fx.c3 })
    }

    func testBlankAndMissingQueriesReturnEmpty() {
        let fx = makeFixture()
        XCTAssertTrue(DocumentSearch.search("", in: fx.document).isEmpty)
        XCTAssertTrue(DocumentSearch.search("   \n\t  ", in: fx.document).isEmpty)
        XCTAssertTrue(DocumentSearch.search("不存在的关键词", in: fx.document).isEmpty)
        XCTAssertTrue(DocumentSearch.search("Data", in: fx.document).isEmpty)

        // Blank-text shapes never produce hits.
        for query in ["", " ", "hello", "数据", "世界", "cafe"] {
            let hits = DocumentSearch.search(query, in: fx.document)
            XCTAssertFalse(hits.contains { $0.objectID == fx.s7 }, "blank shape matched query \(query)")
        }
    }

    func testConnectorLabelAnchorRectIsCenteredAtLabelAnchor() throws {
        let fx = makeFixture()
        let resolved = ConnectionResolver.resolve(document: fx.document)
        let hits = DocumentSearch.search("数据", in: fx.document, resolved: resolved)

        // Passing the same resolved map yields identical hits.
        XCTAssertEqual(DocumentSearch.search("数据", in: fx.document), hits)

        // c1: label at .middle, default label fontSize 12.
        let c1Hit = try XCTUnwrap(hits.first { $0.objectID == fx.c1 })
        let c1Resolved = try XCTUnwrap(resolved[fx.c1])
        let c1Anchor = ConnectionResolver.labelAnchor(for: c1Resolved, position: .middle)
        XCTAssertTrue(c1Hit.isConnectorLabel)
        XCTAssertEqual(c1Hit.matchedText, "数据流")
        XCTAssertEqual(c1Hit.anchorRect.midX, c1Anchor.x, accuracy: 0.001)
        XCTAssertEqual(c1Hit.anchorRect.midY, c1Anchor.y, accuracy: 0.001)
        XCTAssertFalse(c1Hit.anchorRect.isNull)
        XCTAssertFalse(c1Hit.anchorRect.isEmpty)
        XCTAssertTrue(c1Hit.anchorRect.contains(c1Anchor))
        XCTAssertGreaterThanOrEqual(c1Hit.anchorRect.width, 60)
        XCTAssertEqual(c1Hit.anchorRect.height, 12 * 1.6 + 8, accuracy: 0.001)
        XCTAssertEqual(c1Hit.anchorRect.width, 60, accuracy: 0.001, "3-char label at 12pt stays at the 60pt minimum width")

        // c4: label at .nearEnd with fontSize 16 and 4 characters.
        let c4Hit = try XCTUnwrap(hits.first { $0.objectID == fx.c4 })
        let c4Resolved = try XCTUnwrap(resolved[fx.c4])
        let c4Anchor = ConnectionResolver.labelAnchor(for: c4Resolved, position: .nearEnd)
        XCTAssertTrue(c4Hit.isConnectorLabel)
        XCTAssertEqual(c4Hit.matchedText, "数据 边")
        XCTAssertEqual(c4Hit.anchorRect.midX, c4Anchor.x, accuracy: 0.001)
        XCTAssertEqual(c4Hit.anchorRect.midY, c4Anchor.y, accuracy: 0.001)
        XCTAssertFalse(c4Hit.anchorRect.isNull)
        XCTAssertFalse(c4Hit.anchorRect.isEmpty)
        XCTAssertTrue(c4Hit.anchorRect.contains(c4Anchor))
        XCTAssertGreaterThanOrEqual(c4Hit.anchorRect.width, 60)
        XCTAssertEqual(c4Hit.anchorRect.width, 4 * 16 * 0.9 + 16, accuracy: 0.001)
        XCTAssertEqual(c4Hit.anchorRect.height, 16 * 1.6 + 8, accuracy: 0.001)
    }

    func testSearchHonorsProvidedResolvedConnectors() throws {
        let fx = makeFixture()
        let resolved = ConnectionResolver.resolve(document: fx.document)

        // Override c1 with a synthetic horizontal polyline from (1000, 500) to (1200, 500).
        var fake = try XCTUnwrap(resolved[fx.c1])
        fake.startPoint = CGPoint(x: 1000, y: 500)
        fake.endPoint = CGPoint(x: 1200, y: 500)
        fake.points = [CGPoint(x: 1000, y: 500), CGPoint(x: 1200, y: 500)]

        let hits = DocumentSearch.search("数据流", in: fx.document, resolved: [fx.c1: fake])
        XCTAssertEqual(hits.map(\.objectID), [fx.c1])
        let hit = try XCTUnwrap(hits.first)
        XCTAssertTrue(hit.isConnectorLabel)
        XCTAssertEqual(hit.anchorRect.midX, 1100, accuracy: 0.001)
        XCTAssertEqual(hit.anchorRect.midY, 500, accuracy: 0.001)

        // Partial `resolved`: provided entries are used, missing ones are resolved from the document.
        let partial = DocumentSearch.search("数据", in: fx.document, resolved: [fx.c1: fake])
        XCTAssertEqual(partial.map(\.objectID), [fx.s4, fx.c1, fx.c4])
        let c1Hit = try XCTUnwrap(partial.first { $0.objectID == fx.c1 })
        XCTAssertEqual(c1Hit.anchorRect.midX, 1100, accuracy: 0.001)
        let c4Hit = try XCTUnwrap(partial.first { $0.objectID == fx.c4 })
        let c4Anchor = ConnectionResolver.labelAnchor(for: try XCTUnwrap(resolved[fx.c4]), position: .nearEnd)
        XCTAssertEqual(c4Hit.anchorRect.midX, c4Anchor.x, accuracy: 0.001)
        XCTAssertEqual(c4Hit.anchorRect.midY, c4Anchor.y, accuracy: 0.001)
    }

    func testSearchOnEmptyDocumentReturnsEmpty() {
        let document = OmniDocument.newDocument()
        XCTAssertTrue(DocumentSearch.search("hello", in: document).isEmpty)
        XCTAssertTrue(DocumentSearch.search("你好", in: document).isEmpty)
    }
}
