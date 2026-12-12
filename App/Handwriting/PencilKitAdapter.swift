import PencilKit
import UIKit

/// Converts between the app's neutral handwriting model and PencilKit.
///
/// `HandwritingStroke` deliberately carries no ink type or color: synthesis
/// only decides the shape and pen width. The caller supplies the color when
/// the strokes become PencilKit ink, which lets the canvas match the pen the
/// person is currently using.
enum PencilKitAdapter {
    /// Time between consecutive control points. PencilKit expects strictly
    /// increasing timestamps along a stroke path.
    private static let pointInterval: TimeInterval = 0.01

    /// Turns neutral strokes into PencilKit strokes, translated by `offset`.
    ///
    /// Empty strokes (no points) are skipped rather than producing an invalid
    /// path, so an empty input array always yields an empty result.
    static func pencilStrokes(
        from strokes: [HandwritingStroke],
        inkColor: UIColor,
        in offset: CGPoint = .zero
    ) -> [PKStroke] {
        guard !strokes.isEmpty else { return [] }

        let ink = PKInk(.pen, color: inkColor)
        let creationDate = Date()

        return strokes.compactMap { stroke -> PKStroke? in
            guard !stroke.points.isEmpty else { return nil }
            let width = max(stroke.width, 0.5)

            let controlPoints = stroke.points.enumerated().map { index, point in
                PKStrokePoint(
                    location: CGPoint(x: point.x + offset.x, y: point.y + offset.y),
                    timeOffset: TimeInterval(index) * pointInterval,
                    size: CGSize(width: width, height: width),
                    opacity: 1,
                    force: 1,
                    azimuth: 0,
                    altitude: .pi / 2
                )
            }

            let path = PKStrokePath(controlPoints: controlPoints, creationDate: creationDate)
            return PKStroke(ink: ink, path: path)
        }
    }

    /// Extracts neutral strokes from a drawing, preserving point locations
    /// and the average pen width of each PencilKit stroke.
    ///
    /// Ink color and ink type are intentionally dropped: the neutral model
    /// only describes geometry, and callers re-apply the current pen when the
    /// strokes go back into a canvas.
    static func handwritingStrokes(from drawing: PKDrawing) -> [HandwritingStroke] {
        drawing.strokes.compactMap { stroke -> HandwritingStroke? in
            var points: [HandwritingPoint] = []
            var widths: [CGFloat] = []

            for point in stroke.path {
                points.append(HandwritingPoint(point.location))
                let width = point.size.width > 0 ? point.size.width : point.size.height
                if width > 0 { widths.append(width) }
            }

            guard !points.isEmpty else { return nil }

            let width: CGFloat
            if widths.isEmpty {
                width = stroke.renderBounds.width
            } else {
                width = widths.reduce(0, +) / CGFloat(widths.count)
            }
            return HandwritingStroke(points: points, width: max(width, 0.5))
        }
    }
}
