import AppKit
import SwiftUI

/// Status colors (good / warning / critical), kept apart from the orange of the selection:
/// always next to an icon and a label.
extension Safety {
    var color: Color {
        switch self {
        case .safe: Color(red: 0x4A / 255, green: 0xDE / 255, blue: 0x80 / 255)
        case .review: Color(red: 0xFA / 255, green: 0xCC / 255, blue: 0x15 / 255)
        case .caution: Color(red: 0xF2 / 255, green: 0x5C / 255, blue: 0x54 / 255)
        }
    }

    var symbol: String {
        switch self {
        case .safe: "checkmark.circle.fill"
        case .review: "exclamationmark.circle.fill"
        case .caution: "exclamationmark.triangle.fill"
        }
    }
}

struct SafetyBadge: View {
    let safety: Safety

    var body: some View {
        Label {
            Text(safety.title).foregroundStyle(Theme.secondaryText)
        } icon: {
            Image(systemName: safety.symbol).foregroundStyle(safety.color)
        }
        .help(safety.explanation)
    }
}

struct Tag: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.white.opacity(0.14)))
            .foregroundStyle(.white.opacity(0.8))
    }
}

struct NoticeView: View {
    let notice: Notice
    @Environment(ScanStore.self) private var store

    /// The notice asks to start Docker and MacDust is waiting for its engine.
    private var startingDocker: Bool {
        store.waitingForDocker && DockerScanner.isEngineDown(notice)
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle.fill").foregroundStyle(Theme.secondaryText)
            Text(notice.text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if startingDocker {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Starting Docker…").font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                }
            } else if let title = notice.actionTitle, let action = notice.action {
                Button(title) { perform(action) }.buttonStyle(GlassButtonStyle(compact: true))
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.07)))
    }

    private func perform(_ action: Notice.Action) {
        switch action {
        case .openApp(let bundleID):
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            // Already open with its engine stopped, the app sends no launch notification: wait here too.
            if DockerScanner.engineApps.contains(bundleID) { store.waitForDocker() }
        case .openFullDiskAccess:
            NSWorkspace.shared.open(FullDiskAccess.settingsURL)
        }
    }
}

struct FullDiskAccessBanner: View {
    @Environment(ScanStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "lock.shield.fill").foregroundStyle(Theme.mint)
                Text("Full Disk Access is off").font(.system(size: 13, weight: .semibold))
            }
            Text("Optional. It lets MacDust measure the Trash, Docker Desktop's disk and sandboxed apps (Telegram, WhatsApp). Without it, those are skipped.")
                .font(.system(size: 11)).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Open Settings") { NSWorkspace.shared.open(FullDiskAccess.settingsURL) }
                    .buttonStyle(GlassButtonStyle(compact: true))
                Button("Check again") { store.scanAll() }.buttonStyle(GlassButtonStyle(compact: true))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(cornerRadius: 16)
    }
}

extension Date {
    var relativeText: String { formatted(.relative(presentation: .named)) }
}

/// Selects files in Finder windows, so they can be checked before a cleanup.
enum Finder {
    static let menuLimit = 25
    /// Each folder opens its own window: more than this would bury the screen.
    static let revealLimit = 12

    static func reveal(_ paths: [String]) {
        let urls = paths.filter { FileManager.default.fileExists(atPath: $0) }.prefix(revealLimit)
            .map { URL(fileURLWithPath: $0) }
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(Array(urls))
    }
}

/// A light activity mark, a thin arc turning: for work that goes on behind results already shown.
struct ThinSpinner: View {
    var size: CGFloat = 12
    @State private var turning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.7)
            .stroke(Color.white.opacity(0.4), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            .frame(width: size, height: size)
            .rotationEffect(.degrees(turning ? 360 : 0))
            .animation(.linear(duration: 1).repeatForever(autoreverses: false), value: turning)
            .onAppear { turning = true }
            .help("Analyzing…")
            .accessibilityLabel(Text("Analyzing…"))
    }
}
