import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Extracts pen centerlines from filled glyph outlines.
///
/// The outline is rasterized with an even-odd fill rule at a few pixels per
/// point, the ink mask is thinned with Zhang-Suen, the 8-connected skeleton is
/// traced into ordered polylines, and every polyline is simplified with
/// Ramer-Douglas-Peucker. Only Foundation value types are used, so the same
/// code runs in the app and in Linux unit tests.
struct StrokeSkeletonizer {
    /// Bitmap resolution, in pixels per point, used while thinning.
    var samplingScale: CGFloat
    /// Maximum deviation, in points, that RDP simplification may introduce.
    var simplificationTolerance: CGFloat
    /// Open paths shorter than this are treated as rasterization noise.
    var minimumPathLength: CGFloat

    init(
        samplingScale: CGFloat = 4,
        simplificationTolerance: CGFloat = 0.6,
        minimumPathLength: CGFloat = 0.5
    ) {
        self.samplingScale = max(samplingScale, 1)
        self.simplificationTolerance = max(simplificationTolerance, 0)
        self.minimumPathLength = max(minimumPathLength, 0)
    }

    /// Returns the centerlines of `contours` as ordered polylines. Closed
    /// shapes come back as closed polylines (last point equals first point),
    /// and an isolated dot comes back as a short two-point segment.
    func skeletonize(_ contours: [[HandwritingPoint]]) -> [[HandwritingPoint]] {
        let usable = contours.filter { $0.count > 1 }
        guard !usable.isEmpty, let bitmap = rasterize(usable) else { return [] }

        var thinned = bitmap
        thin(&thinned)

        var result: [[HandwritingPoint]] = []
        for pixelPath in trace(thinned) {
            if pixelPath.count == 1, let pixel = pixelPath.first {
                // An isolated dot survives thinning as a single pixel. Give it
                // a short segment so it stays a drawable stroke.
                let center = thinned.point(atX: pixel.x, y: pixel.y)
                let radius = 0.5 / thinned.scale
                result.append([
                    HandwritingPoint(x: center.x - radius, y: center.y),
                    HandwritingPoint(x: center.x + radius, y: center.y)
                ])
                continue
            }

            let points = simplify(
                pixelPath.map { thinned.point(atX: $0.x, y: $0.y) },
                tolerance: simplificationTolerance
            )
            guard points.count >= 2 else { continue }
            let length = Self.polylineLength(points)
            let closed = Self.isClosed(points)
            if !closed && length < minimumPathLength { continue }
            result.append(points)
        }
        return result
    }
}

// MARK: - Rasterization

