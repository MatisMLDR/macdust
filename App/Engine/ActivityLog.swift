import Darwin
import Foundation

nonisolated struct LogEntry: Codable, Sendable, Identifiable, Hashable {
    var id = UUID()
    let date: Date
    let category: String
    let title: String
    let action: String
    let ok: Bool
    let freed: Int64
    let message: String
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
