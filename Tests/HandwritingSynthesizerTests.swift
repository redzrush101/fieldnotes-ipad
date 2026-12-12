import XCTest
@testable import Fieldnotes

final class HandwritingSynthesizerTests: XCTestCase {
    // MARK: - Fixtures

    private func circleContour(
        center: CGPoint,
        radius: CGFloat,
        segments: Int = 64
    ) -> [HandwritingPoint] {
        (0..<segments).map { index in
            let angle = CGFloat(index) / CGFloat(segments) * 2 * .pi
            return HandwritingPoint(
                x: center.x + radius * cos(angle),
                y: center.y + radius * sin(angle)
            )
        }
    }

    private func squareContour(_ rect: CGRect) -> [HandwritingPoint] {
        [
            HandwritingPoint(x: rect.minX, y: rect.minY),
            HandwritingPoint(x: rect.maxX, y: rect.minY),
            HandwritingPoint(x: rect.maxX, y: rect.maxY),
            HandwritingPoint(x: rect.minX, y: rect.maxY)
        ]
    }

    private func squareGlyph(size: CGFloat = 6, advance: CGFloat = 10) -> GlyphOutline {
        GlyphOutline(
            contours: [[
                HandwritingPoint(x: 0, y: -size),
                HandwritingPoint(x: size, y: -size),
                HandwritingPoint(x: size, y: 0),
                HandwritingPoint(x: 0, y: 0)
            ]],
            advance: advance
        )
    }

    private func ringGlyph(advance: CGFloat = 10) -> GlyphOutline {
        GlyphOutline(
            contours: [
                circleContour(center: CGPoint(x: 5, y: -5), radius: 5),
                circleContour(center: CGPoint(x: 5, y: -5), radius: 2.5)
            ],
            advance: advance
        )
    }

    private func spaceGlyph(advance: CGFloat = 6) -> GlyphOutline {
        GlyphOutline(contours: [], advance: advance)
    }

    private func distance(_ first: HandwritingPoint, _ second: HandwritingPoint) -> CGFloat {
        let dx = second.x - first.x
        let dy = second.y - first.y
        return (dx * dx + dy * dy).squareRoot()
    }

    // MARK: - Skeletonizer

    func testSkeletonizerTurnsRingIntoClosedCenterline() {
        let contours = [
            circleContour(center: CGPoint(x: 30, y: 30), radius: 18),
            circleContour(center: CGPoint(x: 30, y: 30), radius: 12)
        ]

        let paths = StrokeSkeletonizer().skeletonize(contours)
        XCTAssertFalse(paths.isEmpty)

        let loop = paths.first { path in
            guard let first = path.first, let last = path.last else { return false }
            return path.count > 6 && distance(first, last) < 0.5
        }
        guard let loop else {
            return XCTFail("Expected a closed centerline for the ring")
        }
        let center = HandwritingPoint(x: 30, y: 30)
        for point in loop {
            XCTAssertEqual(distance(point, center), 15, accuracy: 2.5)
        }
    }

    func testSkeletonizerReducesFilledSquareToCenterline() {
        // A filled square is a disk. Zhang-Suen preserves topology, so a disk
        // legitimately collapses to a point; the skeletonizer must still
        // return non-empty ink at the center rather than nothing.
        let square = squareContour(CGRect(x: 10, y: 10, width: 40, height: 40))
        let paths = StrokeSkeletonizer().skeletonize([square])
        XCTAssertFalse(paths.isEmpty)

        let points = paths.flatMap { $0 }
        XCTAssertFalse(points.isEmpty)
        let center = HandwritingPoint(x: 30, y: 30)
        for point in points {
            XCTAssertEqual(distance(point, center), 0, accuracy: 2)
        }
    }

