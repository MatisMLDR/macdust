import Foundation

/// The last scan's results, kept between launches: MacDust shows them at once, then scans again in the background.
/// Kept in the user's Caches folder, and ignored once MacDust is rebuilt or updated (its executable changed).
nonisolated enum ScanCache {
    struct Entry: Codable, Sendable {
        var report: ScanReport
        var scannedAt: Date
    }

    private struct File: Codable {
        var build: String
        var categories: [CategoryID: Entry]
    }

    /// `MACDUST_SCAN_CACHE` overrides the file.
    static var url: URL {
        if let custom = ProcessInfo.processInfo.environment["MACDUST_SCAN_CACHE"], custom.hasPrefix("/") {
            return URL(fileURLWithPath: custom)
        }
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("app.matis.macdust/LastScan.json")
    }

    /// The running executable's identity: another build may describe its items differently.
    static var build: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let built = Bundle.main.executableURL
            .flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
        return [info["CFBundleShortVersionString"] as? String, info["CFBundleVersion"] as? String,
                built.map { String(Int($0.timeIntervalSince1970)) }].compactMap { $0 }.joined(separator: "-")
    }

    static func load(build: String = build) -> [CategoryID: Entry] {
        guard let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data), file.build == build else { return [:] }
        return file.categories
    }

    static func save(_ categories: [CategoryID: Entry], build: String = build) {
        guard let data = try? JSONEncoder().encode(File(build: build, categories: categories)) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
