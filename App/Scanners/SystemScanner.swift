import Foundation

nonisolated struct SystemScanner: CategoryScanner {
    let category = CategoryID.system

    func scan(_ context: ScanContext) async -> ScanReport {
        var report = ScanReport()
        let trash = context.path(".Trash")
        var candidates: [Candidate] = []
        if let entries = try? FileManager.default.contentsOfDirectory(atPath: trash) {
            candidates.append(Candidate(id: "system.trash", category: category, title: String(localized: "Trash"),
                                        paths: entries.filter { $0 != ".DS_Store" }.map { trash + "/" + $0 },
                                        safety: .review, method: .remove,
                                        detail: String(localized: "\(entries.count) item(s) in the Trash"),
                                        note: String(localized: "Empties the Trash for good. What MacDust moved there is in it too."),
                                        roots: [trash], minSize: 1))
        } else {
            report.notices.append(Notice(text: String(localized: "The Trash can be read only with Full Disk Access."),
                                         actionTitle: String(localized: "Open Full Disk Access"), action: .openFullDiskAccess))
        }
        let logs = context.path("Library/Logs")
        let reports = logs + "/DiagnosticReports"
        // Reading ActivityLog.path first moves an old Balayette.log, so it is not listed.
        let keep: Set<String> = [(ActivityLog.path as NSString).lastPathComponent, "DiagnosticReports", "CoreSimulator"]
        // Recent logs and crash reports stay: the app being debugged today needs them.
        let cutoff = context.now.addingTimeInterval(-Double(Self.logDays) * 86_400)
        candidates.append(Candidate(id: "system.logs", category: category, title: String(localized: "Logs"),
                                    paths: DiskUsage.entries(logs).filter { !keep.contains($0) && !$0.hasPrefix(".") }
                                        .flatMap { Self.oldEntries(logs + "/" + $0, before: cutoff) },
                                    safety: .safe, method: .remove, detail: "~/Library/Logs",
                                    note: String(localized: "Log files of your apps not changed for \(Self.logDays) days. Newer ones and MacDust's own log stay."),
                                    roots: [logs]))
        candidates.append(Candidate(id: "system.diagnostics", category: category, title: String(localized: "Crash reports"),
                                    paths: DiskUsage.entries(reports).filter { !$0.hasPrefix(".") }
                                        .flatMap { Self.oldEntries(reports + "/" + $0, before: cutoff) },
                                    safety: .safe, method: .remove, detail: "~/Library/Logs/DiagnosticReports",
                                    note: String(localized: "Crash and hang reports older than \(Self.logDays) days."),
                                    roots: [reports]))
        report.items = await Measure.items(candidates)
        return report
    }

    static let logDays = 7

    /// What in `path` was not changed since `cutoff`: a file, or a folder whose files are all old (then the folder
    /// whole), else its old files one by one. Links are left alone. Below 6 levels a folder goes by its own date.
    static func oldEntries(_ path: String, before cutoff: Date, depth: Int = 0) -> [String] {
        guard let info = DiskUsage.info(path), !info.isSymlink else { return [] }
        guard info.isDirectory else { return info.modified < cutoff ? [path] : [] }
        let children = DiskUsage.entries(path)
        guard depth < 6, !children.isEmpty else { return info.modified < cutoff ? [path] : [] }
        var old: [String] = []
        var whole = true
        for name in children {
            let child = path + "/" + name
            let found = oldEntries(child, before: cutoff, depth: depth + 1)
            if found != [child] { whole = false }
            old += found
        }
        return whole ? [path] : old
    }
}
