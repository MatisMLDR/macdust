import Observation
import SwiftUI

/// Spring-driven position and size of every bubble. The glass drops and the glass shader both read the bubbles here
/// at the same instant, so the refraction follows the bubbles while they move. Values are pure functions of time
/// (SwiftUI's `Spring`), so nothing is mutated while a frame is drawn.
///
/// Two springs: positions glide (little bounce), sizes are jelly (more bounce), so a bubble that grows,
/// is tapped or is hovered wobbles while its neighbours slide out of the way.
@Observable
final class BubbleMotion {
    typealias Point = AnimatablePair<CGFloat, CGFloat>

    struct Track {
        var bubble: Bubble
        /// Where the layout wants it.
        var base: BubbleLayout.Circle
        var hovered = false
        var leaving = false
        var positionFrom: Point
        var positionTo: Point
        var positionVelocity: Point = .zero
        var positionStart: Date
        var radiusFrom: CGFloat
        var radiusTo: CGFloat
        var radiusVelocity: CGFloat = 0
        var radiusStart: Date
        var checkFrom: CGFloat = 0
        var checkTo: CGFloat = 0
        var checkStart = Date.distantPast
    }

    /// What `layout` depends on: a change here moves the bubbles.
    struct LayoutInput: Equatable {
        var ids: [String]
        var values: [Int64]
        var focusedID: String?
        var size: CGSize
    }

    struct Placed {
        let bubble: Bubble
        let circle: BubbleLayout.Circle
        /// The layout radius: the drop is laid out at this size and scaled to `circle.r`.
        let baseRadius: CGFloat
        /// 0 unchecked, 1 checked, springing (with overshoot) in between: drives the ring in the shader.
        let checked: CGFloat
    }

    private(set) var tracks: [String: Track] = [:]
    /// When the last spring comes to rest: frames are drawn only until then.
    private(set) var settlesAt = Date.distantPast
    /// The bubble under the pointer.
    private(set) var hoveredID: String?
    /// Last settled arrangement in unit space, so the next one starts from it.
    private var unit: [String: BubbleLayout.Point] = [:]

    let glide = Spring(duration: 0.62, bounce: 0.14)
    let jelly = Spring(duration: 0.55, bounce: 0.42)
    static let hoverGrowth: CGFloat = 1.05

    // MARK: Reading

    func position(_ track: Track, at date: Date) -> Point {
        let time = max(0, date.timeIntervalSince(track.positionStart))
        return track.positionFrom + glide.value(target: track.positionTo - track.positionFrom,
                                                initialVelocity: track.positionVelocity, time: time)
    }

    func radius(_ track: Track, at date: Date) -> CGFloat {
        let time = max(0, date.timeIntervalSince(track.radiusStart))
        return max(0, track.radiusFrom + jelly.value(target: track.radiusTo - track.radiusFrom,
                                                     initialVelocity: track.radiusVelocity, time: time))
    }

    private func positionVelocity(_ track: Track, at date: Date) -> Point {
        guard date > track.positionStart else { return track.positionVelocity }
        return glide.velocity(target: track.positionTo - track.positionFrom, initialVelocity: track.positionVelocity,
                              time: date.timeIntervalSince(track.positionStart))
    }

    private func radiusVelocity(_ track: Track, at date: Date) -> CGFloat {
        guard date > track.radiusStart else { return track.radiusVelocity }
        return jelly.velocity(target: track.radiusTo - track.radiusFrom, initialVelocity: track.radiusVelocity,
                              time: date.timeIntervalSince(track.radiusStart))
    }

    /// Every bubble on screen at `date`, leaving ones included, largest last so it draws on top.
    func placed(at date: Date) -> [Placed] {
        tracks.values.map { track in
            let point = position(track, at: date)
            return Placed(bubble: track.bubble, circle: BubbleLayout.Circle(x: point.first, y: point.second, r: radius(track, at: date)),
                          baseRadius: track.base.r, checked: checkAmount(track, at: date))
        }
        .sorted { ($0.baseRadius, $0.bubble.id) < ($1.baseRadius, $1.bubble.id) }
    }

