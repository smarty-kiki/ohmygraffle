import XCTest
@testable import OhMyGraffleCore

final class RoutingTests: XCTestCase {

    // MARK: - Helpers

    /// True when the axis-aligned segment a–b passes through the open interior of `rect`.
    /// Touching the boundary is not crossing.
    private func segmentCrossesInterior(_ a: CGPoint, _ b: CGPoint, rect: CGRect, tolerance: CGFloat = 1e-4) -> Bool {
        let x0 = min(a.x, b.x), x1 = max(a.x, b.x)
        let y0 = min(a.y, b.y), y1 = max(a.y, b.y)
        if abs(a.y - b.y) < 1e-6 {
            guard a.y > rect.minY + tolerance && a.y < rect.maxY - tolerance else { return false }
            return min(x1, rect.maxX) - max(x0, rect.minX) > tolerance
        }
        if abs(a.x - b.x) < 1e-6 {
            guard a.x > rect.minX + tolerance && a.x < rect.maxX - tolerance else { return false }
            return min(y1, rect.maxY) - max(y0, rect.minY) > tolerance
        }
        // Not axis-aligned: treat conservatively as crossing.
        return rect.insetBy(dx: tolerance, dy: tolerance).intersects(CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0))
    }

    private func bendCount(_ points: [CGPoint]) -> Int {
        guard points.count > 2 else { return 0 }
        var count = 0
        for i in 1..<(points.count - 1) {
            let a = points[i - 1], b = points[i], c = points[i + 1]
            let d1x = b.x - a.x, d1y = b.y - a.y
            let d2x = c.x - b.x, d2y = c.y - b.y
            if abs(d1x * d2y - d1y * d2x) > 1e-6 { count += 1 }
        }
        return count
    }

    /// Asserts the segment a→b is axis-aligned, heads along `vector` and is long enough.
    private func assertSegment(
        _ a: CGPoint, _ b: CGPoint, headsAlong vector: CGVector, minimumLength: CGFloat,
        _ message: String = "", file: StaticString = #filePath, line: UInt = #line
    ) {
        let dx = b.x - a.x, dy = b.y - a.y
        if vector.dx == 0 {
            XCTAssertEqual(b.x, a.x, accuracy: 0.5, "\(message) expected vertical segment \(a)→\(b)", file: file, line: line)
            XCTAssertGreaterThan(dy * vector.dy, 0, "\(message) wrong vertical direction \(a)→\(b)", file: file, line: line)
        } else {
            XCTAssertEqual(b.y, a.y, accuracy: 0.5, "\(message) expected horizontal segment \(a)→\(b)", file: file, line: line)
            XCTAssertGreaterThan(dx * vector.dx, 0, "\(message) wrong horizontal direction \(a)→\(b)", file: file, line: line)
        }
        XCTAssertGreaterThanOrEqual(hypot(dx, dy), minimumLength - 0.5,
                                    "\(message) segment too short \(a)→\(b)", file: file, line: line)
    }

    private func assertValidRoute(
        _ points: [CGPoint], request: RoutingRequest, checkObstacles: Bool = true,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertGreaterThanOrEqual(points.count, 2, "route too short: \(points)", file: file, line: line)
        guard points.count >= 2 else { return }
        XCTAssertEqual(points.first!, request.start, "route must start exactly at request.start", file: file, line: line)
        XCTAssertEqual(points.last!, request.end, "route must end exactly at request.end", file: file, line: line)
        XCTAssertTrue(OrthogonalRouter.isOrthogonal(points), "route is not orthogonal: \(points)", file: file, line: line)

        // First segment leaves along the start side's outward normal for at least the stub length.
        assertSegment(points[0], points[1], headsAlong: request.startSide.outwardVector,
                      minimumLength: request.stubLength, "start stub", file: file, line: line)

        // Last segment enters along the negative of the end side's outward normal.
        let outward = request.endSide.outwardVector
        let inward = CGVector(dx: -outward.dx, dy: -outward.dy)
        let n = points.count
        assertSegment(points[n - 2], points[n - 1], headsAlong: inward,
                      minimumLength: request.stubLength, "end stub", file: file, line: line)

        if checkObstacles {
            let pad = max(0, request.padding)
            for obstacle in request.obstacles {
                let expanded = obstacle.rect.standardized.expanded(by: pad)
                for i in 1..<points.count {
                    XCTAssertFalse(
                        segmentCrossesInterior(points[i - 1], points[i], rect: expanded),
                        "segment \(points[i - 1])→\(points[i]) crosses obstacle interior \(expanded)",
                        file: file, line: line
                    )
                }
            }
        }
    }

    private func assertValidSelfLoop(
        _ points: [CGPoint], rect: CGRect, start: CGPoint, end: CGPoint,
        startSide: PortSide, endSide: PortSide, stubLength: CGFloat = 16,
        checkEndDirection: Bool = true,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertGreaterThanOrEqual(points.count, 3, "self loop too short: \(points)", file: file, line: line)
        guard points.count >= 3 else { return }
        XCTAssertEqual(points.first!, start, file: file, line: line)
        XCTAssertEqual(points.last!, end, file: file, line: line)
        XCTAssertTrue(OrthogonalRouter.isOrthogonal(points), "self loop not orthogonal: \(points)", file: file, line: line)
        for i in 1..<points.count {
            XCTAssertFalse(
                segmentCrossesInterior(points[i - 1], points[i], rect: rect, tolerance: 0),
                "self-loop segment \(points[i - 1])→\(points[i]) crosses shape interior \(rect)",
                file: file, line: line
            )
        }
        XCTAssertTrue(points.contains { !rect.contains($0) }, "self loop must leave the shape: \(points)", file: file, line: line)

        assertSegment(points[0], points[1], headsAlong: startSide.outwardVector,
                      minimumLength: stubLength, "self-loop start stub", file: file, line: line)
        if checkEndDirection {
            let outward = endSide.outwardVector
            assertSegment(points[points.count - 2], points[points.count - 1],
                          headsAlong: CGVector(dx: -outward.dx, dy: -outward.dy),
                          minimumLength: stubLength, "self-loop end stub", file: file, line: line)
        }
    }

    private func anchor(on rect: CGRect, side: PortSide, offset: CGFloat = 0) -> CGPoint {
        switch side {
        case .top: return CGPoint(x: rect.midX + offset, y: rect.minY)
        case .bottom: return CGPoint(x: rect.midX + offset, y: rect.maxY)
        case .left: return CGPoint(x: rect.minX, y: rect.midY + offset)
        case .right: return CGPoint(x: rect.maxX, y: rect.midY + offset)
        }
    }

    // MARK: - Basic routes

    func testStraightVerticalRoute() {
        let request = RoutingRequest(
            start: CGPoint(x: 100, y: 80), startSide: .bottom,
            end: CGPoint(x: 100, y: 240), endSide: .top
        )
        let points = OrthogonalRouter.route(request)
        assertValidRoute(points, request: request)
        XCTAssertEqual(points.count, 2, "straight vertical route should not bend: \(points)")
        XCTAssertEqual(points[0], CGPoint(x: 100, y: 80))
        XCTAssertEqual(points[1], CGPoint(x: 100, y: 240))
    }

    func testStraightHorizontalRoute() {
        let request = RoutingRequest(
            start: CGPoint(x: 0, y: 50), startSide: .right,
            end: CGPoint(x: 200, y: 50), endSide: .left
        )
        let points = OrthogonalRouter.route(request)
        assertValidRoute(points, request: request)
        XCTAssertEqual(points.count, 2, "straight horizontal route should not bend: \(points)")
    }

    func testZRouteBottomToTop() {
        let request = RoutingRequest(
            start: CGPoint(x: 100, y: 100), startSide: .bottom,
            end: CGPoint(x: 300, y: 260), endSide: .top
        )
        let points = OrthogonalRouter.route(request)
        assertValidRoute(points, request: request)
        XCTAssertEqual(bendCount(points), 2, "expected a Z route with 2 bends, got \(points)")
        XCTAssertEqual(points.count, 4)
    }

    func testBottomToRightLRoute() {
        let request = RoutingRequest(
            start: CGPoint(x: 100, y: 100), startSide: .bottom,
            end: CGPoint(x: 200, y: 150), endSide: .right
        )
        let points = OrthogonalRouter.route(request)
        assertValidRoute(points, request: request)
        XCTAssertEqual(bendCount(points), 3, "expected 3 bends, got \(points)")
        XCTAssertEqual(points, [
            CGPoint(x: 100, y: 100),
            CGPoint(x: 100, y: 116),
            CGPoint(x: 216, y: 116),
            CGPoint(x: 216, y: 150),
            CGPoint(x: 200, y: 150)
        ])
    }

    func testSameSideAnchorsOnRight() {
        let request = RoutingRequest(
            start: CGPoint(x: 0, y: 50), startSide: .right,
            end: CGPoint(x: 0, y: 150), endSide: .right
        )
        let points = OrthogonalRouter.route(request)
        assertValidRoute(points, request: request)
        // Leave right by one stub, turn down along the stub line, enter from the right.
        XCTAssertEqual(points, [
            CGPoint(x: 0, y: 50),
            CGPoint(x: 16, y: 50),
            CGPoint(x: 16, y: 150),
            CGPoint(x: 0, y: 150)
        ])
        XCTAssertEqual(bendCount(points), 2)
        XCTAssertEqual(PolylineMath.length(points), 132, accuracy: 1e-6)
    }

    func testAllSideCombinationsProduceValidRoutes() {
        let startRect = CGRect(x: 100, y: 100, width: 100, height: 60)
        let endRect = CGRect(x: 400, y: 240, width: 100, height: 60)
        var count = 0
        for startSide in PortSide.allCases {
            for endSide in PortSide.allCases {
                let request = RoutingRequest(
                    start: startRect.edgeMidpoint(startSide), startSide: startSide,
                    end: endRect.edgeMidpoint(endSide), endSide: endSide
                )
                let points = OrthogonalRouter.route(request)
                assertValidRoute(points, request: request)
                XCTAssertLessThanOrEqual(points.count, 8, "unexpectedly complex route for \(startSide)→\(endSide): \(points)")
                XCTAssertLessThanOrEqual(bendCount(points), 6, "too many bends for \(startSide)→\(endSide): \(points)")
                count += 1
            }
        }
        XCTAssertEqual(count, 16)
    }

    func testRouteWithIdenticalStartAndEnd() {
        let p = CGPoint(x: 50, y: 60)
        let request = RoutingRequest(start: p, startSide: .top, end: p, endSide: .top)
        XCTAssertEqual(OrthogonalRouter.route(request), [p])
    }

    func testRouteIsDeterministic() {
        let obstacles = [
            RoutingObstacle(rect: CGRect(x: 180, y: 120, width: 120, height: 140)),
            RoutingObstacle(rect: CGRect(x: 360, y: 80, width: 90, height: 220))
        ]
        let request = RoutingRequest(
            start: CGPoint(x: 80, y: 200), startSide: .right,
            end: CGPoint(x: 560, y: 300), endSide: .left,
            obstacles: obstacles
        )
        let a = OrthogonalRouter.route(request)
        let b = OrthogonalRouter.route(request)
        XCTAssertEqual(a, b)
        assertValidRoute(a, request: request)
    }

    // MARK: - Obstacles

    func testObstacleInTheWay() {
        let obstacle = RoutingObstacle(rect: CGRect(x: 150, y: 200, width: 160, height: 120))
        let request = RoutingRequest(
            start: CGPoint(x: 100, y: 100), startSide: .bottom,
            end: CGPoint(x: 400, y: 400), endSide: .top,
            obstacles: [obstacle], padding: 12, stubLength: 16
        )
        let points = OrthogonalRouter.route(request)
        assertValidRoute(points, request: request)
        // Expanded obstacle spans y 188...332; the route must go around it.
        XCTAssertEqual(bendCount(points), 2, "expected an L-shaped detour with 2 bends, got \(points)")
        XCTAssertEqual(PolylineMath.length(points), 600, accuracy: 1e-6)
        XCTAssertTrue(points.contains { $0.y >= 332 - 1e-6 }, "route should pass below the expanded obstacle: \(points)")
    }

    func testObstacleForcesMinimalBendsAndLength() {
        let obstacle = RoutingObstacle(rect: CGRect(x: 200, y: 100, width: 100, height: 100))
        let request = RoutingRequest(
            start: CGPoint(x: 100, y: 150), startSide: .right,
            end: CGPoint(x: 400, y: 150), endSide: .left,
            obstacles: [obstacle], padding: 12, stubLength: 16
        )
        let points = OrthogonalRouter.route(request)
        assertValidRoute(points, request: request)
        // Expanded obstacle: x 188...312, y 88...212. Passing above or below costs 4 bends.
        XCTAssertEqual(bendCount(points), 4, "expected 4 bends around the obstacle, got \(points)")
        XCTAssertEqual(PolylineMath.length(points), 424, accuracy: 1e-6)
    }

    func testZeroPaddingStillAvoidsObstacleInterior() {
        let obstacle = RoutingObstacle(rect: CGRect(x: 200, y: 100, width: 100, height: 100))
        let request = RoutingRequest(
            start: CGPoint(x: 100, y: 150), startSide: .right,
            end: CGPoint(x: 400, y: 150), endSide: .left,
            obstacles: [obstacle], padding: 0, stubLength: 16
        )
        let points = OrthogonalRouter.route(request)
        assertValidRoute(points, request: request)
        XCTAssertEqual(bendCount(points), 4)
        XCTAssertEqual(PolylineMath.length(points), 400, accuracy: 1e-6)
    }

    func testMultipleObstacles() {
        let obstacles = [
            RoutingObstacle(rect: CGRect(x: 180, y: 120, width: 120, height: 140)),
            RoutingObstacle(rect: CGRect(x: 180, y: 330, width: 120, height: 140)),
            RoutingObstacle(rect: CGRect(x: 360, y: 150, width: 80, height: 280))
        ]
        let request = RoutingRequest(
            start: CGPoint(x: 80, y: 200), startSide: .right,
            end: CGPoint(x: 560, y: 300), endSide: .left,
            obstacles: obstacles, padding: 12, stubLength: 16
        )
        let points = OrthogonalRouter.route(request)
        assertValidRoute(points, request: request)
        XCTAssertGreaterThanOrEqual(bendCount(points), 4)
    }

    func testStackedObstaclesWithNarrowGap() {
        // Two obstacles stacked vertically; the only opening is a 16pt channel between
        // their expanded frames (y 312...328).
        let obstacles = [
            RoutingObstacle(rect: CGRect(x: 180, y: 150, width: 120, height: 150)),
            RoutingObstacle(rect: CGRect(x: 180, y: 340, width: 120, height: 140))
        ]
        let request = RoutingRequest(
            start: CGPoint(x: 100, y: 300), startSide: .right,
            end: CGPoint(x: 420, y: 300), endSide: .left,
            obstacles: obstacles, padding: 12, stubLength: 16
        )
        let points = OrthogonalRouter.route(request)
        assertValidRoute(points, request: request)
        XCTAssertGreaterThan(bendCount(points), 0)
    }

    func testRoutesAroundFiftyObstacles() {
        var obstacles: [RoutingObstacle] = []
        for i in 0..<50 {
            let x = 80.0 + Double(i % 10) * 90.0 + Double(i / 10) * 13.0
            let y = 60.0 + Double(i / 10) * 80.0 + Double(i % 10) * 7.0
            obstacles.append(RoutingObstacle(rect: CGRect(x: x, y: y, width: 40, height: 30)))
        }
        let request = RoutingRequest(
            start: CGPoint(x: 20, y: 300), startSide: .right,
            end: CGPoint(x: 1120, y: 300), endSide: .left,
            obstacles: obstacles, padding: 6, stubLength: 12
        )
        let points = OrthogonalRouter.route(request)
        assertValidRoute(points, request: request)
        XCTAssertGreaterThan(points.count, 2)
    }

    func testZeroSizeObstacleWithPaddingStillBlocks() {
        // A zero-width obstacle still reserves `padding` around itself once expanded.
        let obstacle = RoutingObstacle(rect: CGRect(x: 250, y: 50, width: 0, height: 200))
        let request = RoutingRequest(
            start: CGPoint(x: 100, y: 150), startSide: .right,
            end: CGPoint(x: 400, y: 150), endSide: .left,
            obstacles: [obstacle], padding: 12, stubLength: 16
        )
        let points = OrthogonalRouter.route(request)
        assertValidRoute(points, request: request)
        let expanded = obstacle.rect.expanded(by: 12) // x 238...262, y 38...262
        for i in 1..<points.count {
            XCTAssertFalse(segmentCrossesInterior(points[i - 1], points[i], rect: expanded))
        }
        XCTAssertEqual(bendCount(points), 4)
    }

    func testConnectionResolverIntegration() {
        let a = ShapeObject(kind: .rectangle, frame: CGRect(x: 100, y: 100, width: 80, height: 40))
        let b = ShapeObject(kind: .rectangle, frame: CGRect(x: 400, y: 300, width: 80, height: 40))
        let wall = ShapeObject(kind: .rectangle, frame: CGRect(x: 200, y: 180, width: 140, height: 100))
        let connector = ConnectorObject(
            source: ConnectorEndpoint(objectID: a.id, side: .bottom),
            target: ConnectorEndpoint(objectID: b.id, side: .top),
            routing: .orthogonalAuto
        )
        let loop = ConnectorObject(
            source: ConnectorEndpoint(objectID: a.id, side: .top),
            target: ConnectorEndpoint(objectID: a.id, side: .right),
            routing: .orthogonalAuto
        )
        let document = OmniDocument(canvas: Canvas(layers: [
            LayerNode.layer(name: "Layer", objects: [
                .shape(a), .shape(b), .shape(wall), .connector(connector), .connector(loop)
            ])
        ]))

        let resolved = ConnectionResolver.resolve(document: document)
        XCTAssertEqual(resolved.count, 2)

        // Auto connector avoids the wall shape (other shapes are obstacles).
        guard let auto = resolved[connector.id] else { return XCTFail("missing connector") }
        let autoRequest = RoutingRequest(
            start: auto.startPoint, startSide: .bottom,
            end: auto.endPoint, endSide: .top,
            obstacles: [RoutingObstacle(id: wall.id, rect: wall.frame)]
        )
        assertValidRoute(auto.points, request: autoRequest)
        XCTAssertEqual(auto.points.first, auto.startPoint)
        XCTAssertEqual(auto.points.last, auto.endPoint)

        // Self-loop connector goes around the outside of its own shape.
        guard let selfLoop = resolved[loop.id] else { return XCTFail("missing self loop") }
        assertValidSelfLoop(
            selfLoop.points, rect: a.frame,
            start: selfLoop.startPoint, end: selfLoop.endPoint,
            startSide: .top, endSide: .right
        )
    }

    // MARK: - Randomized invariants

    private struct SeededRandom {
        var state: UInt64

        mutating func advance() {
            state = state &* 6364136223846793005 &+ 1442695040888963407
        }

        mutating func unit() -> CGFloat {
            advance()
            return CGFloat((state >> 33) % 1_000_000) / 1_000_000
        }

        mutating func range(_ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
            lo + (hi - lo) * unit()
        }

        mutating func int(_ upperBound: Int) -> Int {
            advance()
            return Int((state >> 33) % UInt64(upperBound))
        }
    }

    func testRandomizedScenariosKeepInvariants() {
        var rng = SeededRandom(state: 0x1234_5678_9ABC_DEF0)
        let sourceRect = CGRect(x: 40, y: 120, width: 80, height: 100)
        let targetRect = CGRect(x: 500, y: 100, width: 80, height: 160)
        let sides = PortSide.allCases
        let paddings: [CGFloat] = [0, 8, 12, 16]
        let stubs: [CGFloat] = [8, 16, 24]

        for _ in 0..<150 {
            let startSide = sides[rng.int(sides.count)]
            let endSide = sides[rng.int(sides.count)]
            var obstacles: [RoutingObstacle] = []
            let obstacleCount = rng.int(7)
            for _ in 0..<obstacleCount {
                let w = rng.range(20, 90)
                let h = rng.range(20, 90)
                let x = rng.range(190, 430 - w)
                let y = rng.range(40, 360 - h)
                obstacles.append(RoutingObstacle(rect: CGRect(x: x, y: y, width: w, height: h)))
            }
            let request = RoutingRequest(
                start: sourceRect.edgeMidpoint(startSide), startSide: startSide,
                end: targetRect.edgeMidpoint(endSide), endSide: endSide,
                obstacles: obstacles,
                padding: paddings[rng.int(paddings.count)],
                stubLength: stubs[rng.int(stubs.count)]
            )
            let points = OrthogonalRouter.route(request)
            assertValidRoute(points, request: request)
        }
    }

    // MARK: - Fallback

    func testFallbackWhenEveryRouteIsBlocked() {
        // A huge obstacle buries both stubs: no obstacle-avoiding route exists.
        let giant = RoutingObstacle(rect: CGRect(x: -50, y: -50, width: 600, height: 600))
        let request = RoutingRequest(
            start: CGPoint(x: 100, y: 100), startSide: .bottom,
            end: CGPoint(x: 300, y: 200), endSide: .top,
            obstacles: [giant], padding: 12, stubLength: 16
        )
        let points = OrthogonalRouter.route(request)
        assertValidRoute(points, request: request, checkObstacles: false)
        XCTAssertEqual(bendCount(points), 2, "simple Z fallback expected, got \(points)")
        XCTAssertEqual(points.count, 4)
    }

    // MARK: - Self loops (E9)

    func testSelfLoopSameSide() {
        let rect = CGRect(x: 100, y: 100, width: 120, height: 60)
        let start = CGPoint(x: 140, y: 100)
        let end = CGPoint(x: 200, y: 100)
        let points = OrthogonalRouter.routeSelfLoop(
            rect: rect, start: start, startSide: .top, end: end, endSide: .top
        )
        assertValidSelfLoop(points, rect: rect, start: start, end: end, startSide: .top, endSide: .top)
        XCTAssertEqual(points, [start, CGPoint(x: 140, y: 82), CGPoint(x: 200, y: 82), end])
    }

    func testSelfLoopSameSideBottom() {
        let rect = CGRect(x: 100, y: 100, width: 120, height: 60)
        let start = CGPoint(x: 140, y: 160)
        let end = CGPoint(x: 200, y: 160)
        let points = OrthogonalRouter.routeSelfLoop(
            rect: rect, start: start, startSide: .bottom, end: end, endSide: .bottom
        )
        assertValidSelfLoop(points, rect: rect, start: start, end: end, startSide: .bottom, endSide: .bottom)
        XCTAssertEqual(points, [start, CGPoint(x: 140, y: 178), CGPoint(x: 200, y: 178), end])
    }

    func testSelfLoopAdjacentSides() {
        let rect = CGRect(x: 100, y: 100, width: 120, height: 60)
        let start = CGPoint(x: 160, y: 100)
        let end = CGPoint(x: 220, y: 130)
        let points = OrthogonalRouter.routeSelfLoop(
            rect: rect, start: start, startSide: .top, end: end, endSide: .right
        )
        assertValidSelfLoop(points, rect: rect, start: start, end: end, startSide: .top, endSide: .right)
        XCTAssertEqual(points, [
            start,
            CGPoint(x: 160, y: 82),
            CGPoint(x: 238, y: 82),
            CGPoint(x: 238, y: 130),
            end
        ])
    }

    func testSelfLoopOppositeSides() {
        let rect = CGRect(x: 100, y: 100, width: 120, height: 60)
        let start = CGPoint(x: 140, y: 100)
        let end = CGPoint(x: 200, y: 160)
        let points = OrthogonalRouter.routeSelfLoop(
            rect: rect, start: start, startSide: .top, end: end, endSide: .bottom
        )
        assertValidSelfLoop(points, rect: rect, start: start, end: end, startSide: .top, endSide: .bottom)
        XCTAssertEqual(points, [
            start,
            CGPoint(x: 140, y: 82),
            CGPoint(x: 238, y: 82),
            CGPoint(x: 238, y: 178),
            CGPoint(x: 200, y: 178),
            end
        ])
    }

    func testSelfLoopOppositeSidesPicksNearerSide() {
        let rect = CGRect(x: 100, y: 100, width: 120, height: 60)
        let start = CGPoint(x: 120, y: 100)
        let end = CGPoint(x: 120, y: 160)
        let points = OrthogonalRouter.routeSelfLoop(
            rect: rect, start: start, startSide: .top, end: end, endSide: .bottom
        )
        assertValidSelfLoop(points, rect: rect, start: start, end: end, startSide: .top, endSide: .bottom)
        XCTAssertEqual(points, [
            start,
            CGPoint(x: 120, y: 82),
            CGPoint(x: 82, y: 82),
            CGPoint(x: 82, y: 178),
            CGPoint(x: 120, y: 178),
            end
        ])
    }

    func testSelfLoopCornerAnchorWithDifferentSides() {
        let rect = CGRect(x: 100, y: 100, width: 120, height: 60)
        let corner = CGPoint(x: 100, y: 100)
        let points = OrthogonalRouter.routeSelfLoop(
            rect: rect, start: corner, startSide: .top, end: corner, endSide: .left
        )
        assertValidSelfLoop(points, rect: rect, start: corner, end: corner, startSide: .top, endSide: .left)
        XCTAssertEqual(points, [
            corner,
            CGPoint(x: 100, y: 82),
            CGPoint(x: 82, y: 82),
            CGPoint(x: 82, y: 100),
            corner
        ])
    }

    func testSelfLoopIdenticalAnchorsOnSameSide() {
        let rect = CGRect(x: 100, y: 100, width: 120, height: 60)
        let anchor = CGPoint(x: 160, y: 160)
        let points = OrthogonalRouter.routeSelfLoop(
            rect: rect, start: anchor, startSide: .bottom, end: anchor, endSide: .bottom
        )
        // Degenerate: the loop cannot enter along the normal without retracing the exit.
        assertValidSelfLoop(points, rect: rect, start: anchor, end: anchor,
                            startSide: .bottom, endSide: .bottom, checkEndDirection: false)
        XCTAssertEqual(points.first!, anchor)
        XCTAssertEqual(points.last!, anchor)
        XCTAssertGreaterThan(points.count, 3)
    }

    func testSelfLoopAllSideCombinations() {
        let rect = CGRect(x: 100, y: 100, width: 120, height: 60)
        for startSide in PortSide.allCases {
            for endSide in PortSide.allCases {
                let start = anchor(on: rect, side: startSide, offset: -20)
                let end = anchor(on: rect, side: endSide, offset: 20)
                let points = OrthogonalRouter.routeSelfLoop(
                    rect: rect, start: start, startSide: startSide, end: end, endSide: endSide
                )
                assertValidSelfLoop(points, rect: rect, start: start, end: end,
                                    startSide: startSide, endSide: endSide)
            }
        }
    }

    // MARK: - Simplify / isOrthogonal

    func testSimplifyDropsCollinearAndNearDuplicatePoints() {
        let collinear: [CGPoint] = [CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 0), CGPoint(x: 100, y: 0)]
        XCTAssertEqual(OrthogonalRouter.simplify(collinear), [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)])

        let lShape: [CGPoint] = [
            CGPoint(x: 0, y: 0), CGPoint(x: 40, y: 0), CGPoint(x: 100, y: 0),
            CGPoint(x: 100, y: 50), CGPoint(x: 100, y: 100)
        ]
        XCTAssertEqual(OrthogonalRouter.simplify(lShape), [
            CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100)
        ])

        let withDuplicates: [CGPoint] = [
            CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 0.2), CGPoint(x: 50, y: 0),
            CGPoint(x: 50, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100)
        ]
        XCTAssertEqual(OrthogonalRouter.simplify(withDuplicates), [
            CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100)
        ])

        // Endpoints are always preserved exactly, even for a sub-tolerance tail.
        let tinyTail: [CGPoint] = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 0.2)]
        let simplifiedTail = OrthogonalRouter.simplify(tinyTail)
        XCTAssertEqual(simplifiedTail.first, CGPoint(x: 0, y: 0))
        XCTAssertEqual(simplifiedTail.last, CGPoint(x: 100, y: 0.2))
        XCTAssertTrue(OrthogonalRouter.isOrthogonal(simplifiedTail))

        // Degenerate inputs.
        XCTAssertEqual(OrthogonalRouter.simplify([]).count, 0)
        XCTAssertEqual(OrthogonalRouter.simplify([CGPoint(x: 7, y: 8)]), [CGPoint(x: 7, y: 8)])
        XCTAssertEqual(OrthogonalRouter.simplify([CGPoint(x: 7, y: 8), CGPoint(x: 7, y: 8)]), [CGPoint(x: 7, y: 8)])

        // Closed loop keeps its closing point.
        let loop: [CGPoint] = [
            CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 10), CGPoint(x: 0, y: 10), CGPoint(x: 0, y: 0)
        ]
        XCTAssertEqual(OrthogonalRouter.simplify(loop), loop)
    }

    func testIsOrthogonal() {
        XCTAssertTrue(OrthogonalRouter.isOrthogonal([]))
        XCTAssertTrue(OrthogonalRouter.isOrthogonal([CGPoint(x: 1, y: 2)]))
        XCTAssertTrue(OrthogonalRouter.isOrthogonal([
            CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 50)
        ]))
        XCTAssertFalse(OrthogonalRouter.isOrthogonal([CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 100)]))
        XCTAssertTrue(OrthogonalRouter.isOrthogonal([CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0.4)]))
        XCTAssertFalse(OrthogonalRouter.isOrthogonal([CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 1)]))
        XCTAssertTrue(OrthogonalRouter.isOrthogonal([CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 1)], tolerance: 1.5))
    }

    // MARK: - insertWaypoint (E5 add bend)

    func testInsertWaypointOnOrthogonalSegment() {
        let horizontal = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)]
        let h = OrthogonalRouter.insertWaypoint(near: CGPoint(x: 40, y: 12), in: horizontal)
        XCTAssertEqual(h, [CGPoint(x: 0, y: 0), CGPoint(x: 40, y: 0), CGPoint(x: 100, y: 0)])
        XCTAssertTrue(OrthogonalRouter.isOrthogonal(h))

        let vertical = [CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 100)]
        let v = OrthogonalRouter.insertWaypoint(near: CGPoint(x: 30, y: 70), in: vertical)
        XCTAssertEqual(v, [CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 70), CGPoint(x: 10, y: 100)])
        XCTAssertTrue(OrthogonalRouter.isOrthogonal(v))

        // Nearest segment of a multi-segment polyline is chosen.
        let polyline = [CGPoint(x: 0, y: 0), CGPoint(x: 200, y: 0), CGPoint(x: 200, y: 200)]
        let multi = OrthogonalRouter.insertWaypoint(near: CGPoint(x: 190, y: 120), in: polyline)
        XCTAssertEqual(multi, [
            CGPoint(x: 0, y: 0), CGPoint(x: 200, y: 0), CGPoint(x: 200, y: 120), CGPoint(x: 200, y: 200)
        ])
        XCTAssertTrue(OrthogonalRouter.isOrthogonal(multi))
    }

    func testInsertWaypointReturnsInputWhenNotApplicable() {
        let horizontal = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)]
        // Projection clamps onto an endpoint: unchanged.
        XCTAssertEqual(OrthogonalRouter.insertWaypoint(near: CGPoint(x: -10, y: 5), in: horizontal), horizontal)
        XCTAssertEqual(OrthogonalRouter.insertWaypoint(near: CGPoint(x: 1, y: 0), in: horizontal), horizontal)
        // Non-orthogonal (diagonal) segment: unchanged.
        let diagonal = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 100)]
        XCTAssertEqual(OrthogonalRouter.insertWaypoint(near: CGPoint(x: 50, y: 50), in: diagonal), diagonal)
        // Too few points: unchanged.
        let single = [CGPoint(x: 0, y: 0)]
        XCTAssertEqual(OrthogonalRouter.insertWaypoint(near: CGPoint(x: 0, y: 0), in: single), single)
        XCTAssertEqual(OrthogonalRouter.insertWaypoint(near: CGPoint(x: 0, y: 0), in: []), [])
    }

    // MARK: - removePoint (E5 delete bend)

    func testRemovePointKeepsPolylineOrthogonal() {
        // Removing the only elbow of an L reconnects its neighbours through the other corner.
        let elbow = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100)]
        let r1 = OrthogonalRouter.removePoint(at: 1, in: elbow)
        XCTAssertEqual(r1, [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 100), CGPoint(x: 100, y: 100)])
        XCTAssertTrue(OrthogonalRouter.isOrthogonal(r1))
        XCTAssertEqual(r1.first, elbow.first)
        XCTAssertEqual(r1.last, elbow.last)

        // Middle bend of a zig-zag: the path is simplified after the elbow insertion.
        let zig: [CGPoint] = [
            CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 0), CGPoint(x: 50, y: 50),
            CGPoint(x: 100, y: 50), CGPoint(x: 100, y: 100)
        ]
        let r2 = OrthogonalRouter.removePoint(at: 2, in: zig)
        XCTAssertEqual(r2, [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100)])
        XCTAssertTrue(OrthogonalRouter.isOrthogonal(r2))
        XCTAssertEqual(r2.first, zig.first)
        XCTAssertEqual(r2.last, zig.last)

        // Removing a collinear split point merges the two segments.
        let collinear = [
            CGPoint(x: 0, y: 0), CGPoint(x: 40, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 60)
        ]
        let r3 = OrthogonalRouter.removePoint(at: 1, in: collinear)
        XCTAssertEqual(r3, [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 60)])

        // Endpoints and out-of-range indices are never removed.
        XCTAssertEqual(OrthogonalRouter.removePoint(at: 0, in: elbow), elbow)
        XCTAssertEqual(OrthogonalRouter.removePoint(at: 2, in: elbow), elbow)
        XCTAssertEqual(OrthogonalRouter.removePoint(at: 5, in: elbow), elbow)
        XCTAssertEqual(OrthogonalRouter.removePoint(at: -1, in: elbow), elbow)

        // Non-orthogonal input: neighbours are reconnected through an elbow.
        let skewed = [CGPoint(x: 0, y: 0), CGPoint(x: 30, y: 40), CGPoint(x: 100, y: 100)]
        let r4 = OrthogonalRouter.removePoint(at: 1, in: skewed)
        XCTAssertTrue(OrthogonalRouter.isOrthogonal(r4))
        XCTAssertEqual(r4.first, skewed.first)
        XCTAssertEqual(r4.last, skewed.last)
        XCTAssertEqual(r4.count, 3)
    }

    func testRemovePointFromRoutedPolylineStaysOrthogonal() {
        let request = RoutingRequest(
            start: CGPoint(x: 100, y: 100), startSide: .bottom,
            end: CGPoint(x: 400, y: 400), endSide: .top,
            obstacles: [RoutingObstacle(rect: CGRect(x: 150, y: 200, width: 160, height: 120))]
        )
        let routed = OrthogonalRouter.route(request)
        XCTAssertGreaterThan(routed.count, 2)
        for index in 1..<(routed.count - 1) {
            let reduced = OrthogonalRouter.removePoint(at: index, in: routed)
            XCTAssertTrue(OrthogonalRouter.isOrthogonal(reduced), "removePoint(\(index)) broke orthogonality: \(reduced)")
            XCTAssertEqual(reduced.first, routed.first)
            XCTAssertEqual(reduced.last, routed.last)
        }
    }
}
