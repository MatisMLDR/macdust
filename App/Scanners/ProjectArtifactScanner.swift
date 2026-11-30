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
        let agentRoots = Self.agentWorktreeRoots(home: context.home)
            .filter { root in !context.isExcluded(root) && !roots.contains { root == $0 || root.hasPrefix($0 + "/") } }
        var report = ScanReport()
        if roots.isEmpty {
            report.notices.append(Notice(text: String(localized: "Add your project folders in Settings to find their builds and node_modules.")))
        }
        let found = await Parallel.map(roots + agentRoots) { walk($0, context: context) }.flatMap { $0 }
        let inner = await Parallel.map(found) { Self.innerProtection($0.path) }
        let tracked = await Self.gitTracked(found.map { (path: $0.path, project: Self.projectRoot(of: ($0.path as NSString).deletingLastPathComponent, scanRoot: $0.root)) })
        let candidates = zip(found, inner).map { found, inner in
            candidate(for: found, context: context, agentRoots: agentRoots, protection: inner ?? tracked[found.path] ?? .none)
        }
        report.items = await Measure.items(candidates)
        return report
    }

    /// Why an artifact must stay, or be handled with more care.
    enum Protection: Equatable, Sendable {
        case none
        /// Git tracks files in it: a committed `dist`, `vendor` or `bin` would lose them (and uncommitted edits).
        case tracked
        /// It holds another Git repository.
        case repository
        /// It holds keys that exist nowhere else: `target/deploy/<program>-keypair.json` of a Solana program.
        case keys
        /// The project is a Git repository but Git could not be asked: to the Trash rather than deleted.
        case unknown

        var note: String? {
            switch self {
            case .none, .unknown: nil
            case .tracked: String(localized: "Git tracks files in this folder: MacDust leaves it alone.")
            case .repository: String(localized: "This folder holds another Git repository: MacDust leaves it alone.")
            case .keys: String(localized: "This folder holds keys (*-keypair.json) that may exist nowhere else: MacDust leaves it alone.")
            }
        }
    }

    /// A `.git` or a `*-keypair.json` in the artifact or one level down (`target/deploy/…-keypair.json`,
    /// `vendor/<package>/.git`). Links are not followed.
    static func innerProtection(_ path: String, depth: Int = 0) -> Protection? {
        for name in DiskUsage.entries(path) {
            if name == ".git" { return .repository }
            if name.hasSuffix("-keypair.json") { return .keys }
            let child = path + "/" + name
            if depth < 1, let info = DiskUsage.info(child), info.isDirectory, !info.isSymlink,
               let found = innerProtection(child, depth: depth + 1) {
                return found
            }
        }
        return nil
    }

    /// True when `dir` or a folder above it holds `.git`.
    static func isInGitRepository(_ dir: String) -> Bool {
        var current = dir
        while current.count > 1 {
            if DiskUsage.exists(current + "/.git") { return true }
            current = (current as NSString).deletingLastPathComponent
        }
        return false
    }

    /// Artifacts in which Git tracks at least one file: one `git ls-files` per project. When Git cannot answer, the
    /// project's artifacts are `.unknown`.
    static func gitTracked(_ artifacts: [(path: String, project: String)]) async -> [String: Protection] {
        var result: [String: Protection] = [:]
        let byProject = Dictionary(grouping: artifacts.filter { isInGitRepository($0.project) }, by: \.project)
        guard !byProject.isEmpty else { return result }
        guard let git = ToolLocator.usableGit() else {
            for artifact in byProject.values.joined() { result[artifact.path] = .unknown }
            return result
        }
        for (project, artifacts) in byProject {
            let relatives = artifacts.map { $0.path.hasPrefix(project + "/") ? String($0.path.dropFirst(project.count + 1)) : $0.path }
            let listed = await Shell.run(git, ["-C", project, "ls-files", "-z", "--"] + relatives, timeout: 60)
            guard listed.ok else {
                for artifact in artifacts { result[artifact.path] = .unknown }
                continue
            }
            let files = listed.stdout.split(separator: "\0").map(String.init)
            for (artifact, relative) in zip(artifacts, relatives) where files.contains(where: { $0 == relative || $0.hasPrefix(relative + "/") }) {
                result[artifact.path] = .tracked
            }
        }
        return result
    }

    /// Folders where coding agents keep their Git worktrees, one checkout (and one node_modules…) per task:
    /// `worktrees` in every Claude Code config and Codex home, and T3 Code's. Only their artifacts are offered.
    static func agentWorktreeRoots(home: String) -> [String] {
        let roots = ToolHomes.claude(home: home).map { $0 + "/worktrees" } + ToolHomes.codex(home: home).map { $0 + "/worktrees" }
            + [home + "/.t3/worktrees"]
        return roots.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            .filter { DiskUsage.isDirectory($0) && PathGuard.isValidRoot($0, home: home) }
    }

    /// True for an artifact inside an agent's worktree: one of `agentRoots`, or `.claude/worktrees` in a project.
    static func isInAgentWorktree(_ path: String, root: String, agentRoots: [String]) -> Bool {
        agentRoots.contains(root) || path.contains("/.claude/worktrees/")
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
                // Claude Code puts the worktrees it makes for a project in `.claude/worktrees`: nothing else of
                // `.claude` is entered.
                if name == ".claude", DiskUsage.isDirectory(path + "/worktrees"), depth + 2 < Self.maxDepth {
                    stack.append((path + "/worktrees", depth + 2))
                    continue
                }
                if ArtifactRules.skipped.contains(name) || (name.hasPrefix(".") && name != ".github") { continue }
                if ArtifactRules.skippedExtensions.contains((name as NSString).pathExtension.lowercased()) { continue }
                if depth + 1 < Self.maxDepth { stack.append((path, depth + 1)) }
            }
        }
        return found
    }

    private func candidate(for found: Found, context: ScanContext, agentRoots: [String], protection: Protection) -> Candidate {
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
        // A dev server or a build running from the artifact blocks it; in an agent's worktree, any program working
        // there (the agent's session included) blocks it.
        let worktree = Self.isInAgentWorktree(found.path, root: found.root, agentRoots: agentRoots)
        if worktree { badges.insert(String(localized: "Agent worktree"), at: 0) }
        var safety = found.match.safety
        var method = Candidate.Method.byPolicy
        var note = found.match.rule.note
        if let reason = protection.note {
            (safety, method, note) = (.review, .none, reason)
        } else if protection == .unknown {
            safety = .caution
            note += " " + String(localized: "Git could not say whether it tracks files here: goes to the Trash.")
        }
        return Candidate(id: "project:\(found.path)", category: category, title: relative, paths: [found.path],
                         safety: safety, method: method, detail: found.match.rule.kind + " · " + DisplayPath.tilde(found.path),
                         group: Self.groupName(project: project), note: note, badges: badges,
                         blockedBy: AppRef(name: relative, folders: [worktree ? project : found.path]),
                         roots: [found.root], markers: [marker], lastUsed: lastUsed)
    }

    /// The project's folder name; for a worktree Claude Code made in a project, `<project> · <worktree>`.
    static func groupName(project: String) -> String {
        let name = (project as NSString).lastPathComponent
        guard let range = project.range(of: "/.claude/worktrees/", options: .backwards) else { return name }
        return (String(project[..<range.lowerBound]) as NSString).lastPathComponent + " · " + name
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
