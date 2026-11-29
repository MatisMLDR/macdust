import Foundation

nonisolated struct ProjectArtifactScanner: CategoryScanner {
    let category = CategoryID.projects
    static let maxDepth = 8

    struct Found: Sendable {
        let path: String
        let root: String
        let match: ArtifactRules.Match
    }

    func scan(_ context: ScanContext) async -> ScanReport {
        let roots = context.projectRoots.filter { DiskUsage.isDirectory($0) && PathGuard.isValidRoot($0, home: context.home) }
        guard !roots.isEmpty else {
            return ScanReport(notices: [Notice(text: String(localized: "Add your project folders in Settings to find their builds and node_modules."))])
        }
        let found = await Parallel.map(roots) { walk($0, context: context) }.flatMap { $0 }
        let candidates = found.map { candidate(for: $0, context: context) }
        return ScanReport(items: await Measure.items(candidates))
    }

    /// Home folders never suggested: macOS asks before an app reads most of them.
    static let guardedFolders: Set<String> = ["Library", "Applications", "Documents", "Desktop", "Downloads", "Movies",
                                              "Music", "Pictures", "Public"]
    static let markerPatterns = Set(ArtifactRules.all.flatMap { $0.markers.map(\.pattern) })

    /// Folders searched until the user picks some: every visible home folder holding a project (a Git repository or
    /// a file an artifact rule looks for) within three levels, wherever the user keeps them.
    static func suggestedRoots(home: String) -> [String] {
        DiskUsage.entries(home).filter { !$0.hasPrefix(".") && !guardedFolders.contains($0) }.sorted()
            .map { home + "/" + $0 }.filter { DiskUsage.isDirectory($0) && holdsProject($0, depth: 0) }
    }

    static func holdsProject(_ dir: String, depth: Int) -> Bool {
        let entries = DiskUsage.entries(dir)
        if entries.contains(where: { name in name == ".git" || markerPatterns.contains { ArtifactRules.matches($0, name) } }) {
            return true
        }
        guard depth < 2 else { return false }
        return entries.lazy.filter { !$0.hasPrefix(".") && !ArtifactRules.skipped.contains($0) }.map { dir + "/" + $0 }
            .contains { DiskUsage.isDirectory($0) && holdsProject($0, depth: depth + 1) }
    }

    /// Depth-first walk that never follows a link and never enters an artifact it found.
    func walk(_ root: String, context: ScanContext) -> [Found] {
        var found: [Found] = []
        var stack = [(root, 0)]
        while let (dir, depth) = stack.popLast() {
            if Task.isCancelled { return found }
            let entries = DiskUsage.entries(dir)
            for name in entries {
                let path = dir + "/" + name
                guard !context.isExcluded(path), DiskUsage.isDirectory(path) else { continue }
                let parentName = (dir as NSString).lastPathComponent
                if let match = ArtifactRules.match(name: name, siblings: entries, inner: { DiskUsage.entries(path) },
                                                   parentName: parentName,
                                                   parentSiblings: { DiskUsage.entries((dir as NSString).deletingLastPathComponent) }) {
                    found.append(Found(path: path, root: root, match: match))
                    continue
                }
                if ArtifactRules.skipped.contains(name) || (name.hasPrefix(".") && name != ".github") { continue }
                if ArtifactRules.skippedExtensions.contains((name as NSString).pathExtension.lowercased()) { continue }
                if depth + 1 < Self.maxDepth { stack.append((path, depth + 1)) }
            }
        }
        return found
    }

    private func candidate(for found: Found, context: ScanContext) -> Candidate {
        let parent = (found.path as NSString).deletingLastPathComponent
        let project = Self.projectRoot(of: parent, scanRoot: found.root)
        let marker = found.match.markerIsInner ? found.path + "/" + found.match.markerName
            : found.match.markerBesideParent ? (parent as NSString).deletingLastPathComponent + "/" + found.match.markerName
            : parent + "/" + found.match.markerName
        let lastUsed = Self.lastActivity(project: project, marker: marker)
        var badges: [String] = []
        if let lastUsed, Dates.daysSince(lastUsed, now: context.now) >= context.staleDays {
            badges.append(String(localized: "Untouched for \(Dates.daysSince(lastUsed, now: context.now)) days"))
        }
        let relative = found.path.hasPrefix(project + "/") ? String(found.path.dropFirst(project.count + 1)) : found.path
        return Candidate(id: "project:\(found.path)", category: category, title: relative, paths: [found.path],
                         safety: found.match.safety, detail: found.match.rule.kind + " · " + DisplayPath.tilde(found.path),
                         group: (project as NSString).lastPathComponent, note: found.match.rule.note, badges: badges,
                         roots: [found.root], markers: [marker], lastUsed: lastUsed)
    }

    /// The nearest folder holding `.git`, up to the scan root; else the artifact's parent.
    static func projectRoot(of dir: String, scanRoot: String) -> String {
        var current = dir
        while current.hasPrefix(scanRoot + "/") {
            if DiskUsage.exists(current + "/.git") { return current }
            current = (current as NSString).deletingLastPathComponent
        }
        return dir
    }

    /// Last commit or checkout (`.git/index`, `.git/HEAD`), or the marker's change date.
    static func lastActivity(project: String, marker: String) -> Date? {
        [project + "/.git/index", project + "/.git/HEAD", project + "/.git/FETCH_HEAD", marker]
            .compactMap { DiskUsage.info($0)?.modified }.max()
    }
}