    func testSkeletonizerFindsClosedCenterlineForSquareRing() {
        let outer = squareContour(CGRect(x: 5, y: 5, width: 40, height: 40))
        let inner = squareContour(CGRect(x: 15, y: 15, width: 20, height: 20))

        let paths = StrokeSkeletonizer().skeletonize([outer, inner])
        let loop = paths.first { path in
            guard let first = path.first, let last = path.last else { return false }
            return path.count > 3 && distance(first, last) < 0.5
        }
        guard let loop else {
            return XCTFail("Expected a closed centerline for the square ring")
        }
        let xs = loop.map(\.x)
        let ys = loop.map(\.y)
        XCTAssertEqual(xs.min() ?? 0, 10, accuracy: 2)
        XCTAssertEqual(xs.max() ?? 0, 40, accuracy: 2)
        XCTAssertEqual(ys.min() ?? 0, 10, accuracy: 2)
        XCTAssertEqual(ys.max() ?? 0, 40, accuracy: 2)
    }

    func testSkeletonizerReturnsNothingForEmptyInput() {
        XCTAssertTrue(StrokeSkeletonizer().skeletonize([]).isEmpty)
        XCTAssertTrue(StrokeSkeletonizer().skeletonize([[]]).isEmpty)
    }

    // MARK: - Geometry

    func testResampleKeepsMaximumSpacing() {
        let points = [
            HandwritingPoint(x: 0, y: 0),
            HandwritingPoint(x: 9, y: 0),
            HandwritingPoint(x: 9, y: 7)
        ]
        let resampled = HandwritingGeometry.resample(points, spacing: 2)
        XCTAssertGreaterThan(resampled.count, points.count)
        XCTAssertEqual(resampled.first, points.first)
        XCTAssertEqual(resampled.last, points.last)
        for (first, second) in zip(resampled, resampled.dropFirst()) {
            XCTAssertLessThanOrEqual(distance(first, second), 2.001)
        }
    }

    func testSmoothPreservesEndpointsAndStaysInBounds() {
        let points = [
            HandwritingPoint(x: 0, y: 0),
            HandwritingPoint(x: 10, y: 0),
            HandwritingPoint(x: 10, y: 10),
            HandwritingPoint(x: 20, y: 10)
        ]
        let smoothed = HandwritingGeometry.smooth(points, iterations: 2)
        XCTAssertEqual(smoothed.first, points.first)
        XCTAssertEqual(smoothed.last, points.last)
        XCTAssertGreaterThan(smoothed.count, points.count)
        for point in smoothed {
            XCTAssertGreaterThanOrEqual(point.x, -0.001)
            XCTAssertLessThanOrEqual(point.x, 20.001)
            XCTAssertGreaterThanOrEqual(point.y, -0.001)
            XCTAssertLessThanOrEqual(point.y, 10.001)
        }
    }

    // MARK: - Estimator

    func testEstimatorMeasuresPrintWriting() {
        let strokes = (0..<6).map { index in
            HandwritingStroke(
                points: [
                    HandwritingPoint(x: CGFloat(index) * 8, y: 0),
                    HandwritingPoint(x: CGFloat(index) * 8, y: 10)
                ],
                width: 2
            )
        }

        let profile = HandwritingStyleEstimator.estimate(from: strokes)
        XCTAssertEqual(profile.strokeWidth, 2, accuracy: 0.001)
        XCTAssertEqual(profile.scale, 10.0 / 12.0, accuracy: 0.05)
        XCTAssertGreaterThan(profile.spacing, 1.3)
        XCTAssertLessThan(profile.cursive, 0.2)
        XCTAssertEqual(profile.slant, 0, accuracy: 0.1)
    }

    func testEstimatorDetectsCursiveConnectionsAndSlant() {
        var strokes: [HandwritingStroke] = []
        var origin = HandwritingPoint(x: 0, y: 0)
        for _ in 0..<6 {
            let end = HandwritingPoint(x: origin.x + 4, y: origin.y - 10)
            strokes.append(HandwritingStroke(points: [origin, end], width: 2))
            origin = end
        }

        let profile = HandwritingStyleEstimator.estimate(from: strokes)
        XCTAssertGreaterThan(profile.cursive, 0.9)
        XCTAssertGreaterThan(profile.slant, 0.2)
        XCTAssertLessThanOrEqual(profile.slant, 0.5)
    }

