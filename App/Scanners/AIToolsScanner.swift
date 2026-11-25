import Foundation

/// Claude Code and Codex: their caches, transcripts older than the chosen age and old Claude Code binaries.
/// Every config folder is handled, not only `~/.claude` and `~/.codex` (see `ToolHomes`).
/// Folders whose role is not known are listed without an action.
nonisolated struct AIToolsScanner: CategoryScanner {
    let category = CategoryID.aiTools
    static let codexApp = AppRef(name: "ChatGPT / Codex", bundleIDs: ["com.openai.codex"])

    func scan(_ context: ScanContext) async -> ScanReport {
        var candidates: [Candidate] = []
        for root in ToolHomes.claude(home: context.home) { candidates += claude(root, context: context) }
        candidates += claudeVersions(context)
        for root in ToolHomes.codex(home: context.home) { candidates += codex(root, context: context) }
        return ScanReport(items: await Measure.items(candidates))
    }

    /// "Claude Code" for `~/.claude`, "Claude Code · ~/.claude-work" for another config folder.
    static func label(_ base: String, root: String, defaultRoot: String, home: String) -> String {
        root == defaultRoot ? base : base + " · " + DisplayPath.tilde(root, home: home)
    }

    private func claude(_ root: String, context: ScanContext) -> [Candidate] {
        let isDefault = root == context.path(".claude")
        let key = isDefault ? "" : ":" + root
        let group = Self.label("Claude Code", root: root, defaultRoot: context.path(".claude"), home: context.home)
        var candidates: [Candidate] = []
        let caches = ["cache", "paste-cache", "shell-snapshots", "telemetry", "debug", "statsig", "downloads"]
        let nodeCache = context.path("Library/Caches/claude-cli-nodejs")
        candidates.append(Candidate(id: "ai.claude.caches" + key, category: category, title: String(localized: "Claude Code caches"),
                                    paths: caches.map { root + "/" + $0 } + (isDefault ? [nodeCache] : []),
                                    safety: .safe, group: group,
                                    note: String(localized: "Caches, shell snapshots and debug logs, rebuilt by Claude Code."),
                                    roots: [root, context.path("Library/Caches")]))

        // Transcripts: `projects/<project>/<session>.jsonl` and the `<session>/` folder beside it. Never `memory/`.
        let projects = root + "/projects"
        let cutoff = context.now.addingTimeInterval(-Double(context.transcriptDays) * 86_400)
        let transcriptGroup = Self.label(String(localized: "Claude Code transcripts"), root: root,
                                         defaultRoot: context.path(".claude"), home: context.home)
        for project in Measure.subdirectories(projects) {
            let entries = DiskUsage.entries(project)
            let old = entries.filter { $0.hasSuffix(".jsonl") }.filter { name in
                (DiskUsage.info(project + "/" + name)?.modified ?? .distantFuture) < cutoff
            }
            guard !old.isEmpty else { continue }
            var paths: [String] = []
            for file in old {
                paths.append(project + "/" + file)
                let session = (file as NSString).deletingPathExtension
                if entries.contains(session), DiskUsage.isDirectory(project + "/" + session) {
                    paths.append(project + "/" + session)
                }
            }
            let name = Self.projectName(fromClaudeFolder: (project as NSString).lastPathComponent, home: context.home)
            candidates.append(Candidate(id: "ai.claude.transcripts:\(project)", category: category,
                                        title: String(localized: "Transcripts of \(name)"), paths: paths, safety: .caution,
                                        detail: String(localized: "\(old.count) session(s) older than \(context.transcriptDays) days"),
                                        group: transcriptGroup,
                                        note: String(localized: "Old conversations: claude --resume can no longer reopen them. Memory files stay. Goes to the Trash."),
                                        roots: [project]))
        }
        for folder in ["jobs", "plugins", "security", "file-history", "backups"] {
            candidates.append(Candidate(id: "ai.claude.info:\(folder)" + key, category: category,
                                        title: DisplayPath.tilde(root, home: context.home) + "/\(folder)",
                                        paths: [root + "/" + folder], safety: .review, method: .none, group: group,
                                        note: String(localized: "Claude Code's own data: MacDust leaves it alone."),
                                        minSize: 50_000_000))
        }
        return candidates
    }

    /// `-Users-me-Developer-Mixette` → `Developer/Mixette` (dashes are ambiguous: best effort for display).
    static func projectName(fromClaudeFolder folder: String, home: String) -> String {
        let homeKey = home.replacingOccurrences(of: "/", with: "-")
        guard folder.hasPrefix(homeKey) else { return folder }
        let rest = folder.dropFirst(homeKey.count).drop { $0 == "-" }
        return rest.isEmpty ? "~" : String(rest)
    }

    // MARK: Claude Code binaries

    /// Versions other than the newest, the one `~/.local/bin/claude` points to and the ones a process runs.
    static func oldClaudeVersions(names: [String], current: String?, running: Set<String>) -> [String] {
        let versions = names.filter { name in !name.isEmpty && name.allSatisfy { $0.isNumber || $0 == "." } }
        let newest = versions.max { ToolLocator.compareVersions($0, $1) }
        return versions.filter { $0 != newest && $0 != current && !running.contains($0) }
            .sorted { ToolLocator.compareVersions($0, $1) }
    }

    /// The native installer keeps each downloaded version in `~/.local/share/claude/versions/<version>`.
    private func claudeVersions(_ context: ScanContext) -> [Candidate] {
        let dir = context.path(".local/share/claude/versions")
        let names = DiskUsage.entries(dir)
        guard names.count > 1 else { return [] }
        let launcher = realpath(context.path(".local/bin/claude"), nil).map { pointer in
            defer { free(pointer) }
            return String(cString: pointer)
        }
        let current = launcher.flatMap { $0.hasPrefix(dir + "/") ? ($0 as NSString).lastPathComponent : nil }
        let running = Set(RunningProcesses.paths().filter { $0.hasPrefix(dir + "/") }.map { ($0 as NSString).lastPathComponent })
        let old = Self.oldClaudeVersions(names: names, current: current, running: running)
        guard !old.isEmpty else { return [] }
        return [Candidate(id: "ai.claude.versions", category: category,
                          title: String(localized: "Old Claude Code versions (\(old.count))"),
                          paths: old.map { dir + "/" + $0 }, safety: .safe, method: .remove,
                          detail: old.joined(separator: ", "), group: "Claude Code",
                          note: String(localized: "Downloaded by Claude Code's updater. The version in use, the newest and the ones still running stay."),
                          roots: [dir])]
    }

    // MARK: Codex

    private func codex(_ root: String, context: ScanContext) -> [Candidate] {
        let isDefault = root == context.path(".codex")
        let key = isDefault ? "" : ":" + root
        let group = Self.label("Codex", root: root, defaultRoot: context.path(".codex"), home: context.home)
        var candidates = [
            Candidate(id: "ai.codex.cache" + key, category: category, title: String(localized: "Codex cache"),
                      paths: [root + "/cache", root + "/.tmp", root + "/tmp"], safety: .safe, group: group,
                      note: String(localized: "Rebuilt by Codex."), blockedBy: Self.codexApp, roots: [root]),
            Candidate(id: "ai.codex.logs" + key, category: category, title: String(localized: "Codex logs"),
                      paths: DiskUsage.entries(root).filter { $0.hasPrefix("logs_") && $0.hasSuffix(".sqlite") }.map { root + "/" + $0 },
                      safety: .review, group: group, note: String(localized: "Log database. Close Codex first."),
                      blockedBy: Self.codexApp, roots: [root]),
            Candidate(id: "ai.codex.images" + key, category: category, title: String(localized: "Codex generated images"),
                      paths: [root + "/generated_images"], safety: .caution, group: group,
                      note: String(localized: "Images made in Codex sessions. Goes to the Trash."), blockedBy: Self.codexApp,
                      roots: [root]),
        ]
        if isDefault {
            candidates.append(Candidate(id: "ai.codex.runtimes", category: category, title: String(localized: "Codex runtimes"),
                                        paths: [context.path(".cache/codex-runtimes")], safety: .review, group: group,
                                        note: String(localized: "Downloaded again by Codex when it needs them."),
                                        blockedBy: Self.codexApp, roots: [context.path(".cache")]))
        }
        // Sessions: `sessions/YYYY/MM/DD/rollout-*.jsonl`.
        let cutoff = context.now.addingTimeInterval(-Double(context.transcriptDays) * 86_400)
        let sessions = root + "/sessions"
        var old: [String] = []
        for year in Measure.subdirectories(sessions) {
            for month in Measure.subdirectories(year) {
                for day in Measure.subdirectories(month) {
                    old += DiskUsage.entries(day).filter { $0.hasSuffix(".jsonl") }.map { day + "/" + $0 }
                        .filter { (DiskUsage.info($0)?.modified ?? .distantFuture) < cutoff }
                }
            }
        }
        if !old.isEmpty {
            candidates.append(Candidate(id: "ai.codex.sessions" + key, category: category,
                                        title: String(localized: "Codex sessions older than \(context.transcriptDays) days"),
                                        paths: old, safety: .caution,
                                        detail: String(localized: "\(old.count) session(s) in \(DisplayPath.tilde(sessions, home: context.home))"),
                                        group: group,
                                        note: String(localized: "Old conversations: they can no longer be resumed. Goes to the Trash."),
                                        blockedBy: Self.codexApp, roots: [sessions]))
        }
        for file in ["thread_history_1.sqlite", "state_5.sqlite"] {
            candidates.append(Candidate(id: "ai.codex.info:\(file)" + key, category: category,
                                        title: DisplayPath.tilde(root, home: context.home) + "/\(file)",
                                        paths: [root + "/" + file], safety: .review, method: .none, group: group,
                                        note: String(localized: "Codex's own data: MacDust leaves it alone."), minSize: 50_000_000))
        }
        return candidates
    }
}

