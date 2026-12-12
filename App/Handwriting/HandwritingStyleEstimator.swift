
import CoreGraphics
import Foundation

/// Infers a `HandwritingStyleProfile` from real ink: letter height becomes
/// `scale`, pen width becomes `strokeWidth`, stroke direction becomes
/// `slant`, the gap between strokes becomes `spacing`, and how often one
/// stroke starts where the previous one ended becomes `cursive`.
///
/// Every measurement is clamped to a plausible range, and empty or unusable
/// input falls back to `HandwritingStyleProfile.default`.
enum HandwritingStyleEstimator {
    /// Letter height, in points, that a `scale` of 1 corresponds to. Twelve
    /// points is a typical x-height for 24 pt handwriting.
    static let referenceLetterHeight: CGFloat = 12

    static func estimate(from strokes: [HandwritingStroke]) -> HandwritingStyleProfile {
        let usable = strokes.filter { $0.points.count >= 2 && $0.points.allSatisfy { $0.x.isFinite && $0.y.isFinite } }
        guard !usable.isEmpty else { return .default }

        let heights = usable.map(boundingHeight).filter { $0.isFinite && $0 > 0.5 }
        let medianHeight = median(heights)
        let scale: CGFloat
        if medianHeight > 1 {
            scale = clamp(medianHeight / referenceLetterHeight, 0.5, 2.5)
        } else {
            scale = HandwritingStyleProfile.default.scale
        }

        let widths = usable.map(\.width).filter { $0.isFinite && $0 > 0 }
        let strokeWidth = widths.isEmpty
            ? HandwritingStyleProfile.default.strokeWidth
            : clamp(median(widths), 0.5, 12)

        let slant = clamp(dominantSlant(usable), -0.5, 0.5)

        let gaps = interStrokeGaps(usable, maximumGap: max(medianHeight, 1) * 6)
        let spacing: CGFloat
        if gaps.isEmpty {
            spacing = HandwritingStyleProfile.default.spacing
        } else {
            spacing = clamp(0.75 + median(gaps) / max(medianHeight, 1), 0.7, 2.0)
        }

        let connectionDistance = max(2, medianHeight * 0.25)
        let connections = zip(usable, usable.dropFirst()).filter { pair in
            guard let end = pair.0.points.last, let start = pair.1.points.first else { return false }
            return distance(end, start) <= connectionDistance
        }.count
        let cursive = usable.count > 1
            ? clamp(CGFloat(connections) / CGFloat(usable.count - 1), 0, 1)
            : 0

        return HandwritingStyleProfile(
            slant: slant,
            scale: scale,
            spacing: spacing,
            baselineJitter: HandwritingStyleProfile.default.baselineJitter,
            strokeWidth: strokeWidth,
            cursive: cursive
        )
    }
}

// MARK: - Measurements

private extension HandwritingStyleEstimator {
    static func boundingHeight(_ stroke: HandwritingStroke) -> CGFloat {
        guard let first = stroke.points.first else { return 0 }
        var minimum = first.y
        var maximum = first.y
        for point in stroke.points.dropFirst() {
            minimum = min(minimum, point.y)
            maximum = max(maximum, point.y)
        }
        return maximum - minimum
    }

    static func distance(_ first: HandwritingPoint, _ second: HandwritingPoint) -> CGFloat {
        let dx = second.x - first.x
        let dy = second.y - first.y
        return (dx * dx + dy * dy).squareRoot()
    }

    /// Weighted histogram of stroke directions, normalized so upward and
    /// downward segments of the same stroke agree. The result is the mean
    /// angle, in radians from vertical, of the dominant bin.
    static func dominantSlant(_ strokes: [HandwritingStroke]) -> CGFloat {
        let binCount = 36
        var weights = [CGFloat](repeating: 0, count: binCount)
        var samples: [(angle: CGFloat, weight: CGFloat)] = []

        for stroke in strokes {
            for index in 1..<stroke.points.count {
                let dx = stroke.points[index].x - stroke.points[index - 1].x
                let dy = stroke.points[index].y - stroke.points[index - 1].y
                let length = (dx * dx + dy * dy).squareRoot()
                guard length.isFinite, length > 0.3 else { continue }

                // Point every segment "up" so a downstroke and an upstroke of
                // the same slanted line vote for the same angle.
                var ux = dx
                var uy = dy
                if uy > 0 {
                    ux = -ux
                    uy = -uy
                }
                let angle = atan2(ux, -uy) // 0 is vertical, positive leans right
                let position = (angle + .pi / 2) / .pi
                let bin = min(max(Int(position * CGFloat(binCount)), 0), binCount - 1)
                weights[bin] += length
                samples.append((angle, length))
            }
        }

        guard let maximum = weights.max(), maximum > 0,
              let dominantBin = weights.firstIndex(of: maximum) else {
            return HandwritingStyleProfile.default.slant
        }

        let center = -.pi / 2 + (CGFloat(dominantBin) + 0.5) * .pi / CGFloat(binCount)
        let tolerance = .pi / CGFloat(binCount) * 1.5
        var total: CGFloat = 0
        var totalWeight: CGFloat = 0
        for sample in samples where abs(sample.angle - center) <= tolerance {
            total += sample.angle * sample.weight
            totalWeight += sample.weight
        }
        return totalWeight > 0 ? total / totalWeight : center
    }

    /// Horizontal gap between the end of one stroke and the start of the next,
    /// ignoring jumps that are larger than `maximumGap` (line or paragraph
    /// breaks). Strokes are expected in writing order.
    static func interStrokeGaps(
        _ strokes: [HandwritingStroke],
        maximumGap: CGFloat
    ) -> [CGFloat] {
        var gaps: [CGFloat] = []
        for (first, second) in zip(strokes, strokes.dropFirst()) {
            guard let firstEnd = first.points.map(\.x).max(),
                  let secondStart = second.points.map(\.x).min() else { continue }
            let gap = max(0, secondStart - firstEnd)
            if gap.isFinite, gap <= maximumGap {
                gaps.append(gap)
            }
        }
        return gaps
    }

    static func median(_ values: [CGFloat]) -> CGFloat {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[middle - 1] + sorted[middle]) / 2
        }
        return sorted[middle]
    }

    static func clamp(_ value: CGFloat, _ lower: CGFloat, _ upper: CGFloat) -> CGFloat {
        min(max(value, lower), upper)
    }
}
