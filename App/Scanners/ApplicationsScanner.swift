import CoreServices
import Foundation

/// Apps nobody opened for months, and the biggest ones, with their size. Shown only: `PathGuard` allows nothing in `/Applications` but Xcode
/// copies and macOS installers, so the user drags an app to the Trash. What it leaves behind is then found by
/// `AppCacheScanner` (data of removed apps).
nonisolated struct ApplicationsScanner: CategoryScanner {
    let category = CategoryID.applications
    static let unusedDays = 180
    static let bigSize: Int64 = 500_000_000

    /// Apple's apps the user may remove; the others belong to macOS. Xcode has its own page.
    static let removableAppleApps: Set<String> = [
        "com.apple.garageband10", "com.apple.iMovieApp", "com.apple.iWork.Keynote", "com.apple.iWork.Pages", "com.apple.iWork.Numbers",
        "com.apple.Keynote", "com.apple.Pages", "com.apple.Numbers", "com.apple.FinalCut", "com.apple.logic10",
        "com.apple.motionapp", "com.apple.Compressor", "com.apple.mainstage3",
    ]

    /// What Spotlight knows of a file: when it was last opened, and when it came to this Mac.
    struct Usage: Sendable, Equatable {
        var lastOpened: Date?
        var added: Date?
    }

    static func usage(of path: String) -> Usage {
        guard let item = MDItemCreate(nil, path as CFString) else { return Usage() }
        return Usage(lastOpened: MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date,
                     added: MDItemCopyAttribute(item, kMDItemDateAdded) as? Date)
    }

    /// The date an app has been idle since, when that is more than `unusedDays` ago: its last opening, or for an app
    /// never opened, its arrival. nil for one in use, and when Spotlight knows neither.
    static func idleSince(_ usage: Usage, now: Date) -> Date? {
        guard let date = usage.lastOpened ?? usage.added, date < now.addingTimeInterval(-Double(unusedDays) * 86_400) else { return nil }
        return date
    }

    static func isOffered(bundleID: String) -> Bool {
        !bundleID.hasPrefix("com.apple.") || removableAppleApps.contains(bundleID)
    }

    func scan(_ context: ScanContext) async -> ScanReport {
        let running = RunningProcesses.paths()
        // An app a launch agent starts, or a driver's, works without ever being opened: never called unused.
        let jobs = AppCacheScanner.launchJobReferences(home: context.home)
        let candidates = await Parallel.map(InstalledApps.paths(home: context.home)) { app -> Candidate? in
            guard !context.isExcluded(app), DiskUsage.isDirectory(app),
                  let id = NSDictionary(contentsOfFile: app + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String,
                  Self.isOffered(bundleID: id) else { return nil }
            let inUse = running.contains { $0.hasPrefix(app + "/") }
                || jobs.contains { $0 == id || $0.hasPrefix(id + ".") || $0.hasPrefix(app + "/") }
                || DiskUsage.isDirectory(app + "/Contents/Library/SystemExtensions")
            let usage = Self.usage(of: app)
            let idle = inUse ? nil : Self.idleSince(usage, now: context.now)
            let badge = idle.map { date in
                usage.lastOpened == nil ? String(localized: "Never opened")
                    : String(localized: "Not opened for \(Dates.daysSince(date, now: context.now)) days")
            }
            return Candidate(id: "applications:\(app)", category: category,
                             title: ((app as NSString).lastPathComponent as NSString).deletingPathExtension, paths: [app],
                             safety: .review, method: .none, detail: DisplayPath.tilde(app, home: context.home),
                             group: idle == nil ? String(localized: "Biggest apps") : String(localized: "Not opened for months"),
                             note: String(localized: "To remove it: Show in Finder, then drag it to the Trash (or run its own uninstaller). A month later, MacDust lists the data it left behind."),
                             badges: [badge].compactMap { $0 }, lastUsed: idle ?? usage.lastOpened,
                             minSize: idle == nil ? Self.bigSize : 20_000_000)
        }.compactMap { $0 }
        return ScanReport(items: await Measure.items(candidates))
    }
}
