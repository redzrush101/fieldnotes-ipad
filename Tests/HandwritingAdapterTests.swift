import PencilKit
import UIKit
import XCTest
@testable import Fieldnotes

final class HandwritingAdapterTests: XCTestCase {
    private let sampleColor = UIColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)

    private func sampleStrokes() -> [HandwritingStroke] {
        [
            HandwritingStroke(
                points: [
                    HandwritingPoint(x: 10, y: 20),
                    HandwritingPoint(x: 30, y: 40),
                    HandwritingPoint(x: 55, y: 60)
                ],
                width: 3
            ),
            HandwritingStroke(
                points: [
                    HandwritingPoint(x: 100, y: 120),
                    HandwritingPoint(x: 140, y: 160)
                ],
                width: 5
            )
        ]
    }

    private func colorComponents(_ color: UIColor) -> (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat)? {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        return (red, green, blue, alpha)
    }

    func testPencilStrokesCarryWidthColorAndOffset() {
        let offset = CGPoint(x: 7, y: 11)
        let pencil = PencilKitAdapter.pencilStrokes(
            from: sampleStrokes(),
            inkColor: sampleColor,
            in: offset
        )

        XCTAssertEqual(pencil.count, 2)
        let first = pencil[0]
        let firstPoints = Array(first.path)
        XCTAssertEqual(firstPoints.count, 3)
        XCTAssertEqual(firstPoints[0].location.x, 17, accuracy: 0.001)
        XCTAssertEqual(firstPoints[0].location.y, 31, accuracy: 0.001)
        XCTAssertEqual(firstPoints[0].size.width, 3, accuracy: 0.001)
        XCTAssertEqual(firstPoints[1].size.width, 3, accuracy: 0.001)
        XCTAssertGreaterThan(firstPoints[1].timeOffset, firstPoints[0].timeOffset)

        let components = colorComponents(first.ink.color)
        XCTAssertNotNil(components)
        XCTAssertEqual(components?.red ?? 0, 0.2, accuracy: 0.01)
        XCTAssertEqual(components?.green ?? 0, 0.4, accuracy: 0.01)
        XCTAssertEqual(components?.blue ?? 0, 0.8, accuracy: 0.01)
        XCTAssertEqual(components?.alpha ?? 0, 1, accuracy: 0.01)
    }

    func testDrawingRoundTripPreservesGeometryWidthAndColor() {
        let original = PencilKitAdapter.pencilStrokes(
            from: sampleStrokes(),
            inkColor: sampleColor
        )
        let drawing = PKDrawing(strokes: original)
        let recovered = PencilKitAdapter.handwritingStrokes(from: drawing)

        XCTAssertEqual(recovered.count, 2)
        XCTAssertEqual(recovered[0].points.count, 3)
        XCTAssertEqual(recovered[0].width, 3, accuracy: 0.001)
        XCTAssertEqual(recovered[1].width, 5, accuracy: 0.001)

        for (actual, expected) in zip(recovered[0].points, sampleStrokes()[0].points) {
            XCTAssertEqual(actual.x, expected.x, accuracy: 0.001)
            XCTAssertEqual(actual.y, expected.y, accuracy: 0.001)
        }

        let restored = PencilKitAdapter.pencilStrokes(
            from: recovered,
            inkColor: sampleColor
        )
        XCTAssertEqual(restored.count, 2)
        XCTAssertEqual(Array(restored[0].path).count, 3)
        XCTAssertEqual(Array(restored[0].path)[0].size.width, 3, accuracy: 0.001)
        XCTAssertEqual(Array(restored[1].path)[0].size.width, 5, accuracy: 0.001)

        let components = colorComponents(restored[0].ink.color)
        XCTAssertEqual(components?.red ?? 0, 0.2, accuracy: 0.01)
        XCTAssertEqual(components?.blue ?? 0, 0.8, accuracy: 0.01)
    }

    func testEmptyInputProducesNoStrokes() {
        XCTAssertTrue(PencilKitAdapter.pencilStrokes(from: [], inkColor: .black).isEmpty)
        XCTAssertTrue(
            PencilKitAdapter.pencilStrokes(
                from: [HandwritingStroke(points: [], width: 2)],
                inkColor: .black
            ).isEmpty
        )
        XCTAssertTrue(PencilKitAdapter.handwritingStrokes(from: PKDrawing()).isEmpty)
    }
}
