import Foundation

/// Large files people forget: installers left in Downloads, iPhone and iPad backups, device software updates.
/// Downloads and the backups are read only with Full Disk Access: otherwise macOS would ask for access mid-scan.
nonisolated struct FilesScanner: CategoryScanner {
    let category = CategoryID.files
    static let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg", "xip", "ipsw", "iso", "apk", "aab", "ipa"]

    func scan(_ context: ScanContext) async -> ScanReport {
        var report = ScanReport()
        var candidates = softwareUpdates(context)
        candidates += macOSInstallers(context)
        if context.fullDiskAccess {
            candidates += installers(context)
            candidates += unfinishedDownloads(context)
            candidates += backups(context)
            candidates += configuratorFirmware(context)
            candidates += mailAttachments(context)
        } else {
            report.notices.append(Notice(text: String(localized: "Installers in Downloads and iPhone backups are listed only with Full Disk Access."),
                                         actionTitle: String(localized: "Open Full Disk Access"), action: .openFullDiskAccess))
        }
        report.items = await Measure.items(candidates)
        // tmutil may wake a network volume and make macOS ask for access to it: not while one is mounted.
        guard !Self.networkVolumeMounted() else { return report }
        let snapshots = await Shell.run("tmutil", ["listlocalsnapshots", "/"], timeout: 20)
        let count = Self.localSnapshotCount(snapshots.stdout)
        if count.timeMachine > 0 {
            report.notices.append(Notice(text: String(localized: "\(count.timeMachine) local Time Machine snapshot(s) also use space. macOS deletes them when it needs room; to delete them now, run tmutil deletelocalsnapshots / (administrator password).")))
        }
        if count.other > 0 {
            report.notices.append(Notice(text: String(localized: "\(count.other) snapshot(s) made by other backup apps (Carbon Copy Cloner, Synology…) keep deleted files on disk. Remove them in that app.")))
        }
        return report
    }

    /// Snapshot names, one per line: `com.apple.TimeMachine.2026-11-25-101010.local`, and those other backup apps
    /// leave (`com.bombich.ccc.…`). The heading is localized: only bare reverse-DNS names count. Apple's other
    /// snapshots (software update) are left out.
    static func localSnapshotCount(_ output: String) -> (timeMachine: Int, other: Int) {
        var count = (timeMachine: 0, other: 0)
        for line in output.split(separator: "\n") {
            let name = line.trimmingCharacters(in: .whitespaces)
            let parts = name.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count >= 2, parts.allSatisfy({ part in
                !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
            }) else { continue }
            if name.hasPrefix("com.apple.TimeMachine.") { count.timeMachine += 1 } else if !name.hasPrefix("com.apple.") { count.other += 1 }
        }
        return count
    }

    /// True when a volume that is not local (SMB, AFP, NFS, WebDAV) is mounted. Reads the kernel's mount table
    /// without touching any volume (`getmntinfo` keeps the buffer: not freed).
    static func networkVolumeMounted() -> Bool {
        var mounts: UnsafeMutablePointer<statfs>?
        let count = Int(getmntinfo(&mounts, MNT_NOWAIT))
        guard count > 0, let mounts else { return false }
        // An autofs trigger (`/System/Volumes/Data/home`) is not a volume of its own: what it mounts is listed apart.
        return UnsafeBufferPointer(start: mounts, count: count).contains { mount in
            var type = mount.f_fstypename
            let name = withUnsafeBytes(of: &type) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            return (mount.f_flags & UInt32(MNT_LOCAL)) == 0 && name != "autofs"
        }
    }

    static func isInstaller(_ name: String) -> Bool {
        installerExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    /// Installers in Downloads and one folder down. Bundles (`.app`, `.pkg` folders) are not entered.
    private func installers(_ context: ScanContext) -> [Candidate] {
        let downloads = context.path("Downloads")
        var found: [String] = []
        for name in DiskUsage.entries(downloads) where !name.hasPrefix(".") {
            let path = downloads + "/" + name
            if Self.isInstaller(name) { found.append(path); continue }
            guard (name as NSString).pathExtension.isEmpty, DiskUsage.isDirectory(path) else { continue }
            found += DiskUsage.entries(path).filter { !$0.hasPrefix(".") && Self.isInstaller($0) }.map { path + "/" + $0 }
        }
        return found.map { path in
            Candidate(id: "files.installer:\(path)", category: category, title: (path as NSString).lastPathComponent,
                      paths: [path], safety: .caution, detail: DisplayPath.tilde(path, home: context.home),
                      group: String(localized: "Installers in Downloads"),
                      note: String(localized: "A downloaded installer or disk image. Check that it is not the only copy of something you need. Goes to the Trash."),
                      roots: [downloads], minSize: 50_000_000)
        }
    }

    /// `Info.plist` of a device backup: name, model, iOS version, date.
    struct BackupInfo: Sendable {
        var deviceName: String?
        var productType: String?
        var productVersion: String?
        var lastBackup: Date?
    }

    static func backupInfo(plist data: Data) -> BackupInfo {
        let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] ?? [:]
        return BackupInfo(deviceName: plist["Device Name"] as? String ?? plist["Display Name"] as? String,
                          productType: plist["Product Type"] as? String, productVersion: plist["Product Version"] as? String,
                          lastBackup: plist["Last Backup Date"] as? Date)
    }

    private func backups(_ context: ScanContext) -> [Candidate] {
        let root = context.path("Library/Application Support/MobileSync/Backup")
        let folders = Measure.subdirectories(root)
        let infos = folders.map { Self.backupInfo(plist: FileManager.default.contents(atPath: $0 + "/Info.plist") ?? Data()) }
        // The most recent backup of each device is marked: older ones are archives.
        var newest: [String: Date] = [:]
        for info in infos {
            guard let name = info.deviceName, let date = info.lastBackup else { continue }
            newest[name] = max(newest[name] ?? .distantPast, date)
        }
        return zip(folders, infos).map { path, info in
            let manifest = (try? PropertyListSerialization.propertyList(from: FileManager.default.contents(atPath: path + "/Manifest.plist") ?? Data(),
                                                                         format: nil)) as? [String: Any]
            var badges: [String] = []
            if let name = info.deviceName, let date = info.lastBackup, newest[name] == date { badges.append(String(localized: "Most recent")) }
            if manifest?["IsEncrypted"] as? Bool == true { badges.append(String(localized: "Encrypted")) }
            let detail = [info.productType, info.productVersion.map { "iOS \($0)" }].compactMap { $0 }.joined(separator: " · ")
            return Candidate(id: "files.backup:\((path as NSString).lastPathComponent)", category: category,
                             title: info.deviceName ?? (path as NSString).lastPathComponent, paths: [path], safety: .caution,
                             detail: detail.isEmpty ? nil : detail, group: String(localized: "Device backups"),
                             note: String(localized: "A backup made by the Finder. It may be the only copy of that device's data if it is not in iCloud. Goes to the Trash."),
                             badges: badges, roots: [root], lastUsed: info.lastBackup)
        }
    }

    // MARK: macOS installers

    /// `Install macOS <name>.app`, 13 to 17 GB, downloaded by the App Store or `softwareupdate --fetch-full-installer`
    /// and kept after the upgrade. Only Apple's (bundle ID `com.apple.InstallAssistant…`) and two weeks old at least:
    /// one just downloaded is about to be used. To the Trash when the user may move it; otherwise listed with how to.
    private func macOSInstallers(_ context: ScanContext) -> [Candidate] {
        let twoWeeksAgo = context.now.addingTimeInterval(-14 * 86_400)
        return ["/Applications", context.path("Applications")].flatMap { root in
            DiskUsage.entries(root).filter { $0.hasPrefix("Install macOS") && $0.hasSuffix(".app") }.compactMap { name -> Candidate? in
                let app = root + "/" + name
                guard let info = DiskUsage.info(app), !info.isSymlink, info.modified < twoWeeksAgo,
                      let id = NSDictionary(contentsOfFile: app + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String,
                      id.hasPrefix("com.apple.InstallAssistant") else { return nil }
                let movable = access(app, W_OK) == 0 && access(root, W_OK) == 0
                return Candidate(id: "files.macosinstaller:\(app)", category: category, title: (name as NSString).deletingPathExtension,
                                 paths: [app], safety: .caution, method: movable ? .trash : .none,
                                 detail: DisplayPath.tilde(app, home: context.home), group: String(localized: "macOS installers"),
                                 note: movable
                                    ? String(localized: "A full macOS installer, kept after installing. Downloaded again from the App Store when needed. Goes to the Trash.")
                                    : String(localized: "A full macOS installer that belongs to the system: drag it to the Trash in the Finder (it asks for an administrator password)."),
                                 blockedBy: AppRef(name: (name as NSString).deletingPathExtension, bundleIDs: [id]), roots: [root])
            }
        }
    }

    // MARK: Downloads and Mail

    static let unfinishedExtensions: Set<String> = ["crdownload", "part", "download", "opdownload"]

    /// Downloads a browser left unfinished (`.crdownload`, `.part`, Safari's `.download`), untouched for two days:
    /// one in progress or paused today stays.
    private func unfinishedDownloads(_ context: ScanContext) -> [Candidate] {
        let downloads = context.path("Downloads")
        let cutoff = context.now.addingTimeInterval(-2 * 86_400)
        let found = DiskUsage.entries(downloads).filter { !$0.hasPrefix(".") }.flatMap { name -> [String] in
            let path = downloads + "/" + name
            if Self.unfinishedExtensions.contains((name as NSString).pathExtension.lowercased()) { return [path] }
            guard (name as NSString).pathExtension.isEmpty, DiskUsage.isDirectory(path) else { return [] }
            return DiskUsage.entries(path).filter { Self.unfinishedExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
                .map { path + "/" + $0 }
        }.filter { !Measure.changed($0, since: cutoff) }
        return [Candidate(id: "files.unfinished", category: category, title: String(localized: "Unfinished downloads"),
                          paths: found, safety: .review, method: .remove,
                          detail: String(localized: "\(found.count) download(s) in Downloads"), group: String(localized: "Installers in Downloads"),
                          note: String(localized: "Downloads a browser left unfinished, untouched for two days. They can no longer be resumed."),
                          blockedBy: AppRef(name: String(localized: "downloads"), folders: found),
                          roots: Array(Set(found.map { ($0 as NSString).deletingLastPathComponent })))]
    }

    /// Mail saves an attachment in `Mail Downloads/<UUID>/` when it is opened. A copy never changed after Mail saved it
    /// (changed within 2 s of its creation) and older than 30 days is a duplicate of the attachment in its message.
    /// One the user edited is their work: it stays. To the Trash: the message may be gone.
    private func mailAttachments(_ context: ScanContext) -> [Candidate] {
        let roots = [context.path("Library/Containers/com.apple.mail/Data/Library/Mail Downloads"), context.path("Library/Mail Downloads")]
        let cutoff = context.now.addingTimeInterval(-30 * 86_400)
        var found: [String] = []
        for root in roots {
            for folder in Measure.subdirectories(root) {
                guard let created = Self.creationDate(folder), created < cutoff, !Measure.changed(folder, since: cutoff),
                      Self.isUntouchedCopy(folder) else { continue }
                found.append(folder)
            }
        }
        return [Candidate(id: "files.mailattachments", category: category, title: String(localized: "Opened Mail attachments"),
                          paths: found, safety: .caution, group: String(localized: "Mail"),
                          note: String(localized: "Copies Mail saved when you opened attachments, never edited, older than 30 days. The attachments stay in their messages. Goes to the Trash."),
                          blockedBy: AppRef(name: "Mail", bundleIDs: ["com.apple.mail"]),
                          roots: roots.filter { root in found.contains { $0.hasPrefix(root + "/") } }, minSize: 5_000_000)]
    }

    static func creationDate(_ path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.creationDate] as? Date
    }

    /// Every file in `folder` was last changed within 2 s of its creation (links and unreadable files: not a copy).
    static func isUntouchedCopy(_ folder: String) -> Bool {
        for name in DiskUsage.entries(folder) {
            let path = folder + "/" + name
            guard let info = DiskUsage.info(path), !info.isSymlink else { return false }
            if info.isDirectory {
                guard isUntouchedCopy(path) else { return false }
                continue
            }
            guard let created = creationDate(path), info.modified.timeIntervalSince(created) <= 2 else { return false }
        }
        return true
    }

    /// Files with this extension in `dir`, up to `depth` levels down. Links and bundles are not entered.
    static func files(in dir: String, withExtension ext: String, depth: Int) -> [String] {
        DiskUsage.entries(dir).filter { !$0.hasPrefix(".") }.flatMap { name -> [String] in
            let path = dir + "/" + name
            guard let info = DiskUsage.info(path), !info.isSymlink else { return [] }
            if (name as NSString).pathExtension.lowercased() == ext { return info.isDirectory ? [] : [path] }
            guard info.isDirectory, depth > 1, (name as NSString).pathExtension.isEmpty else { return [] }
            return files(in: path, withExtension: ext, depth: depth - 1)
        }
    }

    /// Firmware Apple Configurator downloaded to restore devices, 5 to 8 GB each, in its group container (read only
    /// with Full Disk Access).
    private func configuratorFirmware(_ context: ScanContext) -> [Candidate] {
        let groups = context.path("Library/Group Containers")
        return DiskUsage.entries(groups).filter { $0.hasSuffix(".group.com.apple.configurator") }.flatMap { name -> [Candidate] in
            let root = groups + "/" + name
            return Self.files(in: root, withExtension: "ipsw", depth: 6).map { path in
                Candidate(id: "files.ipsw:\(path)", category: category, title: (path as NSString).lastPathComponent, paths: [path],
                          safety: .review, detail: "Apple Configurator", group: String(localized: "Device software"),
                          note: String(localized: "Downloaded again by Apple Configurator when it restores a device."),
                          blockedBy: AppRef(name: "Apple Configurator", bundleIDs: ["com.apple.configurator.ui"]), roots: [root])
            }
        }
    }

    /// Software updates the Finder downloaded to restore or update a device.
    private func softwareUpdates(_ context: ScanContext) -> [Candidate] {
        let itunes = context.path("Library/iTunes")
        return DiskUsage.entries(itunes).filter { $0.hasSuffix("Software Updates") }.flatMap { folder -> [Candidate] in
            let root = itunes + "/" + folder
            return DiskUsage.entries(root).filter { $0.lowercased().hasSuffix(".ipsw") }.map { name in
                Candidate(id: "files.ipsw:\(root)/\(name)", category: category, title: name, paths: [root + "/" + name],
                          safety: .review, detail: folder, group: String(localized: "Device software"),
                          note: String(localized: "Downloaded again by the Finder when a device needs it."), roots: [root])
            }
        }
    }
}
