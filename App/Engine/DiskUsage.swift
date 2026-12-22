import Darwin
import Foundation

/// Disk space of a file tree, measured like `du`: symbolic links are not followed,
/// other volumes are not crossed.
nonisolated enum DiskUsage {
    struct Usage: Sendable, Equatable {
        /// Every allocated block, each hard-linked file and each block shared by APFS clones counted once.
        var allocated: Int64
        /// What deleting the tree frees: hard-linked files count only when all their links are inside, blocks shared by
        /// APFS clones (pnpm and bun install by cloning, `cp -c`, Finder copies) only when all the clones are inside.
        var exclusive: Int64
    }

    /// nil when the path is missing or its top cannot be read.
    /// Each folder is read with `getattrlistbulk` (a batch of entries per call, instead of one `lstat` per file), and a
    /// large tree is read by several threads: a CocoaPods spec repo (970,000 folders) takes a fraction of `du`'s 37 s.
    static func measure(_ path: String) -> Usage? {
        var top = stat()
        guard lstat(path, &top) == 0 else { return nil }
        if (top.st_mode & S_IFMT) != S_IFDIR {
            let bytes = Int64(top.st_blocks) * 512
            return Usage(allocated: bytes, exclusive: top.st_nlink > 1 ? 0 : bytes)
        }
        let device = top.st_dev
        var tally = Tally()
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: bulkBufferSize, alignment: 16)
        defer { buffer.deallocate() }
        // Paths as NUL-terminated bytes: a name that is not valid UTF-8 is still opened.
        guard var stack = readFolder(Array(path.utf8CString), device: device, buffer: buffer, tally: &tally) else { return nil }
        // Small trees are read here; once many folders wait, threads share them.
        while let dir = stack.popLast() {
            stack += readFolder(dir, device: device, buffer: buffer, tally: &tally) ?? []
            if stack.count >= parallelThreshold { break }
        }
        guard !stack.isEmpty else { return tally.usage }
        if Task.isCancelled { return nil }

        // Threads of its own: `Measure.items` already fills GCD's pool, which would then run the readers one by one.
        let queue = FolderQueue(stack)
        let tallies = LockedBox([tally])
        let finished = DispatchGroup()
        for _ in 0..<workerCount {
            finished.enter()
            let reader = Thread {
                var local = Tally()
                let buffer = UnsafeMutableRawPointer.allocate(byteCount: bulkBufferSize, alignment: 16)
                while let dir = queue.next() {
                    queue.done(adding: readFolder(dir, device: device, buffer: buffer, tally: &local) ?? [])
                }
                buffer.deallocate()
                tallies.mutate { $0.append(local) }
                finished.leave()
            }
            reader.qualityOfService = .userInitiated
            reader.start()
        }
        finished.wait()
        return tallies.value.reduce(into: Tally()) { $0.merge($1) }.usage
    }

    static let parallelThreshold = 64
    static let workerCount = max(2, min(8, ProcessInfo.processInfo.activeProcessorCount))

    /// Blocks counted so far. Hard-linked files are kept apart, by inode, until every thread is done: a file counts
    /// once in `allocated`, and in `exclusive` only when all its links were seen inside the tree. APFS clones likewise,
    /// by clone family: each file's own blocks count at once, the blocks the family shares once in `allocated`, and
    /// in `exclusive` only when every clone of the family was seen.
    struct Tally {
        struct Linked { var seen: Int; let links: Int; let bytes: Int64 }
        struct Cloned { var seen: Int; let clones: Int; var shared: Int64 }
        var unlinked: Int64 = 0
        var linked: [UInt64: Linked] = [:]
        var cloned: [UInt64: Cloned] = [:]

        mutating func merge(_ other: Tally) {
            unlinked += other.unlinked
            for (inode, file) in other.linked {
                if linked[inode] != nil { linked[inode]!.seen += file.seen } else { linked[inode] = file }
            }
            for (id, family) in other.cloned {
                if cloned[id] != nil {
                    cloned[id]!.seen += family.seen
                    cloned[id]!.shared = max(cloned[id]!.shared, family.shared)
                } else {
                    cloned[id] = family
                }
            }
        }

        /// A file whose blocks other files may share: its own blocks count now, the shared ones with its family.
        mutating func addClone(id: UInt64, clones: Int, bytes: Int64, own: Int64) {
            unlinked += own
            let shared = max(0, bytes - own)
            if cloned[id] != nil {
                cloned[id]!.seen += 1
                cloned[id]!.shared = max(cloned[id]!.shared, shared)
            } else {
                cloned[id] = Cloned(seen: 1, clones: clones, shared: shared)
            }
        }

        var usage: Usage {
            var usage = Usage(allocated: unlinked, exclusive: unlinked)
            for file in linked.values {
                usage.allocated += file.bytes
                if file.seen >= file.links { usage.exclusive += file.bytes }
            }
            for family in cloned.values {
                usage.allocated += family.shared
                if family.seen >= family.clones { usage.exclusive += family.shared }
            }
            return usage
        }
    }

    /// Folders waiting to be read, shared by the threads. A thread waits only while another one is reading (and may
    /// add folders); when none is, the tree is done.
    private final class FolderQueue: @unchecked Sendable {
        private let condition = NSCondition()
        private var stack: [[CChar]]
        private var reading = 0

        init(_ stack: [[CChar]]) { self.stack = stack }

        func next() -> [CChar]? {
            condition.lock()
            defer { condition.unlock() }
            while stack.isEmpty {
                if reading == 0 { return nil }
                condition.wait()
            }
            reading += 1
            return stack.removeLast()
        }

        func done(adding folders: [[CChar]]) {
            condition.lock()
            stack += folders
            reading -= 1
            condition.broadcast()
            condition.unlock()
        }
    }

    /// Counts one folder's own blocks and its files into `tally`, and returns its subfolders. Like `du -x`, a folder on
    /// another volume (a mount point) is neither counted nor entered. nil: the folder cannot be read.
    private static func readFolder(_ dir: [CChar], device: dev_t, buffer: UnsafeMutableRawPointer,
                                   tally: inout Tally) -> [[CChar]]? {
        let fd = dir.withUnsafeBufferPointer { open($0.baseAddress!, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) }
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_dev == device else { return [] }
        tally.unlinked += Int64(info.st_blocks) * 512
        var attributes = bulkAttributes
        var folders: [[CChar]] = []
        var first = true
        while true {
            let count = getattrlistbulk(fd, &attributes, buffer, bulkBufferSize, bulkOptions)
            if count < 0, first { return nil }
            first = false
            if count <= 0 { break }
            var entry = buffer
            for _ in 0..<count {
                let length = Int(entry.loadUnaligned(as: UInt32.self))
                let parsed = parseBulkEntry(entry)
                if parsed.isDirectory {
                    var child = dir
                    child.removeLast()  // NUL
                    child.append(0x2F)  // "/"
                    child += parsed.name
                    child.append(0)
                    folders.append(child)
                } else if parsed.links > 1 {
                    if tally.linked[parsed.inode] != nil {
                        tally.linked[parsed.inode]!.seen += 1
                    } else {
                        tally.linked[parsed.inode] = Tally.Linked(seen: 1, links: parsed.links, bytes: parsed.bytes)
                    }
                } else if let clone = parsed.clone {
                    tally.addClone(id: clone.id, clones: clone.count, bytes: parsed.bytes, own: clone.own)
                } else {
                    tally.unlinked += parsed.bytes
                }
                entry += length
            }
        }
        return folders
    }

    private static let bulkBufferSize = 256 * 1024
    private static let bulkOptions = UInt64(FSOPT_NOFOLLOW) | UInt64(FSOPT_PACK_INVAL_ATTRS) | UInt64(FSOPT_ATTR_CMN_EXTENDED)
    /// Name, type and inode of every entry, and for files their link count and allocated size, and on APFS the blocks
    /// only the file holds, its clone family, whether it may share blocks and how many clones the family has (the
    /// `forkattr` bits are the extended common attributes with `FSOPT_ATTR_CMN_EXTENDED`). With
    /// `FSOPT_PACK_INVAL_ATTRS` every requested attribute is packed, valid or not: the layout is fixed.
    private static var bulkAttributes: attrlist {
        var list = attrlist()
        list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        list.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME)
            | attrgroup_t(ATTR_CMN_OBJTYPE) | attrgroup_t(ATTR_CMN_FILEID)
        list.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT) | attrgroup_t(ATTR_FILE_ALLOCSIZE)
        list.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE) | attrgroup_t(ATTR_CMNEXT_CLONEID)
            | attrgroup_t(ATTR_CMNEXT_EXT_FLAGS) | attrgroup_t(ATTR_CMNEXT_CLONE_REFCNT)
        return list
    }

    /// One `getattrlistbulk` record: length, returned attributes, then the requested ones in bit order.
    private static func parseBulkEntry(_ entry: UnsafeMutableRawPointer)
        -> (name: [CChar], isDirectory: Bool, inode: UInt64, links: Int, bytes: Int64, clone: (id: UInt64, count: Int, own: Int64)?) {
        var field = entry + MemoryLayout<UInt32>.size
        let returned = field.loadUnaligned(as: attribute_set_t.self)
        field += MemoryLayout<attribute_set_t>.size
        let nameReference = field.loadUnaligned(as: attrreference_t.self)
        let namePointer = (field + Int(nameReference.attr_dataoffset)).assumingMemoryBound(to: CChar.self)
        field += MemoryLayout<attrreference_t>.size
        let type = field.loadUnaligned(as: fsobj_type_t.self)
        field += MemoryLayout<fsobj_type_t>.size
        let inode = field.loadUnaligned(as: UInt64.self)
        field += MemoryLayout<UInt64>.size
        let links = field.loadUnaligned(as: UInt32.self)
        field += MemoryLayout<UInt32>.size
        let bytes = field.loadUnaligned(as: off_t.self)
        field += MemoryLayout<off_t>.size
        let own = field.loadUnaligned(as: off_t.self)
        field += MemoryLayout<off_t>.size
        let cloneID = field.loadUnaligned(as: UInt64.self)
        field += MemoryLayout<UInt64>.size
        let flags = field.loadUnaligned(as: UInt64.self)
        field += MemoryLayout<UInt64>.size
        let clones = field.loadUnaligned(as: UInt32.self)
        let isDirectory = type == VDIR.rawValue
        let name = isDirectory ? Array(UnsafeBufferPointer(start: namePointer, count: strlen(namePointer))) : []
        let valid = returned.fileattr
        let extended = returned.forkattr
        let cloneAttributes = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE) | attrgroup_t(ATTR_CMNEXT_CLONEID)
            | attrgroup_t(ATTR_CMNEXT_EXT_FLAGS) | attrgroup_t(ATTR_CMNEXT_CLONE_REFCNT)
        let mayShare = extended & cloneAttributes == cloneAttributes && flags & UInt64(EF_MAY_SHARE_BLOCKS) != 0 && clones > 1
        return (name, isDirectory, inode,
                valid & attrgroup_t(ATTR_FILE_LINKCOUNT) != 0 ? Int(links) : 1,
                valid & attrgroup_t(ATTR_FILE_ALLOCSIZE) != 0 ? Int64(bytes) : 0,
                mayShare ? (cloneID, Int(clones), min(Int64(own), Int64(bytes))) : nil)
    }

    /// Where every mounted volume is attached (the kernel's table; no volume is touched).
    static func mountPoints() -> [String] {
        var mounts: UnsafeMutablePointer<statfs>?
        let count = Int(getmntinfo(&mounts, MNT_NOWAIT))
        guard count > 0, let mounts else { return [] }
        return UnsafeBufferPointer(start: mounts, count: count).map { mount in
            var name = mount.f_mntonname
            return withUnsafeBytes(of: &name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
    }

    /// lstat of a path: identity, kind, modification date and length. Never follows a link.
    struct Info: Sendable {
        let id: FileID
        let isDirectory: Bool
        let isSymlink: Bool
        let modified: Date
        let length: Int64
    }

    static func info(_ path: String) -> Info? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        let kind = st.st_mode & S_IFMT
        let modified = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
        return Info(id: FileID(device: st.st_dev, inode: st.st_ino),
                    isDirectory: kind == S_IFDIR, isSymlink: kind == S_IFLNK, modified: modified,
                    length: Int64(st.st_size))
    }

    /// Files that are only in iCloud (or another cloud provider) stay there: without this, measuring or listing one
    /// would download it. For the whole process, once at launch; reading such a file then fails instead.
    static func neverDownloadCloudFiles() {
        _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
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
