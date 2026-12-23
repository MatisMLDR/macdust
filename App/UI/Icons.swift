import AppKit
import SwiftUI

enum IconSource: Hashable {
    case app(bundleID: String)
    case file(path: String)
    case symbol(String)
}

/// Finder icons for items: the owning app's icon, else the folder's, else a symbol tile. Cached.
enum Icons {
    private static var images: [IconSource: NSImage] = [:]
    private static var missing: Set<IconSource> = []
    private static var bitmaps: [Bitmap: CGImage] = [:]

    private struct Bitmap: Hashable {
        let source: IconSource
        let pixels: Int
    }

    /// Apps that stand for a whole category.
    static let categoryApps: [CategoryID: String] = [
        .xcode: "com.apple.dt.Xcode", .simulators: "com.apple.iphonesimulator", .docker: "com.docker.docker",
        .android: "com.google.android.studio",
    ]

    static func image(_ source: IconSource) -> NSImage? {
        if let image = images[source] { return image }
        if missing.contains(source) { return nil }
        var image: NSImage?
        switch source {
        case .app(let bundleID):
            image = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map { NSWorkspace.shared.icon(forFile: $0.path) }
        case .file(let path):
            image = DiskUsage.exists(path) ? NSWorkspace.shared.icon(forFile: path) : nil
        case .symbol:
            image = nil
        }
        if let image { images[source] = image } else { missing.insert(source) }
        return image
    }

    /// The icon drawn at `pixels` × `pixels` from its best representation. `Image(nsImage:)` would rasterize it at
    /// its default 32 pt size and stretch that, which blurs large icons.
    static func bitmap(_ source: IconSource, pixels: Int) -> CGImage? {
        // Sizes rounded up to 32 px steps, so a resized bubble does not fill the cache.
        let pixels = max(32, (pixels + 31) / 32 * 32)
        let key = Bitmap(source: source, pixels: pixels)
        if let bitmap = bitmaps[key] { return bitmap }
        guard let image = image(source),
              let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
        NSGraphicsContext.restoreGraphicsState()
        let bitmap = context.makeImage()
        bitmaps[key] = bitmap
        return bitmap
    }

    static func source(for item: Item) -> IconSource {
        // Swap files have no icon of their own.
        if item.section == .tempSwap { return .symbol(ItemSection.tempSwap.symbol) }
        if let app = item.blockedBy?.bundleIDs.first, image(.app(bundleID: app)) != nil { return .app(bundleID: app) }
        if let app = categoryApps[item.category], image(.app(bundleID: app)) != nil { return .app(bundleID: app) }
        let paths: [String] = {
            switch item.action {
            case .remove(let paths), .trash(let paths): paths
            // An app or a file only shown keeps its own icon.
            case .none: item.finderPaths
            case .run: []
            }
        }()
        if let path = paths.first, image(.file(path: path)) != nil { return .file(path: path) }
        return .symbol(item.category.symbol)
    }

    static func source(for category: CategoryID) -> IconSource {
        if let app = categoryApps[category], image(.app(bundleID: app)) != nil { return .app(bundleID: app) }
        return .symbol(category.symbol)
    }
}

struct IconView: View {
    let source: IconSource
    var size: CGFloat = 28
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        if let bitmap = Icons.bitmap(source, pixels: Int((size * displayScale).rounded(.up))) {
            Image(decorative: bitmap, scale: displayScale).resizable().interpolation(.high).frame(width: size, height: size)
        } else {
            SymbolTile(symbol: symbolName, size: size)
        }
    }

    private var symbolName: String {
        if case .symbol(let name) = source { return name }
        return "folder"
    }
}

/// An SF Symbol on a mint-to-emerald rounded square.
struct SymbolTile: View {
    let symbol: String
    var size: CGFloat = 28

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(Theme.tile)
            .overlay(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).strokeBorder(Color.white.opacity(0.25)))
            .overlay(Image(systemName: symbol).font(.system(size: size * 0.48, weight: .semibold)).foregroundStyle(.white))
            .frame(width: size * 0.86, height: size * 0.86)
            .frame(width: size, height: size)
    }
}
