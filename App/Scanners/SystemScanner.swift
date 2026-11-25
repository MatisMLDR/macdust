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
        candidates.append(Candidate(id: "system.logs", category: category, title: String(localized: "Logs"),
                                    paths: DiskUsage.entries(logs).filter { !keep.contains($0) && !$0.hasPrefix(".") }.map { logs + "/" + $0 },
                                    safety: .safe, method: .remove, detail: "~/Library/Logs",
                                    note: String(localized: "Log files of your apps. MacDust's own log stays."), roots: [logs]))
        candidates.append(Candidate(id: "system.diagnostics", category: category, title: String(localized: "Crash reports"),
                                    paths: DiskUsage.entries(reports).filter { !$0.hasPrefix(".") }.map { reports + "/" + $0 },
                                    safety: .safe, method: .remove, detail: "~/Library/Logs/DiagnosticReports",
                                    note: String(localized: "Crash and hang reports already sent or no longer needed."),
                                    roots: [reports]))
        report.items = await Measure.items(candidates)
        return report
    }
}
