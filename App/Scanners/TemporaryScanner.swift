import CoreServices
import Darwin
import Foundation

/// What goes away at the next restart: the swap, macOS's temporary folders, and deleted files a running program still
/// holds open. Shown only: a running app may need any of it, and `PathGuard` allows next to nothing in these folders.
nonisolated struct TemporaryScanner: CategoryScanner {
    let category = CategoryID.temporary
    /// Swap files are this path and a number.
    var swapPrefix = Self.kernelSwapPrefix()
    /// Emptied by macOS at every start. Not `/private/var/tmp`, kept between restarts (`man hier`), nor the other
    /// folders beside the user's temporary one: caches stay.
    var folders = ["/private/tmp", PathGuard.SystemTemp.current?.temp].compactMap { $0 }
    var holders: @Sendable () -> [Holder] = { Self.deletedFileHolders() }

    /// Below this, a temporary file or folder is counted with the others in one item.
    static let ownItemSize: Int64 = 20_000_000

    func scan(_ context: ScanContext) async -> ScanReport {
        var report = ScanReport()
        if let swap = swapItem() { report.items.append(swap) }
        report.items += await temporaryItems()
        report.items += holders().filter { $0.bytes >= Self.ownItemSize }.map(heldItem)
        return report
    }

    private func item(_ id: String, _ section: ItemSection, title: String, detail: String, size: Int64, note: String) -> Item {
        var item = Item(id: "temporary." + id, category: category, title: title, detail: detail, group: section.title, size: size,
                        safety: .review, action: .none, note: note)
        item.section = section
        return item
    }

    // MARK: Swap

    static func kernelSwapPrefix() -> String? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        var size = buffer.count
        guard sysctlbyname("vm.swapfileprefix", &buffer, &size, nil, 0) == 0 else { return nil }
        let prefix = buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        return prefix.hasPrefix("/") ? prefix : nil
    }

    /// Bytes of swap holding memory now: the files are larger.
    static func swapInUse() -> Int64? {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        return sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 ? Int64(usage.xsu_used) : nil
    }

    static func swapFiles(prefix: String) -> [String] {
        let folder = (prefix as NSString).deletingLastPathComponent
        let name = (prefix as NSString).lastPathComponent
        return DiskUsage.entries(folder).filter { file in
            let number = file.dropFirst(name.count)
            return file.hasPrefix(name) && !number.isEmpty && number.allSatisfy(\.isNumber)
        }.sorted().map { folder + "/" + $0 }
    }

    private func swapItem() -> Item? {
        let files = swapPrefix.map(Self.swapFiles) ?? []
        let size = files.reduce(Int64(0)) { $0 + (DiskUsage.measure($1)?.allocated ?? 0) }
        guard size > 0 else { return nil }
        let count = String(localized: "\(files.count) file(s)")
        let detail = Self.swapInUse().map { count + " · " + String(localized: "\(Bytes.format(min($0, size))) in use") } ?? count
        var swap = item("swap", .tempSwap, title: ItemSection.tempSwap.title, detail: detail, size: size,
                        note: String(localized: "macOS writes to disk the memory that no longer fits in RAM. A restart empties it, then it fills again as you open apps. Quitting big apps can shrink it before that."))
        swap.locations = files
        return swap
    }

    // MARK: Temporary folders

    private func temporaryItems() async -> [Item] {
        let paths = folders.flatMap { folder in DiskUsage.entries(folder).map { folder + "/" + $0 } }
        let found = await Parallel.map(paths) { path -> (path: String, size: Int64, modified: Date)? in
            guard let info = DiskUsage.info(path), !info.isSymlink, let usage = DiskUsage.measure(path), usage.exclusive > 0 else { return nil }
            return (path, usage.exclusive, info.modified)
        }.compactMap { $0 }
        let note = String(localized: "macOS empties this folder at every restart, and deletes what was not used for 3 days. Move out what you want to keep.")
        var items = found.filter { $0.size >= Self.ownItemSize }.map { entry in
            var item = item("file:" + entry.path, .tempFiles, title: Self.title(of: (entry.path as NSString).lastPathComponent, appName: Self.appName),
                            detail: entry.path, size: entry.size, note: note)
            item.lastUsed = entry.modified
            item.locations = [entry.path]
            return item
        }
        let small = found.filter { $0.size < Self.ownItemSize }
        if !small.isEmpty {
            var rest = item("small", .tempFiles, title: String(localized: "\(small.count) small files and folders"),
                            detail: String(localized: "Less than \(Bytes.format(Self.ownItemSize)) each"),
                            size: small.reduce(0) { $0 + $1.size }, note: note)
            rest.locations = folders
            items.append(rest)
        }
        return items
    }

    /// Whose it is, when its name tells: an installed app's bundle ID, one of macOS's own, Claude Code's `claude-<uid>`.
    static func title(of name: String, appName: (String) -> String?) -> String {
        if name.hasPrefix("claude-"), name.dropFirst("claude-".count).allSatisfy(\.isNumber) { return "Claude Code" }
        guard AppCacheScanner.isBundleIDName(name) else { return name }
        if let app = appName(name) { return app }
        return name.hasPrefix("com.apple.") ? "macOS · " + name.dropFirst("com.apple.".count) : name
    }

    static func appName(bundleID: String) -> String? {
        let urls = LSCopyApplicationURLsForBundleIdentifier(bundleID as CFString, nil)?.takeRetainedValue() as? [URL]
        return urls?.first?.deletingPathExtension().lastPathComponent
    }

    // MARK: Deleted files still open

    /// A program and the deleted files it holds open.
    struct Holder: Sendable, Equatable {
        /// Its app, else its executable.
        var path: String
        var name: String
        var bytes: Int64
        var count: Int
    }

    /// Deleted files take space until the last program using them quits (an app updated while it runs, a log deleted under
    /// a server). The current user's programs only: others do not say what they hold. A file held by several counts once.
    static func deletedFileHolders() -> [Holder] {
        guard let volume = DiskUsage.info(NSHomeDirectory())?.id.device else { return [] }
        var holders: [String: Holder] = [:]
        var seen: Set<FileID> = []
        for process in RunningProcesses.current() {
            for file in LibProc.openFiles(of: process.pid) where file.links == 0 && file.id.device == volume && file.bytes > 0 {
                guard seen.insert(file.id).inserted else { continue }
                let app = ProcessPaths.outermostApp(in: process.path)
                let key = app ?? (process.path.isEmpty ? process.name : process.path)
                let name = app.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
                    ?? ResourceMonitor.processTitle(name: process.name, path: process.path)
                holders[key, default: Holder(path: key, name: name, bytes: 0, count: 0)].bytes += file.bytes
                holders[key]?.count += 1
            }
        }
        return holders.values.sorted { $0.bytes > $1.bytes }
    }

    private func heldItem(_ holder: Holder) -> Item {
        var held = item("open:" + holder.path, .tempOpen, title: holder.name, detail: String(localized: "\(holder.count) deleted file(s) still open"),
                        size: holder.bytes, note: String(localized: "These files are deleted, but this program still uses them. Quit it, or restart, to get the space back."))
        if holder.path.hasPrefix("/") { held.locations = [holder.path] }
        return held
    }
}
