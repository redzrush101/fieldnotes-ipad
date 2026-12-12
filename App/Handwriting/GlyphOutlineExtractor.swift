#if canImport(UIKit)
import CoreText
import UIKit

/// Turns text into `GlyphOutline`s with CoreText, falling back through a list
/// of handwriting-friendly system fonts when the preferred face is missing or
/// does not contain a character.
///
/// The returned contours are in UIKit coordinates (y down) relative to the
/// glyph origin on the baseline: y = 0 is the baseline, negative values are
/// above it, positive values below. CoreText is y-up, so every point is
/// flipped when it is collected.
final class GlyphOutlineExtractor {
    /// Fonts tried, in order, when the preferred font is missing or lacks a
    /// character.
    static let fallbackFontNames = [
        "SnellRoundhand",
        "BradleyHandITCTT-Bold",
        "Noteworthy-Bold",
        "MarkerFelt-Wide",
        "Helvetica"
    ]

    let fontName: String?
    let fontSize: CGFloat

    private let fonts: [CTFont]

    init(fontName: String? = nil, fontSize: CGFloat = 24) {
        self.fontName = fontName
        self.fontSize = fontSize
        self.fonts = Self.resolveFonts(preferred: fontName, size: fontSize)
    }

    /// One outline per glyph in `text`, in visual order. Spaces come back
    /// with no contours and their real advance.
    func outlines(for text: String) -> [GlyphOutline] {
        var result: [GlyphOutline] = []
        for character in text {
            result.append(contentsOf: outlines(for: character))
        }
        return result
    }
}

// MARK: - Glyph lookup

private extension GlyphOutlineExtractor {
    func outlines(for character: Character) -> [GlyphOutline] {
        let units = Array(String(character).utf16)
        guard !units.isEmpty else { return [] }

        for font in fonts {
            var glyphs = [CGGlyph](repeating: 0, count: units.count)
            let mapped = CTFontGetGlyphsForCharacters(font, units, &glyphs, units.count)
            if mapped && !glyphs.contains(0) {
                return makeOutlines(font: font, glyphs: glyphs)
            }
        }

        // No font has the character: draw the first font's .notdef rather
        // than silently dropping the character's advance.
        var glyphs = [CGGlyph](repeating: 0, count: units.count)
        _ = CTFontGetGlyphsForCharacters(fonts[0], units, &glyphs, units.count)
        return makeOutlines(font: fonts[0], glyphs: glyphs)
    }

    func makeOutlines(font: CTFont, glyphs: [CGGlyph]) -> [GlyphOutline] {
        var result: [GlyphOutline] = []
        var penX: CGFloat = 0
        for glyph in glyphs {
            var glyphCopy = glyph
            var advance = CGSize.zero
            CTFontGetAdvancesForGlyphs(font, .horizontal, &glyphCopy, &advance, 1)
            let contours = Self.contours(for: glyph, font: font)
                .map { contour in
                    contour.map { HandwritingPoint(x: $0.x + penX, y: $0.y) }
                }
            result.append(GlyphOutline(contours: contours, advance: advance.width))
            penX += advance.width
        }
        return result
    }

    static func resolveFonts(preferred: String?, size: CGFloat) -> [CTFont] {
        var names: [String] = []
        if let preferred, !preferred.trimmingCharacters(in: .whitespaces).isEmpty {
            names.append(preferred)
        }
        names.append(contentsOf: fallbackFontNames)

        var fonts: [CTFont] = []
        var seen = Set<String>()
        for name in names {
            let font = CTFontCreateWithName(name as CFString, size, nil)
            let postScript = CTFontCopyPostScriptName(font) as String
            let family = CTFontCopyFamilyName(font) as String
            // CTFontCreateWithName silently substitutes a different face when
            // the requested one is unavailable; only accept a real match.
            let matches = postScript.caseInsensitiveCompare(name) == .orderedSame
                || family.caseInsensitiveCompare(name) == .orderedSame
            guard matches else { continue }
            if seen.insert(postScript).inserted {
                fonts.append(font)
            }
        }
        if fonts.isEmpty {
            fonts.append(CTFontCreateWithName("Helvetica" as CFString, size, nil))
        }
        return fonts
    }
}

// MARK: - Path flattening

private extension GlyphOutlineExtractor {
    static func contours(for glyph: CGGlyph, font: CTFont) -> [[HandwritingPoint]] {
        guard let path = CTFontCreatePathForGlyph(font, glyph, nil) else { return [] }
        let collector = PathCollector()
        path.apply(info: Unmanaged.passUnretained(collector).toOpaque(), function: applyPathElement)
        collector.finish()
        return collector.contours
    }
}

/// CGPathApply is a C callback, so the current subpath is accumulated in a
/// heap object passed through the callback's info pointer.
private final class PathCollector {
    private(set) var contours: [[HandwritingPoint]] = []
    private var current: [CGPoint] = []

    func move(to point: CGPoint) {
        flush()
        current = [point]
    }

    func line(to point: CGPoint) {
        if current.isEmpty {
            current = [point]
        } else {
            current.append(point)
        }
    }

    func quadCurve(to point: CGPoint, control: CGPoint) {
        guard let start = current.last else {
            current = [point]
            return
        }
        let steps = curveSteps([start, control, point])
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let mt = 1 - t
            current.append(CGPoint(
                x: mt * mt * start.x + 2 * mt * t * control.x + t * t * point.x,
                y: mt * mt * start.y + 2 * mt * t * control.y + t * t * point.y
            ))
        }
    }

    func curve(to point: CGPoint, control1: CGPoint, control2: CGPoint) {
        guard let start = current.last else {
            current = [point]
            return
        }
        let steps = curveSteps([start, control1, control2, point])
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let mt = 1 - t
            let mt2 = mt * mt
            let t2 = t * t
            current.append(CGPoint(
                x: mt2 * mt * start.x + 3 * mt2 * t * control1.x + 3 * mt * t2 * control2.x + t2 * t * point.x,
                y: mt2 * mt * start.y + 3 * mt2 * t * control1.y + 3 * mt * t2 * control2.y + t2 * t * point.y
            ))
        }
    }

    func close() {
        flush()
    }

    func finish() {
        flush()
    }

    private func flush() {
        if current.count > 1 {
            // CoreText is y-up; the rest of Fieldnotes is y-down like UIKit.
            contours.append(current.map { HandwritingPoint(x: $0.x, y: -$0.y) })
        }
        current = []
    }

    private func curveSteps(_ controlPoints: [CGPoint]) -> Int {
        var length: CGFloat = 0
        for index in 1..<controlPoints.count {
            let dx = controlPoints[index].x - controlPoints[index - 1].x
            let dy = controlPoints[index].y - controlPoints[index - 1].y
            length += (dx * dx + dy * dy).squareRoot()
        }
        return max(4, min(24, Int(length * 0.75)))
    }
}

private func applyPathElement(
    _ info: UnsafeMutableRawPointer?,
    _ element: UnsafePointer<CGPathElement>
) {
    guard let info else { return }
    let collector = Unmanaged<PathCollector>.fromOpaque(info).takeUnretainedValue()
    let element = element.pointee
    switch element.type {
    case .moveToPoint:
        collector.move(to: element.points[0])
    case .addLineToPoint:
        collector.line(to: element.points[0])
    case .addQuadCurveToPoint:
        collector.quadCurve(to: element.points[1], control: element.points[0])
    case .addCurveToPoint:
        collector.curve(to: element.points[2], control1: element.points[0], control2: element.points[1])
    case .closeSubpath:
        collector.close()
    default:
        break
    }
}
#endif
