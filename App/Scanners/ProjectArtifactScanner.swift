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
        let roots = Self.validRoots(context)
        let agentRoots = Self.agentWorktreeRoots(home: context.home)
            .filter { root in !context.isExcluded(root) && !roots.contains { root == $0 || root.hasPrefix($0 + "/") } }
        var report = ScanReport()
        if roots.isEmpty {
            report.notices.append(Notice(text: String(localized: "Add your project folders in Settings to find their builds and node_modules.")))
        }
        let found = await Parallel.map(roots + agentRoots) { walk($0, context: context) }.flatMap { $0 }
        let inner = await Parallel.map(found) { found in
            (protection: Self.innerProtection(found.path) ?? Self.userData(in: found.path, rule: found.match.rule).map(Protection.data),
             shipped: found.match.rule.family == .builds
                ? Self.shippedFiles(found.path) + (found.match.rule.name == "build" ? Self.androidReleases(found.path) : []) : [],
             proven: found.match.safety != .safe || !Self.isOrdinaryName(found.path) || Self.looksGenerated(found.path))
        }
        let artifacts = found.map { (path: $0.path, project: Self.projectRoot(of: ($0.path as NSString).deletingLastPathComponent, scanRoot: $0.root)) }
        let tracked = await Self.gitTracked(artifacts)
        let candidates = zip(found, inner).map { found, inner in
            candidate(for: found, context: context, agentRoots: agentRoots,
                      protection: inner.protection ?? tracked[found.path] ?? .none, shipped: inner.shipped,
                      proven: inner.proven)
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
        /// It holds a file of the user's that no build makes again (`userData`).
        case data(String)
        /// The project is a Git repository but Git could not be asked: to the Trash rather than deleted.
        case unknown

        var note: String? {
            switch self {
            case .none, .unknown: nil
            case .tracked: String(localized: "Git tracks files in this folder: MacDust leaves it alone.")
            case .repository: String(localized: "This folder holds another Git repository: MacDust leaves it alone.")
            case .keys: String(localized: "This folder holds keys (*-keypair.json) that may exist nowhere else: MacDust leaves it alone.")
            case .data(let name): String(localized: "Holds \(name), which nothing makes again: MacDust leaves it alone.")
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

    /// What a tool keeps for the user in a folder that is otherwise generated, nil when there is none: Godot's export
    /// passwords and encryption key, the databases of a Dart program run on the Mac (sqflite), the copy of an unsaved
    /// scene Unity leaves when it crashes, a Terraform state kept locally under Terragrunt's cache.
    static func userData(in path: String, rule: ArtifactRule) -> String? {
        switch rule.name {
        case ".godot": return DiskUsage.exists(path + "/export_credentials.cfg") ? "export_credentials.cfg" : nil
        case ".dart_tool": return DiskUsage.entries(path + "/sqflite_common_ffi/databases").first
        case "Temp": return DiskUsage.exists(path + "/__Backupscenes") ? "__Backupscenes" : nil
        case ".terragrunt-cache": return terraformState(in: path)
        default: return nil
        }
    }

    /// A `terraform.tfstate` (or its backup, or `terraform.tfstate.d`) anywhere under `path`. The one in `.terraform` only
    /// names the backend.
    static func terraformState(in path: String) -> String? {
        var folders = [path]
        var next = 0
        while next < folders.count, next < 20_000 {
            let dir = folders[next]
            next += 1
            for name in DiskUsage.entries(dir) {
                if name.hasPrefix("terraform.tfstate") { return name }
                guard name != ".terraform", name != ".git", let info = DiskUsage.info(dir + "/" + name), info.isDirectory, !info.isSymlink
                else { continue }
                folders.append(dir + "/" + name)
            }
        }
        return nil
    }

    /// What an Android release leaves in Gradle's `outputs`: the bundle or APK as signed, and `mapping.txt`, the only way
    /// to read that release's crash reports. In the module's own `build`, or one level down (Flutter's `build/app`).
    static func androidReleases(_ path: String) -> [String] {
        let modules = [""] + DiskUsage.entries(path).filter { DiskUsage.isDirectory(path + "/" + $0) }.map { $0 + "/" }
        return modules.flatMap { module -> [String] in
            var found: [String] = []
            var folders = [(module + "outputs", 1)]
            var next = 0
            while next < folders.count, next < 500 {
                let (relative, depth) = folders[next]
                next += 1
                for name in DiskUsage.entries(path + "/" + relative) {
                    let child = relative + "/" + name
                    switch (name as NSString).pathExtension.lowercased() {
                    case "aab" where !name.lowercased().contains("debug"): found.append(child)
                    case "apk" where name.lowercased().contains("release"): found.append(child)
                    case "txt" where name == "mapping.txt": found.append(child)
                    default:
                        if depth < 6, let info = DiskUsage.info(path + "/" + child), info.isDirectory, !info.isSymlink {
                            folders.append((child, depth + 1))
                        }
                    }
                }
            }
            return found.sorted()
        }
    }

    /// Files a build folder may hold that someone shipped or is about to ship: `xcodebuild archive -archivePath
    /// build/App.xcarchive`, Flutter's `build/ios/archive` and `build/ios/ipa`, an exported .ipa or .pkg, a notarized
    /// DMG or zip, Tauri's `target/release/bundle/dmg`. A new build does not give them back as they were: an
    /// archive's dSYMs are the only way to read the crash reports of that build.
    static let shippedExtensions: Set<String> = ["xcarchive", "ipa", "dmg", "pkg", "zip"]
    /// Folders not entered while looking for them: bundles, Xcode's `.noindex` intermediates and index, checked-out
    /// packages (their own zips are not the user's), Rust's and Gradle's intermediates.
    static let shippedSkippedExtensions: Set<String> = ["app", "appex", "framework", "xcframework", "bundle", "dsym",
                                                        "noindex", "swiftmodule", "build"]
    static let shippedSkippedNames: Set<String> = ["SourcePackages", "checkouts", "artifacts", "node_modules", ".git",
                                                   "deps", "incremental", ".fingerprint", "intermediates", "tmp"]

    /// Shipped files in a build folder, relative to it, four levels deep at most
    /// (`release/bundle/dmg/App.dmg` in `target`). Links are not followed; a tree of more than `limit` folders is
    /// only partly read, the shallow ones first, so a huge one costs little.
    static func shippedFiles(_ path: String, maxDepth: Int = 4, limit: Int = 2_000) -> [String] {
        var found: [String] = []
        // A folder and the depth of its entries' parent: the artifact's own entries are at depth 1.
        var queue: [(relative: String, depth: Int)] = [("", 0)]
        var read = 0
        while read < limit, read < queue.count, found.count < 20 {
            let (relative, depth) = queue[read]
            read += 1
            for name in DiskUsage.entries(relative.isEmpty ? path : path + "/" + relative) {
                let child = relative.isEmpty ? name : relative + "/" + name
                let ext = (name as NSString).pathExtension.lowercased()
                if shippedExtensions.contains(ext) {
                    found.append(child)
                    continue
                }
                guard depth + 1 < maxDepth, !shippedSkippedExtensions.contains(ext), !shippedSkippedNames.contains(name),
                      let info = DiskUsage.info(path + "/" + child), info.isDirectory, !info.isSymlink else { continue }
                queue.append((child, depth + 1))
            }
        }
        return found.sorted()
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

    /// Every question to Git goes through here. A project someone else made (a zip, a shared folder) carries its own
    /// `.git/config`, which can name commands: a scan must never run them. `core.fsmonitor` runs when Git reads the
    /// index; `core.sshCommand`, `ext::` addresses and credential helpers when it fetches an object a partial clone
    /// lacks (`check-ignore` reads a missing `.gitignore` that way). So no monitor, no hook, no write to the index, and no
    /// fetch: the variables win over any setting of the project's.
    static func askGit(_ git: String, in project: String, _ arguments: [String]) async -> ShellResult {
        await Shell.run(git, ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "core.quotePath=false",
                              "--no-optional-locks", "-C", project] + arguments,
                        timeout: 60, environment: gitWithoutNetwork)
    }

    static let gitWithoutNetwork = ["GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": "none", "GIT_TERMINAL_PROMPT": "0"]

    /// Artifacts in which Git tracks at least one file: one `git ls-files` per project. When Git cannot answer, the
    /// project's artifacts are `.unknown`.
    static func gitTracked(_ artifacts: [(path: String, project: String)]) async -> [String: Protection] {
        let byProject = Dictionary(grouping: artifacts.filter { isInGitRepository($0.project) }, by: \.project)
        guard !byProject.isEmpty else { return [:] }
        guard let git = ToolLocator.usableGit() else {
            var result: [String: Protection] = [:]
            for artifact in byProject.values.joined() { result[artifact.path] = .unknown }
            return result
        }
        return await perProject(byProject) { project, artifacts in
            var result: [String: Protection] = [:]
            let relatives = artifacts.map { $0.path.hasPrefix(project + "/") ? String($0.path.dropFirst(project.count + 1)) : $0.path }
            let listed = await askGit(git, in: project, ["ls-files", "-z", "--"] + relatives)
            guard listed.ok else {
                for artifact in artifacts { result[artifact.path] = .unknown }
                return result
            }
            let files = listed.stdout.split(separator: "\0").map(String.init)
            for (artifact, relative) in zip(artifacts, relatives) where files.contains(where: { $0 == relative || $0.hasPrefix(relative + "/") }) {
                result[artifact.path] = .tracked
            }
            return result
        }
    }

    /// Asks Git about each project, eight at a time, and gathers the answers (one project's paths are never another's).
    private static func perProject<Value: Sendable>(
        _ projects: [String: [(path: String, project: String)]],
        _ ask: @escaping @Sendable (String, [(path: String, project: String)]) async -> [String: Value]) async -> [String: Value] {
        await withTaskGroup(of: [String: Value].self) { group in
            var waiting = projects.makeIterator()
            func next() {
                guard let (project, artifacts) = waiting.next() else { return }
                group.addTask { await ask(project, artifacts) }
            }
            for _ in 0..<8 { next() }
            var result: [String: Value] = [:]
            for await answer in group {
                result.merge(answer) { a, _ in a }
                next()
            }
            return result
        }
    }

    /// Names people also give to folders of their own: `build` may hold scripts written by hand. `.next`, `.build` or
    /// `__pycache__` only ever come from a tool.
    static let ordinaryNames: Set<String> = ["build", "bin", "obj", "target", "temp", "coverage", "intermediate", "deps", "out", "dist",
                                             "storybook-static"]

    static func isOrdinaryName(_ path: String) -> Bool { ordinaryNames.contains((path as NSString).lastPathComponent.lowercased()) }

    /// What only a build tool leaves in its folder: `CACHEDIR.TAG` (Cargo…), CMake's cache, Xcode's build data, Gradle's
    /// intermediates and classes, Flutter's build ID, MSBuild's restore file, Maven's, a coverage report, Storybook's
    /// manager, Unreal's build rules, React Native's generated code.
    static let buildMarks = ["CACHEDIR.TAG", ".rustc_info.json", "CMakeCache.txt", "XCBuildData", "Intermediates.noindex", "intermediates",
                             "classes/java", "classes/kotlin", ".last_build_id", "project.assets.json", "maven-status", "maven-archiver",
                             "debug/.fingerprint", "release/.fingerprint", "lcov-report", "lcov.info", "coverage-final.json", "sb-manager",
                             "Build/BuildRules", "ShaderAutogen", "generated/ios"]

    /// A build tool made this folder: it holds one of `buildMarks`, or nothing but folders that do (a script's `build/sim`
    /// and `build/device`) and logs. That Git ignores it proves nothing: people keep screenshots and films there too.
    static func looksGenerated(_ path: String, depth: Int = 0) -> Bool {
        let entries = DiskUsage.entries(path)
        var own = entries.filter { $0 != ".DS_Store" && !$0.hasSuffix(".log") }
        if DiskUsage.isDirectory(path + "/Build/Intermediates.noindex") {
            // `xcodebuild -derivedDataPath build`: what else was put beside Xcode's files is not Xcode's.
            own.removeAll(where: BuildSignature.derivedDataEntries.contains)
            if own.isEmpty { return true }
        } else if buildMarks.contains(where: { DiskUsage.exists(path + "/" + $0) }) || entries.contains(where: { $0.hasPrefix("bdist.") }) {
            // (setuptools' `build/bdist.macosx-26-arm64`)
            return true
        }
        return depth == 0 && !own.isEmpty && own.allSatisfy { DiskUsage.isDirectory(path + "/" + $0) && looksGenerated(path + "/" + $0, depth: 1) }
    }

    /// Folders of these repositories that Git does not keep, ignored or never added: the topmost ones, full paths.
    /// One `git ls-files` per repository; none when Git cannot answer.
    static func outsideGit(_ repositories: [String]) async -> [String] {
        guard !repositories.isEmpty, let git = ToolLocator.usableGit() else { return [] }
        let asked = Dictionary(repositories.map { ($0, [(path: $0, project: $0)]) }, uniquingKeysWith: { a, _ in a })
        return await perProject(asked) { repository, _ -> [String: Bool] in
            let listed = await askGit(git, in: repository, ["ls-files", "-z", "--others", "--directory", "--no-empty-directory"])
            guard listed.ok else { return [:] }
            let folders = listed.stdout.split(separator: "\0").filter { $0.hasSuffix("/") && $0 != "./" }.map { repository + "/" + $0.dropLast() }
            return Dictionary(folders.map { ($0, true) }, uniquingKeysWith: { a, _ in a })
        }.keys.sorted()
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

    /// The project folders to search.
    static func validRoots(_ context: ScanContext) -> [String] {
        context.projectRoots.filter { DiskUsage.isDirectory($0) && PathGuard.isValidRoot($0, home: context.home) }
    }

    func walk(_ root: String, context: ScanContext) -> [Found] { explore(root, context: context).found }

    /// Depth-first walk that never follows a link and never enters an artifact it found. Also gives the Git repositories
    /// it went through.
    func explore(_ root: String, context: ScanContext) -> (found: [Found], repositories: [String]) {
        var found: [Found] = []
        var repositories: [String] = []
        // Chosen in Xcode's settings: on the Xcode page.
        let xcodeFolders = Set(XcodeScanner.locations(context).derivedData)
        var stack = [(root, 0)]
        while let (dir, depth) = stack.popLast() {
            if Task.isCancelled { break }
            let entries = DiskUsage.entries(dir)
            if entries.contains(".git") { repositories.append(dir) }
            for name in entries {
                let path = dir + "/" + name
                guard !context.isExcluded(path), DiskUsage.isDirectory(path), !xcodeFolders.contains(path) else { continue }
                let parentName = (dir as NSString).lastPathComponent
                if let match = ArtifactRules.match(name: name, siblings: entries, inner: { DiskUsage.entries(path) },
                                                   parentName: parentName,
                                                   parentSiblings: { DiskUsage.entries((dir as NSString).deletingLastPathComponent) }) {
                    // A script's `build` with DerivedData folders beside other files: only those are offered.
                    if match.safety == .safe, Self.isOrdinaryName(path), depth + 1 < Self.maxDepth, !Self.looksGenerated(path),
                       DiskUsage.entries(path).contains(where: { BuildSignature.isDerivedData(path + "/" + $0) }) {
                        stack.append((path, depth + 1))
                        continue
                    }
                    found.append(Found(path: path, root: root, match: match))
                    continue
                }
                if name != ".git", BuildSignature.isDerivedData(path) {
                    found.append(Found(path: path, root: root, match: .init(rule: ArtifactRules.xcodeBuild, safety: .safe,
                                                                            markerName: "info.plist", markerIsInner: true)))
                    continue
                }
                if BuildSignature.isUnityExport(path, scanRoot: root) {
                    found.append(Found(path: path, root: root, match: .init(rule: ArtifactRules.unityExport, safety: .review,
                                                                            markerName: BuildSignature.unityProject, markerIsInner: true)))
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
        return (found, repositories)
    }

    private func candidate(for found: Found, context: ScanContext, agentRoots: [String], protection: Protection,
                           shipped: [String], proven: Bool) -> Candidate {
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
        // Hand-made changes in Unity's Xcode project exist nowhere else.
        var method = found.match.markerName == BuildSignature.unityProject ? Candidate.Method.trash : .byPolicy
        var note = found.match.rule.note
        if let reason = protection.note {
            (safety, method, note) = (.review, .none, reason)
        } else {
            if !shipped.isEmpty {
                // A build folder is otherwise deleted for good, the archives and DMGs in it included.
                (safety, method) = (.caution, .byPolicy)
                badges.insert(String(localized: "Holds archives"), at: 0)
                let names = shipped.prefix(3).joined(separator: ", ")
                    + (shipped.count > 3 ? String(localized: " and \(shipped.count - 3) more") : "")
                note = String(localized: "Holds \(names): files you may have shipped, which no new build gives back as they were (an archive's dSYMs and an Android mapping.txt read that build's crash reports). Goes to the Trash.")
            }
            if safety == .safe, !proven {
                (safety, method) = (.review, .trash)
                note += " " + String(localized: "Nothing in this folder shows that a build tool made it: it may hold your own files. Look inside first. Goes to the Trash.")
            }
            if protection == .unknown {
                (safety, method) = (.caution, .byPolicy)
                note += " " + String(localized: "Git could not say whether it tracks files here: goes to the Trash.")
            }
        }
        return Candidate(id: "project:\(found.path)", category: category, title: relative, paths: [found.path],
                         safety: safety, method: method, detail: found.match.rule.kind + " · " + DisplayPath.tilde(found.path),
                         group: Self.groupName(project: project), family: found.match.rule.family, note: note, badges: badges,
                         blockedBy: Self.engine(of: found.match, folder: worktree ? project : found.path)
                            ?? AppRef(name: relative, folders: [worktree ? project : found.path]),
                         roots: [found.root], markers: [marker], lastUsed: lastUsed)
    }

    /// Unity and Unreal keep these folders open while a project is: any running editor blocks them. A running xcodebuild
    /// blocks the DerivedData folders scripts make: `-derivedDataPath dd` does not say which one it writes in.
    static func engine(of match: ArtifactRules.Match, folder: String) -> AppRef? {
        if match.rule.name == ArtifactRules.xcodeBuild.name, match.markerIsInner {
            return AppRef(name: "xcodebuild", processNames: ["xcodebuild"], folders: [folder])
        }
        if match.markerName == "ProjectSettings" || match.markerName == BuildSignature.unityProject { return AppRef(name: "Unity", processNames: ["Unity"], folders: [folder]) }
        if match.rule.kind == "Unreal" { return AppRef(name: "Unreal Editor", processNames: ["UnrealEditor", "UE4Editor"], folders: [folder]) }
        return nil
    }

    /// The project's folder name; for a worktree Claude Code made in a project, `<project> · <worktree>`.
    static func groupName(project: String) -> String {
        let name = (project as NSString).lastPathComponent
        guard let range = project.range(of: "/.claude/worktrees/", options: .backwards) else { return name }
        return (String(project[..<range.lowerBound]) as NSString).lastPathComponent + " · " + name
    }

    /// The nearest folder holding `.git`, up to the scan root; else the nearest one holding a project file, or `dir`.
    static func projectRoot(of dir: String, scanRoot: String) -> String {
        var current = dir
        while current.hasPrefix(scanRoot + "/") {
            if DiskUsage.exists(current + "/.git") { return current }
            current = (current as NSString).deletingLastPathComponent
        }
        current = dir
        while current.hasPrefix(scanRoot + "/") {
            if LargeFilesScanner.isProject(DiskUsage.entries(current)) { return current }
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
