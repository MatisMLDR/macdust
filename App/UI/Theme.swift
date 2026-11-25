import AppKit
import SwiftUI

/// The look: a deep forest green backdrop, frosted panels, orange for what is selected, mint for soft highlights.
enum Theme {
    static let emerald = Color(red: 0.13, green: 0.58, blue: 0.43)   // #21946E
    static let teal = Color(red: 0.10, green: 0.46, blue: 0.50)      // #1A7580
    static let mint = Color(red: 0.55, green: 0.90, blue: 0.72)      // #8CE6B8
    static let orange = Color(red: 1.0, green: 0.55, blue: 0.24)     // #FF8C3D
    static let ember = Color(red: 0.95, green: 0.38, blue: 0.18)     // #F2612E
    static let amber = Color(red: 1.0, green: 0.74, blue: 0.30)      // #FFBD4D
    static let secondaryText = Color.white.opacity(0.66)
    static let tertiaryText = Color.white.opacity(0.42)
    static let panelFill = Color.white.opacity(0.07)
    static let panelStroke = Color.white.opacity(0.12)
    static let rowHighlight = Color.white.opacity(0.14)

    static let accent = LinearGradient(colors: [Color(red: 1.0, green: 0.62, blue: 0.27), Color(red: 0.96, green: 0.42, blue: 0.20)],
                                       startPoint: .leading, endPoint: .trailing)
    static let tile = LinearGradient(colors: [Color(red: 0.36, green: 0.84, blue: 0.62), Color(red: 0.10, green: 0.52, blue: 0.42)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
    static let windowColor = NSColor(red: 0.04, green: 0.14, blue: 0.11, alpha: 1)

    /// Fraunces (`App/Fonts`, SIL Open Font License) at its softest: rounded serifs, like the bubbles.
    /// For titles only; SF stays for everything else. Falls back to the system serif if the file is missing.
    static func display(_ size: CGFloat, weight: Double = 600) -> Font {
        guard let descriptor = frauncesDescriptor else { return .system(size: size, weight: .semibold, design: .serif) }
        let axes: [String: Double] = ["wght": weight, "opsz": min(max(size, 9), 144), "SOFT": 100, "WONK": 0]
        let variation = Dictionary(uniqueKeysWithValues: axes.map { tag, value in
            (NSNumber(value: tag.utf8.reduce(0) { $0 << 8 | UInt32($1) }), NSNumber(value: value))
        })
        let varied = CTFontDescriptorCreateCopyWithAttributes(descriptor, [kCTFontVariationAttribute: variation] as CFDictionary)
        return Font(CTFontCreateWithFontDescriptor(varied, size, nil))
    }

    /// Read from the file, not registered: the variation axes are set per size.
    private static let frauncesDescriptor: CTFontDescriptor? = Bundle.main.url(forResource: "Fraunces", withExtension: "ttf")
        .flatMap { (CTFontManagerCreateFontDescriptorsFromURL($0 as CFURL) as? [CTFontDescriptor])?.first }
}

/// A still mesh of forest greens, teal and a warm ember corner, under a fine dot grid: the glass has something to bend.
/// `holes` are the global frames of the bubble maps: each draws its own dots, on the same lattice, so its glass can bend them.
/// `field` is the area the dots' vignette follows (the window, in global coordinates); without it, the background's own frame.
struct AppBackground: View {
    var holes: [CGRect] = []
    var field: CGRect? = nil

    private static let colors: [Color] = [
        Color(red: 0.03, green: 0.12, blue: 0.10), Color(red: 0.05, green: 0.22, blue: 0.18), Color(red: 0.05, green: 0.27, blue: 0.30),
        Color(red: 0.08, green: 0.38, blue: 0.28), Color(red: 0.04, green: 0.17, blue: 0.14), Color(red: 0.10, green: 0.42, blue: 0.33),
        Color(red: 0.04, green: 0.15, blue: 0.12), Color(red: 0.42, green: 0.20, blue: 0.08), Color(red: 0.78, green: 0.36, blue: 0.14),
    ]
    private static let points: [SIMD2<Float>] = [
        [0, 0], [0.52, 0], [1, 0],
        [0, 0.58], [0.6, 0.46], [1, 0.42],
        [0, 1], [0.44, 1], [1, 1],
    ]

    var body: some View {
        ZStack {
            MeshGradient(width: 3, height: 3, points: Self.points, colors: Self.colors, smoothsColors: true)
            GeometryReader { geometry in
                let frame = geometry.frame(in: .global)
                DotGrid(frame: frame, field: field ?? frame, holes: holes)
            }
        }
        .ignoresSafeArea()
    }
}

extension EnvironmentValues {
    /// The window's frame in global coordinates, for the dots' vignette. Set by `RootView`.
    @Entry var dotField: CGRect? = nil
}

/// The global frames of the bubble maps on screen: the background leaves their dots to them.
struct DotHolesKey: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value += nextValue() }
}