    func checkAmount(_ track: Track, at date: Date) -> CGFloat {
        let time = max(0, date.timeIntervalSince(track.checkStart))
        return track.checkFrom + jelly.value(target: track.checkTo - track.checkFrom, time: time)
    }

    func isMoving(at date: Date) -> Bool { date < settlesAt }
    func isLive(_ id: String) -> Bool { tracks[id].map { !$0.leaving } ?? false }

    // MARK: Changing

    /// New data for the bubbles (checked, focused…). A bubble that gets checked or unchecked wobbles.
    func refresh(_ bubbles: [Bubble], animated: Bool, now: Date = Date()) {
        for bubble in bubbles {
            guard var track = tracks[bubble.id] else { continue }
            let toggled = setData(&track, bubble, animated: animated, now: now)
            tracks[bubble.id] = track
            if toggled, animated { kick(bubble.id, strength: 2.2, now: now) }
        }
    }

    /// Stores a bubble's new data; a change of "checked" springs the ring in or out. True when it changed.
    @discardableResult
    private func setData(_ track: inout Track, _ bubble: Bubble, animated: Bool, now: Date) -> Bool {
        let toggled = track.bubble.checked != bubble.checked
        track.bubble = bubble
        guard toggled else { return false }
        track.checkFrom = animated ? checkAmount(track, at: now) : (bubble.checked ? 1 : 0)
        track.checkTo = bubble.checked ? 1 : 0
        track.checkStart = now
        extend(from: now, jelly)
        return true
    }

    /// Lays the bubbles out from their previous arrangement: the focused one grows by a fifth, the others are pushed
    /// aside by `BubbleLayout.relax` rather than reshuffled; newcomers come in from the edge.
    func layout(_ bubbles: [Bubble], focusedID: String?, size: CGSize, animated: Bool, now: Date = Date()) {
        guard !bubbles.isEmpty, size.width > 40, size.height > 40 else {
            move(bubbles: [], targets: [:], animated: animated, now: now)
            return
        }
        var radii = BubbleLayout.radii(for: bubbles.map { Double($0.value) })
        if let index = bubbles.firstIndex(where: { $0.id == focusedID }) { radii[index] *= 1.22 }
        let padding = 16.0
        let aspect = (size.width - 2 * padding) / (size.height - 2 * padding)
        let known = bubbles.filter { unit[$0.id] != nil }
        let starts: [BubbleLayout.Point]
        if known.isEmpty {
            let order = bubbles.indices.sorted { bubbles[$0].value > bubbles[$1].value }
            starts = BubbleLayout.pack(radii: radii, aspect: aspect, order: order)
        } else {
            let reach = known.map { bubble in unit[bubble.id].map { hypot($0.x, $0.y) } ?? 0 }.max() ?? 1
            starts = bubbles.map { bubble in
                if let point = unit[bubble.id] { return point }
                // A stable angle per id: newcomers enter from their own side.
                let hash = bubble.id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
                let angle = Double(hash) / 0xFFFF * 2 * .pi
                return BubbleLayout.Point(x: cos(angle) * (reach + 1.5) * aspect, y: sin(angle) * (reach + 1.5))
            }
        }
        let settled = BubbleLayout.relax(starts, radii: radii, aspect: aspect)
        unit = Dictionary(zip(bubbles.map(\.id), settled), uniquingKeysWith: { first, _ in first })
        let circles = BubbleLayout.fit(settled, radii: radii, width: size.width, height: size.height, padding: padding)
        move(bubbles: bubbles, targets: Dictionary(zip(bubbles.map(\.id), circles), uniquingKeysWith: { first, _ in first }),
             animated: animated, now: now)
    }

