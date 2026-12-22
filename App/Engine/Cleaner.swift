import Darwin
import Foundation

nonisolated struct CleanOutcome: Sendable, Identifiable {
    var id: String { itemID }
    let itemID: String
    let ok: Bool
    /// Estimated from the scan: the real total is the disk's before/after delta.
    let freed: Int64
    let message: String
    /// Stop was pressed: the item was left alone (empty message) or interrupted part way.
    var stopped = false
    /// Where the paths moved to the Trash went.
    var trashed: [TrashedPath] = []
}

/// What the running cleanup is doing, for the progress sheet.
nonisolated struct CleanProgress: Sendable, Equatable {
    /// The command running (`$ uv cache clean`) or the path being deleted.
    var step = ""
    var stepNumber = 0
    var stepCount = 0
    /// The last lines the command printed, newest last.
    var lines: [String] = []
    var lastOutput: Date?
    /// Files deleted so far and the space they held (files with other hard links left out, as in `Item.size`).
    var files = 0
    var bytes: Int64 = 0
}

/// Written by the cleaning thread, read by the main actor a few times a second.
nonisolated final class CleanMonitor: Sendable {
    static let keptLines = 6
    private let box = LockedBox(CleanProgress())

    var progress: CleanProgress { box.value }

    func begin(_ step: String, number: Int, of count: Int) {
        box.mutate { $0.step = step; $0.stepNumber = number; $0.stepCount = count }
    }

    func line(_ text: String) {
        // Tools rarely color a pipe, but some do.
        let plain = text.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression)
        box.mutate { progress in
            progress.lines.append(plain)
            if progress.lines.count > Self.keptLines { progress.lines.removeFirst(progress.lines.count - Self.keptLines) }
            progress.lastOutput = Date()
        }
    }

    func deleted(bytes: Int64) { box.mutate { $0.files += 1; $0.bytes += bytes } }
}

