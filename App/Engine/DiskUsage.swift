import Darwin
import Foundation

/// Disk space of a file tree, measured like `du`: symbolic links are not followed,
/// other volumes are not crossed.
nonisolated enum DiskUsage {
    struct Usage: Sendable, Equatable {
        /// Every allocated block, each hard-linked file counted once.
        var allocated: Int64
        /// What deleting the tree frees: hard-linked files count only when all their links are inside.
        var exclusive: Int64
    }

    /// nil when the path is missing or its top cannot be read.
    static func measure(_ path: String) -> Usage? {
        var top = stat()
        guard lstat(path, &top) == 0 else { return nil }
        if (top.st_mode & S_IFMT) != S_IFDIR {
            let bytes = Int64(top.st_blocks) * 512
            return Usage(allocated: bytes, exclusive: top.st_nlink > 1 ? 0 : bytes)
        }
        guard let cPath = strdup(path) else { return nil }
        defer { free(cPath) }
        var argv: [UnsafeMutablePointer<CChar>?] = [cPath, nil]
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR, nil) else { return nil }
        defer { fts_close(fts) }

        struct Linked { var seen: Int; let links: Int; let bytes: Int64 }
        var linked: [FileID: Linked] = [:]
        var allocated: Int64 = 0
        var exclusive: Int64 = 0
        var topUnreadable = false
        var visited = 0

        while let entry = fts_read(fts) {
            let info = Int32(entry.pointee.fts_info)
            switch info {
            case FTS_D, FTS_F, FTS_SL, FTS_SLNONE, FTS_DEFAULT:
                guard let statp = entry.pointee.fts_statp else { continue }
                let st = statp.pointee
                let bytes = Int64(st.st_blocks) * 512
                if info != FTS_D, st.st_nlink > 1 {
                    let id = FileID(device: st.st_dev, inode: st.st_ino)
                    if var known = linked[id] {
                        known.seen += 1
                        linked[id] = known
                    } else {
                        linked[id] = Linked(seen: 1, links: Int(st.st_nlink), bytes: bytes)
                        allocated += bytes
                    }
                } else {
                    allocated += bytes
                    exclusive += bytes
                }
            case FTS_DNR, FTS_ERR, FTS_NS:
                if entry.pointee.fts_level == 0 { topUnreadable = true }
            default:
                break
            }
            visited += 1
            if visited % 4096 == 0, Task.isCancelled { return nil }
        }
        for file in linked.values where file.seen >= file.links { exclusive += file.bytes }
        return topUnreadable ? nil : Usage(allocated: allocated, exclusive: exclusive)
    }

    /// lstat of a path: identity, kind and modification date. Never follows a link.
    struct Info: Sendable {
        let id: FileID
        let isDirectory: Bool
        let isSymlink: Bool
        let modified: Date
    }

    static func info(_ path: String) -> Info? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        let kind = st.st_mode & S_IFMT
        let modified = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
        return Info(id: FileID(device: st.st_dev, inode: st.st_ino),
                    isDirectory: kind == S_IFDIR, isSymlink: kind == S_IFLNK, modified: modified)
    }

    /// Names in a directory, empty when it cannot be read.
    static func entries(_ path: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
    }

    static func exists(_ path: String) -> Bool { info(path) != nil }

    static func isDirectory(_ path: String) -> Bool {
        guard let info = info(path) else { return false }
        return info.isDirectory && !info.isSymlink
    }

    /// Free space of the volume holding the home folder.
    static func volumeSpace() -> (total: Int64, available: Int64)? {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        guard let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                                             .volumeAvailableCapacityForImportantUsageKey]),
              let total = values.volumeTotalCapacity else { return nil }
        let available = values.volumeAvailableCapacityForImportantUsage ?? Int64(values.volumeAvailableCapacity ?? 0)
        return (Int64(total), available)
    }

    /// The home volume's name ("Macintosh HD").
    static func volumeName() -> String {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        return (try? url.resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName ?? "Macintosh HD"
    }

    /// Strictly free bytes (purgeable space left out): the before/after delta of a cleanup.
    static func freeBytes() -> Int64 {
        var fs = statfs()
        guard statfs(NSHomeDirectory(), &fs) == 0 else { return 0 }
        return Int64(fs.f_bavail) * Int64(fs.f_bsize)
    }
}