private extension StrokeSkeletonizer {
    /// Rasterizes the contours into a bitmap using the even-odd fill rule.
    /// Glyph contours can use either winding convention, so even-odd is the
    /// only rule that consistently turns counters (the hole in an "o") into
    /// background.
    func rasterize(_ contours: [[HandwritingPoint]]) -> Bitmap? {
        var minX = CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        for contour in contours {
            for point in contour {
                minX = min(minX, point.x)
                minY = min(minY, point.y)
                maxX = max(maxX, point.x)
                maxY = max(maxY, point.y)
            }
        }
        guard minX.isFinite, minY.isFinite, maxX.isFinite, maxY.isFinite else { return nil }
        let pointWidth = maxX - minX
        let pointHeight = maxY - minY
        guard pointWidth >= 0, pointHeight >= 0, pointWidth < 100_000, pointHeight < 100_000 else { return nil }

        let padding = 2
        var scale = samplingScale
        var width = Int((pointWidth * scale).rounded(.up)) + padding * 2
        var height = Int((pointHeight * scale).rounded(.up)) + padding * 2
        let maximumPixels = 4_000_000
        if width * height > maximumPixels {
            // Very large outlines would blow the memory budget; lower the
            // resolution until the bitmap fits.
            scale = max(1, scale * (CGFloat(maximumPixels) / CGFloat(width * height)).squareRoot())
            width = Int((pointWidth * scale).rounded(.up)) + padding * 2
            height = Int((pointHeight * scale).rounded(.up)) + padding * 2
        }
        guard width > 0, height > 0, width <= 8_192, height <= 8_192 else { return nil }

        let origin = CGPoint(
            x: minX - CGFloat(padding) / scale,
            y: minY - CGFloat(padding) / scale
        )
        var pixels = [Bool](repeating: false, count: width * height)

        // Scanline even-odd fill: for each row, intersect the closed contours
        // with the row's center line, sort the crossings, and toggle between
        // pairs.
        for row in 0..<height {
            let y = origin.y + (CGFloat(row) + 0.5) / scale
            var crossings: [CGFloat] = []
            for contour in contours {
                guard contour.count > 1 else { continue }
                var previous = contour[contour.count - 1]
                for point in contour {
                    let a = previous
                    let b = point
                    if (a.y <= y && b.y > y) || (b.y <= y && a.y > y) {
                        let t = (y - a.y) / (b.y - a.y)
                        crossings.append(a.x + (b.x - a.x) * t)
                    }
                    previous = point
                }
            }
            guard crossings.count > 1 else { continue }
            crossings.sort()
            var index = 0
            while index + 1 < crossings.count {
                let startX = crossings[index]
                let endX = crossings[index + 1]
                if endX > startX {
                    let start = max(0, Int(((startX - origin.x) * scale - 0.5).rounded(.up)))
                    let end = min(width, Int(((endX - origin.x) * scale - 0.5).rounded(.up)))
                    if start < end {
                        for column in start..<end {
                            pixels[row * width + column] = true
                        }
                    }
                }
                index += 2
            }
        }

        return Bitmap(width: width, height: height, scale: scale, origin: origin, pixels: pixels)
    }

    struct Bitmap {
        let width: Int
        let height: Int
        let scale: CGFloat
        let origin: CGPoint
        var pixels: [Bool]

        subscript(x: Int, y: Int) -> Bool {
            get {
                guard x >= 0, y >= 0, x < width, y < height else { return false }
                return pixels[y * width + x]
            }
            set {
                guard x >= 0, y >= 0, x < width, y < height else { return }
                pixels[y * width + x] = newValue
            }
        }

        func point(atX x: Int, y: Int) -> HandwritingPoint {
            HandwritingPoint(
                x: origin.x + (CGFloat(x) + 0.5) / scale,
                y: origin.y + (CGFloat(y) + 0.5) / scale
            )
        }
    }
}

// MARK: - Thinning

private extension StrokeSkeletonizer {
    /// Zhang-Suen thinning: repeatedly remove border pixels that satisfy both
    /// connectivity and end-point constraints until the mask stops changing.
    func thin(_ bitmap: inout Bitmap) {
        guard bitmap.width > 2, bitmap.height > 2 else { return }
        var changed = true
        while changed {
            let first = thinPass(&bitmap, firstPhase: true)
            let second = thinPass(&bitmap, firstPhase: false)
            changed = first || second
        }
    }

    func thinPass(_ bitmap: inout Bitmap, firstPhase: Bool) -> Bool {
        var removals: [(x: Int, y: Int)] = []
        for y in 1..<(bitmap.height - 1) {
            for x in 1..<(bitmap.width - 1) {
                guard bitmap[x, y] else { continue }
                let p2 = bitmap[x, y - 1]
                let p3 = bitmap[x + 1, y - 1]
                let p4 = bitmap[x + 1, y]
                let p5 = bitmap[x + 1, y + 1]
                let p6 = bitmap[x, y + 1]
                let p7 = bitmap[x - 1, y + 1]
                let p8 = bitmap[x - 1, y]
                let p9 = bitmap[x - 1, y - 1]

                let neighbors = [p2, p3, p4, p5, p6, p7, p8, p9]
                let count = neighbors.reduce(0) { $0 + ($1 ? 1 : 0) }
                guard count >= 2, count <= 6 else { continue }

                var transitions = 0
                for index in 0..<8 {
                    let current = neighbors[index]
                    let next = neighbors[(index + 1) % 8]
                    if !current && next { transitions += 1 }
                }
                guard transitions == 1 else { continue }

                if firstPhase {
                    guard !(p2 && p4 && p6), !(p4 && p6 && p8) else { continue }
                } else {
                    guard !(p2 && p4 && p8), !(p2 && p6 && p8) else { continue }
                }
                removals.append((x, y))
            }
        }
        for removal in removals {
            bitmap[removal.x, removal.y] = false
        }
        return !removals.isEmpty
    }
}

