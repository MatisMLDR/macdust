import SwiftUI

struct Bubble: Identifiable, Equatable {
    let id: String
    let title: String
    let value: Int64
    var valueText: String
    let icon: IconSource
    var checked = false
    var focused = false
    var dimmed = false
    /// A section of a page: whether it can go.
    var verdict: Verdict? = nil
}

/// Items as glass drops whose area follows their size. The `liquidGlass` Metal shader draws the glass over a still
/// backdrop (dot grid and light pools, rendered once to an image): contact shadows, lensing, rim light, sheen.
/// Apple's `glassEffect` frosts and dims the backdrop, so it cannot show the lensing; the panels keep it.
/// Positions and sizes come from `BubbleMotion` springs; frames are drawn only while one moves.
struct BubbleMap: View {
    let bubbles: [Bubble]
    /// The focused bubble grows and the others make room for it.
    var focusedID: String? = nil
    var onTap: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dotField) private var dotField
    @State private var motion = BubbleMotion()
    @State private var backdrop: RenderedBackdrop?
    /// Bumped when the springs come to rest, so the timeline can pause again.
    @State private var wake = 0

    struct RenderedBackdrop {
        /// Global frame: the dots follow the window's lattice.
        let frame: CGRect
        /// The vignette's area.
        let field: CGRect
        let image: Image
    }

    /// The largest `limit - 1` values, and one "Other items" bubble for the rest.
    static func top(_ bubbles: [Bubble], limit: Int = 12) -> [Bubble] {
        let sorted = bubbles.sorted { $0.value > $1.value }
        guard sorted.count > limit else { return sorted }
        let rest = sorted.dropFirst(limit - 1)
        let total = rest.reduce(0) { $0 + $1.value }
        let other = Bubble(id: "other", title: String(localized: "Other items"), value: total,
                           valueText: Bytes.format(total), icon: .symbol("ellipsis"),
                           checked: false, focused: false, dimmed: false)
        return Array(sorted.prefix(limit - 1)) + [other]
    }

    var body: some View {
        GeometryReader { geometry in
            let input = BubbleMotion.LayoutInput(ids: bubbles.map(\.id), values: bubbles.map(\.value),
                                                 focusedID: focusedID, size: geometry.size)
            // The backdrop overflows the map by `bleed`, so the light pools fade out instead of being cut at its edges.
            let bleed = StillBackdrop.bleed(for: geometry.size)
            let canvas = Self.grow(geometry.frame(in: .global), by: bleed)
            let field = dotField ?? canvas
            let _ = wake
            TimelineView(.animation(paused: !motion.isMoving(at: Date()))) { context in
                let placed = motion.placed(at: context.date)
                let uniforms = placed.flatMap { item -> [Float] in
                    [Float(item.circle.x + bleed.leading), Float(item.circle.y + bleed.top), Float(item.circle.r), Float(item.checked)]
                }
                let largest = placed.map(\.circle.r).max() ?? 0
                ZStack {
                    Group {
                        if let backdrop, backdrop.frame == canvas, backdrop.field == field {
                            backdrop.image.resizable()
                        } else {
                            Color.clear
                        }
                    }
                    .frame(width: canvas.width, height: canvas.height)
                    .layerEffect(ShaderLibrary.liquidGlass(.floatArray(uniforms)),
                                 maxSampleOffset: CGSize(width: largest * 0.4, height: largest * 0.4))
                    .padding(EdgeInsets(top: -bleed.top, leading: -bleed.leading, bottom: -bleed.bottom, trailing: -bleed.trailing))
                    .allowsHitTesting(false)
                    ForEach(placed, id: \.bubble.id) { item in
                        drop(item)
                    }
                }
                // One hover for the whole map, matched to the circles: see `BubbleMotion.hover(at:)`.
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location): motion.hover(at: location, animated: !reduceMotion)
                    case .ended: motion.hover(at: nil, animated: !reduceMotion)
                    }
                }
                .pointerStyle(motion.hoveredID == nil ? nil : .link)
            }
            .preference(key: DotHolesKey.self, value: [canvas])
            .onAppear {
                renderBackdrop(canvas, field: field, bleed: bleed)
                motion.layout(bubbles, focusedID: focusedID, size: geometry.size, animated: !reduceMotion)
            }
            .onChange(of: [canvas, field]) { renderBackdrop(canvas, field: field, bleed: bleed) }
            .onChange(of: input) { _, newInput in
                motion.layout(bubbles, focusedID: newInput.focusedID, size: newInput.size, animated: !reduceMotion)
            }
            .onChange(of: bubbles) { _, newBubbles in motion.refresh(newBubbles, animated: !reduceMotion) }
            .task(id: motion.settlesAt) {
                let wait = motion.settlesAt.timeIntervalSinceNow
                if wait > 0 { try? await Task.sleep(for: .seconds(wait + 0.05)) }
                if !Task.isCancelled { wake += 1 }
            }
        }
    }

    /// The drop's content is laid out once at its layout size and scaled to its animated size:
    /// text never changes point size mid-animation, so it does not shimmer.
    private func drop(_ item: BubbleMotion.Placed) -> some View {
        let base = max(item.baseRadius, 1)
        let live = motion.isLive(item.bubble.id)
        return GlassDrop(bubble: item.bubble, radius: base)
            .equatable()
            .frame(width: base * 2, height: base * 2)
            // Before `.position`: after it, the tooltip's area would be the whole map.
            .help("\(item.bubble.title): \(item.bubble.valueText)")
            .scaleEffect(item.circle.r / base)
            .position(x: item.circle.x, y: item.circle.y)
            .allowsHitTesting(live && item.circle.r > 6)
            .onTapGesture {
                if !reduceMotion { motion.kick(item.bubble.id) }
                onTap(item.bubble.id)
            }
    }

    private func renderBackdrop(_ canvas: CGRect, field: CGRect, bleed: EdgeInsets) {
        guard canvas.width > 1, canvas.height > 1, canvas != backdrop?.frame || field != backdrop?.field else { return }
        let renderer = ImageRenderer(content: StillBackdrop(canvas: canvas, field: field, bleed: bleed))
        renderer.scale = displayScale
        guard let image = renderer.cgImage else { return }
        backdrop = RenderedBackdrop(frame: canvas, field: field, image: Image(decorative: image, scale: displayScale))
    }

    private static func grow(_ rect: CGRect, by insets: EdgeInsets) -> CGRect {
        CGRect(x: rect.minX - insets.leading, y: rect.minY - insets.top,
               width: rect.width + insets.leading + insets.trailing, height: rect.height + insets.top + insets.bottom)
    }
}

