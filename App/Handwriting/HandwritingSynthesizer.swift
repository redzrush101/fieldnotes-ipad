import CoreGraphics
import Foundation
import UIKit

/// The default `HandwritingEngine`: it turns text into glyph outlines with
/// CoreText, reduces each outline to pen centerlines, lays the glyphs out on
/// baselines, and joins neighbors with cursive connectors.
///
/// Layout and stroke generation are deterministic. The only randomness is the
/// per-glyph baseline jitter, which comes from a seeded generator so the same
/// text and style always produce identical strokes.
final class SkeletonHandwritingEngine: HandwritingEngine {
    /// Em size used for layout metrics. `GlyphOutlineExtractor` is created
    /// with the same size, so outlines and line spacing agree.
    var fontSize: CGFloat = 24
    /// Seed for the deterministic per-glyph baseline jitter.
    var jitterSeed: UInt64 = 0x5EED_1234_ABCD_0001

    private let skeletonizer = StrokeSkeletonizer()

    init() {}

    // MARK: - Text

    func strokes(for text: String, in width: CGFloat, style: HandwritingStyleProfile) -> [HandwritingStroke] {
        guard !text.isEmpty, width > 0 else { return [] }
        let extractor = GlyphOutlineExtractor(fontSize: fontSize)
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var result: [HandwritingStroke] = []
        var yOffset: CGFloat = 0
        for paragraph in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            var glyphs: [GlyphOutline] = []
            for character in paragraph {
                glyphs.append(contentsOf: extractor.outlines(for: String(character)))
            }
            let lineCount = layoutLines(for: glyphs, in: width, style: style).count
            for stroke in strokes(for: glyphs, in: width, style: style) {
                var shifted = stroke
                shifted.points = stroke.points.map { $0.translatedBy(dx: 0, dy: yOffset) }
                result.append(shifted)
            }
            yOffset += CGFloat(lineCount) * lineHeight(for: style)
        }
        return result
    }

    // MARK: - Glyphs (pure entry point)

    /// Lays out pre-extracted glyph outlines and returns the pen strokes.
    /// Glyphs with empty contours and a positive advance are treated as
    /// spaces, and lines wrap greedily at `width`. Exposed for tests so the
    /// CoreText extractor is not needed.
    func strokes(for glyphs: [GlyphOutline], in width: CGFloat, style: HandwritingStyleProfile) -> [HandwritingStroke] {
        guard !glyphs.isEmpty else { return [] }
        let lines = layoutLines(for: glyphs, in: width, style: style)
        let lineStep = lineHeight(for: style)
        let baselineStart = firstBaseline(for: style)
        var result: [HandwritingStroke] = []
        for (lineIndex, line) in lines.enumerated() where !line.isEmpty {
            result.append(contentsOf: strokes(
                forLine: line,
                glyphs: glyphs,
                baseline: baselineStart + CGFloat(lineIndex) * lineStep,
                style: style
            ))
        }
        return result
    }

    // MARK: - Layout

    /// Greedy word wrap over glyph advances. Returns the glyph indices of
    /// each line, in reading order.
    private func layoutLines(
        for glyphs: [GlyphOutline],
        in width: CGFloat,
        style: HandwritingStyleProfile
    ) -> [[Int]] {
        guard !glyphs.isEmpty else { return [[]] }
        let effectiveWidth = max(width, 1)
        let advanceScale = max(style.scale, 0.05) * max(style.spacing, 0.05)

        func advance(of index: Int) -> CGFloat {
            max(glyphs[index].advance, 0) * advanceScale
        }
        func isSpace(_ index: Int) -> Bool {
            glyphs[index].contours.allSatisfy(\.isEmpty) && glyphs[index].advance > 0
        }

        var lines: [[Int]] = []
        var current: [Int] = []
        var penX: CGFloat = 0
        var lastSpace: Int?

        func rewind() {
            penX = current.reduce(0) { $0 + advance(of: $1) }
            lastSpace = current.lastIndex(where: isSpace)
        }

        for index in glyphs.indices {
            let glyphAdvance = advance(of: index)
            if !current.isEmpty, penX + glyphAdvance > effectiveWidth, !isSpace(index) {
                if let space = lastSpace, space > 0 {
                    lines.append(Array(current[0..<space]))
                    current = Array(current[(space + 1)...])
                } else {
                    lines.append(current)
                    current.removeAll()
                }
                while let first = current.first, isSpace(first) {
                    current.removeFirst()
                }
                rewind()
            }
            current.append(index)
            penX += glyphAdvance
            if isSpace(index) {
                lastSpace = current.count - 1
            }
        }
        lines.append(current)
        return lines
    }

    private func lineHeight(for style: HandwritingStyleProfile) -> CGFloat {
        fontSize * 1.35 * max(style.scale, 0.3)
    }

    private func firstBaseline(for style: HandwritingStyleProfile) -> CGFloat {
        fontSize * max(style.scale, 0.3)
    }

    // MARK: - Strokes

    private func strokes(
        forLine line: [Int],
        glyphs: [GlyphOutline],
        baseline: CGFloat,
        style: HandwritingStyleProfile
    ) -> [HandwritingStroke] {
        let scale = max(style.scale, 0.05)
        let spacing = max(style.spacing, 0.05)
        let shear = tan(min(max(style.slant, -0.8), 0.8))
        let strokeWidth = max(style.strokeWidth, 0.1)
        let cursive = min(max(style.cursive, 0), 1)
        let joinLimit = max(fontSize * 0.8, 6)

        var result: [HandwritingStroke] = []
        var penX: CGFloat = 0
        var previousExit: HandwritingPoint?

        for glyphIndex in line {
            let glyph = glyphs[glyphIndex]
            let advance = max(glyph.advance, 0) * scale * spacing

            if glyph.contours.allSatisfy(\.isEmpty) && glyph.advance > 0 {
                penX += advance
                previousExit = nil
                continue
            }

            let jitter = deterministicJitter(
                for: glyphIndex,
                glyph: glyph,
                amplitude: max(style.baselineJitter, 0)
            )
            let origin = HandwritingPoint(x: penX, y: baseline + jitter)
            let paths = transformedPaths(for: glyph, origin: origin, scale: scale, shear: shear)

            let ink = paths.flatMap { $0 }
            let entry = ink.min(by: { $0.x < $1.x })
            let exit = ink.max(by: { $0.x < $1.x })

            if cursive > 0,
               let previousExit,
               let entry,
               entry.x - previousExit.x >= 0,
               entry.x - previousExit.x <= joinLimit {
                result.append(contentsOf: joinStrokes(
                    from: previousExit,
                    to: entry,
                    baseline: baseline + jitter,
                    style: style
                ))
            }

            for path in paths {
                let smoothed = HandwritingGeometry.smooth(path, iterations: 2)
                guard smoothed.count >= 2 else { continue }
                result.append(HandwritingStroke(points: smoothed, width: strokeWidth))
            }

            previousExit = exit
            penX += advance
        }
        return result
    }

    /// Skeletonizes the glyph, then applies the style transform: scale,
    /// rightward slant shear around the baseline, and translation to the pen
    /// position.
    private func transformedPaths(
        for glyph: GlyphOutline,
        origin: HandwritingPoint,
        scale: CGFloat,
        shear: CGFloat
    ) -> [[HandwritingPoint]] {
        func transform(_ point: HandwritingPoint) -> HandwritingPoint {
            let y = point.y * scale
            let x = point.x * scale - y * shear
            return HandwritingPoint(x: origin.x + x, y: origin.y + y)
        }

        var paths = skeletonizer.skeletonize(glyph.contours).map { $0.map(transform) }
        if paths.isEmpty {
            // Outlines with no enclosed area have no skeleton. Fall back to
            // the outline itself so hairline glyphs still leave ink.
            paths = glyph.contours
                .filter { $0.count > 1 }
                .map { $0.map(transform) }
        }
        return paths
    }

    /// A smooth pen bridge between two glyphs. The dip grows with
    /// `style.cursive`, so a print style barely connects and a fully cursive
    /// style gets a low, flowing join.
    private func joinStrokes(
        from start: HandwritingPoint,
        to end: HandwritingPoint,
        baseline: CGFloat,
        style: HandwritingStyleProfile
    ) -> [HandwritingStroke] {
        let cursive = min(max(style.cursive, 0), 1)
        let dx = end.x - start.x
        guard dx > 0.01 else { return [] }

        let sag = cursive * min(fontSize * 0.2, dx * 0.35)
        let lowestY = baseline + fontSize * 0.12
        let controlY = min(max(start.y, end.y) + sag, lowestY)
        let control1 = HandwritingPoint(x: start.x + dx * 0.33, y: controlY)
        let control2 = HandwritingPoint(x: start.x + dx * 0.66, y: controlY)

        let steps = 12
        var points: [HandwritingPoint] = []
        for step in 0...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let mt = 1 - t
            let mt2 = mt * mt
            let t2 = t * t
            points.append(HandwritingPoint(
                x: mt2 * mt * start.x + 3 * mt2 * t * control1.x + 3 * mt * t2 * control2.x + t2 * t * end.x,
                y: mt2 * mt * start.y + 3 * mt2 * t * control1.y + 3 * mt * t2 * control2.y + t2 * t * end.y
            ))
        }

        let resampled = HandwritingGeometry.resample(points, spacing: 1)
        let smoothed = HandwritingGeometry.smooth(resampled, iterations: 2)
        guard smoothed.count >= 2 else { return [] }
        return [HandwritingStroke(points: smoothed, width: max(style.strokeWidth, 0.1))]
    }

    // MARK: - Deterministic jitter

    /// SplitMix64: small, fast, and stable across launches and platforms.
    private struct SplitMix64 {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
            value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
            return value ^ (value >> 31)
        }
    }

    /// Seeded so the same glyph at the same position always lands on the same
    /// baseline. Swift's `Hasher` is randomly seeded per process and cannot be
    /// used here.
    private func deterministicJitter(
        for index: Int,
        glyph: GlyphOutline,
        amplitude: CGFloat
    ) -> CGFloat {
        guard amplitude > 0 else { return 0 }
        var generator = SplitMix64(
            state: jitterSeed
                ^ (UInt64(truncatingIfNeeded: index) &* 0x9E3779B97F4A7C15)
                ^ UInt64(bitPattern: Int64((glyph.advance * 1000).rounded()))
        )
        let unit = CGFloat(generator.next() >> 11) / CGFloat(UInt64(1) << 53)
        return (unit - 0.5) * 2 * amplitude
    }
}