// MARK: - Skeleton tracing

private extension StrokeSkeletonizer {
    /// Clockwise neighbor order starting at north, matching the p2...p9
    /// ordering used by Zhang-Suen.
    static let neighborOffsets: [(x: Int, y: Int)] = [
        (0, -1), (1, -1), (1, 0), (1, 1),
        (0, 1), (-1, 1), (-1, 0), (-1, -1)
    ]

    /// Decomposes the 8-connected skeleton into trails. Every pixel adjacency
    /// is used exactly once, so junction pixels may appear in several trails,
    /// which is what a branched glyph skeleton needs.
    func trace(_ bitmap: Bitmap) -> [[(x: Int, y: Int)]] {
        let width = bitmap.width
        let height = bitmap.height
        var used = [UInt8](repeating: 0, count: width * height)

        func index(_ x: Int, _ y: Int) -> Int { y * width + x }

        func neighborDirections(_ x: Int, _ y: Int) -> [Int] {
            var directions: [Int] = []
            for direction in 0..<8 {
                let offset = Self.neighborOffsets[direction]
                guard bitmap[x + offset.x, y + offset.y] else { continue }
                // A diagonal step only counts when it is not already reachable
                // through the two orthogonal pixels beside it. Without this
                // rule every staircase corner on a 1-pixel-wide loop looks
                // like a 3-way junction and the loop is chopped into pieces.
                if offset.x != 0 && offset.y != 0 {
                    let horizontal = bitmap[x + offset.x, y]
                    let vertical = bitmap[x, y + offset.y]
                    if horizontal || vertical { continue }
                }
                directions.append(direction)
            }
            return directions
        }

        func unusedDirections(_ x: Int, _ y: Int) -> [Int] {
            let mask = used[index(x, y)]
            return neighborDirections(x, y).filter { mask & (UInt8(1) << $0) == 0 }
        }

        func markUsed(_ x: Int, _ y: Int, direction: Int) {
            let offset = Self.neighborOffsets[direction]
            used[index(x, y)] |= UInt8(1) << direction
            used[index(x + offset.x, y + offset.y)] |= UInt8(1) << ((direction + 4) % 8)
        }

        /// At a junction, prefer the neighbor that continues the current
        /// direction, so trails follow strokes instead of cutting corners.
        func chooseDirection(_ options: [Int], incoming: Int?) -> Int {
            guard let incoming else { return options[0] }
            let forward = Self.neighborOffsets[(incoming + 4) % 8]
            var best = options[0]
            var bestScore = -CGFloat.greatestFiniteMagnitude
            for option in options {
                let offset = Self.neighborOffsets[option]
                let score = CGFloat(offset.x * forward.x + offset.y * forward.y)
                if score > bestScore {
                    bestScore = score
                    best = option
                }
            }
            return best
        }

        func trace(from start: (x: Int, y: Int)) -> [(x: Int, y: Int)] {
            var path: [(x: Int, y: Int)] = [start]
            var current = start
            var incoming: Int?
            while true {
                let options = unusedDirections(current.x, current.y)
                guard !options.isEmpty else { break }
                let direction = chooseDirection(options, incoming: incoming)
                markUsed(current.x, current.y, direction: direction)
                let offset = Self.neighborOffsets[direction]
                current = (x: current.x + offset.x, y: current.y + offset.y)
                path.append(current)
                incoming = (direction + 4) % 8
            }
            return path
        }

        var paths: [[(x: Int, y: Int)]] = []
        for phase in 0..<3 {
            for y in 0..<height {
                for x in 0..<width where bitmap[x, y] {
                    let degree = neighborDirections(x, y).count
                    guard !unusedDirections(x, y).isEmpty else { continue }
                    let eligible: Bool
                    switch phase {
                    case 0: eligible = degree == 1
                    case 1: eligible = degree % 2 == 1
                    default: eligible = true
                    }
                    if eligible {
                        paths.append(trace(from: (x, y)))
                    }
                }
            }
        }

        // Isolated dots have no edges at all and are never reached above.
        for y in 0..<height {
            for x in 0..<width where bitmap[x, y] && neighborDirections(x, y).isEmpty {
                paths.append([(x: x, y: y)])
            }
        }
        return paths
    }
}