/// Config folders of Claude Code and Codex. Besides the defaults, a person may keep others (one per account)
/// through `CLAUDE_CONFIG_DIR` or `CODEX_HOME`: they are found in the shell files, and by their content among the
/// hidden folders at the top of the home folder and in `~/.config`. Visible folders such as Documents are not
/// opened: macOS would ask for access.
nonisolated enum ToolHomes {
    static func claude(home: String) -> [String] {
        let defaultRoot = home + "/.claude"
        let candidates = [defaultRoot] + ShellProfile.paths(of: "CLAUDE_CONFIG_DIR", home: home) + hiddenFolders(home)
        return unique(candidates.filter { $0 == defaultRoot ? DiskUsage.isDirectory($0) : isClaudeConfig($0) }, home: home)
    }

    static func codex(home: String) -> [String] {
        let defaultRoot = home + "/.codex"
        let candidates = [defaultRoot] + ShellProfile.paths(of: "CODEX_HOME", home: home) + hiddenFolders(home)
        return unique(candidates.filter { $0 == defaultRoot ? DiskUsage.isDirectory($0) : isCodexHome($0) }, home: home)
    }

    /// A `projects/` folder holding Claude's encoded working folders (`-Users-…`), and one of its own files.
    static func isClaudeConfig(_ dir: String) -> Bool {
        guard DiskUsage.isDirectory(dir + "/projects"),
              DiskUsage.entries(dir + "/projects").contains(where: { $0.hasPrefix("-") }) else { return false }
        return ["history.jsonl", "settings.json", ".claude.json", "file-history", "shell-snapshots"]
            .contains { DiskUsage.exists(dir + "/" + $0) }
    }

    /// Codex's `sessions/<year>/` layout and its `config.toml` or `auth.json`. Claude Code also has a `sessions/`
    /// folder and a `history.jsonl`: a Claude config is never taken for a Codex home.
    static func isCodexHome(_ dir: String) -> Bool {
        guard !isClaudeConfig(dir),
              DiskUsage.entries(dir + "/sessions").contains(where: { $0.count == 4 && $0.allSatisfy(\.isNumber) })
        else { return false }
        return ["config.toml", "auth.json"].contains { DiskUsage.exists(dir + "/" + $0) }
    }

    private static func hiddenFolders(_ home: String) -> [String] {
        let top = DiskUsage.entries(home).filter { $0.hasPrefix(".") && $0 != ".Trash" }.map { home + "/" + $0 }
        let config = DiskUsage.entries(home + "/.config").map { home + "/.config/" + $0 }
        return (top + config).filter(DiskUsage.isDirectory)
    }

    /// Same folder once (by its real path), under the home folder only.
    private static func unique(_ paths: [String], home: String) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for path in paths {
            let real = realpath(path, nil).map { pointer in
                defer { free(pointer) }
                return String(cString: pointer)
            } ?? path
            guard path.hasPrefix(home + "/"), seen.insert(real).inserted else { continue }
            result.append(path)
        }
        return result
    }
}
