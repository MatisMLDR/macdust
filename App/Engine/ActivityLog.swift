import Darwin
import Foundation

/// Where a path MacDust moved to the Trash went, for Put Back.
nonisolated struct TrashedPath: Codable, Sendable, Hashable {
    let original: String
    let trashed: String
}

nonisolated struct LogEntry: Codable, Sendable, Identifiable, Hashable {
    var id = UUID()
    let date: Date
    let category: String
    let title: String
    let action: String
    let ok: Bool
    let freed: Int64
    let message: String
    /// What went to the Trash (lines written before Put Back existed have none).
    var trashed: [TrashedPath]? = nil
}

/// Moves what MacDust put in the Trash back where it was, like the Finder's Put Back.
nonisolated enum TrashRestore {
    /// A path inside a Trash: the home folder's, or a volume's `.Trashes/<uid>`.
    static func isInTrash(_ path: String, home: String) -> Bool {
        guard PathGuard.isStandard(path) else { return false }
        return path.hasPrefix(home + "/.Trash/") || (path.hasPrefix("/Volumes/") && path.contains("/.Trashes/\(getuid())/"))
    }

    /// Still in the Trash, its old place free and that place's folder still there.
    static func canPutBack(_ item: TrashedPath, home: String) -> Bool {
        guard isInTrash(item.trashed, home: home), PathGuard.isStandard(item.original),
              let info = DiskUsage.info(item.trashed), !info.isSymlink else { return false }
        return !DiskUsage.exists(item.original) && DiskUsage.isDirectory((item.original as NSString).deletingLastPathComponent)
    }

    /// Puts back every item that can be; the others are listed with why not.
    static func putBack(_ items: [TrashedPath], home: String = NSHomeDirectory()) -> (restored: [TrashedPath], failures: [String]) {
        var restored: [TrashedPath] = []
        var failures: [String] = []
        for item in items {
            guard DiskUsage.exists(item.trashed) else {
                failures.append(String(localized: "\(DisplayPath.tilde(item.original, home: home)): no longer in the Trash"))
                continue
            }
            guard canPutBack(item, home: home) else {
                failures.append(String(localized: "\(DisplayPath.tilde(item.original, home: home)): its place is taken or its folder is gone"))
                continue
            }
            do {
                try FileManager.default.moveItem(atPath: item.trashed, toPath: item.original)
                restored.append(item)
            } catch {
                failures.append("\(DisplayPath.tilde(item.original, home: home)): \(error.localizedDescription)")
            }
        }
        return (restored, failures)
    }
}

/// Every cleanup, one JSON object per line in `~/Library/Logs/MacDust.log`.
nonisolated enum ActivityLog {
    static let path: String = {
        // Tests write their cleanups elsewhere.
        if let custom = ProcessInfo.processInfo.environment["MACDUST_LOG"], custom.hasPrefix("/") { return custom }
        let logs = NSHomeDirectory() + "/Library/Logs/"
        let path = logs + "MacDust.log"
        // The app was first called Balayette: its history moves over once.
        if !FileManager.default.fileExists(atPath: path) {
            try? FileManager.default.moveItem(atPath: logs + "Balayette.log", toPath: path)
        }
        return path
    }()

    static func append(_ entry: LogEntry) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard var line = try? encoder.encode(entry) else { return }
        line.append(0x0A)
        // O_APPEND: each line lands whole even when cleanups finish together.
        let fd = open(path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard fd >= 0 else { return }
        defer { close(fd) }
        _ = line.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
    }

    /// Newest first.
    static func load(limit: Int = 1000) -> [LogEntry] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return text.split(separator: "\n").suffix(limit).reversed().compactMap {
            try? decoder.decode(LogEntry.self, from: Data($0.utf8))
        }
    }
}
