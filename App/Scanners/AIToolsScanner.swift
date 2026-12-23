import Foundation

/// Claude Code and Codex: their caches, transcripts older than the chosen age and old Claude Code binaries.
/// Every config folder is handled, not only `~/.claude` and `~/.codex` (see `ToolHomes`).
/// Folders whose role is not known are listed without an action.
nonisolated struct AIToolsScanner: CategoryScanner {
    let category = CategoryID.aiTools
    static let codexApp = AppRef(name: "ChatGPT / Codex", bundleIDs: ["com.openai.codex"], processNames: ["codex"])

    func scan(_ context: ScanContext) async -> ScanReport {
        var candidates: [Candidate] = []
        for root in ToolHomes.claude(home: context.home) { candidates += claude(root, context: context) }
        candidates += claudeVersions(context)
        for root in ToolHomes.codex(home: context.home) {
            candidates += codex(root, context: context)
            candidates += codexDaemon(root, context: context)
        }
        candidates += claudeDesktopBuilds(context)
        candidates += agentCLIVersions(context)
        candidates += agentBrowsers(context)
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
        let caches = ["cache", "telemetry", "debug", "statsig", "downloads"]
        let nodeCache = context.path("Library/Caches/claude-cli-nodejs")
        // A running session reads its shell snapshot at every command, and a resumed one the texts pasted in it: only
        // those as old as the transcripts offered below, and a month at least (a session may stay open for weeks).
        let sessionCutoff = context.now.addingTimeInterval(-Double(max(30, context.transcriptDays)) * 86_400)
        let sessionFiles = ["paste-cache", "shell-snapshots"].flatMap { folder in
            DiskUsage.entries(root + "/" + folder).map { root + "/" + folder + "/" + $0 }
        }.filter { !Measure.changed($0, since: sessionCutoff) }.sorted()
        candidates.append(Candidate(id: "ai.claude.caches" + key, category: category, title: String(localized: "Claude Code caches"),
                                    paths: caches.map { root + "/" + $0 } + (isDefault ? [nodeCache] : []) + sessionFiles,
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
        let finished = Self.finishedJobs(root + "/jobs", now: context.now)
        for job in finished {
            candidates.append(Candidate(id: "ai.claude.job:\(job.folder)", category: category, title: job.name, paths: [job.files],
                                        safety: .caution,
                                        detail: String(localized: "Task finished \(Dates.daysSince(job.ended, now: context.now)) days ago"),
                                        group: Self.label(String(localized: "Claude Code finished tasks"), root: root,
                                                          defaultRoot: context.path(".claude"), home: context.home),
                                        note: String(localized: "What Claude Code left in the working folder of this background task: copies of projects, builds, captures… Its conversation stays. Move out what you want to keep. Goes to the Trash."),
                                        blockedBy: AppRef(name: job.name, folders: [job.folder]), roots: [job.folder],
                                        markers: [job.state], lastUsed: job.ended, unchanged: [job.state: job.stamp]))
        }
        for folder in ["jobs", "plugins", "security", "file-history", "backups"] {
            // The files of finished tasks are items of their own: the rest of `jobs` is counted without them.
            let offered = folder == "jobs" ? Set(finished.map(\.files)) : []
            let paths = offered.isEmpty ? [root + "/" + folder] : DiskUsage.entries(root + "/jobs").sorted().map { root + "/jobs/" + $0 }
                .flatMap { job in offered.contains(job + "/tmp") ? DiskUsage.entries(job).filter { $0 != "tmp" }.sorted().map { job + "/" + $0 } : [job] }
            candidates.append(Candidate(id: "ai.claude.info:\(folder)" + key, category: category,
                                        title: DisplayPath.tilde(root, home: context.home) + "/\(folder)",
                                        paths: paths, safety: .review, method: .none,
                                        detail: DisplayPath.tilde(root + "/" + folder, home: context.home), group: group,
                                        note: String(localized: "Claude Code's own data: MacDust leaves it alone."),
                                        minSize: 50_000_000))
        }
        return candidates
    }

    // MARK: Background tasks

    /// A background task of Claude Code that ended: `jobs/<id>`, its `state.json`, and the working files in `tmp`.
    struct FinishedJob: Sendable {
        let folder: String
        let name: String
        let ended: Date
        let stamp: FileStamp
        var files: String { folder + "/tmp" }
        var state: String { folder + "/state.json" }
    }

    /// States a task does not leave on its own. Any other (or one this version does not know) keeps its files.
    static let endedStates: Set<String> = ["done", "failed"]
    static let finishedJobDays = 7

    /// Tasks ended for a week, with nothing changed since in their files, not pinned, and with no work left in flight.
    static func finishedJobs(_ jobs: String, now: Date) -> [FinishedJob] {
        let cutoff = now.addingTimeInterval(-Double(finishedJobDays) * 86_400)
        let pins = DiskUsage.exists(jobs + "/pins.json") ? (try? String(contentsOfFile: jobs + "/pins.json", encoding: .utf8)) : ""
        guard let pins else { return [] }
        return Measure.subdirectories(jobs).sorted().compactMap { folder in
            let id = (folder as NSString).lastPathComponent
            let state = folder + "/state.json"
            guard !pins.contains(id), DiskUsage.isDirectory(folder + "/tmp"), let info = DiskUsage.info(state), !info.isDirectory, !info.isSymlink,
                  info.modified < cutoff, let data = FileManager.default.contents(atPath: state),
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let ended = json["state"] as? String, endedStates.contains(ended) else { return nil }
            let inFlight = json["inFlight"] as? [String: Any] ?? [:]
            guard ["tasks", "queued"].allSatisfy({ (inFlight[$0] as? Int ?? 0) == 0 }), !Measure.changed(folder + "/tmp", since: cutoff)
            else { return nil }
            let name = (json["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id
            return FinishedJob(folder: folder, name: name, ended: info.modified,
                               stamp: FileStamp(id: info.id, length: info.length, modified: info.modified))
        }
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

    // MARK: Other agents' versions

    static func realPath(_ path: String) -> String? {
        realpath(path, nil).map { pointer in
            defer { free(pointer) }
            return String(cString: pointer)
        }
    }

    /// Version names under `dir` that processes run from.
    static func runningVersions(in dir: String) -> Set<String> {
        Set(RunningProcesses.paths().filter { $0.hasPrefix(dir + "/") }
            .compactMap { $0.dropFirst(dir.count + 1).split(separator: "/").first.map(String.init) })
    }

    /// Versions that can go: all but the ones to keep, the newest (by `newer`) and the ones running.
    static func oldVersions(names: [String], keep: Set<String>, running: Set<String>,
                            newer: (String, String) -> Bool) -> [String] {
        let newest = names.max { newer($1, $0) }
        return names.filter { $0 != newest && !keep.contains($0) && !running.contains($0) }.sorted()
    }

    /// The version a launcher link runs: `~/.local/bin/cursor-agent` → `<dir>/<version>/cursor-agent`. `.some(nil)`
    /// without a launcher; nil when the link exists but leads elsewhere (then nothing can be told apart).
    static func activeVersion(launcher: String, dir: String) -> String?? {
        guard DiskUsage.info(launcher)?.isSymlink == true else { return .some(nil) }
        guard let real = realPath(launcher), let base = realPath(dir), real.hasPrefix(base + "/") else { return nil }
        return .some(real.dropFirst(base.count + 1).split(separator: "/").first.map(String.init))
    }

    /// Agent CLIs that keep each downloaded version beside the one in use (like Claude Code's own updater).
    private func agentCLIVersions(_ context: ScanContext) -> [Candidate] {
        let cursorWorker = "Library/Application Support/Cursor/User/globalStorage/anysphere.cursor-agent-worker/agent-cli/.local"
        let tools: [(name: String, dir: String, launcher: String)] = [
            ("Cursor Agent", ".local/share/cursor-agent/versions", ".local/bin/cursor-agent"),
            ("Cursor Agent", cursorWorker + "/share/cursor-agent/versions", cursorWorker + "/bin/cursor-agent"),
            ("GitHub Copilot CLI", ".copilot/pkg/universal", ".local/bin/copilot"),
        ]
        return tools.compactMap { tool in
            let dir = context.path(tool.dir)
            let names = Measure.subdirectories(dir).map { ($0 as NSString).lastPathComponent }
            guard names.count > 1, case .some(let active) = Self.activeVersion(launcher: context.path(tool.launcher), dir: dir)
            else { return nil }
            let dates = Dictionary(uniqueKeysWithValues: names.map { ($0, DiskUsage.info(dir + "/" + $0)?.modified ?? .distantPast) })
            let old = Self.oldVersions(names: names, keep: Set([active].compactMap { $0 }), running: Self.runningVersions(in: dir),
                                       newer: { dates[$0]! > dates[$1]! })
            guard !old.isEmpty else { return nil }
            let paths = old.map { dir + "/" + $0 }
            return Candidate(id: "ai.versions:\(dir)", category: category,
                             title: String(localized: "Old \(tool.name) versions (\(old.count))"), paths: paths,
                             safety: .safe, method: .remove, detail: old.joined(separator: ", "), group: tool.name,
                             note: String(localized: "Downloaded by its updater. The version in use, the newest and the ones still running stay."),
                             blockedBy: AppRef(name: tool.name, folders: paths), roots: [dir])
        }
    }

    /// Claude Desktop keeps the Claude Code it runs in `claude-code/<version>` (and `claude-code-vm/<version>` for its
    /// VM); `claude-code-vm/.sdk-version` names the one in use.
    static func claudeDesktopSDKVersion(_ text: String) -> String? {
        let version = text.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        guard let first = version.first, first.isNumber, !version.contains("/"), !version.contains("..") else { return nil }
        return version
    }

    private func claudeDesktopBuilds(_ context: ScanContext) -> [Candidate] {
        let support = context.path("Library/Application Support/Claude")
        let folders = [support + "/claude-code", support + "/claude-code-vm"]
        guard let text = try? String(contentsOfFile: support + "/claude-code-vm/.sdk-version", encoding: .utf8),
              let current = Self.claudeDesktopSDKVersion(text) else { return [] }
        let names = Set(folders.flatMap(DiskUsage.entries).filter { $0.first?.isNumber == true })
        let old = Self.oldVersions(names: Array(names), keep: [current], running: Set(folders.flatMap(Self.runningVersions)),
                                   newer: { ToolLocator.compareVersions($1, $0) })
        let paths = old.flatMap { name in folders.map { $0 + "/" + name } }.filter(DiskUsage.exists)
        guard !paths.isEmpty else { return [] }
        return [Candidate(id: "ai.claudedesktop.builds", category: category,
                          title: String(localized: "Old Claude Code builds of Claude Desktop (\(old.count))"), paths: paths,
                          safety: .safe, method: .remove, detail: old.joined(separator: ", "), group: "Claude Desktop",
                          note: String(localized: "Claude Desktop downloads the Claude Code it runs. The version in use and the newest stay."),
                          blockedBy: AppRef(name: "Claude", bundleIDs: ["com.anthropic.claudefordesktop"], folders: paths),
                          roots: folders)]
    }

    /// Codex's app server keeps every release it installed: `current` links to the one in use and
    /// `auto-update-version` names the one being installed.
    static func codexDaemonKeep(current: String?, releases: String, autoUpdate: String?) -> Set<String>? {
        guard let current, (current as NSString).deletingLastPathComponent == releases else { return nil }
        var keep: Set<String> = [(current as NSString).lastPathComponent]
        if let autoUpdate {
            let name = autoUpdate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard name.first?.isNumber == true || name.hasPrefix("local-"), !name.contains("/") else { return nil }
            keep.insert(name)
        }
        return keep
    }

    private func codexDaemon(_ root: String, context: ScanContext) -> [Candidate] {
        let base = root + "/packages/app-server-daemon"
        let releases = base + "/releases"
        let names = Measure.subdirectories(releases).map { ($0 as NSString).lastPathComponent }
        guard names.count > 1, DiskUsage.info(base + "/current")?.isSymlink == true,
              let realReleases = Self.realPath(releases) else { return [] }
        let autoUpdate = DiskUsage.exists(base + "/auto-update-version")
            ? ((try? String(contentsOfFile: base + "/auto-update-version", encoding: .utf8)) ?? "") : nil
        guard let keep = Self.codexDaemonKeep(current: Self.realPath(base + "/current"), releases: realReleases, autoUpdate: autoUpdate)
        else { return [] }
        let dates = Dictionary(uniqueKeysWithValues: names.map { ($0, DiskUsage.info(releases + "/" + $0)?.modified ?? .distantPast) })
        let old = Self.oldVersions(names: names, keep: keep, running: Self.runningVersions(in: releases),
                                   newer: { dates[$0]! > dates[$1]! })
        guard !old.isEmpty else { return [] }
        let paths = old.map { releases + "/" + $0 }
        let key = root == context.path(".codex") ? "" : ":" + root
        return [Candidate(id: "ai.codex.daemon" + key, category: category,
                          title: String(localized: "Old Codex app server releases (\(old.count))"), paths: paths,
                          safety: .safe, method: .remove, detail: old.joined(separator: ", "),
                          group: Self.label("Codex", root: root, defaultRoot: context.path(".codex"), home: context.home),
                          note: String(localized: "Installed by Codex's updater. The release in use and the one being installed stay."),
                          blockedBy: AppRef(name: Self.codexApp.name, bundleIDs: Self.codexApp.bundleIDs, folders: paths),
                          roots: [releases])]
    }

    /// agent-browser downloads Chrome for Testing builds (`chrome-<version>`, ~360 MB each). The newest, one named in
    /// its `config.json` and one changed in the last day stay.
    private func agentBrowsers(_ context: ScanContext) -> [Candidate] {
        let root = context.path(".agent-browser")
        let dir = root + "/browsers"
        let names = Measure.subdirectories(dir).map { ($0 as NSString).lastPathComponent }.filter { $0.hasPrefix("chrome-") }
        guard names.count > 1 else { return [] }
        let config = (try? String(contentsOfFile: root + "/config.json", encoding: .utf8)) ?? ""
        let recent = context.now.addingTimeInterval(-86_400)
        let keep = Set(names.filter { name in
            config.contains(dir + "/" + name) || config.contains("\"" + name + "\"")
                || (DiskUsage.info(dir + "/" + name)?.modified ?? .distantFuture) > recent
        })
        let old = Self.oldVersions(names: names, keep: keep, running: Self.runningVersions(in: dir),
                                   newer: { ToolLocator.compareVersions(String($1.dropFirst(7)), String($0.dropFirst(7))) })
        guard !old.isEmpty else { return [] }
        let paths = old.map { dir + "/" + $0 }
        return [Candidate(id: "ai.agentbrowser", category: category,
                          title: String(localized: "Old agent-browser Chrome builds (\(old.count))"), paths: paths,
                          safety: .review, method: .remove, detail: old.joined(separator: ", "), group: "agent-browser",
                          note: String(localized: "Downloaded again by agent-browser install. The newest and the pinned one stay."),
                          blockedBy: AppRef(name: "agent-browser", folders: paths), roots: [dir])]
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