/// What the glass bends: the window's dot grid where it lies wholly in the canvas (`AppBackground` leaves those dots out)
/// and light pools at fixed places in the map. The canvas is the map grown by `bleed`, so no glow is cut.
/// Rendered once per canvas.
private struct StillBackdrop: View {
    /// Global frame of what is drawn.
    let canvas: CGRect
    /// The vignette's area (the window).
    let field: CGRect
    let bleed: EdgeInsets
    private static let blur: CGFloat = 18
    /// Colour, centre (fraction of the area) and diameter (fraction of its shorter side). They never move.
    private static let pools: [(Color, Double, Double, Double)] = [
        (Theme.orange, 0.70, 0.36, 0.36), (Theme.mint, 0.30, 0.24, 0.30), (Theme.teal, 0.58, 0.80, 0.34),
        (Theme.amber, 0.14, 0.70, 0.24), (Theme.emerald, 0.88, 0.74, 0.30), (Theme.ember, 0.46, 0.52, 0.20),
    ]

    /// How far the pools' glow reaches past each side of a map of this size.
    static func bleed(for size: CGSize) -> EdgeInsets {
        let side = min(size.width, size.height)
        var insets = EdgeInsets()
        for pool in pools {
            let reach = side * pool.3 / 2 + blur * 3
            let x = size.width * pool.1, y = size.height * pool.2
            insets.leading = max(insets.leading, reach - x)
            insets.trailing = max(insets.trailing, x + reach - size.width)
            insets.top = max(insets.top, reach - y)
            insets.bottom = max(insets.bottom, y + reach - size.height)
        }
        return EdgeInsets(top: insets.top.rounded(.up), leading: insets.leading.rounded(.up),
                          bottom: insets.bottom.rounded(.up), trailing: insets.trailing.rounded(.up))
    }

    var body: some View {
        let size = CGSize(width: canvas.width - bleed.leading - bleed.trailing, height: canvas.height - bleed.top - bleed.bottom)
        let side = min(size.width, size.height)
        ZStack {
            DotGrid(frame: canvas, field: field, wholeOnly: true)
            ForEach(Array(Self.pools.enumerated()), id: \.offset) { _, pool in
                Circle()
                    .fill(pool.0.opacity(0.8))
                    .frame(width: side * pool.3, height: side * pool.3)
                    .position(x: bleed.leading + size.width * pool.1, y: bleed.top + size.height * pool.2)
                    .blur(radius: Self.blur)
            }
        }
        .frame(width: canvas.width, height: canvas.height)
    }
}

/// Over the shader's glass: the icon, the name and size, and the focus ring. Laid out at the layout radius and
/// flattened once (`drawingGroup`), so scaling it during an animation is a cheap transform.
private struct GlassDrop: View, Equatable {
    let bubble: Bubble
    let radius: CGFloat
    /// From this radius on, the verdict is spelled out; below, only its symbol fits.
    private static let verdictRadius: CGFloat = 84

    var body: some View {
        ZStack {
            Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: 2)
                .opacity(bubble.focused && !bubble.checked ? 1 : 0)
            content.opacity(bubble.dimmed ? 0.55 : 1)
        }
        .drawingGroup()
        .contentShape(Circle())
        .animation(.easeOut(duration: 0.25), value: bubble.focused)
    }

    @ViewBuilder private var content: some View {
        let iconSize = min(72, max(16, radius * 0.6))
        let titleSize = min(15, max(9, radius * 0.14))
        VStack(spacing: max(2, radius * 0.05)) {
            if case .symbol("ellipsis") = bubble.icon {
                Circle().fill(Color.white.opacity(0.5)).frame(width: iconSize * 0.4, height: iconSize * 0.4)
                    .frame(height: iconSize * 0.6)
            } else {
                IconView(source: bubble.icon, size: iconSize)
            }
            Text(bubble.title)
                .font(.system(size: titleSize, weight: .semibold))
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: radius * 1.5)
            if radius > 38 {
                HStack(spacing: titleSize * 0.35) {
                    if let verdict = bubble.verdict, radius <= Self.verdictRadius {
                        Image(systemName: verdict.symbol).foregroundStyle(verdict.color)
                    }
                    Text(bubble.valueText).monospacedDigit()
                }
                .font(.system(size: titleSize, weight: .semibold))
            }
            if let verdict = bubble.verdict, radius > Self.verdictRadius {
                Label { Text(verdict.title) } icon: { Image(systemName: verdict.symbol).foregroundStyle(verdict.color) }
                    .labelStyle(.titleAndIcon)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
            }
        }
        .foregroundStyle(.white)
    }
}