// MARK: - Simplification

private extension StrokeSkeletonizer {
    static func polylineLength(_ points: [HandwritingPoint]) -> CGFloat {
        zip(points, points.dropFirst()).reduce(0) { total, pair in
            let dx = pair.1.x - pair.0.x
            let dy = pair.1.y - pair.0.y
            return total + (dx * dx + dy * dy).squareRoot()
        }
    }

    static func isClosed(_ points: [HandwritingPoint]) -> Bool {
        guard let first = points.first, let last = points.last, points.count > 2 else { return false }
        return first == last
    }

    /// Ramer-Douglas-Peucker. Closed polylines are split at the point farthest
    /// from the start so the two halves can be simplified as open chains while
    /// keeping the loop closed.
    func simplify(_ points: [HandwritingPoint], tolerance: CGFloat) -> [HandwritingPoint] {
        guard points.count > 2, tolerance > 0 else { return points }
        if Self.isClosed(points) {
            let start = points[0]
            var farthest = 1
            var best = -CGFloat.greatestFiniteMagnitude
            for index in 1..<points.count {
                let dx = points[index].x - start.x
                let dy = points[index].y - start.y
                let distance = dx * dx + dy * dy
                if distance > best {
                    best = distance
                    farthest = index
                }
            }
            let firstHalf = simplifyOpen(Array(points[0...farthest]), tolerance: tolerance)
            let secondHalf = simplifyOpen(Array(points[farthest...]), tolerance: tolerance)
            return firstHalf + secondHalf.dropFirst()
        }
        return simplifyOpen(points, tolerance: tolerance)
    }

    func simplifyOpen(_ points: [HandwritingPoint], tolerance: CGFloat) -> [HandwritingPoint] {
        guard points.count > 2 else { return points }
        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true
        var stack: [(start: Int, end: Int)] = [(0, points.count - 1)]
        let toleranceSquared = tolerance * tolerance
        while let range = stack.popLast() {
            guard range.end > range.start + 1 else { continue }
            var maximumDistance = CGFloat.zero
            var maximumIndex = range.start
            for index in (range.start + 1)..<range.end {
                let distance = Self.squaredDistanceToSegment(
                    points[index],
                    points[range.start],
                    points[range.end]
                )
                if distance > maximumDistance {
                    maximumDistance = distance
                    maximumIndex = index
                }
            }
            if maximumDistance > toleranceSquared {
                keep[maximumIndex] = true
                stack.append((range.start, maximumIndex))
                stack.append((maximumIndex, range.end))
            }
        }
        return points.enumerated().filter { keep[$0.offset] }.map(\.element)
    }

    static func squaredDistanceToSegment(
        _ point: HandwritingPoint,
        _ start: HandwritingPoint,
        _ end: HandwritingPoint
    ) -> CGFloat {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else {
            let ex = point.x - start.x
            let ey = point.y - start.y
            return ex * ex + ey * ey
        }
        var t = ((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared
        t = min(max(t, 0), 1)
        let x = start.x + t * dx
        let y = start.y + t * dy
        let ex = point.x - x
        let ey = point.y - y
        return ex * ex + ey * ey
    }
}
