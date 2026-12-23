import Foundation

/// How much is lost when an item is cleaned.
nonisolated enum Safety: Int, Codable, Sendable, CaseIterable, Comparable {
    /// A cache the owner rebuilds on its own.
    case safe
    /// Rebuilt too, but at a cost: a reinstall, a download, a long build.
    case review
    /// May hold data that cannot be rebuilt: volumes, archives, transcripts, offline music.
    case caution

    static func < (lhs: Safety, rhs: Safety) -> Bool { lhs.rawValue < rhs.rawValue }

    var title: String {
        switch self {
        case .safe: String(localized: "Safe")
        case .review: String(localized: "Check")
        case .caution: String(localized: "Caution")
        }
    }

    var explanation: String {
        switch self {
        case .safe: String(localized: "Rebuilt automatically when needed.")
        case .review: String(localized: "Rebuilt, but it costs a reinstall, a download or a long build.")
        case .caution: String(localized: "May hold data that cannot be rebuilt.")
        }
    }
}

/// What a project artifact is, by what deleting it costs: the Projects page sorts by it beside the project.
nonisolated enum ArtifactFamily: String, Codable, Sendable, CaseIterable {
    /// node_modules, Pods, vendor, virtual environments: a reinstall, often a download.
    case dependencies
    /// build, .build, target, DerivedData…: made again by the next build.
    case builds
    /// dist, out, Wrangler's local state: may hold files the user made or shipped.
    case outputs
    /// .next, __pycache__, .gradle…: rebuilt on their own.
    case caches

    var title: String {
        switch self {
        case .dependencies: String(localized: "Dependencies")
        case .builds: String(localized: "Builds")
        case .outputs: String(localized: "Outputs")
        case .caches: String(localized: "Caches")
        }
    }
}

/// A command line run without a shell: the tool is resolved by `ToolLocator`.
nonisolated struct Command: Sendable, Hashable, Codable {
    var tool: String
    var arguments: [String]
    var timeout: TimeInterval = 900

    init(_ tool: String, _ arguments: [String], timeout: TimeInterval = 900) {
        self.tool = tool
        self.arguments = arguments
        self.timeout = timeout
    }

    var display: String {
        ([tool] + arguments).map { $0.contains(" ") || $0.isEmpty ? "'\($0)'" : $0 }.joined(separator: " ")
    }
}

nonisolated enum CleanAction: Sendable, Hashable, Codable {
    /// Deleted for good once checked by `PathGuard`.
    case remove([String])
    /// Moved to the Trash.
    case trash([String])
    /// The tool's own cleanup commands, run in order.
    case run([Command])
    /// Shown for information only.
    case none

    var isActionable: Bool {
        switch self {
        case .none: false
        case .remove(let paths), .trash(let paths): !paths.isEmpty
        case .run(let commands): !commands.isEmpty
        }
    }

    var methodLabel: String {
        switch self {
        case .remove: String(localized: "Delete")
        case .trash: String(localized: "Move to Trash")
        case .run(let commands): commands.last?.display ?? ""
        case .none: String(localized: "Not cleaned")
        }
    }
}

/// Device and inode, to notice a path replaced between the scan and the cleanup.
nonisolated struct FileID: Sendable, Hashable, Codable {
    let device: Int32
    let inode: UInt64
}

/// What tells a file of the user's is still the one the scan saw.
nonisolated struct FileStamp: Sendable, Hashable, Codable {
    let id: FileID
    let length: Int64
    let modified: Date
}

/// An app that must be closed before its files are touched.
nonisolated struct AppRef: Sendable, Hashable, Codable {
    let name: String
    var bundleIDs: [String] = []
    /// Processes without a bundle (the Android emulator…), matched by their kernel name.
    var processNames: [String] = []
    /// Folders a running program uses: a process whose executable, working folder or a path argument lies inside one
    /// blocks the item (`next dev` run from node_modules, an MCP server from npx's cache, a Gradle daemon).
    var folders: [String] = []

    /// MacDust can ask it to quit: only apps known by their bundle ID.
    var canQuit: Bool { !bundleIDs.isEmpty }
}

nonisolated struct Item: Identifiable, Sendable, Hashable, Codable {
    /// Stable across scans, so a selection survives a rescan.
    let id: String
    let category: CategoryID
    var title: String
    var detail: String
    var group: String? = nil
    /// A second way to sort the items, beside `group`: a project artifact's family.
    var family: ArtifactFamily? = nil
    /// The part of its page it is listed in (Xcode, Simulators, Temporary files).
    var section: ItemSection? = nil
    /// Bytes freed by the cleanup: hard links shared with other folders are left out.
    var size: Int64
    var lastUsed: Date? = nil
    var safety: Safety
    var action: CleanAction
    var note: String? = nil
    var badges: [String] = []
    var blockedBy: AppRef? = nil
    /// Folders the action's paths must stay inside (`PathGuard`).
    var roots: [String] = []
    /// Identity of each path at scan time.
    var fingerprints: [String: FileID] = [:]
    /// Files that must still exist at cleanup time (a project artifact's `package.json`…).
    var markers: [String] = []
    /// The size is an upper bound: the command may free less.
    var sizeIsEstimate = false
    /// Cleanups run by phase, then in list order: a Docker container (0) goes before its image and volumes.
    var cleanupPhase = 0
    /// Where the thing lives on disk, to check it in the Finder: set when a command cleans it (a simulator's folder,
    /// a Compose project); otherwise the action's own paths are used.
    var locations: [String] = []
    /// Data of a removed app: the cleanup is refused if an app with this bundle ID is installed again meanwhile.
    var absentApp: String? = nil
    /// The user's own files (a duplicate and the copy that stays, a forgotten download): their modification dates at
    /// scan time. The cleanup is refused if one of them changed or is gone since.
    var unchanged: [String: FileStamp]? = nil

    /// Shown by "Safe only": rebuilt on its own, and MacDust can clean it.
    var isSafeToClean: Bool { safety == .safe && action.isActionable }

    /// Files and folders the Finder can show for this item.
    var finderPaths: [String] {
        if !locations.isEmpty { return locations }
        switch action {
        case .remove(let paths), .trash(let paths): return paths
        case .run, .none: return []
        }
    }

    /// Sort keys for tables (optional values do not sort).
    var groupName: String { group ?? "" }
    var lastUsedOrder: Date { lastUsed ?? .distantPast }
    var methodOrder: String { action.methodLabel }
}

/// A message shown above a category's table, with an optional button.
nonisolated struct Notice: Sendable, Hashable, Codable {
    enum Action: Sendable, Hashable, Codable {
        case openApp(bundleID: String)
        case openFullDiskAccess
    }

    var text: String
    var actionTitle: String? = nil
    var action: Action? = nil
}

nonisolated struct ScanReport: Sendable, Codable {
    var items: [Item] = []
    var notices: [Notice] = []
}