/// A fine grid of dots on one lattice for the whole window: straight lines of points make the bending of the glass obvious.
/// Sharp and full under the bubbles (right of `sharpFrom`); toward the left edge of `field` (the window) they blur and
/// fade, and they dim a little at its other edges. Computed in global coordinates, like the lattice. A dot that fits wholly in a hole (blur included) is left to that hole's
/// bubble map, which draws only those (`wholeOnly`), so the two meet without a seam or a doubled dot.
struct DotGrid: View {
    static let step: CGFloat = 14
    static let radius: CGFloat = 1.2
    static let maxBlur: CGFloat = 2.0
    /// Distance from the window's left edge where dots are sharp again: past the rail and the 400 pt list column.
    static let sharpFrom: CGFloat = 480
    /// How far a blurred dot reaches from its centre.
    private static let reach = radius + maxBlur * 3
    private static let opacity = 0.28
    /// Blur steps (the first is sharp) and opacity steps: dots are filled one path per pair.
    private static let bands = 6
    private static let levels = 24
    /// The canvas's frame in global coordinates: it places the canvas on the shared lattice.
    let frame: CGRect
    let field: CGRect
    var holes: [CGRect] = []
    var wholeOnly = false

    var body: some View {
        Canvas { context, _ in
            for (band, paths) in dots().enumerated() where paths.contains(where: { !$0.isEmpty }) {
                context.drawLayer { layer in
                    if band > 0 { layer.addFilter(.blur(radius: Self.maxBlur * CGFloat(band) / CGFloat(Self.bands - 1))) }
                    for (level, path) in paths.enumerated() where !path.isEmpty {
                        layer.fill(path, with: .color(.white.opacity(Self.opacity * Double(level) / Double(Self.levels))))
                    }
                }
            }
        }
        .frame(width: frame.width, height: frame.height)
    }

    private static func smoothstep(_ low: Double, _ high: Double, _ x: Double) -> Double {
        let t = min(max((x - low) / (high - low), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// Blur, from 0 (sharp, right of `sharpFrom`) to 1 (`maxBlur`, the left edge).
    static func softness(_ point: CGPoint, in field: CGRect) -> Double {
        guard field.width > 0 else { return 0 }
        return 1 - smoothstep(60, sharpFrom, point.x - field.minX)
    }

    /// Opacity: 1 under the bubbles, down to a quarter at the left edge, a little lower along the other edges.
    static func vignette(_ point: CGPoint, in field: CGRect) -> Double {
        guard field.width > 0, field.height > 0 else { return 1 }
        let edge = min(point.y - field.minY, field.maxY - point.y, field.maxX - point.x)
        return (1 - 0.75 * softness(point, in: field)) * (0.35 + 0.65 * smoothstep(0, 80, edge))
    }

    /// The dots by blur band, then by opacity level.
    private func dots() -> [[Path]] {
        let step = Self.step, r = Self.radius, reach = Self.reach
        let inner = frame.insetBy(dx: reach, dy: reach)
        let insetHoles = holes.map { $0.insetBy(dx: reach, dy: reach) }
        // Global centres sit at step / 2 + k * step; start with the first one whose blur touches the canvas.
        func first(_ start: CGFloat) -> CGFloat { ((start - reach - step / 2) / step).rounded(.up) * step + step / 2 }
        var paths = Array(repeating: Array(repeating: Path(), count: Self.levels + 1), count: Self.bands)
        var x = first(frame.minX)
        while x <= frame.maxX + reach {
            var y = first(frame.minY)
            while y <= frame.maxY + reach {
                let center = CGPoint(x: x, y: y)
                let drawn = wholeOnly ? inner.contains(center) : !insetHoles.contains { $0.contains(center) }
                let level = Int((Self.vignette(center, in: field) * Double(Self.levels)).rounded())
                if drawn, level > 0 {
                    let band = Int((Self.softness(center, in: field) * Double(Self.bands - 1)).rounded())
                    paths[band][level].addEllipse(in: CGRect(x: x - frame.minX - r, y: y - frame.minY - r, width: r * 2, height: r * 2))
                }
                y += step
            }
            x += step
        }
        return paths
    }
}

extension View {
    /// A Liquid Glass panel, darkened a little so text stays readable.
    func glassPanel(cornerRadius: CGFloat = 20) -> some View {
        glassEffect(.regular.tint(Color.black.opacity(0.18)), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

/// The main action: an orange capsule.
struct AccentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white.opacity(isEnabled ? 1 : 0.5))
            .padding(.horizontal, 22)
            .padding(.vertical, 11)
            .background {
                Capsule().fill(isEnabled ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.white.opacity(0.12)))
            }
            .shadow(color: Theme.orange.opacity(isEnabled ? 0.45 : 0), radius: 12, y: 4)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

/// A quieter frosted capsule.
struct GlassButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .medium))
            .foregroundStyle(.white.opacity(isEnabled ? 0.92 : 0.4))
            .padding(.horizontal, compact ? 10 : 16)
            .padding(.vertical, compact ? 5 : 8)
            .background(Capsule().fill(Color.white.opacity(configuration.isPressed ? 0.22 : 0.12)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.12)))
    }
}