/// Executes one item's action after checking every path again.
nonisolated enum Cleaner {
    /// Cancelling the calling task stops it: a running command is interrupted, a folder being deleted is finished,
    /// the paths after it are left alone.
    static func clean(_ item: Item, home: String = NSHomeDirectory(), monitor: CleanMonitor = CleanMonitor()) async
        -> CleanOutcome {
        let outcome: CleanOutcome
        switch item.action {
        case .none:
            outcome = CleanOutcome(itemID: item.id, ok: false, freed: 0, message: "No action for this item.")
        case .remove(let paths), .trash(let paths):
            let toTrash = if case .trash = item.action { true } else { false }
            let stop = LockedBox(false)
            outcome = await withTaskCancellationHandler {
                await Parallel.run { handle(paths, of: item, home: home, toTrash: toTrash, monitor: monitor, stop: stop) }
            } onCancel: {
                stop.value = true
            }
        case .run(let commands):
            outcome = await run(commands, of: item, monitor: monitor)
        }
        // Nothing was touched: no history line.
        if outcome.stopped && outcome.message.isEmpty { return outcome }
        ActivityLog.append(LogEntry(date: Date(), category: item.category.rawValue, title: item.title,
                                    action: describe(item.action), ok: outcome.ok, freed: outcome.freed,
                                    message: outcome.message, trashed: outcome.trashed.isEmpty ? nil : outcome.trashed))
        return outcome
    }

    static func describe(_ action: CleanAction) -> String {
        switch action {
        case .remove(let paths): "delete " + paths.joined(separator: ", ")
        case .trash(let paths): "trash " + paths.joined(separator: ", ")
        case .run(let commands): commands.map(\.display).joined(separator: " && ")
        case .none: "none"
        }
    }

    /// Why a path may not be touched now, or nil when it may.
    static func refusal(_ path: String, of item: Item, home: String) -> String? {
        if case .refused(let reason) = PathGuard.check(path, roots: item.roots, home: home) { return reason }
        guard let info = DiskUsage.info(path) else { return nil }
        if info.isSymlink { return "is a symbolic link" }
        if let scanned = item.fingerprints[path], scanned != info.id { return "replaced since the scan" }
        // An ancestor that is a link would send the deletion elsewhere.
        guard let real = realpath(path, nil) else { return "cannot resolve the path" }
        defer { free(real) }
        if String(cString: real) != path { return "goes through a symbolic link" }
        // FileManager crosses into a volume mounted inside the tree (a disk image, a network share): never.
        if DiskUsage.mountPoints().contains(where: { $0.hasPrefix(path + "/") }) { return "holds a mounted volume" }
        if let reason = changedSinceScan(item) { return reason }
        if let missing = item.markers.first(where: { !DiskUsage.exists($0) }) {
            return "\((missing as NSString).lastPathComponent) is gone: no longer a build folder"
        }
        return nil
    }

    /// A file of the user's that changed or disappeared since the scan: a duplicate edited meanwhile is no duplicate
    /// any more, and a copy may go only while the one that stays is still there.
    static func changedSinceScan(_ item: Item) -> String? {
        for (path, stamp) in item.unchanged ?? [:] {
            let name = (path as NSString).lastPathComponent
            guard let info = DiskUsage.info(path) else {
                // A path of the item itself may be gone already: nothing to do for it.
                if item.finderPaths.contains(path) { continue }
                return "\(name) is gone since the scan"
            }
            if info.isSymlink || FileStamp(id: info.id, length: info.length, modified: info.modified) != stamp { return "\(name) changed since the scan" }
        }
        return nil
    }

    private static func handle(_ paths: [String], of item: Item, home: String, toTrash: Bool, monitor: CleanMonitor,
                               stop: LockedBox<Bool>) -> CleanOutcome {
        var failures: [String] = []
        var done = 0
        var trashed: [TrashedPath] = []
        for (index, path) in paths.enumerated() {
            if stop.value {
                guard index > 0 else { return CleanOutcome(itemID: item.id, ok: false, freed: 0, message: "", stopped: true) }
                let freed = item.size * Int64(done) / Int64(paths.count)
                let left = paths.count - index
                let message = String(localized: "Stopped: \(done) of \(paths.count) done, \(left) left untouched.")
                    + (failures.isEmpty ? "" : "\n" + failures.joined(separator: "\n"))
                return CleanOutcome(itemID: item.id, ok: false, freed: freed, message: message, stopped: true, trashed: trashed)
            }
            monitor.begin(DisplayPath.tilde(path, home: home), number: index + 1, of: paths.count)
            if let reason = refusal(path, of: item, home: home) {
                failures.append("\(path): \(reason)")
                continue
            }
            guard DiskUsage.exists(path) else { done += 1; continue }
            do {
                if toTrash {
                    var resulting: NSURL?
                    try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: &resulting)
                    if let inTrash = resulting?.path { trashed.append(TrashedPath(original: path, trashed: inTrash)) }
                } else {
                    try remove(path, monitor: monitor)
                }
                done += 1
            } catch {
                failures.append("\(path): \(error.localizedDescription)")
            }
        }
        let ok = failures.isEmpty
        let freed = paths.isEmpty ? 0 : item.size * Int64(done) / Int64(paths.count)
        let verb = toTrash ? "Moved to the Trash" : "Deleted"
        let message = ok ? "\(verb): \(done) item(s)." : failures.joined(separator: "\n")
        return CleanOutcome(itemID: item.id, ok: ok, freed: freed, message: message, trashed: trashed)
    }

    /// Deletes a tree. Read-only folders (Go modules, some packages) are made writable first.
    private static func remove(_ path: String, monitor: CleanMonitor) throws {
        // The delegate only counts: it lets every entry go, as FileManager does without one.
        let counter = RemovalCounter(monitor: monitor)
        let manager = FileManager()
        manager.delegate = counter
        try withExtendedLifetime(counter) {
            do {
                try manager.removeItem(atPath: path)
            } catch {
                makeWritable(path)
                try manager.removeItem(atPath: path)
            }
        }
    }

    private static func makeWritable(_ path: String) {
        guard let cPath = strdup(path) else { return }
        defer { free(cPath) }
        var argv: [UnsafeMutablePointer<CChar>?] = [cPath, nil]
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR, nil) else { return }
        defer { fts_close(fts) }
        while let entry = fts_read(fts) {
            guard Int32(entry.pointee.fts_info) == FTS_D, let statp = entry.pointee.fts_statp else { continue }
            let mode = statp.pointee.st_mode
            if mode & S_IWUSR == 0 { chmod(entry.pointee.fts_path, (mode & 0o7777) | S_IWUSR | S_IXUSR) }
        }
    }

    private static func run(_ commands: [Command], of item: Item, monitor: CleanMonitor) async -> CleanOutcome {
        var output: [String] = []
        for (index, command) in commands.enumerated() {
            if Task.isCancelled {
                output.append("Stopped by the user before: $ " + command.display)
                return CleanOutcome(itemID: item.id, ok: false, freed: 0,
                                    message: index == 0 ? "" : output.joined(separator: "\n"), stopped: true)
            }
            monitor.begin("$ " + command.display, number: index + 1, of: commands.count)
            let result = await Shell.run(command) { monitor.line($0) }
            output.append("$ " + command.display + (result.summary.isEmpty ? "" : "\n" + result.summary))
            if result.interrupted {
                output.append("Stopped by the user.")
                return CleanOutcome(itemID: item.id, ok: false, freed: 0, message: output.joined(separator: "\n"),
                                    stopped: true)
            }
            guard result.ok else {
                let reason = result.timedOut ? "timed out" : "exit status \(result.status)"
                output.append("Stopped: \(reason).")
                return CleanOutcome(itemID: item.id, ok: false, freed: 0, message: output.joined(separator: "\n"))
            }
        }
        return CleanOutcome(itemID: item.id, ok: true, freed: item.size, message: output.joined(separator: "\n"))
    }
}

/// Counts the files a recursive removal deletes, as FileManager goes through them.
private nonisolated final class RemovalCounter: NSObject, FileManagerDelegate {
    let monitor: CleanMonitor

    init(monitor: CleanMonitor) { self.monitor = monitor }

    func fileManager(_ fileManager: FileManager, shouldRemoveItemAtPath path: String) -> Bool {
        var st = stat()
        if lstat(path, &st) == 0, st.st_mode & S_IFMT != S_IFDIR {
            // The last link of a file frees its blocks; an earlier one frees nothing.
            monitor.deleted(bytes: st.st_nlink > 1 ? 0 : Int64(st.st_blocks) * 512)
        }
        return true
    }
}
