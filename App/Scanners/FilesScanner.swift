import Foundation

/// Large files people forget: installers left in Downloads, iPhone and iPad backups, device software updates.
/// Downloads and the backups are read only with Full Disk Access: otherwise macOS would ask for access mid-scan.
nonisolated struct FilesScanner: CategoryScanner {
    let category = CategoryID.files
    static let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg", "xip", "ipsw", "iso", "apk", "aab", "ipa"]

    func scan(_ context: ScanContext) async -> ScanReport {
        var report = ScanReport()
        var candidates = softwareUpdates(context)
        if context.fullDiskAccess {
            candidates += installers(context)
            candidates += backups(context)
        } else {
            report.notices.append(Notice(text: String(localized: "Installers in Downloads and iPhone backups are listed only with Full Disk Access."),
                                         actionTitle: String(localized: "Open Full Disk Access"), action: .openFullDiskAccess))
        }
        report.items = await Measure.items(candidates)
        let snapshots = await Shell.run("tmutil", ["listlocalsnapshots", "/"], timeout: 20)
        let count = Self.localSnapshotCount(snapshots.stdout)
        if count > 0 {
            report.notices.append(Notice(text: String(localized: "\(count) local Time Machine snapshot(s) also use space. macOS deletes them when it needs room; to delete them now, run tmutil deletelocalsnapshots / (administrator password).")))
        }
        return report
    }

    /// Lines such as `com.apple.TimeMachine.2026-11-25-101010.local`.
    static func localSnapshotCount(_ output: String) -> Int {
        output.split(separator: "\n").filter { $0.contains("com.apple.TimeMachine.") }.count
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