    func testEstimatorFallsBackToDefaultForEmptyInput() {
        XCTAssertEqual(HandwritingStyleEstimator.estimate(from: []), .default)
        XCTAssertEqual(
            HandwritingStyleEstimator.estimate(from: [HandwritingStroke(points: [], width: 0)]),
            .default
        )
    }

    func testEstimatorClampsExtremeValues() {
        let wild = HandwritingStroke(
            points: [HandwritingPoint(x: -1000, y: -1000), HandwritingPoint(x: 1000, y: 1000)],
            width: 50
        )
        let profile = HandwritingStyleEstimator.estimate(from: [wild])
        XCTAssertGreaterThanOrEqual(profile.scale, 0.5)
        XCTAssertLessThanOrEqual(profile.scale, 2.5)
        XCTAssertGreaterThanOrEqual(profile.strokeWidth, 0.5)
        XCTAssertLessThanOrEqual(profile.strokeWidth, 12)
        XCTAssertGreaterThanOrEqual(profile.slant, -0.5)
        XCTAssertLessThanOrEqual(profile.slant, 0.5)
        XCTAssertGreaterThanOrEqual(profile.spacing, 0.7)
        XCTAssertLessThanOrEqual(profile.spacing, 2)
        XCTAssertGreaterThanOrEqual(profile.cursive, 0)
        XCTAssertLessThanOrEqual(profile.cursive, 1)
    }

    // MARK: - Synthesis

    func testSynthesisIsDeterministic() {
        let glyphs = [squareGlyph(), ringGlyph(), spaceGlyph(), squareGlyph()]
        let style = HandwritingStyleProfile()
        let engine = SkeletonHandwritingEngine()

        let first = engine.strokes(for: glyphs, in: 200, style: style)
        let second = engine.strokes(for: glyphs, in: 200, style: style)
        XCTAssertFalse(first.isEmpty)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first, SkeletonHandwritingEngine().strokes(for: glyphs, in: 200, style: style))
    }

    func testSynthesisWrapsAtWidth() {
        let glyphs = (0..<8).map { _ in squareGlyph(size: 6, advance: 20) }
        let strokes = SkeletonHandwritingEngine().strokes(for: glyphs, in: 50, style: .default)
        XCTAssertFalse(strokes.isEmpty)

        let points = strokes.flatMap(\.points)
        let ys = points.map(\.y)
        let xs = points.map(\.x)
        XCTAssertGreaterThan((ys.max() ?? 0) - (ys.min() ?? 0), 30)
        XCTAssertLessThanOrEqual(xs.max() ?? 0, 50)
        XCTAssertGreaterThanOrEqual(xs.min() ?? 0, 0)
    }

    func testSpaceBreaksCursiveJoining() {
        let engine = SkeletonHandwritingEngine()
        let style = HandwritingStyleProfile(cursive: 1)
        let joined = engine.strokes(
            for: [squareGlyph(advance: 8), squareGlyph(advance: 8)],
            in: 300,
            style: style
        )
        let spaced = engine.strokes(
            for: [squareGlyph(advance: 8), spaceGlyph(), squareGlyph(advance: 8)],
            in: 300,
            style: style
        )
        XCTAssertEqual(joined.count, spaced.count + 1)
    }

    func testCursiveConnectorIsWeightedByStyle() {
        let engine = SkeletonHandwritingEngine()
        let glyphs = [squareGlyph(advance: 8), squareGlyph(advance: 8)]
        let print = engine.strokes(for: glyphs, in: 300, style: HandwritingStyleProfile(cursive: 0))
        let cursive = engine.strokes(for: glyphs, in: 300, style: HandwritingStyleProfile(cursive: 1))
        XCTAssertEqual(cursive.count, print.count + 1)

        let printPoints = print.flatMap(\.points).count
        let cursivePoints = cursive.flatMap(\.points).count
        XCTAssertGreaterThan(cursivePoints, printPoints)
    }

    func testSynthesisReturnsNothingForEmptyGlyphs() {
        XCTAssertTrue(SkeletonHandwritingEngine().strokes(for: [], in: 100, style: .default).isEmpty)
    }
}
