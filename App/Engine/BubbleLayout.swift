import Foundation

/// Packs circles around the middle of a rectangle, largest first, then scales them to fill it.
/// Pure geometry, so `Tests/run.sh` checks it alone.
nonisolated enum BubbleLayout {
    struct Circle: Equatable, Sendable {
        var x: Double
        var y: Double
        var r: Double
    }

    /// Radius for a value: area follows the value, small values are kept legible.
    static func radii(for values: [Double], minimumShare: Double = 0.3) -> [Double] {
        let roots = values.map { sqrt(max(0, $0)) }
        let largest = roots.max() ?? 0
        guard largest > 0 else { return values.map { _ in 1 } }
        return roots.map { max($0 / largest, minimumShare) }
    }

    /// Circles in input order, in the coordinates of a `width` × `height` box. `order` sets which circle is placed
    /// first (largest radius first by default).
    static func layout(radii: [Double], width: Double, height: Double, padding: Double = 16, gap: Double = 0.05,
                       order: [Int]? = nil) -> [Circle] {
        guard width > 2 * padding, height > 2 * padding else { return [] }
        let aspect = (width - 2 * padding) / (height - 2 * padding)
        return fit(pack(radii: radii, aspect: aspect, gap: gap, order: order), radii: radii, width: width, height: height,
                   padding: padding)
    }

    /// Greedy placement in unit space: each circle, largest first, takes the free spot touching the others that is
    /// closest to the middle (stretched by `aspect`, so a wide box fills sideways).
    static func pack(radii: [Double], aspect: Double, gap: Double = 0.05, order: [Int]? = nil) -> [Point] {
        guard !radii.isEmpty else { return [] }
        let order = order ?? radii.indices.sorted { radii[$0] > radii[$1] }
        var placed: [Int: Circle] = [:]
        var circles: [Circle] = []
        for index in order {
            let r = radii[index]
            guard !circles.isEmpty else {
                let first = Circle(x: 0, y: 0, r: r)
                placed[index] = first
                circles.append(first)
                continue
            }
            var best: Circle?
            var bestScore = Double.infinity
            for anchor in circles {
                let distance = anchor.r + r + gap
                for step in 0..<48 {
                    let angle = Double(step) / 48 * 2 * .pi
                    let candidate = Circle(x: anchor.x + cos(angle) * distance, y: anchor.y + sin(angle) * distance, r: r)
                    guard !circles.contains(where: { overlaps($0, candidate, gap: gap) }) else { continue }
                    let score = hypot(candidate.x / aspect, candidate.y)
                    if score < bestScore { bestScore = score; best = candidate }
                }
            }
            let chosen = best ?? Circle(x: 0, y: Double(circles.count) * 2, r: r)
            placed[index] = chosen
            circles.append(chosen)
        }
        return radii.indices.map { Point(x: placed[$0]!.x, y: placed[$0]!.y) }
    }

    static func overlaps(_ a: Circle, _ b: Circle, gap: Double = 0) -> Bool {
        hypot(a.x - b.x, a.y - b.y) < a.r + b.r + gap - 1e-9
    }

    struct Point: Equatable, Sendable {
        var x: Double
        var y: Double
    }

    /// Settles circles from their current centers (unit space): overlapping circles push each other apart, the
    /// smaller one moving more, while a pull toward the middle keeps the cluster tight. Starting from the previous
    /// arrangement, a change only moves the neighbours, instead of reshuffling the map. A wide box (`aspect` > 1)
    /// pulls harder vertically, so the cluster spreads sideways.
    static func relax(_ centers: [Point], radii: [Double], aspect: Double, gap: Double = 0.05, iterations: Int = 600) -> [Point] {
        var points = centers
        let count = points.count
        guard count > 1 else { return points }
        func separate() {
            for i in 0..<count {
                for j in (i + 1)..<count {
                    var dx = points[j].x - points[i].x, dy = points[j].y - points[i].y
                    var distance = hypot(dx, dy)
                    let minimum = radii[i] + radii[j] + gap
                    guard distance < minimum else { continue }
                    if distance < 1e-6 { dx = 0.01 * Double(j - i); dy = 0.01; distance = hypot(dx, dy) }
                    let overlap = minimum - distance, total = radii[i] + radii[j]
                    let ux = dx / distance, uy = dy / distance
                    points[i].x -= ux * overlap * radii[j] / total
                    points[i].y -= uy * overlap * radii[j] / total
                    points[j].x += ux * overlap * radii[i] / total
                    points[j].y += uy * overlap * radii[i] / total
                }
            }
        }
        for _ in 0..<iterations {
            // Pull toward the cluster's own middle: the result does not depend on where it sits.
            let midX = points.map(\.x).reduce(0, +) / Double(count)
            let midY = points.map(\.y).reduce(0, +) / Double(count)
            for i in 0..<count {
                points[i].x -= (points[i].x - midX) * 0.012
                points[i].y -= (points[i].y - midY) * 0.012 * max(1, aspect)
            }
            separate()
        }
        // Gravity off: clear what overlap is left.
        for _ in 0..<80 { separate() }
        // Unequal pushes slide the whole cluster a little each time: put its middle back at the origin.
        let midX = points.map(\.x).reduce(0, +) / Double(count)
        let midY = points.map(\.y).reduce(0, +) / Double(count)
        return points.map { Point(x: $0.x - midX, y: $0.y - midY) }
    }

    /// Scales and centers unit-space circles into a `width` × `height` box.
    static func fit(_ centers: [Point], radii: [Double], width: Double, height: Double, padding: Double = 16) -> [Circle] {
        guard !centers.isEmpty, width > 2 * padding, height > 2 * padding else { return [] }
        let minX = zip(centers, radii).map { $0.x - $1 }.min()!, maxX = zip(centers, radii).map { $0.x + $1 }.max()!
        let minY = zip(centers, radii).map { $0.y - $1 }.min()!, maxY = zip(centers, radii).map { $0.y + $1 }.max()!
        let scale = min((width - 2 * padding) / (maxX - minX), (height - 2 * padding) / (maxY - minY))
        let midX = (minX + maxX) / 2, midY = (minY + maxY) / 2
        return zip(centers, radii).map { center, r in
            Circle(x: (center.x - midX) * scale + width / 2, y: (center.y - midY) * scale + height / 2, r: r * scale)
        }
    }
}
