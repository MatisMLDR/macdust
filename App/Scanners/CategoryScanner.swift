import Foundation

nonisolated struct ScanContext: Sendable {
    var home = NSHomeDirectory()
    var projectRoots: [String] = []
    var excludedPaths: [String] = []
    var staleDays = 30
    var transcriptDays = 30
    var fullDiskAccess = false
    var now = Date()

    func path(_ relative: String) -> String { home + "/" + relative }

    func isExcluded(_ path: String) -> Bool {
        excludedPaths.contains { path == $0 || path.hasPrefix($0 + "/") }
    }
}

nonisolated protocol CategoryScanner: Sendable {
    var category: CategoryID { get }
    func scan(_ context: ScanContext) async -> ScanReport
}

nonisolated enum Scanners {
    static let all: [any CategoryScanner] = [
        XcodeScanner(), SimulatorScanner(), AndroidScanner(), DockerScanner(), PackageCacheScanner(), ToolchainScanner(),
        ProjectArtifactScanner(), AppCacheScanner(), AIToolsScanner(), AIModelScanner(), FilesScanner(), LargeFilesScanner(),
        ApplicationsScanner(), TemporaryScanner(), SystemScanner(),
    ]
}

/// An item before its size is measured.
nonisolated struct Candidate: Sendable {
    enum Method: Sendable { case byPolicy, remove, trash, commands([Command]), none }

    var id: String
    var category: CategoryID
    var title: String
    var paths: [String]
    var safety: Safety
    var method: Method = .byPolicy
    var detail: String? = nil
    var group: String? = nil
    var family: ArtifactFamily? = nil
    /// Also gives the group's name.
    var section: ItemSection? = nil
    var note: String? = nil
    var badges: [String] = []
    var blockedBy: AppRef? = nil
    /// Defaults to each path's parent folder.
    var roots: [String]? = nil
    var markers: [String] = []
    var lastUsed: Date? = nil
    /// Measured size replaced by a known one (simctl, brew, docker).
    var knownSize: Int64? = nil
    var minSize: Int64 = 1_000_000
    var sizeIsEstimate = false
    /// Data of a removed app: refused at cleanup if an app with this bundle ID is installed again.
    var absentApp: String? = nil
    /// The user's own files: refused at cleanup if one of these changed since the scan (path: modification date).
    var unchanged: [String: FileStamp]? = nil
}

nonisolated enum Measure {
    /// Measures every candidate in parallel and drops the missing and the tiny ones.
    static func items(_ candidates: [Candidate]) async -> [Item] {
        await Parallel.map(candidates) { item(from: $0) }.compactMap { $0 }
    }

    static func item(from candidate: Candidate) -> Item? {
        var size: Int64 = 0
        var allocated: Int64 = 0
        var present: [String] = []
        var fingerprints: [String: FileID] = [:]
        var newest: Date?
        for path in candidate.paths {
            guard let info = DiskUsage.info(path), !info.isSymlink else { continue }
            present.append(path)
            fingerprints[path] = info.id
            newest = max(newest ?? info.modified, info.modified)
            if candidate.knownSize == nil, let usage = DiskUsage.measure(path) {
                size += usage.exclusive
                allocated += usage.allocated
            }
        }
        let isCommand: Bool
        if case .commands = candidate.method { isCommand = true } else { isCommand = false }
        if let known = candidate.knownSize { size = known; allocated = known }
        if candidate.paths.isEmpty == false, present.isEmpty, !isCommand { return nil }
        guard size >= candidate.minSize else { return nil }

        let action: CleanAction
        switch candidate.method {
        case .byPolicy: action = candidate.safety == .caution ? .trash(present) : .remove(present)
        case .remove: action = .remove(present)
        case .trash: action = .trash(present)
        case .commands(let commands): action = .run(commands)
        case .none: action = .none
        }
        var note = candidate.note
        if allocated > size + 10_000_000, allocated > size * 3 / 2 {
            let shared = String(localized: "\(Bytes.format(allocated - size)) is shared with files elsewhere (hard links or APFS clones) and stays on disk.")
            note = [note, shared].compactMap { $0 }.joined(separator: " ")
        }
        let detail = candidate.detail ?? present.map { DisplayPath.tilde($0) }.first ?? ""
        var item = Item(id: candidate.id, category: candidate.category, title: candidate.title,
                    detail: present.count > 1 && candidate.detail == nil
                        ? detail + String(localized: " and \(present.count - 1) more") : detail,
                    group: candidate.group ?? candidate.section?.title, size: size, lastUsed: candidate.lastUsed ?? newest,
                    safety: candidate.safety, action: action, note: note, badges: candidate.badges,
                    blockedBy: candidate.blockedBy,
                    roots: candidate.roots ?? Array(Set(present.map { ($0 as NSString).deletingLastPathComponent })),
                    fingerprints: fingerprints, markers: candidate.markers, sizeIsEstimate: candidate.sizeIsEstimate)
        item.locations = present
        item.absentApp = candidate.absentApp
        item.family = candidate.family
        item.section = candidate.section
        item.unchanged = candidate.unchanged
        return item
    }

    /// True when something in `path` (the folder itself, or any file or folder inside) changed after `date`. Stops at
    /// the first one; links are not followed.
    static func changed(_ path: String, since date: Date) -> Bool {
        guard let info = DiskUsage.info(path), !info.isSymlink else { return false }
        if info.modified > date { return true }
        guard info.isDirectory else { return false }
        return DiskUsage.entries(path).contains { changed(path + "/" + $0, since: date) }
    }

    /// Child folders of `dir` (no links), full paths.
    static func subdirectories(_ dir: String) -> [String] {
        DiskUsage.entries(dir).filter { !$0.hasPrefix(".") }.map { dir + "/" + $0 }.filter(DiskUsage.isDirectory)
    }
}
