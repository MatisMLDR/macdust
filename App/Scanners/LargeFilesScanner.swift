import CryptoKit
import Darwin
import Foundation

/// The user's own big files. Only Downloads gives items to clean, always to the Trash: files forgotten there and exact
/// copies of another file. Big files elsewhere (Documents, Movies…), folders of a project that Git does not keep
/// (recordings, source pictures) and the libraries apps manage are shown with where they are and how to shrink them:
/// MacDust never deletes there.
/// Read only with Full Disk Access: otherwise macOS would ask for each folder mid-scan.
nonisolated struct LargeFilesScanner: CategoryScanner {
    let category = CategoryID.largeFiles
    static let forgottenSize: Int64 = 100_000_000
    static let duplicateSize: Int64 = 1_000_000
    static let bigSize: Int64 = 500_000_000
    static let bigFolderSize: Int64 = 1_000_000_000

    struct File: Sendable, Hashable {
        let path: String
        let id: FileID
        let length: Int64
        /// Blocks on disk: 0 for a file that is only in iCloud.
        let allocated: Int64
        let modified: Date
        let created: Date

        var stamp: FileStamp { FileStamp(id: id, length: length, modified: modified) }
    }

    /// Weights, on the "AI models" page.
    static let modelExtensions: Set<String> = ["gguf", "safetensors", "ggml", "onnx", "pt", "pth", "ckpt", "mlmodelc", "mlpackage", "npz"]

    func scan(_ context: ScanContext) async -> ScanReport {
        var report = ScanReport()
        var candidates = soundLibraries()
        if context.fullDiskAccess {
            candidates += await downloads(context)
            candidates += await bigFiles(context)
            candidates += await foldersOutsideGit(context)
            candidates += libraries(context)
        } else {
            report.notices.append(Notice(text: String(localized: "Your large files, duplicates and libraries are listed only with Full Disk Access."),
                                         actionTitle: String(localized: "Open Full Disk Access"), action: .openFullDiskAccess))
        }
        report.items = await Measure.items(candidates)
        return report
    }

    // MARK: Walk

    /// Folders not entered: they belong to an app or a project, whose own page covers them.
    static let bundleExtensions: Set<String> = PathGuard.libraryExtensions.union(ArtifactRules.skippedExtensions).union([
        "pkg", "mpkg", "download", "theater", "tvlibrary", "rtfd", "pages", "numbers", "key", "sparsebundle", "utm", "pvm", "vmwarevm",
    ])

    /// Regular files of `minimum` bytes or more under `root`, `depth` levels down. Never follows a link, never enters a
    /// bundle, a hidden folder, a project (a folder holding `.git` or a project file) or a folder that is only in
    /// iCloud, and never lists a file that is: reading either would download it. Reads `limit` entries at most.
    /// `scriptsMakeProject`: a folder with a lone `.py` counts as a project too.
    static func files(in root: String, minimum: Int64, depth: Int, limit: Int = 300_000, scriptsMakeProject: Bool = true,
                      skip: (String) -> Bool = { _ in false }) -> [File] {
        var found: [File] = []
        var stack = [(root, 1)]
        var read = 0
        while let (dir, level) = stack.popLast(), read < limit, !Task.isCancelled {
            let entries = DiskUsage.entries(dir)
            if dir != root, isProject(entries, scriptsCount: scriptsMakeProject) { continue }
            for name in entries where !name.hasPrefix(".") {
                read += 1
                let path = dir + "/" + name
                var st = stat()
                guard lstat(path, &st) == 0, st.st_flags & UInt32(SF_DATALESS) == 0, !skip(path) else { continue }
                switch st.st_mode & S_IFMT {
                case S_IFDIR:
                    let ext = (name as NSString).pathExtension.lowercased()
                    guard level < depth, !bundleExtensions.contains(ext), !isDocument(ext), !ArtifactRules.skipped.contains(name)
                    else { continue }
                    stack.append((path, level + 1))
                case S_IFREG:
                    let allocated = Int64(st.st_blocks) * 512
                    guard min(Int64(st.st_size), allocated) >= minimum else { continue }
                    found.append(File(path: path, id: FileID(device: st.st_dev, inode: st.st_ino), length: Int64(st.st_size), allocated: allocated,
                                      modified: Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec)),
                                      created: Date(timeIntervalSince1970: TimeInterval(st.st_birthtimespec.tv_sec))))
                default: continue
                }
            }
        }
        return found.sorted { $0.path < $1.path }
    }

    /// A folder with an extension is most often a document (`Novel.scriv`); `v1.2` and `1. Rushes` are not.
    static func isDocument(_ folderExtension: String) -> Bool {
        folderExtension.contains(where: \.isLetter) && folderExtension.allSatisfy { $0.isLetter || $0.isNumber }
    }

    /// `scriptsCount` false: a script beside films (`cut.py`) does not make their folder a project. In Downloads it does: a
    /// file there may be what the script reads.
    static func isProject(_ entries: [String], scriptsCount: Bool = true) -> Bool {
        let patterns = scriptsCount ? ProjectArtifactScanner.markerPatterns : ProjectArtifactScanner.markerPatterns.subtracting(["*.py"])
        return entries.contains { name in name == ".git" || patterns.contains { ArtifactRules.matches($0, name) } }
    }

    // MARK: Downloads

    private func downloads(_ context: ScanContext) async -> [Candidate] {
        let root = context.path("Downloads")
        let skip: @Sendable (String) -> Bool = { path in
            let ext = (path as NSString).pathExtension.lowercased()
            // Installers and unfinished downloads are on the "Installers & backups" page.
            return context.isExcluded(path) || FilesScanner.installerExtensions.contains(ext) || FilesScanner.unfinishedExtensions.contains(ext)
                || Self.modelExtensions.contains(ext)
        }
        let files = await Parallel.run { Self.files(in: root, minimum: Self.duplicateSize, depth: 5, skip: skip) }
        let duplicates = await Self.duplicates(files, root: root)
        // The copy that stays is not offered as a forgotten download too: both could go together.
        let listed = Set(duplicates.flatMap { [$0.kept] + $0.copies }.map(\.path))
        let cutoff = context.now.addingTimeInterval(-Double(context.staleDays) * 86_400)
        var candidates = duplicates.map { group in
            let all = [group.kept] + group.copies
            return Candidate(id: "large.duplicate:\(group.kept.path)", category: category,
                             title: (group.kept.path as NSString).lastPathComponent, paths: group.copies.map(\.path), safety: .caution,
                             detail: group.copies.map { DisplayPath.tilde($0.path, home: context.home) }.joined(separator: ", "),
                             group: String(localized: "Duplicates in Downloads"),
                             note: String(localized: "\(group.copies.count) copy(ies) with the same contents. \(DisplayPath.tilde(group.kept.path, home: context.home)) stays. Goes to the Trash."),
                             badges: [String(localized: "Duplicate")], roots: [root], markers: [group.kept.path],
                             unchanged: Dictionary(all.map { ($0.path, $0.stamp) }, uniquingKeysWith: { a, _ in a }))
        }
        candidates += files.filter { $0.allocated >= Self.forgottenSize && !listed.contains($0.path) }.compactMap { file in
            // A film downloaded last year and watched yesterday is not forgotten, nor is an old file copied here today
            // (a copy or a zip keeps old dates).
            let added = try? URL(fileURLWithPath: file.path).resourceValues(forKeys: [.addedToDirectoryDateKey]).addedToDirectoryDate
            let used = [file.modified, file.created, ApplicationsScanner.usage(of: file.path).lastOpened, added]
                .compactMap { $0 }.max() ?? file.modified
            guard used < cutoff else { return nil }
            return Candidate(id: "large.download:\(file.path)", category: category, title: (file.path as NSString).lastPathComponent,
                             paths: [file.path], safety: .caution, detail: DisplayPath.tilde(file.path, home: context.home),
                             group: String(localized: "Forgotten downloads"),
                             note: String(localized: "Not opened for \(Dates.daysSince(used, now: context.now)) days. Check that it is not your only copy. Goes to the Trash."),
                             roots: [root], lastUsed: used, unchanged: [file.path: file.stamp])
        }
        return candidates
    }

    struct Duplicates: Sendable, Equatable {
        let kept: File
        let copies: [File]
    }

    /// Files with the same contents: same length, then the same first and last 64 KB, then the same SHA-256 of the
    /// whole file. Two names of one file (hard links) are not copies: deleting one frees nothing.
    /// Only a loose file goes: one right in `root`, or `film (1).mov` beside `film.mov`. The same file in two folders
    /// (two versions of a game, an unzipped project) is needed in both.
    static func duplicates(_ files: [File], root: String) async -> [Duplicates] {
        var seen: Set<FileID> = []
        let distinct = files.filter { seen.insert($0.id).inserted }
        let sameLength = Dictionary(grouping: distinct, by: \.length).values.filter { $0.count > 1 }.flatMap { $0 }
        let edges = await Parallel.map(sameLength) { ($0, digest($0, edgesOnly: true)) }
        let sameEdges = Dictionary(grouping: edges.filter { $0.1 != nil }) { "\($0.0.length):\($0.1!)" }.values.filter { $0.count > 1 }
            .flatMap { $0.map(\.0) }
        let whole = await Parallel.map(sameEdges) { ($0, digest($0, edgesOnly: false)) }
        return Dictionary(grouping: whole.filter { $0.1 != nil }) { "\($0.0.length):\($0.1!)" }.values.filter { $0.count > 1 }.compactMap { group in
            let ordered = group.map(\.0).sorted { isOriginal($0, before: $1, root: root) }
            let keptFolder = (ordered[0].path as NSString).deletingLastPathComponent
            let copies = ordered.dropFirst().filter { file in
                let folder = (file.path as NSString).deletingLastPathComponent
                return folder == root || (folder == keptFolder && hasCopyName(file.path))
            }
            return copies.isEmpty ? nil : Duplicates(kept: ordered[0], copies: Array(copies))
        }.sorted { $0.kept.path < $1.kept.path }
    }

    /// The copy that stays: one the user put in a folder, else one without a copy's name (`report (1).pdf`, a folder
    /// `Trip copy`), else the oldest.
    static func isOriginal(_ a: File, before b: File, root: String) -> Bool {
        func isLoose(_ file: File) -> Bool { (file.path as NSString).deletingLastPathComponent == root }
        func isCopy(_ file: File) -> Bool { file.path.dropFirst(root.count).split(separator: "/").contains { hasCopyName(String($0)) } }
        if isLoose(a) != isLoose(b) { return !isLoose(a) }
        if isCopy(a) != isCopy(b) { return !isCopy(a) }
        if a.created != b.created { return a.created < b.created }
        return a.path < b.path
    }

    static func hasCopyName(_ path: String) -> Bool {
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()
        return stem.range(of: #"(\(\d+\)|[ -](copy|copie)( \d+)?)$"#, options: .regularExpression) != nil
    }

    /// SHA-256 of a file, or of its first and last 64 KB. nil when it cannot be read whole, or changed meanwhile.
    static func digest(_ file: File, edgesOnly: Bool) -> String? {
        guard let handle = FileHandle(forReadingAtPath: file.path) else { return nil }
        defer { try? handle.close() }
        // A big file read once has no place in the system's file cache.
        _ = fcntl(handle.fileDescriptor, F_NOCACHE, 1)
        var hash = SHA256()
        var total: Int64 = 0
        do {
            if edgesOnly {
                let edge = 65_536
                hash.update(data: try handle.read(upToCount: edge) ?? Data())
                if file.length > Int64(edge) {
                    try handle.seek(toOffset: UInt64(max(Int64(edge), file.length - Int64(edge))))
                    hash.update(data: try handle.read(upToCount: edge) ?? Data())
                }
            } else {
                while let chunk = try autoreleasepool(invoking: { try handle.read(upToCount: 4_194_304) }), !chunk.isEmpty {
                    hash.update(data: chunk)
                    total += Int64(chunk.count)
                }
                guard total == file.length, let now = DiskUsage.info(file.path), now.id == file.id, now.modified == file.modified
                else { return nil }
            }
        } catch { return nil }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Elsewhere (shown only)

    /// Files of 500 MB or more in the visible folders of the home folder. AI models have their own page.
    private func bigFiles(_ context: ScanContext) async -> [Candidate] {
        let skipped: Set<String> = ["Library", "Applications", "Downloads", "Public"]
        let roots = DiskUsage.entries(context.home).filter { !$0.hasPrefix(".") && !skipped.contains($0) }.map(context.path)
            .filter { DiskUsage.isDirectory($0) && !context.isExcluded($0) }
        // Listed whole with the libraries.
        let libraries = [context.path("Music/Music"), context.path("Movies/TV")]
        let skip: @Sendable (String) -> Bool = {
            context.isExcluded($0) || libraries.contains($0) || Self.modelExtensions.contains(($0 as NSString).pathExtension.lowercased())
        }
        return await Parallel.map(roots) { Self.files(in: $0, minimum: Self.bigSize, depth: 8, scriptsMakeProject: false, skip: skip) }.flatMap { $0 }.map { file in
            let opened = ApplicationsScanner.usage(of: file.path).lastOpened
            return Candidate(id: "large.file:\(file.path)", category: category, title: (file.path as NSString).lastPathComponent,
                             paths: [file.path], safety: .caution, method: .none, detail: DisplayPath.tilde(file.path, home: context.home),
                             group: String(localized: "Big files in your folders"),
                             note: String(localized: "One of your own files: MacDust only shows where it is. Move it to another disk, or to the Trash in the Finder."),
                             lastUsed: [file.modified, opened].compactMap { $0 }.max())
        }
    }

    /// Folders of 1 GB or more in the user's projects that Git ignores or was never told of, and that no other page lists:
    /// recordings, source pictures, renders. Often the only copy.
    private func foldersOutsideGit(_ context: ScanContext) async -> [Candidate] {
        let walks = await Parallel.map(ProjectArtifactScanner.validRoots(context)) { ProjectArtifactScanner().explore($0, context: context) }
        let repositories = walks.flatMap(\.repositories)
        // A `__pycache__` in a folder of films is not worth cutting it in pieces.
        let small: Set<String> = ["__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache"]
        let listed = walks.flatMap { $0.found.map(\.path) }.filter { !small.contains(($0 as NSString).lastPathComponent) } + repositories
        let folders = await ProjectArtifactScanner.outsideGit(repositories).filter { !context.isExcluded($0) }
        return await Parallel.map(folders) { folder in
            Self.unlisted(folder, listed: listed, context: context)
        }.flatMap { $0 }.map { path, size in
            let repository = repositories.filter { path.hasPrefix($0 + "/") }.max { $0.count < $1.count } ?? ""
            return Candidate(id: "large.folder:\(path)", category: category,
                             title: (repository as NSString).lastPathComponent + path.dropFirst(repository.count), paths: [path],
                             safety: .caution, method: .none, detail: DisplayPath.tilde(path, home: context.home),
                             group: String(localized: "Project folders outside Git"),
                             note: String(localized: "Git does not keep this folder: it may be your only copy. MacDust only shows where it is. Copy what matters to another disk before you delete it in the Finder."),
                             knownSize: size, minSize: Self.bigFolderSize)
        }
    }

    /// `folder` and its size when it is big and holds nothing another page lists (builds, dependencies, AI models, other
    /// repositories); else those of its subfolders that are, so nothing is counted twice.
    static func unlisted(_ folder: String, listed: [String], context: ScanContext, minimum: Int64 = bigFolderSize,
                         minModel: Int64 = ModelFinder.minSize) -> [(path: String, size: Int64)] {
        guard !listed.contains(folder), !context.isExcluded(folder), DiskUsage.isDirectory(folder) else { return [] }
        var inside = listed.filter { $0.hasPrefix(folder + "/") }
        if inside.isEmpty {
            guard let size = DiskUsage.measure(folder)?.exclusive, size >= minimum else { return [] }
            inside = ModelFinder.walk(folder, limit: ModelFinder.visibleDepth, context: context, claimed: [], minFileSize: minModel).map(\.path)
            if inside.isEmpty { return [(folder, size)] }
            if inside.contains(folder) { return [] }
        }
        return DiskUsage.entries(folder).sorted().flatMap {
            unlisted(folder + "/" + $0, listed: inside, context: context, minimum: minimum, minModel: minModel)
        }
    }

    /// What Apple's apps keep, and where to make it smaller: the app's own setting is the only safe way.
    private func libraries(_ context: ScanContext) -> [Candidate] {
        func bundles(_ folder: String, _ ext: String) -> [String] {
            DiskUsage.entries(context.path(folder)).filter { ($0 as NSString).pathExtension.lowercased() == ext }.map { context.path(folder) + "/" + $0 }
        }
        let photos = String(localized: "Your photos. In Photos, Settings › iCloud, choose Optimize Mac Storage, and empty Recently Deleted.")
        let finalCut = String(localized: "A Final Cut Pro library. In Final Cut Pro, File › Delete Generated Library Files removes its render files.")
        let iMovie = String(localized: "An iMovie library. In iMovie, Settings › Delete Render Files, then delete the events you no longer need.")
        var places: [(title: String, path: String, note: String)] = [
            (String(localized: "Messages attachments"), context.path("Library/Messages/Attachments"),
             String(localized: "Photos, videos and files of your conversations. System Settings › General › Storage › Messages lists them by size.")),
            ("Mail", context.path("Library/Mail"),
             String(localized: "Your messages and their attachments. In Mail, Mailbox › Erase Deleted Items and Erase Junk Mail.")),
            (String(localized: "iCloud Drive files on this Mac"), context.path("Library/Mobile Documents"),
             String(localized: "In the Finder, right-click a folder in iCloud Drive › Remove Download: it stays in iCloud.")),
            (String(localized: "Podcasts downloads"), context.path("Library/Group Containers/243LU875E5.groups.com.apple.podcasts"),
             String(localized: "Downloaded episodes. In Podcasts, open Downloaded and remove those you listened to.")),
            (String(localized: "Music files"), context.path("Music/Music"),
             String(localized: "Your music. In Music, select downloaded albums › Remove Download: they stay in iCloud if you subscribe.")),
            (String(localized: "Apple TV downloads"), context.path("Movies/TV"),
             String(localized: "Downloaded films and shows. In the TV app, Library › Downloaded, then Remove Download.")),
        ]
        places += bundles("Pictures", "photoslibrary").map { ((($0 as NSString).lastPathComponent as NSString).deletingPathExtension, $0, photos) }
        places += bundles("Movies", "fcpbundle").map { ((($0 as NSString).lastPathComponent as NSString).deletingPathExtension, $0, finalCut) }
        places += bundles("Movies", "imovielibrary").map { ((($0 as NSString).lastPathComponent as NSString).deletingPathExtension, $0, iMovie) }
        return places.filter { !context.isExcluded($0.path) }.map { place in
            Candidate(id: "large.library:\(place.path)", category: category, title: place.title, paths: [place.path], safety: .caution,
                      method: .none, detail: DisplayPath.tilde(place.path, home: context.home), group: String(localized: "Managed by their app"),
                      note: place.note, minSize: Self.bigSize)
        }
    }

    /// Instruments and loops GarageBand and Logic download, in `/Library`: administrators only.
    private func soundLibraries() -> [Candidate] {
        [Candidate(id: "large.sounds", category: category, title: String(localized: "GarageBand and Logic sounds"),
                   paths: ["/Library/Application Support/GarageBand", "/Library/Application Support/Logic", "/Library/Audio/Apple Loops"],
                   safety: .review, method: .none, group: String(localized: "Managed by their app"),
                   note: String(localized: "Instruments and loops, downloaded again when needed. Logic Pro › Sound Library Manager removes them. If you use neither app, delete these folders in the Finder (it asks for an administrator password)."),
                   minSize: 200_000_000)]
    }
}