/// A rounded checkbox that turns orange when checked.
struct CheckboxStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(configuration.isOn ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.white.opacity(0.1)))
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.white.opacity(configuration.isOn ? 0 : 0.38), lineWidth: 1.2))
                .overlay {
                    if configuration.isOn {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    }
                }
                .frame(width: 18, height: 18)
                .opacity(isEnabled ? 1 : 0.35)
        }
        .buttonStyle(.plain)
    }
}

/// A search field drawn on the frosted panels.
struct GlassSearchField: View {
    @Binding var text: String
    var prompt: LocalizedStringKey = "Search"

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.tertiaryText)
            TextField(prompt, text: $text).textFieldStyle(.plain).foregroundStyle(.white)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.tertiaryText) }
                    .buttonStyle(.plain)
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.08)))
    }
}

/// Makes the window draggable by its background and lets the backdrop run under the title bar.
struct WindowConfigurator: NSViewRepresentable {
    /// Gets the height of the window buttons' centre, from the window's top: the header lines up with it.
    var buttonsCentre: (CGFloat) -> Void = { _ in }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.isMovableByWindowBackground = true
            window.titlebarAppearsTransparent = true
            // An empty unified toolbar makes the title bar taller and lowers the window buttons into its middle,
            // where the header's title sits (`RootView`): less cramped against the top edge than the bare 32 pt bar.
            if window.toolbar == nil {
                window.toolbar = NSToolbar(identifier: "main")
                window.toolbarStyle = .unified
                window.titlebarSeparatorStyle = .none
            }
            window.backgroundColor = Theme.windowColor
            // Measured, not assumed: the top safe area is not the buttons' band (66 pt for a 52 pt band on macOS 26).
            DispatchQueue.main.async {
                guard let button = window.standardWindowButton(.closeButton), let superview = button.superview,
                      let content = window.contentView else { return }
                let frame = superview.convert(button.frame, to: content)
                buttonsCentre(content.isFlipped ? frame.midY : content.bounds.height - frame.midY)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// "A of B used" with the page's reclaimable space and the selection marked in the used part.
struct DiskCard: View {
    @Environment(ScanStore.self) private var store
    var reclaimable: Int64
    var selected: Int64

    var body: some View {
        let total = store.disk?.total ?? 1
        let used = total - (store.disk?.available ?? 0)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(store.volumeName).font(.system(size: 14, weight: .semibold))
                Spacer()
                Text("\(Bytes.format(used)) of \(Bytes.format(total)) used").font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
            }
            GeometryReader { geometry in
                let width = geometry.size.width
                let share = { (bytes: Int64) in width * CGFloat(max(0, bytes)) / CGFloat(max(1, total)) }
                let shownReclaimable = min(reclaimable, used)
                let shownSelected = min(selected, shownReclaimable)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.14))
                    HStack(spacing: 0) {
                        Rectangle().fill(Color.white.opacity(0.85)).frame(width: share(used - shownReclaimable))
                        Rectangle().fill(Theme.mint.opacity(0.7)).frame(width: share(shownReclaimable - shownSelected))
                        Rectangle().fill(Theme.orange).frame(width: share(shownSelected))
                    }
                    .clipShape(Capsule())
                }
            }
            .frame(height: 6)
            .help("Used: \(Bytes.format(used)) · reclaimable here: \(Bytes.format(reclaimable)) · selected: \(Bytes.format(selected))")
        }
        .padding(16)
        .glassPanel()
    }
}

/// The bar at the bottom of a page: an optional control, what is selected, and the main button.
struct SelectionBar<Leading: View, Trailing: View>: View {
    let count: Int
    let size: Int64
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 16) {
            leading
            Spacer()
            if count > 0 {
                HStack(spacing: 12) {
                    Text("\(count) selected").fontWeight(.medium)
                    Rectangle().fill(Color.white.opacity(0.3)).frame(width: 1, height: 16)
                    Text(Bytes.format(size)).fontWeight(.medium).monospacedDigit()
                }
                .font(.system(size: 14))
            }
            trailing
        }
        .frame(height: 48)
    }
}

/// A checkbox with its label, for filters.
struct LabeledCheckboxStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            Toggle("", isOn: configuration.$isOn).toggleStyle(CheckboxStyle())
            configuration.label
        }
        .contentShape(Rectangle())
        .onTapGesture { configuration.isOn.toggle() }
    }
}
