import CoreGraphics
import Foundation

/// A point in the handwriting coordinate space. Points are stored in device
/// independent points with the origin at the top left, matching UIKit.
struct HandwritingPoint: Equatable, Sendable {
    var x: CGFloat
    var y: CGFloat

    init(x: CGFloat, y: CGFloat) {
        self.x = x
        self.y = y
    }

    init(_ point: CGPoint) {
        self.init(x: point.x, y: point.y)
    }

    var cgPoint: CGPoint { CGPoint(x: x, y: y) }

    func translatedBy(dx: CGFloat, dy: CGFloat) -> HandwritingPoint {
        HandwritingPoint(x: x + dx, y: y + dy)
    }
}

/// One pen stroke: an ordered polyline plus the pen width used to render it.
struct HandwritingStroke: Equatable, Sendable {
    var points: [HandwritingPoint]
    var width: CGFloat

    init(points: [HandwritingPoint], width: CGFloat) {
        self.points = points
        self.width = width
    }

    var isEmpty: Bool { points.count < 2 }

    var length: CGFloat {
        zip(points, points.dropFirst()).reduce(0) { total, pair in
            let dx = pair.1.x - pair.0.x
            let dy = pair.1.y - pair.0.y
            return total + (dx * dx + dy * dy).squareRoot()
        }
    }
}

/// Style parameters that make synthesized writing look like a particular
/// person's. The defaults are a neutral, legible print style. Values are
/// measured from real ink by `HandwritingStyleEstimator` and can be adjusted
/// by the person in the Smart Script sheet.
struct HandwritingStyleProfile: Equatable, Sendable {
    /// Forward lean in radians. Positive leans right.
    var slant: CGFloat
    /// Overall size multiplier applied to the em box.
    var scale: CGFloat
    /// Horizontal gap between letters as a multiplier of the font advance.
    var spacing: CGFloat
    /// Random vertical offset, in points, applied per glyph.
    var baselineJitter: CGFloat
    /// Pen width in points.
    var strokeWidth: CGFloat
    /// How strongly consecutive letters connect, from 0 (print) to 1 (fully
    /// cursive). The synthesizer joins exit and entry points when possible.
    var cursive: CGFloat

    init(
        slant: CGFloat = 0.12,
        scale: CGFloat = 1,
        spacing: CGFloat = 1,
        baselineJitter: CGFloat = 0.4,
        strokeWidth: CGFloat = 2.4,
        cursive: CGFloat = 0.35
    ) {
        self.slant = slant
        self.scale = scale
        self.spacing = spacing
        self.baselineJitter = baselineJitter
        self.strokeWidth = strokeWidth
        self.cursive = cursive
    }

    static let `default` = HandwritingStyleProfile()
}

/// The interface every synthesis backend implements. A backend turns text
/// into pen strokes laid out inside `width`, using `style` for the look.
protocol HandwritingEngine {
    func strokes(for text: String, in width: CGFloat, style: HandwritingStyleProfile) -> [HandwritingStroke]
}

/// A single glyph's outline, already in font units scaled to points. The
/// contours use the non-zero winding convention of TrueType/OpenType glyphs.
struct GlyphOutline: Equatable, Sendable {
    var contours: [[HandwritingPoint]]
    var advance: CGFloat

    init(contours: [[HandwritingPoint]], advance: CGFloat) {
        self.contours = contours
        self.advance = advance
    }

    var isEmpty: Bool { contours.allSatisfy(\.isEmpty) }
}

enum HandwritingGeometry {
    /// Resamples a polyline so no two consecutive points are farther apart
    /// than `spacing`, which keeps skeleton tracing and smoothing stable.
    static func resample(_ points: [HandwritingPoint], spacing: CGFloat) -> [HandwritingPoint] {
        guard spacing > 0, points.count > 1 else { return points }
        var result: [HandwritingPoint] = [points[0]]
        var carry: CGFloat = 0

        for index in 1..<points.count {
            let start = points[index - 1]
            let end = points[index]
            let dx = end.x - start.x
            let dy = end.y - start.y
            let distance = (dx * dx + dy * dy).squareRoot()
            guard distance > 0 else { continue }

            var travelled = spacing - carry
            while travelled <= distance {
                let t = travelled / distance
                result.append(HandwritingPoint(x: start.x + dx * t, y: start.y + dy * t))
                travelled += spacing
            }
            carry = distance - (travelled - spacing)
        }

        if result.last != points.last, let last = points.last {
            result.append(last)
        }
        return result
    }

    /// Chaikin corner cutting, used to soften skeleton output into natural
    /// looking curves before it becomes a PencilKit stroke.
    static func smooth(_ points: [HandwritingPoint], iterations: Int = 2) -> [HandwritingPoint] {
        guard points.count > 2 else { return points }
        var current = points
        for _ in 0..<max(0, iterations) {
            var next: [HandwritingPoint] = [current[0]]
            for index in 1..<current.count {
                let previous = current[index - 1]
                let point = current[index]
                next.append(HandwritingPoint(
                    x: previous.x * 0.75 + point.x * 0.25,
                    y: previous.y * 0.75 + point.y * 0.25
                ))
                next.append(HandwritingPoint(
                    x: previous.x * 0.25 + point.x * 0.75,
                    y: previous.y * 0.25 + point.y * 0.75
                ))
            }
            if let last = current.last { next.append(last) }
            current = next
        }
        return current
    }

    /// Bounding box of a set of strokes, or `.zero` when there is no ink.
    static func bounds(of strokes: [HandwritingStroke]) -> CGRect {
        let points = strokes.flatMap(\.points)
        guard let first = points.first else { return .zero }
        var minX = first.x
        var minY = first.y
        var maxX = first.x
        var maxY = first.y
        for point in points.dropFirst() {
            minX = min(minX, point.x)
            minY = min(minY, point.y)
            maxX = max(maxX, point.x)
            maxY = max(maxY, point.y)
        }
        let widest = strokes.map(\.width).max() ?? 0
        return CGRect(
            x: minX - widest / 2,
            y: minY - widest / 2,
            width: maxX - minX + widest,
            height: maxY - minY + widest
        )
    }
}