    /// The pointer moved to `point` (map coordinates) or left the map (nil); the bubble under it swells a little.
    /// Found from the circles as drawn now, not from view frames: a drop's `onHover` placed after `.position` covers
    /// the whole map, so the topmost (largest, central) bubble took every hover.
    func hover(at point: CGPoint?, animated: Bool, now: Date = Date()) {
        let hit = point.flatMap { point in
            placed(at: now).last { item in
                isLive(item.bubble.id) && item.circle.r > 6
                    && hypot(point.x - item.circle.x, point.y - item.circle.y) <= item.circle.r
            }?.bubble.id
        }
        guard hit != hoveredID else { return }
        hoveredID = hit
        for (id, var track) in tracks where track.hovered != (id == hit) {
            track.hovered = id == hit
            if !track.leaving { retargetRadius(&track, to: targetRadius(track), animated: animated, now: now) }
            tracks[id] = track
        }
    }

    /// A jelly wobble: the bubble is pushed in and springs back past its size.
    func kick(_ id: String, strength: CGFloat = 3.2, now: Date = Date()) {
        guard var track = tracks[id], !track.leaving else { return }
        let velocity = radiusVelocity(track, at: now) - track.base.r * strength
        retargetRadius(&track, to: targetRadius(track), animated: true, now: now, velocity: velocity)
        tracks[id] = track
    }

    private func targetRadius(_ track: Track) -> CGFloat {
        track.leaving ? 0 : track.base.r * (track.hovered ? Self.hoverGrowth : 1)
    }

    private func retargetRadius(_ track: inout Track, to radius: CGFloat, animated: Bool, now: Date, velocity: CGFloat? = nil) {
        track.radiusFrom = animated ? self.radius(track, at: now) : radius
        track.radiusVelocity = animated ? (velocity ?? radiusVelocity(track, at: now)) : 0
        track.radiusTo = radius
        track.radiusStart = now
        extend(from: now, jelly)
    }

    private func retargetPosition(_ track: inout Track, to point: Point, animated: Bool, now: Date) {
        track.positionFrom = animated ? position(track, at: now) : point
        track.positionVelocity = animated ? positionVelocity(track, at: now) : .zero
        track.positionTo = point
        track.positionStart = now
        extend(from: now, glide)
    }

    /// Moves each bubble from where it is now (keeping its speed) to its new place. New bubbles pop up from a point,
    /// in a short cascade the first time; bubbles that are gone shrink away.
    private func move(bubbles: [Bubble], targets: [String: BubbleLayout.Circle], animated: Bool, now: Date) {
        if !isMoving(at: now) { tracks = tracks.filter { !$0.value.leaving } }
        let firstAppearance = tracks.isEmpty
        var arrival = 0
        for bubble in bubbles.sorted(by: { $0.value > $1.value }) {
            guard let target = targets[bubble.id] else { continue }
            let point = Point(target.x, target.y)
            if var track = tracks[bubble.id] {
                let toggled = setData(&track, bubble, animated: animated, now: now)
                let wasLeaving = track.leaving
                track.leaving = false
                if track.base != target || wasLeaving {
                    track.base = target
                    if track.positionTo != point { retargetPosition(&track, to: point, animated: animated, now: now) }
                    retargetRadius(&track, to: targetRadius(track), animated: animated, now: now)
                }
                if toggled, animated {
                    // Checked or unchecked: a small wobble, on top of any growth.
                    retargetRadius(&track, to: targetRadius(track), animated: true, now: now,
                                   velocity: radiusVelocity(track, at: now) - track.base.r * 2.2)
                }
                tracks[bubble.id] = track
            } else {
                let start = now.addingTimeInterval(animated && firstAppearance ? Double(arrival) * 0.035 : 0)
                arrival += 1
                let checked: CGFloat = bubble.checked ? 1 : 0
                tracks[bubble.id] = Track(bubble: bubble, base: target, positionFrom: point, positionTo: point,
                                          positionStart: start, radiusFrom: animated ? 0 : target.r, radiusTo: target.r,
                                          radiusStart: start, checkFrom: checked, checkTo: checked)
                extend(from: start, jelly)
            }
        }
        for (id, track) in tracks where targets[id] == nil && !track.leaving {
            var leaving = track
            leaving.leaving = true
            retargetRadius(&leaving, to: 0, animated: animated, now: now)
            tracks[id] = leaving
        }
    }

    private func extend(from start: Date, _ spring: Spring) {
        settlesAt = max(settlesAt, start.addingTimeInterval(spring.settlingDuration))
    }
}
