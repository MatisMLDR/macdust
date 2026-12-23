import Foundation

// Standalone checks (no XCTest), compiled with the app's model, engine and scanners by Tests/run.sh.

nonisolated(unsafe) var failures = 0
nonisolated(unsafe) var passed = 0

func check(_ condition: Bool, _ label: String, file: String = #file, line: Int = #line) {
    if condition { passed += 1 } else {
        failures += 1
        print("FAIL \(label) (line \(line))")
    }
}

func fixture(_ name: String) -> Data {
    let dir = (#filePath as NSString).deletingLastPathComponent + "/Fixtures/"
    return FileManager.default.contents(atPath: dir + name) ?? Data()
}

func makeTempDir() -> String {
    let base = NSTemporaryDirectory() + "macdust-checks-\(UUID().uuidString)"
    try! FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
    // /var is a link to /private/var: work on the real path, as the cleaner requires.
    let real = realpath(base, nil)!
    defer { free(real) }
    return String(cString: real)
}

func write(_ path: String, bytes: Int = 10) {
    try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: path, contents: Data(repeating: 7, count: bytes))
}

func mkdir(_ path: String) { try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true) }

@main
struct MacDustChecks {
    static func main() async {
        // Cleanups run by these checks are logged in a temporary file, not in the user's history.
        let log = makeTempDir() + "/MacDust.log"
        setenv("MACDUST_LOG", log, 1)
        // Results kept between launches go to a temporary file too.
        setenv("MACDUST_SCAN_CACHE", (log as NSString).deletingLastPathComponent + "/LastScan.json", 1)
        check(ActivityLog.path == log, "checks log to a temporary file")
        // Suites share nothing but the counters: Tests/run.sh runs them in several processes (`MACDUST_SHARD=1/4`).
        let suites: [(name: String, run: () async -> Void)] = [
            ("pathGuard", pathGuard), ("artifactRules", artifactRules), ("parsers", parsers), ("simctl", simctl), ("diskUsage", diskUsage),
            ("projectWalk", projectWalk), ("cleanerRefusals", cleanerRefusals), ("measure", measure), ("huggingFaceBlobs", huggingFaceBlobs),
            ("modelFinder", modelFinder), ("movedFolders", movedFolders), ("scanCache", scanCache), ("bubbles", bubbles),
            ("shellProfile", shellProfile), ("androidParsers", androidParsers), ("androidFakeHome", androidFakeHome), ("toolHomes", toolHomes),
            ("cacheSweep", cacheSweep), ("phaseBRules", phaseBRules), ("phaseBParsers", phaseBParsers),
            ("toolchainsFakeHome", toolchainsFakeHome), ("appLanguage", appLanguage), ("nestedArtifact", nestedArtifact),
            ("xcodeChecks", xcodeChecks), ("dockerDetails", dockerDetails), ("liveCleanup", liveCleanup), ("fromMole", fromMole),
            ("forEveryone", forEveryone), ("safetyAudit", safetyAudit), ("safeMeansSafe", safeMeansSafe), ("dataInGenerated", dataInGenerated),
            ("largeFiles", largeFiles),
            ("applications", applications), ("safeOnly", safeOnly), ("sections", sections), ("temporary", temporary),
            ("reviewList", reviewList), ("buildSignatures", buildSignatures), ("finishedJobs", finishedJobs), ("outsideGit", outsideGit),
        ]
        let shard = (ProcessInfo.processInfo.environment["MACDUST_SHARD"] ?? "1/1").split(separator: "/").compactMap { Int($0) }
        let (part, parts) = shard.count == 2 && shard[1] > 0 ? (shard[0], shard[1]) : (1, 1)
        for (index, suite) in suites.enumerated() where index % parts == part - 1 {
            let start = Date()
            await suite.run()
            let seconds = Date().timeIntervalSince(start)
            if seconds > 1 { print(String(format: "  %@: %.1f s", suite.name, seconds)) }
        }
        try? FileManager.default.removeItem(atPath: (log as NSString).deletingLastPathComponent)
        print(failures == 0 ? "OK: \(passed) checks" : "\(failures) failure(s), \(passed) passed")
        exit(failures == 0 ? 0 : 1)
    }

    static func appLanguage() {
        check(AppLanguage(stored: nil) == .system, "no app-domain languages: follow macOS")
        check(AppLanguage(stored: ["fr-FR"]) == .fr, "French with a region")
        check(AppLanguage(stored: ["en"]) == .en, "English")
        check(AppLanguage(stored: ["de"]) == .system, "an unsupported language follows macOS")
        check(AppLanguage.system.stored == nil && AppLanguage.fr.stored == ["fr"], "stored values")
    }

    static func pathGuard() {
        let home = "/Users/t"
        let dev = ["/Users/t/Developer"]
        func allowed(_ path: String, _ roots: [String]) -> Bool { PathGuard.check(path, roots: roots, home: home) == .allowed }
        check(allowed("/Users/t/Developer/app/node_modules", dev), "artifact inside a root")
        check(!allowed("/Users/t/Developer", dev), "the root itself")
        check(!allowed("/Users/t", dev), "home")
        check(!allowed("/", dev), "slash")
        check(!allowed("/Users/t/Developer/app/.git/objects", dev), "inside .git")
        check(!allowed("/Users/t/Developer/../Documents/x", dev), "dot-dot")
        check(!allowed("/Users/t/Developer/app/", dev), "trailing slash")
        check(!allowed("Developer/app/node_modules", dev), "relative")
        check(!allowed("/Users/t/Developer//node_modules", dev), "empty component")
        check(!allowed("/Users/t/Documents/x", ["/Users/t/Documents"]), "Documents is never a root")
        check(!allowed("/Users/t/x", ["/Users/t"]), "home is never a root")
        check(!allowed("/Users/t/Developer2/x", dev), "prefix without slash")
        let project = ["/Users/t/.claude/projects/p"]
        check(allowed("/Users/t/.claude/projects/p/s.jsonl", project), "a transcript")
        check(!allowed("/Users/t/.claude/projects/p/memory", project), "Claude memory folder")
        check(!allowed("/Users/t/.claude/projects/p/memory/a.md", project), "Claude memory file")
        check(allowed("/Applications/Xcode-26.app", ["/Applications"]), "an old Xcode")
        check(!allowed("/Applications", ["/Applications"]), "/Applications itself")
        check(!allowed("/System/Library/x", ["/System"]), "/System")
        check(!allowed("/Users/t/Library/Caches", ["/Users/t/Library"]), "Library/Caches itself")
        check(allowed("/Users/t/Library/Caches/Homebrew", ["/Users/t/Library/Caches"]), "a cache inside Caches")
        check(!allowed("/Users/t/Library/Preferences/x.plist", ["/Users/t/Library"]), "preferences")
        check(!allowed("/Users/t/.ssh/id_ed25519", ["/Users/t/.ssh"]), "ssh keys")
        let other = ["/Users/t/.claude-work/projects/-Users-t-app"]
        check(allowed("/Users/t/.claude-work/projects/-Users-t-app/s.jsonl", other), "a transcript of another config")
        check(allowed("/Users/t/.claude-work/projects/-Users-t-app/abc/tool.txt", other), "a session folder of another config")
        check(!allowed("/Users/t/.claude-work/projects/-Users-t-app/memory", other), "memory of another config")
        check(!allowed("/Users/t/.claude-work/projects/-Users-t-app/memory/a.md", other), "memory file of another config")
        check(!allowed("/Users/t/.claude-work/projects/-Users-t-app", ["/Users/t/.claude-work/projects"]),
              "a whole Claude project folder")
        check(allowed("/Users/t/Developer/projects/app/node_modules", dev), "a folder named projects in a project path")
    }

    static func artifactRules() {
        func match(_ name: String, _ siblings: [String], inner: [String] = []) -> ArtifactRules.Match? {
            ArtifactRules.match(name: name, siblings: siblings + [name], inner: { inner })
        }
        check(match("node_modules", ["package.json"])?.safety == .review, "node_modules beside package.json")
        check(match("node_modules", ["README.md"]) == nil, "node_modules without package.json")
        check(match("build", ["project.yml"])?.safety == .safe, "Xcode build")
        check(match("build", ["App.xcodeproj"])?.safety == .safe, "build beside an .xcodeproj")
        check(match("build", ["package.json", "project.yml"])?.safety == .caution, "most careful marker wins")
        check(match("build", ["notes.txt"]) == nil, "a plain build folder")
        check(match("dist", ["package.json"])?.safety == .caution, "dist is cautious")
        check(match(".venv", [], inner: ["pyvenv.cfg", "bin"])?.markerIsInner == true, "virtual environment")
        check(match(".venv", [], inner: ["bin"]) == nil, ".venv without pyvenv.cfg")
        check(match("Photos", ["package.json"]) == nil, "unknown folder name")
        check(ArtifactRules.matches("*.xcodeproj", "App.xcodeproj"), "glob match")
        check(!ArtifactRules.matches("*.xcodeproj", ".xcodeproj"), "glob needs a name")
    }

    static func parsers() {
        check(Bytes.parse("1.23GB") == 1_230_000_000, "docker GB")
        check(Bytes.parse("512MB") == 512_000_000, "docker MB")
        check(Bytes.parse("3.4kB") == 3400, "docker kB")
        check(Bytes.parse("0B") == 0, "zero")
        check(Bytes.parse("1.2GB (45%)") == 1_200_000_000, "reclaimable with share")
        check(Bytes.parse("1.5GiB") == Int64(1.5 * 1024 * 1024 * 1024), "binary unit")
        check(Bytes.parse("N/A") == nil, "not a size")
        let brew = String(decoding: fixture("brew-cleanup.txt"), as: UTF8.self)
        check(PackageCacheScanner.brewFreedBytes(brew) == Int64(6.2 * 1024 * 1024 * 1024), "brew cleanup -n total")
        check(PackageCacheScanner.brewFreedBytes("Nothing to clean") == nil, "brew with nothing")
        let autoremove = "==> Would autoremove 2 unneeded formulae:\nlibfoo\nlibbar\n"
        check(PackageCacheScanner.brewAutoremoveFormulae(autoremove) == ["libfoo", "libbar"], "brew autoremove list")
        check(PackageCacheScanner.brewAutoremoveFormulae("") == [], "brew autoremove empty")
        let rows = DockerUsageRow.parse(String(decoding: fixture("docker-df.jsonl"), as: UTF8.self))
        check(rows.count == 4, "docker df rows")
        check(rows.first { $0.type == "Images" }?.reclaimable == 1_200_000_000, "docker images reclaimable")
        check(rows.first { $0.type == "Build Cache" }?.reclaimable == 845_300_000, "docker build cache")
        check(XcodeScanner.projectName(fromDerivedDataFolder: "Mixette-bkfwvlvhqyxgxzfmlbcuxbbzmcpy") == "Mixette",
              "DerivedData folder name")
        check(XcodeScanner.projectName(fromDerivedDataFolder: "ModuleCache.noindex") == "ModuleCache.noindex", "module cache")
        check(AIToolsScanner.projectName(fromClaudeFolder: "-Users-t-Developer-App", home: "/Users/t") == "Developer-App",
              "Claude project folder")
        check(AIModelScanner.repoName(fromCacheFolder: "models--mlx-community--parakeet-tdt-0.6b-v3")?.name
              == "mlx-community/parakeet-tdt-0.6b-v3", "Hugging Face repo")
        check(AIModelScanner.repoName(fromCacheFolder: "blobs") == nil, "Hugging Face non-repo")
        check(ToolLocator.compareVersions("v18.2.0", "v24.1.0"), "version order")
        check(!ToolLocator.compareVersions("v24.10.0", "v24.9.1"), "numeric version order")
        let stats = ContainerStat.parse(#"{"ID":"abc","Name":"db","MemUsage":"512MiB / 7.6GiB","CPUPerc":"1.2%"}"#)
        check(stats.first?.memory == 512 * 1024 * 1024, "docker stats memory")
        check(ResourceMonitor.processTitle(name: "2.1.331", path: "/Users/t/.local/share/claude/versions/2.1.331") == "claude 2.1.331",
              "version-named process")
        check(ResourceMonitor.processTitle(name: "node", path: "/opt/homebrew/bin/node") == "node", "plain process name")
    }

    static func simctl() {
        let runtimes = SimRuntime.decodeList(fixture("simctl-runtimes.json"))
        check(runtimes.count == 2, "runtimes decoded")
        check(runtimes.contains { $0.deviceSuffix == "iPhone19-4" }, "device-specific runtime")
        check(runtimes.contains { $0.build == "24B8117" && $0.deviceSuffix == nil }, "plain runtime")
        check(runtimes.first?.platformName == "iOS", "platform name")
        let list = try? JSONDecoder().decode(SimDeviceList.self, from: fixture("simctl-devices.json"))
        let devices = list?.devices.values.flatMap { $0 } ?? []
        check(devices.count == 3, "devices decoded")
        check(devices.filter(\.isSimslim).map(\.name) == ["Mixette slim"], "simslim device")
        check(devices.contains { $0.isAvailable == false }, "unavailable device")
        check(devices.contains { $0.isBooted }, "booted device")
        check(SimulatorScanner.runtimeLabel("com.apple.CoreSimulator.SimRuntime.iOS-27-2") == "iOS 27.2", "runtime label")
        check(SimulatorScanner.runtimeLabel("com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4") == "iOS 27.2 (iPhone19-4)",
              "device-specific runtime label")
    }

    static func diskUsage() {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let tree = dir + "/tree"
        write(tree + "/a.bin", bytes: 200_000)
        try? FileManager.default.linkItem(atPath: tree + "/a.bin", toPath: tree + "/a-link.bin")
        write(dir + "/outside.bin", bytes: 300_000)
        try? FileManager.default.linkItem(atPath: dir + "/outside.bin", toPath: tree + "/shared.bin")
        write(dir + "/big.bin", bytes: 1_000_000)
        try? FileManager.default.createSymbolicLink(atPath: tree + "/link", withDestinationPath: dir + "/big.bin")
        guard let usage = DiskUsage.measure(tree) else { return check(false, "measure the tree") }
        check(usage.allocated >= 500_000 && usage.allocated < 600_000, "hard links counted once, links not followed")
        check(usage.exclusive >= 200_000 && usage.exclusive < 300_000, "shared hard link left out of exclusive")
        check(DiskUsage.measure(dir + "/missing") == nil, "missing path")

        // Nested folders, an unreadable one inside (skipped) and an unreadable top (nil), like du.
        write(dir + "/nested/a/b/c/file.bin", bytes: 100_000)
        write(dir + "/nested/locked/secret.bin", bytes: 100_000)
        chmod(dir + "/nested/locked", 0)
        let nested = DiskUsage.measure(dir + "/nested")
        check(nested.map { $0.allocated >= 100_000 && $0.allocated < 200_000 } ?? false, "nested files, unreadable folder skipped")
        chmod(dir + "/nested", 0)
        check(DiskUsage.measure(dir + "/nested") == nil, "unreadable top")
        chmod(dir + "/nested", 0o755)
        chmod(dir + "/nested/locked", 0o755)
        check(DiskUsage.measure(dir + "/nested/a/b/c/file.bin").map { $0.exclusive >= 100_000 } ?? false, "a single file")

        // A tree large enough to be read by several threads, with hard links across its folders and to outside.
        let wide = dir + "/wide"
        for index in 0..<300 { write(wide + "/d\(index % 20)/e\(index)/f.bin", bytes: 5_000) }
        try? FileManager.default.linkItem(atPath: wide + "/d0/e0/f.bin", toPath: wide + "/d19/e299/twin.bin")
        try? FileManager.default.linkItem(atPath: wide + "/d1/e1/f.bin", toPath: dir + "/outside-twin.bin")
        var expected = DiskUsage.Usage(allocated: 0, exclusive: 0)
        var seen: Set<UInt64> = []
        var walker = [wide]
        while let path = walker.popLast() {
            var st = stat()
            lstat(path, &st)
            let bytes = Int64(st.st_blocks) * 512
            if (st.st_mode & S_IFMT) == S_IFDIR { walker += DiskUsage.entries(path).map { path + "/" + $0 } }
            if seen.insert(st.st_ino).inserted { expected.allocated += bytes }
            if st.st_nlink == 1 || (st.st_mode & S_IFMT) == S_IFDIR || path.hasSuffix("e0/f.bin") {
                expected.exclusive += path.hasSuffix("twin.bin") ? 0 : bytes
            }
        }
        check(DiskUsage.measure(wide) == expected, "parallel read, hard links merged: \(String(describing: DiskUsage.measure(wide))) vs \(expected)")
    }

    /// The last scan, kept for the next launch of the same build only.
    static func scanCache() {
        var item = Item(id: "pkg.npm", category: .packages, title: "npm", detail: "~/.npm", size: 42, safety: .safe,
                        action: .run([Command("npm", ["cache", "clean"])]), blockedBy: AppRef(name: "uv", processNames: ["uv"]),
                        fingerprints: ["/x": FileID(device: 1, inode: 2)])
        item.locations = ["/x"]
        let report = ScanReport(items: [item], notices: [Notice(text: "n", actionTitle: "Open", action: .openFullDiskAccess)])
        ScanCache.save([.packages: ScanCache.Entry(report: report, scannedAt: Date(timeIntervalSince1970: 1))], build: "a")
        let loaded = ScanCache.load(build: "a")
        check(loaded[.packages]?.report.items == [item] && loaded[.packages]?.report.notices == report.notices,
              "the last scan is read back whole")
        check(ScanCache.load(build: "b").isEmpty, "another build ignores it")
        try? FileManager.default.removeItem(at: ScanCache.url)
        check(ScanCache.load(build: "a").isEmpty, "no file: nothing")

        let repos = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: repos) }
        write(repos + "/cocoapods/.git/config")
        try? "[remote \"origin\"]\n\turl = https://github.com/CocoaPods/Specs.git\n"
            .write(toFile: repos + "/cocoapods/.git/config", atomically: true, encoding: .utf8)
        mkdir(repos + "/trunk")
        check(PackageCacheScanner.isSpecsClone(repos + "/cocoapods") && !PackageCacheScanner.isSpecsClone(repos + "/trunk"),
              "the spec repo clone, by its remote")
    }

    static func projectWalk() async {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let root = dir + "/Developer"
        write(root + "/web/package.json")
        write(root + "/web/node_modules/left-pad/package.json")
        mkdir(root + "/web/node_modules/left-pad/node_modules")
        mkdir(root + "/web/.next")
        mkdir(root + "/web/.git")
        mkdir(root + "/stray/node_modules")
        write(root + "/mac/project.yml")
        mkdir(root + "/mac/build")
        mkdir(dir + "/elsewhere/node_modules")
        write(dir + "/elsewhere/package.json")
        try? FileManager.default.createSymbolicLink(atPath: root + "/linked", withDestinationPath: dir + "/elsewhere")
        let context = ScanContext(home: dir, projectRoots: [root])
        let found = ProjectArtifactScanner().walk(root, context: context).map(\.path).sorted()
        check(found == [root + "/mac/build", root + "/web/.next", root + "/web/node_modules"],
              "walk finds artifacts, skips strays, links and nested node_modules: \(found)")
        check(ProjectArtifactScanner.projectRoot(of: root + "/web", scanRoot: root) == root + "/web", "git project root")
        var excluded = context
        excluded.excludedPaths = [root + "/web"]
        check(ProjectArtifactScanner().walk(root, context: excluded).map(\.path) == [root + "/mac/build"], "excluded folder")
    }

    static func cleanerRefusals() {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let home = dir
        let root = dir + "/Developer"
        write(root + "/app/package.json")
        write(root + "/app/node_modules/x.js")
        mkdir(dir + "/target")
        try? FileManager.default.createSymbolicLink(atPath: root + "/app/dist", withDestinationPath: dir + "/target")
        func item(_ path: String, markers: [String] = [], fingerprint: FileID? = nil) -> Item {
            Item(id: path, category: .projects, title: "x", detail: "", size: 1, safety: .review, action: .remove([path]),
                 roots: [root], fingerprints: fingerprint.map { [path: $0] } ?? [:], markers: markers)
        }
        let modules = root + "/app/node_modules"
        check(Cleaner.refusal(modules, of: item(modules, markers: [root + "/app/package.json"]), home: home) == nil,
              "a valid artifact")
        check(Cleaner.refusal(modules, of: item(modules, markers: [root + "/app/gone.json"]), home: home) != nil,
              "marker gone")
        check(Cleaner.refusal(root + "/app/dist", of: item(root + "/app/dist"), home: home) != nil, "symbolic link")
        check(Cleaner.refusal(modules, of: item(modules, fingerprint: FileID(device: 0, inode: 1)), home: home) != nil,
              "replaced since the scan")
        check(Cleaner.refusal(dir + "/target", of: item(dir + "/target"), home: home) != nil, "outside the root")
    }

    static func measure() async {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        write(dir + "/cache/a.bin", bytes: 2_000_000)
        let base = Candidate(id: "c", category: .apps, title: "c", paths: [dir + "/cache", dir + "/missing"], safety: .safe)
        let items = await Measure.items([base])
        check(items.count == 1, "measured candidate")
        check(items.first?.action == .remove([dir + "/cache"]), "missing paths dropped, safe deletes")
        var caution = base
        caution.safety = .caution
        check(Measure.item(from: caution)?.action == .trash([dir + "/cache"]), "caution goes to the Trash")
        var tiny = base
        tiny.minSize = 10_000_000
        check(Measure.item(from: tiny) == nil, "below the minimum size")
        let gone = Candidate(id: "g", category: .apps, title: "g", paths: [dir + "/nothing"], safety: .safe)
        check(Measure.item(from: gone) == nil, "nothing on disk")
        check(items.first?.finderPaths == [dir + "/cache"], "Finder shows what is deleted")
        var command = base
        command.method = .commands([Command("tool", ["clean"])])
        check(Measure.item(from: command)?.finderPaths == [dir + "/cache"], "Finder shows what a command cleans")
    }

    static func huggingFaceBlobs() {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let hub = dir + "/hub"
        let fm = FileManager.default
        write(hub + "/blobs/aa/shared", bytes: 100)
        write(hub + "/blobs/bb/own", bytes: 100)
        write(hub + "/blobs/cc/orphan", bytes: 100)
        for (repo, blobs) in [("models--a--one", ["aa/shared", "bb/own"]), ("models--b--two", ["aa/shared"])] {
            mkdir(hub + "/\(repo)/blobs")
            mkdir(hub + "/\(repo)/snapshots/rev")
            for blob in blobs {
                let name = (blob as NSString).lastPathComponent
                try? fm.createSymbolicLink(atPath: hub + "/\(repo)/blobs/\(name)", withDestinationPath: "../../blobs/" + blob)
                try? fm.createSymbolicLink(atPath: hub + "/\(repo)/snapshots/rev/\(name).bin", withDestinationPath: "../../blobs/" + name)
            }
        }
        let one = AIModelScanner.sharedBlobs(linkedFrom: hub + "/models--a--one", hub: hub)
        check(one == [hub + "/blobs/aa/shared", hub + "/blobs/bb/own"], "blobs of a repo through its blobs/ links: \(one)")
        check(AIModelScanner.sharedBlobs(linkedFrom: hub + "/models--b--two", hub: hub) == [hub + "/blobs/aa/shared"],
              "blobs of the second repo")
        check(AIModelScanner.allSharedBlobs(hub: hub).count == 3, "every shared blob, two levels down")
    }

    /// Models saved in folders of the user's own, found by their contents.
    static func modelFinder() async {
        let home = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: home) }
        let big = 2_000, min: Int64 = 1_000
        // hf download --local-dir, with a sub-model (MLX's mtp/) and a model card picture.
        let local = home + "/AI/Tool/models/org-model"
        write(local + "/.cache/huggingface/download/config.json.metadata")
        for file in ["config.json", "tokenizer.json", "README.md", "card.png", "LICENSE", "mtp/config.json"] { write(local + "/" + file) }
        write(local + "/model-00001-of-00002.safetensors", bytes: big)
        write(local + "/mtp/model.safetensors", bytes: big)
        // A config beside weights, with the user's own script: only the weights go.
        let mixed = home + "/AI/experiment"
        write(mixed + "/config.json")
        write(mixed + "/model.safetensors", bytes: big)
        write(mixed + "/train.py")
        // A Git clone of a Hugging Face repository.
        let clone = home + "/AI/clone"
        write(clone + "/.git/config", bytes: 0)
        try? "[remote \"origin\"]\n\turl = https://huggingface.co/org/clone\n".write(toFile: clone + "/.git/config", atomically: true, encoding: .utf8)
        write(clone + "/config.json")
        write(clone + "/pytorch_model.bin", bytes: big)
        // A project: its Core ML sources stay, a downloaded checkpoint is found and says which project it is in.
        let app = home + "/Developer/app"
        write(app + "/.git/config")
        write(app + "/Resources/Depth.mlpackage/Data/weights.bin", bytes: big)
        write(app + "/models/checkpoints/sd.safetensors", bytes: big)
        write(app + "/models/checkpoints/tiny.safetensors", bytes: 10)
        // A project folder holding a config and weights is not a model folder.
        let web = home + "/Developer/web"
        write(web + "/package.json")
        write(web + "/config.json")
        write(web + "/node_modules/pkg/model.onnx", bytes: big)
        write(web + "/env/pyvenv.cfg")
        write(web + "/env/lib/model.gguf", bytes: big)
        // A model folder right in the home folder: its parent cannot be a root, only the weights go.
        write(home + "/rootmodel/config.json")
        write(home + "/rootmodel/model.safetensors", bytes: big)
        // Hidden tool caches are searched, the ones other items cover are not, guarded folders are not opened.
        write(home + "/.insightface/models/buffalo/det.onnx", bytes: big)
        write(home + "/.cache/sometool/model.onnx", bytes: big)
        write(home + "/.vscode/extensions/some.ext/model.onnx", bytes: big)
        write(home + "/.cache/huggingface/hub/models--a--b/snapshots/r/model.safetensors", bytes: big)
        write(home + "/Documents/model.gguf", bytes: big)
        write(home + "/Downloads/model.gguf", bytes: big)
        write(home + "/.zshrc")
        try? "export HF_HOME=~/hf\nexport OLLAMA_MODELS=$HOME/ollama\n".write(toFile: home + "/.zshrc", atomically: true, encoding: .utf8)

        let places = AIModelScanner.Places(ScanContext(home: home))
        check(places.huggingFaceHubs == [home + "/.cache/huggingface/hub", home + "/hf/hub"], "HF_HOME adds a hub: \(places.huggingFaceHubs)")
        check(places.ollamaModels == [home + "/.ollama/models", home + "/ollama"], "OLLAMA_MODELS adds a folder")

        let found = await ModelFinder.find(ScanContext(home: home), claimed: places.claimed, minFileSize: min)
        let byPath = Dictionary(uniqueKeysWithValues: found.map { ($0.path, $0) })
        check(byPath[local] == ModelFinder.Found(path: local, kind: .huggingFaceDownload), "hf download --local-dir, whole folder")
        check(byPath[mixed] == ModelFinder.Found(path: mixed, kind: .folder, weights: [mixed + "/model.safetensors"]),
              "a folder with other files: only its weights")
        check(byPath[clone]?.kind == .huggingFaceClone && byPath[clone]?.weights == [], "Hugging Face clone, whole folder")
        check(byPath[app + "/models/checkpoints/sd.safetensors"] == ModelFinder.Found(
            path: app + "/models/checkpoints/sd.safetensors", kind: .file, gitProject: app), "a checkpoint in a project")
        check(byPath[home + "/rootmodel"]?.weights == [home + "/rootmodel/model.safetensors"], "model folder right in home")
        check(byPath[home + "/.insightface/models/buffalo/det.onnx"]?.kind == .file, "a tool's hidden folder")
        let paths = found.map(\.path)
        check(!paths.contains { $0.contains(".mlpackage") || $0.contains("tiny") || $0.hasPrefix(web) || $0.contains("/hub/")
            || $0.contains("/Documents/") || $0.contains("/Downloads/") || $0.contains("/.cache/")
            || $0.contains("/.vscode/") }, "nothing else: \(paths)")
        check(found.count == 6, "six models found: \(paths)")

        // One model saved part by part is one item, with or without an index file; ComfyUI's folders of many models are not.
        let flux = home + "/AI/pipelines/flux", bare = home + "/AI/pipelines/bare", noted = home + "/AI/pipelines/noted", comfy = home + "/AI/ComfyUI/models"
        for part in ["transformer", "text_encoder", "vae"] {
            for pipeline in [flux, bare, noted] {
                write(pipeline + "/\(part)/model.safetensors.index.json")
                write(pipeline + "/\(part)/0.safetensors", bytes: big)
            }
            write(comfy + "/\(part)/\(part).safetensors", bytes: big)
        }
        write(flux + "/mflux_model.json")
        write(flux + "/tokenizer/chat_template.jinja")
        write(noted + "/model_index.json")
        write(noted + "/outputs/cat.psd")
        let pipelines = await ModelFinder.find(ScanContext(home: home), claimed: places.claimed, minFileSize: min)
            .filter { $0.path.hasPrefix(home + "/AI/pipelines/") || $0.path.hasPrefix(comfy) }
        check(pipelines.first { $0.path == flux } == ModelFinder.Found(path: flux, kind: .folder)
              && pipelines.first { $0.path == bare } == ModelFinder.Found(path: bare, kind: .folder), "a pipeline goes whole: \(pipelines)")
        check(pipelines.first { $0.path == noted }?.weights == ["text_encoder", "transformer", "vae"].map { noted + "/" + $0 },
              "a pipeline beside the user's files: its parts together, and only them")
        check(pipelines.filter { $0.path.hasPrefix(comfy) }.map(\.kind) == [.file, .file, .file] && pipelines.count == 6, "ComfyUI's models stay apart")
        let withAccess = await ModelFinder.find(ScanContext(home: home, fullDiskAccess: true), claimed: places.claimed, minFileSize: min)
        check(withAccess.contains { $0.path == home + "/Downloads/model.gguf" }, "Downloads with Full Disk Access")
        let excluded = await ModelFinder.find(ScanContext(home: home, excludedPaths: [home + "/AI"]), claimed: places.claimed,
                                              minFileSize: min)
        check(!excluded.contains { $0.path.hasPrefix(home + "/AI/") }, "excluded folders are not searched")
    }

    /// Caches, Xcode folders and project folders that are not at their default place.
    static func movedFolders() async {
        let home = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: home) }
        try? "export PIP_CACHE_DIR=~/pip-cache\nexport XDG_CACHE_HOME=$HOME/caches\nexport CARGO_HOME=~/rust/cargo\n"
            .write(toFile: home + "/.zshrc", atomically: true, encoding: .utf8)
        let context = ScanContext(home: home)
        let place = { (id: String) in PackageCacheScanner.entries().first { $0.id == id }!.paths.map { $0.path(context) } }
        check(place("pip") == [home + "/pip-cache"], "PIP_CACHE_DIR moves pip's cache")
        check(place("uv") == [home + "/caches/uv"], "XDG_CACHE_HOME moves uv's cache")
        check(place("cargo-registry").first == home + "/rust/cargo/registry/cache", "CARGO_HOME moves the registry")
        check(place("npm") == [home + "/.npm/_cacache"], "no variable: the default place")
        write(home + "/pip-cache/http/a", bytes: 10)
        write(home + "/pip-cache/wheels/b", bytes: 10)
        let (paths, roots) = PackageCacheScanner.deletable([home + "/pip-cache", home + "/caches/uv"], home: home)
        check(Set(paths) == [home + "/pip-cache/http", home + "/pip-cache/wheels", home + "/caches/uv"],
              "a folder right in home: its contents go: \(paths)")
        check(roots == [home + "/pip-cache", home + "/caches"], "roots of moved folders")
        check(paths.allSatisfy { path in PathGuard.check(path, roots: roots, home: home) == .allowed }, "the guard allows them")

        // Xcode's Locations settings.
        mkdir(home + "/Builds/DerivedData")
        let prefs = ["IDECustomDerivedDataLocation": "~/Builds/DerivedData/", "IDECustomDistributionArchivesLocation": "/Volumes/X"]
        let xcode = XcodeScanner.locations(context) { prefs[$0] }
        check(xcode.derivedData == [home + "/Library/Developer/Xcode/DerivedData", home + "/Builds/DerivedData"],
              "custom DerivedData: \(xcode.derivedData)")
        check(xcode.archives == [home + "/Library/Developer/Xcode/Archives"], "a custom folder outside home is left out")
        check(XcodeScanner.locations(context) { $0 == "IDECustomDerivedDataLocation" ? home + "/Documents/DD" : nil }
            .derivedData.count == 1, "never a folder macOS guards")

        // Project folders found wherever they are, three levels down at most.
        mkdir(home + "/code/clients/site/.git")
        write(home + "/work/tool/Cargo.toml")
        write(home + "/notes/a/b/c/package.json")
        mkdir(home + "/Documents/app/.git")
        check(ProjectArtifactScanner.suggestedRoots(home: home) == [home + "/code", home + "/work"],
              "suggested project folders: \(ProjectArtifactScanner.suggestedRoots(home: home))")

        // conda installed anywhere: its list of environments says where.
        mkdir(home + "/.conda")
        try? "\(home)/tools/miniforge3\n\(home)/tools/miniforge3/envs/ml\n/opt/other\n"
            .write(toFile: home + "/.conda/environments.txt", atomically: true, encoding: .utf8)
        check(PackageCacheScanner.condaInstalls(context) == [home + "/tools/miniforge3", home + "/tools/miniforge3"],
              "conda installs from environments.txt")
    }

    static func shellProfile() {
        let home = "/Users/t"
        let zsh = """
        export ANDROID_HOME=$HOME/Library/Android/sdk
        # export ANDROID_HOME=/Users/t/commented
        alias claude-work='CLAUDE_CONFIG_DIR="$HOME/.claude-work" claude'
        claude-alt() { CLAUDE_CONFIG_DIR=~/claude-alt command claude "$@" }
        export GRADLE_USER_HOME="${HOME}/gradle-home/"
        export MY_ANDROID_HOME=/Users/t/wrong
        export KONAN_DATA_DIR=$XDG_DATA_HOME/konan
        """
        check(ShellProfile.values(of: "ANDROID_HOME", in: zsh, home: home) == ["/Users/t/Library/Android/sdk"],
              "export with $HOME, comment and longer name skipped")
        check(ShellProfile.values(of: "CLAUDE_CONFIG_DIR", in: zsh, home: home) == ["/Users/t/.claude-work", "/Users/t/claude-alt"],
              "inline assignments in an alias and a function")
        check(ShellProfile.values(of: "GRADLE_USER_HOME", in: zsh, home: home) == ["/Users/t/gradle-home"], "${HOME} and trailing slash")
        check(ShellProfile.values(of: "KONAN_DATA_DIR", in: zsh, home: home).isEmpty, "unknown variable skipped")
        let fish = "set -gx CODEX_HOME ~/.codex-work\nset --export ANDROID_SDK_ROOT '/Users/t/sdk'"
        check(ShellProfile.values(of: "CODEX_HOME", in: fish, home: home) == ["/Users/t/.codex-work"], "fish set -gx")
        check(ShellProfile.values(of: "ANDROID_SDK_ROOT", in: fish, home: home) == ["/Users/t/sdk"], "fish quoted value")
    }

    static func androidParsers() {
        let xml = #"<ns2:repository><localPackage path="ndk;26.1.10909125" obsolete="false"><display-name>NDK (Side by side) 26.1.10909125</display-name></localPackage>"#
        let info = AndroidScanner.packageInfo(xml: xml)
        check(info.path == "ndk;26.1.10909125" && info.displayName == "NDK (Side by side) 26.1.10909125", "package.xml")
        check(AndroidScanner.packageInfo(xml: "").path == nil, "missing package.xml")
        let other = #"<application><component name="PropertiesComponent"><property name="android.sdk.path" value="$USER_HOME$/Android/sdk" /></component></application>"#
        check(AndroidScanner.sdkPath(otherXML: other, home: "/Users/t") == "/Users/t/Android/sdk", "Studio SDK path")
        check(AndroidScanner.sdkPath(otherXML: "<application/>", home: "/Users/t") == nil, "no Studio SDK path")
        check(AndroidScanner.gradleVersion(distFolder: "gradle-8.7-bin") == "8.7", "gradle dist bin")
        check(AndroidScanner.gradleVersion(distFolder: "gradle-8.10.2-all") == "8.10.2", "gradle dist all")
        check(AndroidScanner.gradleVersion(distFolder: "gradle-8.0-rc-1-bin") == "8.0-rc-1", "gradle release candidate")
        check(AndroidScanner.gradleVersion(distFolder: "other") == nil, "not a gradle dist")
        check(AndroidScanner.isVersionFolder("8.7") && !AndroidScanner.isVersionFolder("modules-2")
              && !AndroidScanner.isVersionFolder("transforms-4"), "gradle version cache folders")
        check(AndroidScanner.konanVersion("kotlin-native-prebuilt-macos-aarch64-2.0.21") == "2.0.21", "Kotlin/Native version")
        check(AndroidScanner.konanVersion("dependencies") == nil, "not a Kotlin/Native build")
        check(AndroidScanner.runningAVDName(arguments: ["qemu", "-netdelay", "none", "-avd", "Pixel_8"]) == "Pixel_8", "-avd")
        check(AndroidScanner.runningAVDName(arguments: ["emulator", "@Pixel_9"]) == "Pixel_9", "@avd")
        check(AndroidScanner.runningAVDName(arguments: ["emulator", "-list-avds"]) == nil, "no AVD")
        check(IDEDataDirs.isIDEDataDir("AndroidStudio2024.2") && IDEDataDirs.isIDEDataDir("AndroidStudioPreview2025.1")
              && IDEDataDirs.isIDEDataDir("PyCharmCE2024.3") && IDEDataDirs.isIDEDataDir("AndroidStudio4.2"), "IDE data folders")
        check(!IDEDataDirs.isIDEDataDir("Chrome") && !IDEDataDirs.isIDEDataDir("Toolbox") && !IDEDataDirs.isIDEDataDir("2024.1"),
              "not IDE data folders")
        check(IDEDataDirs.version(of: "AndroidStudio2024.2") == "2024.2", "IDE data folder version")
        check(IDEDataDirs.dataDirectoryName(productInfo: Data(#"{"name":"Android Studio","dataDirectoryName":"AndroidStudio2025.1"}"#.utf8))
              == "AndroidStudio2025.1", "product-info.json")
        check(AIToolsScanner.oldClaudeVersions(names: ["2.1.9", "2.1.10", "2.1.11", "2.1.12", "notes.txt"], current: "2.1.11",
                                               running: ["2.1.9"]) == ["2.1.10"], "old Claude Code versions")
        check(AIToolsScanner.oldClaudeVersions(names: ["2.1.12"], current: nil, running: []).isEmpty, "a single version stays")
    }

    static func androidFakeHome() async {
        let home = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: home) }
        let sdk = home + "/Library/Android/sdk"
        mkdir(sdk + "/platform-tools")
        for version in ["25.2.9519653", "26.1.10909125"] {
            write(sdk + "/ndk/\(version)/package.xml", bytes: 0)
            try? #"<localPackage path="ndk;\#(version)"><display-name>NDK (Side by side) \#(version)</display-name>"#
                .write(toFile: sdk + "/ndk/\(version)/package.xml", atomically: true, encoding: .utf8)
            write(sdk + "/ndk/\(version)/toolchain.bin", bytes: 1_100_000)
        }
        write(sdk + "/build-tools/34.0.0/aapt", bytes: 1_100_000)
        write(sdk + "/cmdline-tools/latest/bin/sdkmanager", bytes: 1_100_000)
        write(sdk + "/cmdline-tools/9.0/bin/sdkmanager", bytes: 1_100_000)
        write(sdk + "/.temp/partial.zip", bytes: 1_100_000)
        let avd = home + "/.android/avd"
        write(avd + "/Pixel_8.ini")
        write(avd + "/Pixel_8.avd/userdata.img", bytes: 1_100_000)
        write(avd + "/Pixel_8.avd/snapshots/default_boot/ram.img", bytes: 1_100_000)
        write(avd + "/Pixel_8.avd/snapshots/mine/ram.img", bytes: 1_100_000)
        let gradle = home + "/.gradle"
        write(gradle + "/wrapper/dists/gradle-8.7-bin/abc/gradle.zip", bytes: 1_100_000)
        write(gradle + "/wrapper/dists/gradle-8.10.2-bin/abc/gradle.zip", bytes: 1_100_000)
        write(gradle + "/caches/8.7/kotlin-dsl/x.jar", bytes: 1_100_000)
        write(gradle + "/caches/modules-2/files-2.1/x.jar", bytes: 1_100_000)
        write(home + "/.konan/kotlin-native-prebuilt-macos-aarch64-1.9.24/bin/konanc", bytes: 1_100_000)
        write(home + "/.konan/kotlin-native-prebuilt-macos-aarch64-2.0.21/bin/konanc", bytes: 1_100_000)
        write(home + "/Library/Caches/Google/AndroidStudio1999.1/index.bin", bytes: 1_100_000)
        let items = await AndroidScanner().scan(ScanContext(home: home)).items
        func item(_ id: String) -> Item? { items.first { $0.id == id } }
        let ndkOld = item("android.sdk:" + sdk + "/ndk/25.2.9519653")
        check(ndkOld?.title == "NDK (Side by side) 25.2.9519653" && ndkOld?.badges == ["Old version"], "old NDK from package.xml")
        check(item("android.sdk:" + sdk + "/ndk/26.1.10909125")?.badges == ["Most recent"], "newest NDK")
        check(item("android.sdk:" + sdk + "/cmdline-tools/9.0") != nil
              && item("android.sdk:" + sdk + "/cmdline-tools/latest") == nil, "old command-line tools, latest kept")
        check(item("android.sdk:" + sdk + "/downloads") != nil, "unfinished SDK downloads")
        check(item("android.avd:Pixel_8")?.blockedBy?.processNames.contains("qemu-system-aarch64") == true, "AVD blocked by the emulator")
        let snapshots = item("android.snapshots:Pixel_8")
        check(snapshots?.safety == .safe, "AVD quick boot state")
        let saved = item("android.savedsnapshots:Pixel_8")
        check(saved?.safety == .caution && saved?.action == .trash([avd + "/Pixel_8.avd/snapshots/mine"]), "snapshots saved by hand go to the Trash")
        check(item("android.gradle:8.7")?.badges == ["Old version"] && item("android.gradle:8.7")?.action
              == .remove([gradle + "/caches/8.7", gradle + "/wrapper/dists/gradle-8.7-bin"]), "old Gradle version with its caches")
        check(item("android.gradle:8.10.2")?.badges == ["Most recent"], "newest Gradle version")
        check(item("android.cache:.gradle/caches")?.action == .remove([gradle + "/caches/modules-2"]), "shared Gradle caches")
        check(items.contains { $0.title == "Kotlin/Native 1.9.24" && $0.badges == ["Old version"] }, "old Kotlin/Native")
        check(items.contains { $0.id == "android.studio.caches:AndroidStudio1999.1" && $0.title.contains("1999.1") },
              "caches of an Android Studio no longer installed")
        if let snapshots {
            let outcome = await Cleaner.clean(snapshots, home: home)
            check(outcome.ok && !DiskUsage.exists(avd + "/Pixel_8.avd/snapshots/default_boot") && DiskUsage.exists(avd + "/Pixel_8.avd/userdata.img")
                  && DiskUsage.exists(avd + "/Pixel_8.avd/snapshots/mine/ram.img"),
                  "the quick boot state is deleted, the AVD and saved snapshots stay: \(outcome.message)")
        }
    }

    static func toolHomes() {
        let home = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: home) }
        write(home + "/.claude/settings.json")
        write(home + "/.claude-work/history.jsonl")
        write(home + "/.claude-work/projects/-Users-t-app/s.jsonl")
        write(home + "/.claude-work/projects/-Users-t-app/memory/MEMORY.md")
        write(home + "/claude-alt/settings.json")
        write(home + "/claude-alt/projects/-Users-t-web/s.jsonl")
        write(home + "/.decoy/projects/-Users-t-x/s.jsonl")
        write(home + "/.zshrc")
        try? "alias ca='CLAUDE_CONFIG_DIR=$HOME/claude-alt claude'\n".write(toFile: home + "/.zshrc", atomically: true, encoding: .utf8)
        write(home + "/.codex-team/sessions/2026/01/01/rollout.jsonl")
        write(home + "/.codex-team/config.toml")
        let claude = ToolHomes.claude(home: home)
        check(claude == [home + "/.claude", home + "/claude-alt", home + "/.claude-work"],
              "Claude configs: default, from .zshrc, by content; decoy left out: \(claude)")
        mkdir(home + "/.claude-work/sessions")
        write(home + "/.claude-work/config.toml")
        check(ToolHomes.codex(home: home) == [home + "/.codex-team"], "Codex home found by content, Claude configs left out")
        let memory = home + "/.claude-work/projects/-Users-t-app/memory"
        let item = Item(id: "m", category: .aiTools, title: "m", detail: "", size: 1, safety: .caution, action: .trash([memory]),
                        roots: [home + "/.claude-work/projects/-Users-t-app"])
        check(Cleaner.refusal(memory, of: item, home: home) != nil, "memory of another Claude config refused")
    }

    static func cacheSweep() async {
        let home = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: home) }
        let caches = home + "/Library/Caches"
        mkdir(caches + "/Google/Chrome")
        mkdir(caches + "/Google/AndroidStudio2024.2")
        mkdir(caches + "/Google/Chrome Canary")
        mkdir(caches + "/com.apple.Safari")
        mkdir(caches + "/Homebrew")
        mkdir(caches + "/SomeTool")
        let scanner = AppCacheScanner()
        let found = scanner.sweep(caches, owned: ["Homebrew"], claimed: [caches + "/Google/Chrome"], group: "g").map { $0.paths[0] }.sorted()
        check(found == [caches + "/Google/Chrome Canary", caches + "/SomeTool"], "vendor folder opened, owned and Apple skipped: \(found)")
        mkdir(home + "/.cache/cycles")
        mkdir(home + "/.cache/uv")
        let dot = scanner.sweep(home + "/.cache", owned: AppCacheScanner.ownedDotCache, claimed: [], group: "g").map { $0.paths[0] }
        check(dot == [home + "/.cache/cycles"], "~/.cache sweep leaves uv to its category: \(dot)")
    }

    static func phaseBRules() {
        func match(_ name: String, _ siblings: [String], parent: String = "", parentSiblings: [String] = []) -> ArtifactRules.Match? {
            ArtifactRules.match(name: name, siblings: siblings + [name], inner: { [] }, parentName: parent,
                                parentSiblings: { parentSiblings })
        }
        check(match("bundle", ["ruby"], parent: "vendor", parentSiblings: ["Gemfile", "vendor"])?.markerBesideParent == true,
              "vendor/bundle beside a Gemfile")
        check(match("bundle", [], parent: "vendor", parentSiblings: ["README.md"]) == nil, "vendor/bundle without a Gemfile")
        check(match("bundle", [], parent: "assets", parentSiblings: ["Gemfile"]) == nil, "bundle outside vendor")
        check(match("Build", [], parent: "Carthage", parentSiblings: ["Cartfile"])?.safety == .safe, "Carthage/Build")
        check(match("cmake-build-debug", ["CMakeLists.txt"])?.rule.kind == "CLion", "cmake-build prefix")
        check(match("cmake-build-", ["CMakeLists.txt"]) == nil, "prefix alone is not a folder name")
        check(match("Library", ["ProjectSettings", "Assets"])?.safety == .review, "Unity Library")
        check(match("Library", ["Assets"]) == nil, "Library without ProjectSettings")
        check(match(".kotlin", ["build.gradle.kts"]) != nil, "Kotlin 2 project folder")
        check(match("vendor", ["composer.json"])?.safety == .review, "Composer vendor")
        check(match("vendor", ["go.mod"]) == nil, "Go vendor is never matched")
        check(match(".wrangler", ["package.json"])?.safety == .caution, "wrangler local state is cautious")
    }

    static func phaseBParsers() {
        check(ToolchainScanner.nvmDefault(versions: ["v18.20.0", "v20.11.0", "v20.9.0"], alias: "20") == "v20.11.0", "nvm alias 20")
        check(ToolchainScanner.nvmDefault(versions: ["v18.20.0", "v20.11.0"], alias: "lts/*") == "v20.11.0", "nvm unknown alias")
        check(ToolchainScanner.uvPythonVersion("cpython-3.12.4-macos-aarch64-none") == "3.12.4", "uv python version")
        let rustup = "default_toolchain = \"stable\"\nprofile = \"default\"\n\n[overrides]\n\"/Users/t/app\" = \"nightly-2025-01-01-aarch64-apple-darwin\"\n"
        check(ToolchainScanner.rustupKept(settings: rustup) == ["stable", "nightly-2025-01-01-aarch64-apple-darwin"], "rustup settings")
        let pinned = ToolchainScanner.pinnedVersions(toolVersions: "nodejs 20.11.0 18.19.0\n# python 3.9\n",
                                                     miseConfig: "[env]\nA = \"b\"\n[tools]\nnode = \"22\"\npython = [\"3.12\", \"3.11\"]\n")
        check(pinned["nodejs"] == ["20.11.0", "18.19.0"] && pinned["node"] == ["22"] && pinned["python"] == ["3.12", "3.11"]
              && pinned["A"] == nil, "asdf and mise pins")
        check(ToolchainScanner.javaVersion(release: "IMPLEMENTOR=\"Eclipse\"\nJAVA_VERSION=\"21.0.1\"\n") == "21.0.1", "JDK release file")
        let extensions = Data(#"[{"identifier":{"id":"a.b"},"version":"1.2.0","relativeLocation":"a.b-1.2.0"},{"location":{"path":"/Users/t/.vscode/extensions/c.d-2.0.0"}}]"#.utf8)
        check(AppCacheScanner.leftoverExtensions(folders: ["a.b-1.1.0", "a.b-1.2.0", "c.d-2.0.0", "e.f-0.1.0"], extensionsJSON: extensions,
                                                 obsolete: Data(#"{"e.f-0.1.0":true}"#.utf8)) == ["a.b-1.1.0", "e.f-0.1.0"],
              "editor extensions no longer listed")
        check(AppCacheScanner.leftoverExtensions(folders: ["a"], extensionsJSON: Data("[]".utf8), obsolete: nil) == nil,
              "empty extension list: nothing offered")
        let apps: Set<String> = ["com.foo.app", "dev.me.Tool"]
        check(AppCacheScanner.isInstalled(bundleID: "com.foo.app.widget", resolve: apps.contains), "extension of an installed app")
        check(!AppCacheScanner.isInstalled(bundleID: "com.gone.app", resolve: apps.contains), "container of a removed app")
        check(!AppCacheScanner.isInstalled(bundleID: "com.foo", resolve: { _ in false }), "nothing resolves")
        check(AIModelScanner.oldBackends(["llama.cpp-mac-arm64-2.73.0", "llama.cpp-mac-arm64-2.71.1", "mlx-llm-mac-1.14.0", "vendor"])
              == ["llama.cpp-mac-arm64-2.71.1"], "old LM Studio runtimes")
        let lima = #"{"name":"default","status":"Running","dir":"/Users/t/.lima/default"}"# + "\n" + #"{"name":"k8s","status":"Stopped","dir":"/Users/t/.lima/k8s"}"#
        check(VMRow.parse(lima) == [VMRow(name: "default", running: true, dir: "/Users/t/.lima/default"),
                                    VMRow(name: "k8s", running: false, dir: "/Users/t/.lima/k8s")], "limactl list --json")
        check(VMRow.parse(#"[{"Name":"podman-machine-default*","Running":false}]"#) == [VMRow(name: "podman-machine-default", running: false)],
              "podman machine list")
        check(VMRow.parse(#"[{"Name":"sequoia","Source":"local","State":"running"}]"#).first?.running == true, "tart list")
        check(VMRow.parse("").isEmpty, "no machines")
        check(FilesScanner.isInstaller("Xcode_26.xip") && FilesScanner.isInstaller("App.DMG") && !FilesScanner.isInstaller("notes.zip"),
              "installer extensions")
        check(FilesScanner.localSnapshotCount("Snapshots for disk /:\ncom.apple.TimeMachine.2026-11-25-101010.local\n") == (1, 0),
              "Time Machine snapshots")
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let plist = try! PropertyListSerialization.data(fromPropertyList: ["Device Name": "iPhone de T", "Product Type": "iPhone16,2",
                                                                           "Product Version": "27.2", "Last Backup Date": date],
                                                        format: .xml, options: 0)
        let backup = FilesScanner.backupInfo(plist: plist)
        check(backup.deviceName == "iPhone de T" && backup.productVersion == "27.2" && backup.lastBackup == date, "backup Info.plist")
    }

    static func toolchainsFakeHome() async {
        let home = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: home) }
        for version in ["v18.20.0", "v20.11.0"] { write(home + "/.nvm/versions/node/\(version)/bin/node", bytes: 1_100_000) }
        write(home + "/.nvm/alias/default")
        try? "20".write(toFile: home + "/.nvm/alias/default", atomically: true, encoding: .utf8)
        for version in ["3.11.9", "3.12.4"] { write(home + "/.pyenv/versions/\(version)/bin/python", bytes: 1_100_000) }
        try? "3.12.4\n".write(toFile: home + "/.pyenv/version", atomically: true, encoding: .utf8)
        for name in ["stable-aarch64-apple-darwin", "1.75.0-aarch64-apple-darwin"] {
            write(home + "/.rustup/toolchains/\(name)/bin/rustc", bytes: 1_100_000)
        }
        try? "default_toolchain = \"stable-aarch64-apple-darwin\"\n".write(toFile: home + "/.rustup/settings.toml", atomically: true, encoding: .utf8)
        for version in ["17.0.9-tem", "21.0.1-tem"] { write(home + "/.sdkman/candidates/java/\(version)/bin/java", bytes: 1_100_000) }
        try? FileManager.default.createSymbolicLink(atPath: home + "/.sdkman/candidates/java/current", withDestinationPath: "21.0.1-tem")
        let items = await ToolchainScanner().scan(ScanContext(home: home)).items
        let titles = Set(items.map(\.title))
        check(titles.contains("Node v18.20.0") && !titles.contains("Node v20.11.0"), "nvm default kept: \(titles.sorted())")
        check(titles.contains("Python 3.11.9") && !titles.contains("Python 3.12.4"), "pyenv global kept")
        check(titles.contains("1.75.0-aarch64-apple-darwin") && !titles.contains("stable-aarch64-apple-darwin"), "rustup default kept")
        check(titles.contains("java 17.0.9-tem") && !titles.contains("java 21.0.1-tem"), "SDKMAN current kept")
        check(items.first { $0.title == "Node v18.20.0" }?.badges == ["Old version"], "old Node marked")
    }

    static func nestedArtifact() async {
        let home = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: home) }
        let root = home + "/Developer"
        write(root + "/shop/Gemfile")
        write(root + "/shop/vendor/bundle/ruby/3.3.0/gems/rails.rb", bytes: 1_100_000)
        write(root + "/shop/vendor/assets/app.js", bytes: 1_100_000)
        let items = await ProjectArtifactScanner().scan(ScanContext(home: home, projectRoots: [root])).items
        check(items.map(\.id) == ["project:" + root + "/shop/vendor/bundle"], "only vendor/bundle is found: \(items.map(\.id))")
        check(items.first?.markers == [root + "/shop/Gemfile"], "its marker is the project's Gemfile")
        if let item = items.first {
            let outcome = await Cleaner.clean(item, home: home)
            check(outcome.ok && !DiskUsage.exists(root + "/shop/vendor/bundle") && DiskUsage.exists(root + "/shop/vendor/assets/app.js"),
                  "vendor/bundle deleted, vendor/assets kept: \(outcome.message)")
        }
    }

    static func liveCleanup() async {
        // Lines come while the tool runs; \r ends a line too, blank lines are dropped.
        let lines = LockedBox([String]())
        let printed = await Shell.run("/usr/bin/printf", ["one\\ntwo\\rthree\\n\\n"]) { line in lines.mutate { $0.append(line) } }
        check(printed.ok && lines.value == ["one", "two", "three"], "lines streamed: \(lines.value)")

        // Cancelling the task interrupts the tool like Ctrl-C.
        let start = Date()
        let sleeper = Task { await Shell.run("/bin/sleep", ["30"]) }
        try? await Task.sleep(for: .milliseconds(300))
        sleeper.cancel()
        let slept = await sleeper.value
        check(slept.interrupted && !slept.ok && Date().timeIntervalSince(start) < 5, "cancelled command interrupted")

        let home = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: home) }
        let root = home + "/Developer"
        write(root + "/a/x/1", bytes: 40_000)
        write(root + "/a/x/2")
        write(root + "/a/3")
        write(root + "/b/4")
        // A hard link out of the tree: deleting it inside frees nothing.
        try? FileManager.default.linkItem(atPath: root + "/b/4", toPath: home + "/kept")
        let item = Item(id: "live", category: .projects, title: "x", detail: "", size: 1, safety: .review,
                        action: .remove([root + "/a", root + "/b"]), roots: [root])

        // Stopped before it began: nothing is touched, nothing is logged.
        let stoppedTask = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await Cleaner.clean(item, home: home)
        }
        let stopped = await stoppedTask.value
        check(stopped.stopped && stopped.message.isEmpty && DiskUsage.exists(root + "/a/x/1") && DiskUsage.exists(root + "/b/4"),
              "a stopped removal leaves every path: \(stopped.message)")

        let monitor = CleanMonitor()
        let outcome = await Cleaner.clean(item, home: home, monitor: monitor)
        let progress = monitor.progress
        check(outcome.ok && !DiskUsage.exists(root + "/a") && !DiskUsage.exists(root + "/b"), "removal done: \(outcome.message)")
        check(progress.files == 4 && progress.stepNumber == 2 && progress.stepCount == 2,
              "files counted as deleted: \(progress.files), step \(progress.stepNumber)/\(progress.stepCount)")
        check(progress.bytes >= 40_000 && progress.bytes < 40_000 + 3 * 65_536, "deleted bytes leave the hard link out: \(progress.bytes)")
    }

    static func dockerDetails() {
        guard let details = DockerDetails.parse(String(decoding: fixture("docker-df-verbose.json"), as: UTF8.self)) else {
            return check(false, "docker system df -v parsed")
        }
        check(details.images.count == 3, "images grouped by ID: \(details.images.map(\.references))")
        let postgres = details.images.first { $0.references.contains("postgres:17") }
        check(postgres?.references == ["postgres:17", "postgres:latest"] && postgres?.unique == 402_400_000, "two tags, unique size")
        check(details.images.contains { $0.references.isEmpty && $0.removalArguments.first?.hasPrefix("sha256:") == true },
              "untagged image removed by ID")
        let web = details.containers.first { $0.name == "shop-web-1" }
        check(web?.isRunning == true && web?.project == "shop" && web?.projectDirectory == "/Users/t/Developer/shop",
              "running Compose container with its project")
        check(details.containers.first { $0.name == "shop-db-1" }?.mounts == ["/host_mnt/Users/t/init.sql", "shop_pgdata"], "mounts")
        check(DockerDetails.labels("a=1,com.docker.compose.project.config_files=/x/a.yml,/x/b.yml,b=2")
              == ["a": "1", "com.docker.compose.project.config_files": "/x/a.yml,/x/b.yml", "b": "2"], "labels with commas")
        check(DockerDetails.date("2026-11-18 22:32:41 +0100 CET") == Date(timeIntervalSince1970: 1_795_037_561), "Go date")
        check(DockerDetails.date("2026-11-23 14:01:53.073422631 +0000 UTC") != nil, "Go date with fractions")
        // A month after the fixture's builds: all of its unused cache is a week old.
        let monthLater = ISO8601DateFormatter().date(from: "2026-12-23T00:00:00Z")!
        let items = DockerScanner.items(details, context: ScanContext(home: "/Users/t"), builder: ["--builder", "desktop-linux"], now: monthLater)
        let dayAfter = ISO8601DateFormatter().date(from: "2026-11-24T00:00:00Z")!
        let fresh = DockerScanner.items(details, context: ScanContext(home: "/Users/t"), now: dayAfter)
        check(fresh.first { $0.id == "docker.buildcache.recent" }?.size == 2_300_000_000 && !fresh.contains { $0.id == "docker.buildcache" },
              "this week's build cache stays apart")
        check(items.first { $0.id == "docker.buildcache" }?.action
              == .run([Command("docker", ["builder", "prune", "--force", "--builder", "desktop-linux", "--filter", "until=168h"])]),
              "week-old build cache pruned on the context's builder")
        check(DockerScanner.isContextName("desktop-linux") && !DockerScanner.isContextName("-x") && !DockerScanner.isContextName("a b"),
              "context names")
        func item(_ id: String) -> Item? { items.first { $0.id == id } }
        check(item("docker.container:aaa1")?.action == CleanAction.none, "running container has no action")
        check(item("docker.container:bbb2")?.action == .run([Command("docker", ["container", "rm", "bbb2"])]), "stopped container removed")
        check(item("docker.image:" + (postgres?.id ?? ""))?.action == .run([Command("docker", ["image", "rm", "postgres:17", "postgres:latest"])])
              && item("docker.image:" + (postgres?.id ?? ""))?.cleanupPhase == 1, "image removed by all its tags, after containers")
        check(items.first { $0.title == "nginx:1.27" }?.action == CleanAction.none, "image of a running container has no action")
        check(item("docker.volume:shop_pgdata")?.safety == .caution && item("docker.volume:shop_pgdata")?.cleanupPhase == 2
              && item("docker.volume:shop_pgdata")?.note?.contains("shop-db-1") == true, "volume of a stopped container")
        check(items.contains { $0.badges.contains("Anonymous") }, "anonymous volume")
        check(item("docker.buildcache")?.size == 2_300_000_000, "build cache counts only entries not in use")
        let order = [item("docker.volume:shop_pgdata")!, item("docker.container:bbb2")!].enumerated()
            .sorted { ($0.element.cleanupPhase, $0.offset) < ($1.element.cleanupPhase, $1.offset) }.map(\.element.id)
        check(order == ["docker.container:bbb2", "docker.volume:shop_pgdata"], "containers are removed before their volumes")
    }

    static func xcodeChecks() async {
        let json = #"{"assetPath":"/System/Library/AssetsV2/x/abc.asset/AssetData","buildVersion":"27B47","status":"installed"}"#
        let info = XcodeScanner.componentInfo(json)
        check(info.installed && info.assetPath?.hasSuffix("/AssetData") == true && info.version == "27B47", "xcodebuild component")
        check(!XcodeScanner.componentInfo(#"{"status":"No updates"}"#).installed, "component not installed")
        check(XcodeScanner.deviceModel(fromSupportFolder: "iPhone16,2 27.2 (24B119)") == "iPhone16,2"
              && XcodeScanner.deviceModel(fromSupportFolder: "17.4 (21E219)") == "", "device support model")
        func runtime(_ id: String, _ build: String, _ runtime: String) -> SimRuntime {
            let json = #"{"identifier":"\#(id)","build":"\#(build)","version":"27.2","runtimeIdentifier":"\#(runtime)","state":"Ready"}"#
            return try! JSONDecoder().decode(SimRuntime.self, from: Data(json.utf8))
        }
        let runtimes = [runtime("A", "24B5", "iOS-27-2"), runtime("B", "24B119", "iOS-27-2"), runtime("C", "24A1", "iOS-27-0")]
        check(SimulatorScanner.outdatedRuntimes(runtimes) == ["A"], "older build of the same runtime is outdated")
        let home = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: home) }
        let derived = home + "/Library/Developer/Xcode/DerivedData/App-abcdefghijklmnopqrstu"
        write(derived + "/Build/Products/app.o", bytes: 3_000_000)
        write(derived + "/Index.noindex/DataStore/x", bytes: 2_000_000)
        write(derived + "/Logs/build.xcactivitylog", bytes: 100)
        let items = await XcodeScanner().scan(ScanContext(home: home)).items
        let app = items.first { $0.id == "xcode.derived:App-abcdefghijklmnopqrstu" }
        check(app?.note?.hasPrefix("Build ") == true && app?.note?.contains("Index") == true
              && (app?.size ?? 0) >= 5_000_000, "DerivedData split by part: \(app?.note ?? "none")")
    }

    /// The Xcode and Simulators pages: every item in a section, and "You can delete" true for all it covers.
    static func sections() async {
        let home = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: home) }
        let xcode = home + "/Library/Developer/Xcode"
        func plist(_ path: String, _ content: [String: Any]) {
            mkdir((path as NSString).deletingLastPathComponent)
            (content as NSDictionary).write(toFile: path, atomically: true)
        }
        func derived(_ name: String, workspace: String?) {
            write(xcode + "/DerivedData/\(name)/Build/app.o", bytes: 2_000_000)
            if let workspace { plist(xcode + "/DerivedData/\(name)/info.plist", ["WorkspacePath": workspace]) }
        }
        write(home + "/Code/Here.xcodeproj/project.pbxproj")
        derived("Here-abcdefghijklmnopqrstu", workspace: home + "/Code/Here.xcodeproj")
        derived("Gone-abcdefghijklmnopqrstu", workspace: home + "/Code/Gone.xcodeproj")
        derived("ModuleCache.noindex", workspace: nil)
        func archive(_ file: String, name: String, id: String?, version: String, build: String, day: Double?) {
            let path = xcode + "/Archives/2026-12-01/\(file).xcarchive"
            write(path + "/dSYMs/app", bytes: 2_000_000)
            var app = ["CFBundleShortVersionString": version, "CFBundleVersion": build]
            app["CFBundleIdentifier"] = id
            var info: [String: Any] = ["Name": name, "ApplicationProperties": app]
            info["CreationDate"] = day.map { Date(timeIntervalSince1970: $0 * 86_400) }
            plist(path + "/Info.plist", info)
        }
        archive("Game 1.0 (1)", name: "Unity-iPhone", id: "com.x.game", version: "1.0", build: "1", day: 1)
        archive("Game 1.0 (2)", name: "Unity-iPhone", id: "com.x.game", version: "1.0", build: "2", day: 2)
        archive("Other 1.0 (1)", name: "Unity-iPhone", id: "com.x.other", version: "1.0", build: "1", day: 1)
        archive("Note 1-12-2026 10.00", name: "Note", id: "com.x.note", version: "2.0", build: "7", day: 5)
        archive("NoteMac", name: "NoteMac", id: "com.x.note", version: "2.0", build: "7", day: 4)
        archive("Note undated", name: "Note", id: "com.x.note", version: "1.0", build: "1", day: nil)
        archive("Unknown", name: "Unknown", id: nil, version: "1.0", build: "1", day: 1)
        write(xcode + "/iOS DeviceSupport/iPhone16,2 27.2 (24B119)/Symbols/x", bytes: 2_000_000)
        write(xcode + "/DeviceLogs/a.ips", bytes: 2_000_000)
        write(xcode + "/Products/App.ipa", bytes: 2_000_000)
        write(home + "/Library/Caches/com.apple.dt.Xcode/x", bytes: 2_000_000)
        let items = await XcodeScanner().scan(ScanContext(home: home)).items
        func title(_ section: ItemSection) -> [String] { items.filter { $0.section == section }.map(\.title).sorted() }
        check(title(.xcodeGone) == ["Gone"] && title(.xcodeBuilds) == ["Here"], "builds of deleted projects apart: \(title(.xcodeGone))")
        check(title(.xcodeArchives) == ["Game 1.0 (2)", "Note 1.0 (1)", "Note 2.0 (7)", "NoteMac 2.0 (7)", "Other 1.0 (1)", "Unknown 1.0 (1)"],
              "latest archives: \(title(.xcodeArchives))")
        check(title(.xcodeOldArchives) == ["Game 1.0 (1)"], "older archives: \(title(.xcodeOldArchives))")
        check(items.filter { $0.section == .xcodeLogs }.count == 2, "device logs and exported products are not caches")

        // Simulators: one image listed twice, an older build, a watchOS nobody uses.
        func runtime(_ id: String, _ build: String, _ runtime: String, _ state: String, path: String?) -> SimRuntime {
            let path = path.map { #","path":"\#($0)""# } ?? ""
            let json = #"{"identifier":"\#(id)","build":"\#(build)","version":"27.2","runtimeIdentifier":"\#(runtime)","state":"\#(state)","sizeBytes":9\#(path)}"#
            return try! JSONDecoder().decode(SimRuntime.self, from: Data(json.utf8))
        }
        let devices = #"{"devices":{"iOS-27-2":[{"udid":"A","name":"iPhone","state":"Shutdown","isAvailable":true},{"udid":"B","name":"App slim","state":"Shutdown","isAvailable":true},{"udid":"C","name":"Old","state":"Shutdown","isAvailable":false}]}}"#
        let list = try! JSONDecoder().decode(SimDeviceList.self, from: Data(devices.utf8))
        let scanner = SimulatorScanner()
        let same = scanner.runtimeItems([runtime("R1", "24B8", "iOS-27-2", "Unusable", path: "/a"), runtime("R2", "24B8", "iOS-27-2", "Ready", path: "/a"),
                                         runtime("W", "24S1", "watchOS-27-2", "Ready", path: "/w")], list: list)
        check(same.map(\.id) == ["sim.runtime:R2", "sim.runtime:W"], "an image listed twice shows once, as the one in use: \(same.map(\.id))")
        check(same.map(\.section) == [.simRuntimes, .simUnusedRuntimes] && same.map(\.safety) == [.caution, .review] && same[0].badges.isEmpty,
              "the image in use is neither safe nor outdated: \(same.map(\.badges))")
        let two = scanner.runtimeItems([runtime("R1", "24B8", "iOS-27-2", "Unusable", path: "/a"), runtime("R2", "24B8", "iOS-27-2", "Ready", path: "/b")], list: list)
        check(two.map(\.safety) == [.safe, .caution], "an unusable image beside another one that works is safe")
        let unknown = scanner.runtimeItems([runtime("R1", "24B8", "iOS-27-2", "Unusable", path: nil), runtime("R2", "24B8", "iOS-27-2", "Ready", path: nil)], list: list)
        check(!unknown.contains { $0.safety == .safe }, "without paths, two entries may be one image: not safe")
        let alone = scanner.runtimeItems([runtime("R1", "24B8", "tvOS-27-2", "Unusable", path: "/a")], list: list)
        check(alone.map(\.safety) == [.review], "an unusable runtime with no other copy is not safe")
        let simulators = scanner.deviceItems(list, context: ScanContext(home: home))
        check(Set(simulators.compactMap(\.section)) == [.simDevices, .simDedicated, .simBroken] && simulators.count == 3, "simulators by section")

        for item in items + same + two + simulators {
            check(item.section != nil && item.group == item.section?.title, "\(item.id) has a section")
            check(item.section?.verdict != .remove || item.safety == .safe, "\(item.id): \"You can delete\" holds safe items only")
        }
        let split = ItemSection.split(items + same)
        check(split?.map(\.section.verdict.rawValue) == split?.map(\.section.verdict.rawValue).sorted(), "what can go comes first")
        check(split?.flatMap(\.items).count == items.count + same.count, "no item is lost")
        var stray = same[0]
        stray.section = nil
        check(ItemSection.split(items + [stray]) == nil && ItemSection.split([]) == nil, "an item without a section: a plain list")
        check(Set(ItemSection.allCases.map(\.title)).count >= ItemSection.allCases.count - 1, "section titles tell them apart")
    }

    /// Temporary files: what a restart frees, shown and never cleaned.
    static func temporary() async {
        let home = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: home) }
        for name in ["swapfile0", "swapfile12", "swapfile", "swapfile1.old", "sleepimage"] { write(home + "/VM/\(name)", bytes: 2_000_000) }
        check(TemporaryScanner.swapFiles(prefix: home + "/VM/swapfile") == [home + "/VM/swapfile0", home + "/VM/swapfile12"], "swap files are numbered")
        check(TemporaryScanner.swapFiles(prefix: home + "/none/swapfile").isEmpty, "no swap folder")
        check(TemporaryScanner.kernelSwapPrefix()?.hasPrefix("/") == true, "the kernel names its swap files")
        check(TemporaryScanner.swapInUse() != nil, "the kernel gives the swap in use")

        write(home + "/tmp/claude-501/a", bytes: 25_000_000)
        write(home + "/tmp/tool/b", bytes: 22_000_000)
        write(home + "/T/com.apple.somethingd/c", bytes: 21_000_000)
        for index in 1...3 { write(home + "/T/tmp\(index)", bytes: 1_000_000) }
        write(home + "/Kept/big", bytes: 30_000_000)
        try? FileManager.default.createSymbolicLink(atPath: home + "/T/link", withDestinationPath: home + "/Kept")
        let holders = [TemporaryScanner.Holder(path: "/Applications/Big.app", name: "Big", bytes: 90_000_000, count: 2),
                       TemporaryScanner.Holder(path: "/usr/bin/small", name: "small", bytes: 1_000_000, count: 1)]
        let scanner = TemporaryScanner(swapPrefix: home + "/VM/swapfile", folders: [home + "/tmp", home + "/T", home + "/missing"], holders: { holders })
        let items = await scanner.scan(ScanContext(home: home)).items
        func titles(_ section: ItemSection) -> [String] { items.filter { $0.section == section }.map(\.title).sorted() }
        check(titles(.tempFiles) == ["3 small files and folders", "Claude Code", "macOS · somethingd", "tool"], "temporary files: \(titles(.tempFiles))")
        check(titles(.tempOpen) == ["Big"], "small deleted files are left out: \(titles(.tempOpen))")
        let swap = items.first { $0.section == .tempSwap }
        check((4_000_000...4_100_000).contains(swap?.size ?? 0) && swap?.locations.count == 2, "swap weighs its files: \(swap?.size ?? 0)")
        check(items.reduce(0) { $0 + $1.size } < 170_000_000, "a link in a temporary folder is not followed")
        check(items.allSatisfy { !$0.action.isActionable && !$0.isSafeToClean && $0.section?.verdict == .restart }, "nothing temporary is ever cleaned")
        check(Set(items.map(\.id)).count == items.count && ItemSection.split(items)?.count == 3, "three sections, no item twice")
        check(ScanStore.visible(items, ignored: [], neverTouch: [], safeOnly: true).isEmpty, "Safe only hides them")
        check(TemporaryScanner(swapPrefix: nil, folders: [], holders: { [] }).category == .temporary, "no swap, no folder")
        let real = TemporaryScanner().folders
        check(real.first == "/private/tmp" && real.count == 2 && real[1].hasSuffix("/T"), "only the folders macOS empties: \(real)")

        func title(_ name: String) -> String { TemporaryScanner.title(of: name) { $0 == "com.x.App" ? "App" : nil } }
        check(title("com.x.App") == "App" && title("com.x.Other") == "com.x.Other", "an installed app gives its name")
        check(title("claude-host-501") == "claude-host-501" && title("tmp.fWyslV") == "tmp.fWyslV", "other names stay as they are")

        // A deleted file this process still holds.
        write(home + "/held", bytes: 30_000_000)
        let handle = FileHandle(forReadingAtPath: home + "/held")
        let id = DiskUsage.info(home + "/held")?.id
        func held() -> Int64 { LibProc.openFiles(of: getpid()).filter { $0.id == id && $0.links == 0 }.reduce(0) { $0 + $1.bytes } }
        check(held() == 0, "a file still in its folder is not deleted")
        try? FileManager.default.removeItem(atPath: home + "/held")
        check(held() >= 30_000_000, "a deleted file still open: \(held())")
        let own = LibProc.path(of: getpid())
        check((TemporaryScanner.deletedFileHolders().first { $0.path == own }?.bytes ?? 0) >= 30_000_000, "its program is named")
        try? handle?.close()
        check(held() == 0, "closed, its space is back")
    }

    static func bubbles() {
        let radii = BubbleLayout.radii(for: [47.6, 11.1, 10.9, 9.4, 0.48, 0.46, 0.44, 0.23, 0.8, 3, 2, 1])
        check(radii.first == 1, "largest radius is 1")
        check(radii.min()! >= 0.3, "small values stay legible")
        let width = 880.0, height = 520.0
        let circles = BubbleLayout.layout(radii: radii, width: width, height: height)
        check(circles.count == radii.count, "one circle per value")
        var overlapping = false
        for i in circles.indices { for j in circles.indices where j > i { if BubbleLayout.overlaps(circles[i], circles[j]) { overlapping = true } } }
        check(!overlapping, "circles do not overlap")
        check(circles.allSatisfy { $0.x - $0.r >= 15.9 && $0.x + $0.r <= width - 15.9 && $0.y - $0.r >= 15.9 && $0.y + $0.r <= height - 15.9 },
              "circles stay inside the padded box")
        check(circles.max { $0.r < $1.r } == circles[0], "the largest value gets the largest circle")
        check(BubbleLayout.layout(radii: [], width: width, height: height).isEmpty, "no values")
        let ordered = BubbleLayout.layout(radii: [0.5, 1, 0.5], width: width, height: height, order: [0, 1, 2])
        var orderedOverlap = false
        for i in ordered.indices { for j in ordered.indices where j > i { if BubbleLayout.overlaps(ordered[i], ordered[j]) { orderedOverlap = true } } }
        check(ordered.count == 3 && !orderedOverlap, "a custom placement order still packs without overlap")
        // Relaxation: no overlap, stable when nothing changes, local moves when one bubble grows.
        let start = circles.map { BubbleLayout.Point(x: ($0.x - width / 2) / 100, y: ($0.y - height / 2) / 100) }
        let unitRadii = circles.map { $0.r / 100 }
        let settled = BubbleLayout.relax(start, radii: unitRadii, aspect: width / height)
        var settledOverlap = false
        for i in settled.indices { for j in settled.indices where j > i {
            if hypot(settled[i].x - settled[j].x, settled[i].y - settled[j].y) < unitRadii[i] + unitRadii[j] - 1e-6 { settledOverlap = true }
        } }
        check(!settledOverlap, "relaxed circles do not overlap")
        let again = BubbleLayout.relax(settled, radii: unitRadii, aspect: width / height)
        check(zip(settled, again).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) < 0.05 }, "relaxing a settled layout barely moves it")
        var grown = unitRadii
        grown[4] *= 1.22
        let regrown = BubbleLayout.relax(settled, radii: grown, aspect: width / height)
        let largestMove = zip(settled, regrown).map { hypot($0.x - $1.x, $0.y - $1.y) }.max()!
        check(largestMove < unitRadii.max()!, "growing one bubble only nudges the others: \(largestMove)")
        let fitted = BubbleLayout.fit(regrown, radii: grown, width: width, height: height)
        check(fitted.allSatisfy { $0.x - $0.r >= 15.9 && $0.x + $0.r <= width - 15.9 && $0.y - $0.r >= 15.9 && $0.y + $0.r <= height - 15.9 },
              "fitted circles stay inside the box")
        let single = BubbleLayout.layout(radii: [1], width: 400, height: 300)
        check(abs(single[0].x - 200) < 0.001 && abs(single[0].y - 150) < 0.001, "a single circle is centered")
    }

    /// Targets and safety rules taken from Mole (github.com/tw93/mole).
    static func fromMole() async {
        let home = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: home) }

        // Chromium: extension scripts stay, VS Code webview caches go.
        let profile = home + "/Library/Application Support/Code"
        for folder in ["Default/Cache", "Default/Service Worker/ScriptCache", "Default/Service Worker/Database",
                       "Default/Service Worker/CacheStorage", "WebStorage/1/CacheStorage", "WebStorage/1/IndexedDB"] {
            mkdir(profile + "/" + folder)
        }
        let caches = AppCacheScanner.chromiumCaches(in: profile).map { String($0.dropFirst(profile.count + 1)) }.sorted()
        check(caches == ["Default/Cache", "Default/Service Worker/CacheStorage", "WebStorage/1/CacheStorage"],
              "Chromium caches keep ScriptCache and WebStorage data: \(caches)")

        // Programs running from a folder.
        check(RunningProcesses.absolutePaths(in: "--user-data-dir=/a/profile") == ["/a/profile"], "flag value path")
        check(RunningProcesses.absolutePaths(in: "/g/a.jar:/g/b.jar") == ["/g/a.jar", "/g/b.jar"], "class path")
        check(RunningProcesses.absolutePaths(in: "-Xmx2g").isEmpty && RunningProcesses.absolutePaths(in: "dev").isEmpty
              && RunningProcesses.absolutePaths(in: "/").isEmpty, "no path in plain arguments")
        let running = ["/p/node_modules/.bin/vite", "/q"]
        check(RunningProcesses.isBusy("/p/node_modules", in: running) && RunningProcesses.isBusy("/q", in: running)
              && !RunningProcesses.isBusy("/p/node", in: running) && !RunningProcesses.isBusy("/p/node_modules/.bin/v", in: running),
              "busy folder matches whole components")
        check(RunningProcesses.locations().contains(LibProc.path(of: getpid())), "this process's executable is a location")

        // Snapshots of other backup apps, Apple's update snapshots left out.
        let snapshots = FilesScanner.localSnapshotCount("""
            Snapshots for disk /:
            com.apple.TimeMachine.2026-11-25-101010.local
            com.bombich.ccc.2026-11-26-080000
            com.apple.os.update-ABC123
            """)
        check(snapshots == (1, 1), "snapshot counts: \(snapshots)")
        // autofs's /System/Volumes/Data/home is on every Mac: it is not a network volume. (Set MACDUST_NETWORK_SHARE when
        // one is mounted on the test Mac.)
        if ProcessInfo.processInfo.environment["MACDUST_NETWORK_SHARE"] == nil {
            check(!FilesScanner.networkVolumeMounted(), "no network volume here (autofs left out)")
        }

        check(DockerScanner.isLocalEndpoint("unix:///Users/me/.docker/run/docker.sock\n") && DockerScanner.isLocalEndpoint("")
              && !DockerScanner.isLocalEndpoint("tcp://10.0.0.2:2376") && !DockerScanner.isLocalEndpoint("ssh://me@box"),
              "local Docker endpoints")

        // Versions of agent tools.
        check(AIToolsScanner.oldVersions(names: ["1.0", "2.0", "3.0", "4.0"], keep: ["2.0"], running: ["1.0"],
                                         newer: { ToolLocator.compareVersions($1, $0) }) == ["3.0"],
              "old versions: kept, newest and running stay")
        check(AIToolsScanner.claudeDesktopSDKVersion("2.0.30\n") == "2.0.30" && AIToolsScanner.claudeDesktopSDKVersion("../x") == nil
              && AIToolsScanner.claudeDesktopSDKVersion(".9") == nil && AIToolsScanner.claudeDesktopSDKVersion("1/2") == nil,
              "Claude Desktop .sdk-version")
        check(AIToolsScanner.codexDaemonKeep(current: "/r/releases/0.50.0-arm64", releases: "/r/releases", autoUpdate: "0.51.0-arm64\n")
              == ["0.50.0-arm64", "0.51.0-arm64"], "Codex daemon keeps current and the update")
        check(AIToolsScanner.codexDaemonKeep(current: "/elsewhere/0.50.0", releases: "/r/releases", autoUpdate: nil) == nil
              && AIToolsScanner.codexDaemonKeep(current: "/r/releases/0.50.0", releases: "/r/releases", autoUpdate: "../x") == nil,
              "Codex daemon: nothing told apart without a sane current")
        let versions = home + "/.local/share/cursor-agent/versions"
        write(versions + "/2025.1/cursor-agent")
        write(versions + "/2025.2/cursor-agent")
        mkdir(home + "/.local/bin")
        let launcher = home + "/.local/bin/cursor-agent"
        check(AIToolsScanner.activeVersion(launcher: launcher, dir: versions) == .some(nil), "no launcher")
        try? FileManager.default.createSymbolicLink(atPath: launcher, withDestinationPath: versions + "/2025.1/cursor-agent")
        check(AIToolsScanner.activeVersion(launcher: launcher, dir: versions) == .some("2025.1"), "launcher's version")
        try? FileManager.default.removeItem(atPath: launcher)
        try? FileManager.default.createSymbolicLink(atPath: launcher, withDestinationPath: home + "/other/cursor-agent")
        write(home + "/other/cursor-agent")
        check(AIToolsScanner.activeVersion(launcher: launcher, dir: versions) == nil, "launcher elsewhere: unknown")

        // JetBrains Toolbox.
        let dates: [String: Date] = ["241.1": Date(timeIntervalSince1970: 1), "242.2": Date(timeIntervalSince1970: 2),
                                     "243.3": Date(timeIntervalSince1970: 3)]
        check(AppCacheScanner.oldToolboxBuilds(channel: "/c", builds: ["241.1", "242.2", "243.3", "plugins", ".history"],
                                               current: "/c/242.2", modified: { dates[$0] ?? .distantPast }) == ["241.1"],
              "Toolbox keeps the current and the newest builds")

        // Old logs only, a folder whole when all its files are old.
        let logs = home + "/Library/Logs"
        for file in ["A/old.log", "A/new.log", "B/1.log", "B/2.log", "c.log", "d.log"] { write(logs + "/" + file) }
        let old = Date().addingTimeInterval(-30 * 86_400)
        for file in ["A/old.log", "B/1.log", "B/2.log", "c.log"] {
            try? FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: logs + "/" + file)
        }
        let cutoff = Date().addingTimeInterval(-7 * 86_400)
        let oldLogs = ["A", "B", "c.log", "d.log"].flatMap { SystemScanner.oldEntries(logs + "/" + $0, before: cutoff) }
            .map { String($0.dropFirst(logs.count + 1)) }
        check(oldLogs == ["A/old.log", "B", "c.log"], "old logs: \(oldLogs)")

        // Simulators: caches of shut-down devices only, never their apps.
        let devices = #"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-2":[{"udid":"A","name":"iPhone","state":"Shutdown","isAvailable":true,"dataPath":"/s/A/data"},{"udid":"B","name":"iPad","state":"Booted","isAvailable":true,"dataPath":"/s/B/data"}]}}"#
        let list = try! JSONDecoder().decode(SimDeviceList.self, from: Data(devices.utf8))
        let simFolders = SimulatorScanner.deviceCacheFolders(list)
        check(simFolders.count == SimulatorScanner.deviceCacheNames.count && simFolders.allSatisfy { $0.hasPrefix("/s/A/data/") }
              && !simFolders.contains { $0.contains("Containers") }, "simulator caches: \(simFolders)")

        check(PackageCacheScanner.nixDeadPaths("finding garbage collector roots...\n/nix/store/abc-foo\n/nix/store/def-bar/sub\n")
              == ["/nix/store/abc-foo"], "nix dead paths")

        let firmware = home + "/Library/Group Containers/K36.group.com.apple.configurator/Library/Caches/Firmware/iPhone.ipsw"
        write(firmware)
        check(FilesScanner.files(in: home + "/Library/Group Containers/K36.group.com.apple.configurator", withExtension: "ipsw", depth: 6)
              == [firmware], "Configurator firmware")

        // Agent worktrees: their artifacts are found, badged and blocked by a program working in the worktree.
        mkdir(home + "/.claude/projects/-Users-me")
        let worktree = home + "/.claude/worktrees/feature"
        write(worktree + "/.git")
        write(worktree + "/package.json")
        write(worktree + "/node_modules/big/index.js", bytes: 1_100_000)
        let nested = home + "/Developer/app/.claude/worktrees/fix"
        write(nested + "/package.json")
        write(nested + "/node_modules/x/index.js")
        write(home + "/Developer/app/.claude/other/package.json")
        mkdir(home + "/Developer/app/.claude/other/node_modules")
        check(ProjectArtifactScanner.agentWorktreeRoots(home: home) == [home + "/.claude/worktrees"], "agent worktree roots")
        let inProject = ProjectArtifactScanner().walk(home + "/Developer", context: ScanContext(home: home)).map(\.path)
        check(inProject == [nested + "/node_modules"], "walk enters .claude/worktrees only: \(inProject)")
        let report = await ProjectArtifactScanner().scan(ScanContext(home: home, projectRoots: []))
        let item = report.items.first { $0.id == "project:\(worktree)/node_modules" }
        check(item?.badges.first == "Agent worktree" && item?.blockedBy?.folders == [worktree], "worktree artifact item")
        check(ProjectArtifactScanner.groupName(project: "/h/Dev/LogEditor/.claude/worktrees/paquet-1") == "LogEditor · paquet-1"
              && ProjectArtifactScanner.groupName(project: "/h/Dev/LogEditor") == "LogEditor", "worktree group names")
        check(AppCacheScanner.libraryContainers.contains("com.utmapp.UTM"), "UTM's container is never offered")
        check(AppCacheScanner.groupVendor("6N38VWS5BX.ru.keepcoder.Telegram") == "ru.keepcoder"
              && AppCacheScanner.groupVendor("group.com.docker.desktop") == "com.docker"
              && AppCacheScanner.groupVendor("UBF8T346G9.ms") == nil && AppCacheScanner.groupVendor("UBF8T346G9.Office") == nil,
              "group container vendors")

        // APFS clones (pnpm, bun, cp -c): shared blocks are freed only when every clone goes.
        let clones = home + "/clones"
        mkdir(clones + "/tree")
        mkdir(clones + "/outside")
        FileManager.default.createFile(atPath: clones + "/tree/a", contents: Data((0..<4_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) }))
        let cloned = clonefile(clones + "/tree/a", clones + "/tree/b", 0) == 0 && clonefile(clones + "/tree/a", clones + "/outside/c", 0) == 0
        if cloned {
            let partly = DiskUsage.measure(clones + "/tree")!
            check(partly.exclusive < 200_000 && partly.allocated >= 4_000_000 && partly.allocated < 4_400_000,
                  "a clone outside keeps the shared blocks: \(partly)")
            try? FileManager.default.removeItem(atPath: clones + "/outside/c")
            let whole = DiskUsage.measure(clones + "/tree")!
            check(whole.exclusive >= 4_000_000 && whole.exclusive < 4_400_000, "all clones inside: freed once: \(whole)")
        } else {
            check(false, "clonefile works in the temporary folder")
        }

        // A real process working in a folder blocks its item; the store names the folder.
        let busyDir = home + "/Developer/server/node_modules"
        mkdir(busyDir)
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["30"]
        sleeper.currentDirectoryURL = URL(fileURLWithPath: busyDir)
        try? sleeper.run()
        try? await Task.sleep(for: .milliseconds(200))
        let store = ScanStore()
        store.refreshRunningLocations()
        let busyItem = Item(id: "busy", category: .projects, title: "node_modules", detail: "", size: 1, safety: .safe,
                            action: .remove([busyDir]), blockedBy: AppRef(name: "node_modules", folders: [busyDir]),
                            roots: [home + "/Developer/server"])
        let blocker = store.blockingApp(for: busyItem)
        check(blocker?.name.contains("server/node_modules") == true && blocker?.canQuit == false, "busy folder blocks: \(blocker?.name ?? "nil")")
        sleeper.terminate()
        sleeper.waitUntilExit()
        store.refreshRunningLocations()
        check(store.blockingApp(for: busyItem) == nil, "free once the process ends")
    }

    /// Safety guards and targets for every Mac (second pass on Mole).
    static func forEveryone() async {
        let home = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: home) }
        let old = Date().addingTimeInterval(-60 * 86_400)
        func age(_ path: String) {
            let all = [path] + ((FileManager.default.enumerator(atPath: path)?.allObjects as? [String]) ?? []).map { path + "/" + $0 }
            for item in all.reversed() { try? FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: item) }
        }

        // /private/var/folders: the listed targets and nothing else.
        let system = PathGuard.SystemTemp(cache: home + "/C", temp: home + "/T", codeSign: home + "/X")
        func allowed(_ path: String, _ root: String) -> Bool { PathGuard.isAllowedTemp(path, root: root, in: system) }
        check(allowed(home + "/T/instrumentsAbC123.ktrace", home + "/T") && !allowed(home + "/T/metro-cache", home + "/T")
              && !allowed(home + "/T/instruments.ktrace", home + "/T") && !allowed(home + "/T/x/instrumentsA.ktrace", home + "/T"),
              "temp folder: Instruments recordings only")
        check(allowed(home + "/C/clang/ModuleCache", home + "/C/clang") && !allowed(home + "/C/other/x", home + "/C/other")
              && !allowed(home + "/C/clang", home + "/C"), "cache folder: clang's module cache")
        check(allowed(home + "/C/app.x/com.apple.metal/1", home + "/C/app.x/com.apple.metal")
              && allowed(home + "/C/com.apple.metal/1", home + "/C/com.apple.metal")
              && !allowed(home + "/C/a/b/com.apple.metal/1", home + "/C/a/b/com.apple.metal"), "Metal caches one app deep")
        check(allowed(home + "/X/com.google.Chrome.code_sign_clone/code_sign_clone.aB1", home + "/X/com.google.Chrome.code_sign_clone")
              && !allowed(home + "/X/com.google.Chrome.code_sign_clone/other", home + "/X/com.google.Chrome.code_sign_clone")
              && !allowed(home + "/X/other/code_sign_clone.aB1", home + "/X/other"), "code-signing copies only")
        check(PathGuard.check(home + "/T/instrumentsAbC.ktrace", roots: [home + "/T"], home: "/Users/nobody", systemTemp: system) == .allowed
              && PathGuard.check(home + "/T/metro-x", roots: [home + "/T"], home: "/Users/nobody", systemTemp: system) != .allowed,
              "PathGuard applies the temp list")

        write(home + "/T/instrumentsOld1.ktrace")
        write(home + "/T/instrumentsNew1.ktrace")
        write(home + "/T/metro-file")
        try? FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: home + "/T/instrumentsOld1.ktrace")
        try? FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: home + "/T/metro-file")
        let compiler = XcodeScanner.compilerTempFiles(ScanContext(home: home), system: system)
        check(compiler.first { $0.id == "xcode.instruments" }?.paths == [home + "/T/instrumentsOld1.ktrace"], "old recordings only")

        write(home + "/C/app.one/com.apple.metal/old/x")
        write(home + "/C/app.one/com.apple.metal/new/x")
        age(home + "/C/app.one/com.apple.metal/old")
        let metal = AppCacheScanner.metalCaches(ScanContext(home: home), system: system).first?.paths ?? []
        check(metal == [home + "/C/app.one/com.apple.metal/old"], "Metal caches unchanged for a day: \(metal)")

        let copy = home + "/X/com.google.Chrome.code_sign_clone/code_sign_clone.abc"
        mkdir(copy + "/Google Chrome.app/Contents")
        _ = (["CFBundleIdentifier": "com.google.Chrome"] as NSDictionary).write(toFile: copy + "/Google Chrome.app/Contents/Info.plist", atomically: true)
        mkdir(home + "/X/com.google.Chrome.code_sign_clone/code_sign_clone.def/Other.app/Contents")
        let clones = AppCacheScanner.codeSignClones(system: system)
        check(clones.count == 1 && clones[0].paths == [copy] && clones[0].blockedBy?.bundleIDs == ["com.google.Chrome"],
              "code-signing copies of the right app only")

        // Project artifacts Git tracks, holding a repository or keys.
        let repo = home + "/Developer/web"
        write(repo + "/package.json")
        write(repo + "/dist/app.js")
        write(repo + "/node_modules/x/index.js")
        write(repo + "/build/out.o")
        write(repo + "/target/deploy/program-keypair.json")
        write(repo + "/Cargo.toml")
        write(repo + "/vendor/lib/.git/HEAD")
        write(repo + "/composer.json")
        // Above the 1 MB an item needs to be listed.
        for big in ["dist/bundle.js", "target/deploy/program.so", "vendor/lib/big.php"] { write(repo + "/" + big, bytes: 1_100_000) }
        check(ProjectArtifactScanner.innerProtection(repo + "/target") == .keys
              && ProjectArtifactScanner.innerProtection(repo + "/vendor") == .repository
              && ProjectArtifactScanner.innerProtection(repo + "/node_modules") == nil, "keys and nested repositories")
        if let git = ToolLocator.usableGit() {
            _ = await Shell.run(git, ["-C", repo, "init", "-q"])
            _ = await Shell.run(git, ["-C", repo, "add", "dist/app.js", "package.json"])
            let tracked = await ProjectArtifactScanner.gitTracked([(repo + "/dist", repo), (repo + "/node_modules", repo), (repo + "/build", repo)])
            check(tracked == [repo + "/dist": .tracked], "Git-tracked artifacts: \(tracked)")
            let report = await ProjectArtifactScanner().scan(ScanContext(home: home, projectRoots: [home + "/Developer"]))
            let byPath = Dictionary(uniqueKeysWithValues: report.items.map { ($0.id, $0.action) })
            check(byPath["project:\(repo)/dist"] == CleanAction.none && byPath["project:\(repo)/target"] == CleanAction.none
                  && byPath["project:\(repo)/vendor"] == CleanAction.none, "protected artifacts have no action")
        }

        // Build folders holding archives, DMGs, IPAs: to the Trash, not deleted for good.
        let ios = home + "/Developer/ios"
        write(ios + "/project.yml")
        write(ios + "/build/App.xcarchive/Info.plist")
        write(ios + "/build/export/App.ipa")
        write(ios + "/build/Build/Intermediates.noindex/skipped.zip")
        write(ios + "/build/SourcePackages/checkouts/lib/fixture.zip")
        write(ios + "/build/Build/Products/Release/App", bytes: 1_100_000)
        let shipped = ProjectArtifactScanner.shippedFiles(ios + "/build")
        check(shipped == ["App.xcarchive", "export/App.ipa"], "shipped files in a build folder: \(shipped)")
        write(home + "/Developer/tauri/target/release/bundle/dmg/App.dmg")
        write(home + "/Developer/tauri/target/aarch64-apple-darwin/release/bundle/dmg/Deep.dmg")
        check(ProjectArtifactScanner.shippedFiles(home + "/Developer/tauri/target") == ["release/bundle/dmg/App.dmg"],
              "shipped files four levels deep at most")
        write(home + "/Developer/plain/Package.swift")
        write(home + "/Developer/plain/.build/debug/App", bytes: 1_100_000)
        let projects = await ProjectArtifactScanner().scan(ScanContext(home: home, projectRoots: [home + "/Developer"]))
        let archived = projects.items.first { $0.id == "project:\(ios)/build" }
        let plain = projects.items.first { $0.id == "project:\(home)/Developer/plain/.build" }
        check(archived?.safety == .caution && archived?.action == .trash([ios + "/build"]) && archived?.family == .builds
              && archived?.badges.isEmpty == false, "a build folder with an archive goes to the Trash: \(String(describing: archived))")
        check(plain?.safety == .safe && plain?.action == .remove([home + "/Developer/plain/.build"]) && plain?.family == .builds,
              "a plain build folder is deleted: \(String(describing: plain))")
        check(projects.items.first { $0.id == "project:\(repo)/vendor" }?.family == .dependencies
              && projects.items.first { $0.id == "project:\(repo)/dist" }?.family == .outputs, "artifact families")

        // Data of removed apps: untouched for 30 days, Application Support to the Trash.
        check(AppCacheScanner.isBundleIDName("com.vendor.App") && !AppCacheScanner.isBundleIDName("Google")
              && !AppCacheScanner.isBundleIDName("com.vendor") && !AppCacheScanner.isBundleIDName("1com.a.b"), "bundle ID names")
        check(AppCacheScanner.belongs("com.unity3d.UnityEditor", to: ["com.unity3d.UnityEditor5.x"])
              && AppCacheScanner.belongs("com.vendor.App.helper", to: ["com.vendor.App"])
              && !AppCacheScanner.belongs("com.other.App", to: ["com.vendor.App"]), "installed app matching")
        write(home + "/Library/Caches/com.example.macdustgone/cache.db", bytes: 2_000_000)
        write(home + "/Library/Application Support/com.example.macdustgone/data.json", bytes: 1_000)
        write(home + "/Library/Caches/com.example.macdustfresh/cache.db", bytes: 2_000_000)
        age(home + "/Library/Caches/com.example.macdustgone")
        age(home + "/Library/Application Support/com.example.macdustgone")
        let apps = await AppCacheScanner().scan(ScanContext(home: home))
        let gone = apps.items.first { $0.id == "app.removed:com.example.macdustgone" }
        check(gone?.safety == .caution && gone?.absentApp == "com.example.macdustgone"
              && apps.items.allSatisfy { $0.id != "app.removed:com.example.macdustfresh" }, "removed app data: \(String(describing: gone?.finderPaths))")

        // Opened Mail attachments: only copies never edited.
        let attachment = home + "/Mail Downloads/A1/report.pdf"
        write(attachment)
        check(FilesScanner.isUntouchedCopy(home + "/Mail Downloads/A1"), "a saved copy is untouched")
        try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: attachment)
        check(!FilesScanner.isUntouchedCopy(home + "/Mail Downloads/A1"), "an edited copy stays")

        let renderDates: [String: Date] = ["/w/a-1-2-0-f.bmp": old, "/w/b-1-2-0-f.bmp": old.addingTimeInterval(10),
                                           "/w/c-3-4-0-f.bmp": old, "/w/d-3-4-0-f.bmp": Date()]
        let renders = AppCacheScanner.oldWallpaperRenders(Array(renderDates.keys), before: Date().addingTimeInterval(-7 * 86_400)) {
            renderDates[$0]!
        }
        check(renders == ["/w/a-1-2-0-f.bmp", "/w/c-3-4-0-f.bmp"], "wallpaper renders: newest of each size stays: \(renders)")
        // Ignored items and "Never touch" folders: hidden, and refused at cleanup.
        let shown = Item(id: "a", category: .apps, title: "A", detail: "", size: 1, safety: .safe, action: .remove([home + "/keep/x"]))
        let other = Item(id: "b", category: .apps, title: "B", detail: "", size: 1, safety: .safe, action: .remove([home + "/free/y"]))
        let mixed = Item(id: "c", category: .apps, title: "C", detail: "", size: 1, safety: .safe,
                         action: .remove([home + "/keep/z", home + "/free/z"]))
        let visible = ScanStore.visible([shown, other, mixed], ignored: ["b"], neverTouch: [home + "/keep"]).map(\.id)
        check(visible == ["c"], "ignored and never-touch items hidden: \(visible)")
        check(ScanStore.settingsRefusal(other, ignored: ["b"], neverTouch: []) != nil
              && ScanStore.settingsRefusal(mixed, ignored: [], neverTouch: [home + "/keep"]) != nil
              && ScanStore.settingsRefusal(other, ignored: [], neverTouch: [home + "/keep"]) == nil, "refused at cleanup")

        // Put Back: a fake Trash in a fake home.
        let original = home + "/Projects/app/dist"
        mkdir(home + "/Projects/app")
        write(home + "/.Trash/dist/app.js")
        let moved = TrashedPath(original: original, trashed: home + "/.Trash/dist")
        check(TrashRestore.canPutBack(moved, home: home)
              && !TrashRestore.canPutBack(TrashedPath(original: original, trashed: home + "/elsewhere/dist"), home: home)
              && !TrashRestore.canPutBack(TrashedPath(original: home + "/Gone/dist", trashed: home + "/.Trash/dist"), home: home),
              "put back only from the Trash to a free place in an existing folder")
        let back = TrashRestore.putBack([moved], home: home)
        check(back.restored == [moved] && DiskUsage.exists(original + "/app.js") && !DiskUsage.exists(home + "/.Trash/dist"), "put back")
        check(TrashRestore.putBack([moved], home: home).failures.count == 1, "a second put back is refused")

        // Round trip through the real Trash: Cleaner records where the item went, Put Back brings it back.
        let trashMe = home + "/Developer/old/dist"
        write(trashMe + "/bundle.js")
        let trashItem = Item(id: "trash-me", category: .projects, title: "dist", detail: "", size: 10, safety: .caution,
                             action: .trash([trashMe]), roots: [home + "/Developer/old"])
        let trashed = await Cleaner.clean(trashItem, home: home)
        if let record = trashed.trashed.first {
            check(trashed.ok && record.original == trashMe && TrashRestore.isInTrash(record.trashed, home: NSHomeDirectory()),
                  "the cleaner records where trashed paths went")
            let restored = TrashRestore.putBack([record], home: NSHomeDirectory())
            check(restored.restored.count == 1 && DiskUsage.exists(trashMe + "/bundle.js"), "put back from the real Trash")
            if restored.restored.isEmpty { try? FileManager.default.removeItem(atPath: record.trashed) }
        } else {
            check(false, "trashing a fixture: \(trashed.message)")
        }

        check(Measure.changed(home + "/Library/Caches/com.example.macdustfresh", since: old.addingTimeInterval(86_400))
              && !Measure.changed(home + "/Library/Caches/com.example.macdustgone", since: old.addingTimeInterval(86_400)), "deep change dates")
    }

    /// Paths that must never be deleted, whatever root a scanner bug gives them (its own parent, home, /).
    static func safetyAudit() {
        let home = "/Users/someone"
        let dangerous = [
            "/", "/Applications", "/Applications/Safari.app", "/Applications/Utilities/Terminal.app", "/System/Library",
            "/Library/Keychains", "/usr/local/bin", "/private/etc/hosts", "/private/var/db", "/Users", "/Volumes/Backup",
            home, home + "/Documents", home + "/documents/notes.txt", home + "/Desktop/a", home + "/DESKTOP/a",
            home + "/Pictures/Photos Library.photoslibrary", home + "/Pictures/x.jpg", home + "/Music/Music/Media",
            home + "/Movies/Film.mov", home + "/Movies/My Project.fcpbundle/x", home + "/Developer/app/Song.logicx/a",
            home + "/Elsewhere/Photos.photoslibrary/database", home + "/Library/Keychains/login.keychain-db",
            home + "/Library/Mobile Documents/com~apple~CloudDocs/a", home + "/Library/Mail/V10", home + "/Library/Messages/chat.db",
            home + "/Library/Preferences/com.apple.finder.plist", home + "/.ssh/id_ed25519", home + "/.gnupg/a",
            home + "/Developer/app/.git", home + "/Developer/app/.GIT/config", home + "/Developer/app/.git/objects/a",
            home + "/.claude/projects/-Users-someone-app/memory/a.md", home + "/.claude/projects/-Users-someone-app",
            home + "/Library", home + "/Library/Caches", home + "/Library/Application Support", home + "/Developer",
            home + "/Downloads", home + "/.config", home + "/.cache", home + "/Library/Containers",
            "relative/path", home + "/a/../Documents", home + "/a//b", home + "/a/./b", home + "/a/",
        ]
        let system = PathGuard.SystemTemp(cache: "/private/var/folders/xx/yy/C", temp: "/private/var/folders/xx/yy/T",
                                          codeSign: "/private/var/folders/xx/yy/X")
        var allowed: [String] = []
        for path in dangerous {
            let parent = (path as NSString).deletingLastPathComponent
            for roots in [[parent], [home], ["/"], ["/Applications"], [home + "/Movies"]]
                where PathGuard.check(path, roots: roots, home: home, systemTemp: system) == .allowed {
                allowed.append("\(path) in \(roots)")
            }
        }
        check(allowed.isEmpty, "dangerous paths refused: \(allowed)")
        check(PathGuard.check("/Applications/Xcode-26.1.app", roots: ["/Applications"], home: home) == .allowed
              && PathGuard.check("/Applications/Install macOS Tahoe.app", roots: ["/Applications"], home: home) == .allowed
              && PathGuard.check("/Applications/Xcode-26.1.app/Contents", roots: ["/Applications"], home: home) != .allowed,
              "only Xcode copies and macOS installers in /Applications")
        check(PathGuard.check(home + "/Movies/CacheClip", roots: [home + "/Movies"], home: home) == .allowed
              && PathGuard.check(home + "/Movies/CacheClip/a", roots: [home + "/Movies/CacheClip"], home: home) == .allowed,
              "DaVinci's render cache stays allowed")
        check(PathGuard.check("/private/var/folders/xx/yy/T/metro-cache", roots: ["/private/var/folders/xx/yy/T"], home: home,
                              systemTemp: system) != .allowed
              && PathGuard.check("/private/var/folders/xx/yy/C/clang/ModuleCache", roots: ["/private/var/folders/xx/yy/C"], home: home,
                                 systemTemp: system) != .allowed, "temp folders: only the listed roots")

        // Caches a shell variable moved to a folder that holds other things.
        let real = NSHomeDirectory()
        check(PackageCacheScanner.isUnsafeCacheFolder(real + "/Documents/uv", home: real)
              && PackageCacheScanner.isUnsafeCacheFolder(real + "/Projects", home: real)
              && PackageCacheScanner.isUnsafeCacheFolder(real, home: real)
              && PackageCacheScanner.isUnsafeCacheFolder("/opt/cache", home: real)
              && !PackageCacheScanner.isUnsafeCacheFolder(real + "/.pub-cache", home: real)
              && !PackageCacheScanner.isUnsafeCacheFolder(real + "/Library/Caches/Yarn", home: real), "moved cache folders")
        check(DiskUsage.mountPoints().contains("/"), "mount table read")
    }

    // MARK: What "Safe" promises

    /// Data that looks like a cache and is not: no item marked Safe may ever take it.
    static func safeMeansSafe() async {
        let home = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: home) }
        let old = Date().addingTimeInterval(-60 * 86_400)
        let traps = [
            // Changes the IDE recorded in the user's files.
            "Library/Caches/JetBrains/IntelliJIdea2025.1/LocalHistory/changes.storageData",
            "Library/Caches/Google/AndroidStudio2024.2/LocalHistory/changes.storageData",
            // Without these records the IDE deletes its Local History at the next start.
            "Library/Caches/JetBrains/IntelliJIdea2025.1/caches/records.dat", "Library/Caches/Google/AndroidStudio2024.2/caches/records.dat",
            "Library/Caches/JetBrains/IntelliJIdea2025.1/tasks/app.tasks.zip",
            // What a web app saved to work offline.
            "Library/Application Support/Slack/Service Worker/CacheStorage/a",
            // Databases of the user's Deno scripts, the REPL's history.
            "Library/Caches/deno/location_data/abc/kv.sqlite3", "Library/Caches/deno/deno_history.txt",
            // An emulator state saved by hand.
            ".android/avd/Pixel.avd/snapshots/before-migration/ram.bin",
            // The shell of a running session, and texts pasted in it.
            ".claude/shell-snapshots/snapshot-now.sh", ".claude/paste-cache/now.txt",
            ".claude/projects/-Users-x/memory/a.md", ".claude/projects/-Users-x/s.jsonl", ".claude/settings.json",
            // Scripts written by hand in a folder named `build`, in a project Git does not follow.
            "Developer/tool/build/release.sh",
            // App Store pictures and films beside the builds scripts make, and in a DerivedData folder.
            "Developer/game/Builds/store/iphone_1.jpg", "Developer/game/Builds/DerivedData-Old/ipa/Game.bin", "Developer/multi/build/store/iphone_1.jpg",
            // Extensions' scripts, logins, offline music.
            "Library/Application Support/Slack/Service Worker/ScriptCache/a", "Library/Application Support/Slack/Cookies",
            "Library/Application Support/Spotify/PersistentCache/Storage/a",
            "Library/Application Support/Code/User/History/a", "Library/Application Support/Code/Backups/a",
            // Providers other projects link to.
            ".terraform.d/plugin-cache/registry/a",
            // Names the npm of an installed Node: Volta fails without it.
            ".volta/tools/inventory/node/node-v20.1.0-npm",
        ]
        for trap in traps { write(home + "/" + trap, bytes: 1_200_000) }
        write(home + "/Developer/game/ProjectSettings/ProjectVersion.txt")
        for folder in ["game/Builds/DerivedData-iOS", "game/Builds/DerivedData-Old", "multi/build/sim"] { derivedData(home + "/Developer/" + folder) }
        write(home + "/Developer/multi/Package.swift")
        let caches = ["Library/Caches/JetBrains/IntelliJIdea2025.1/index/a", "Library/Caches/Google/AndroidStudio2024.2/index/a",
                      "Library/Caches/deno/npm/registry/a", "Library/Caches/deno/dep_analysis_cache_v2",
                      ".android/avd/Pixel.avd/snapshots/default_boot/ram.bin", ".claude/cache/a", ".claude/shell-snapshots/snapshot-old.sh",
                      "Library/Application Support/Slack/Cache/a", "Developer/app/build/XCBuildData/a", "Developer/app/.build/a",
                      "Library/Caches/com.example.thing/org.sparkle-project.Sparkle/Installation/a", "Library/Caches/com.example.other.ShipIt/update/a",
                      ".volta/tools/inventory/node/node-v20.1.0-darwin-arm64.tar.gz",
                      "Developer/game/Builds/DerivedData-iOS/Build/Products/a", "Developer/multi/build/sim/Build/Products/a"]
        for cache in caches { write(home + "/" + cache, bytes: 1_200_000) }
        write(home + "/Library/Caches/com.example.fresh.ShipIt/update/a", bytes: 1_200_000)
        for path in [".claude/shell-snapshots/snapshot-old.sh", "Library/Caches/com.example.thing/org.sparkle-project.Sparkle/Installation/a",
                     "Library/Caches/com.example.thing/org.sparkle-project.Sparkle/Installation", "Library/Caches/com.example.thing/org.sparkle-project.Sparkle",
                     "Library/Caches/com.example.other.ShipIt/update/a", "Library/Caches/com.example.other.ShipIt/update", "Library/Caches/com.example.other.ShipIt"] {
            try? FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: home + "/" + path)
        }
        fakeIDE(home + "/Applications/IntelliJ IDEA.app", bundleID: "com.jetbrains.intellij", dataDirectory: "IntelliJIdea2025.1")
        fakeIDE(home + "/Applications/Android Studio.app", bundleID: "com.google.android.studio", dataDirectory: "AndroidStudio2024.2")
        write(home + "/.android/avd/Pixel.ini")
        write(home + "/Developer/tool/Package.swift")
        write(home + "/Developer/app/Package.swift")
        let context = ScanContext(home: home, projectRoots: [home + "/Developer"])
        let scanners: [any CategoryScanner] = [AndroidScanner(), PackageCacheScanner(), ProjectArtifactScanner(), AppCacheScanner(),
                                               AIToolsScanner(), AIModelScanner(), SystemScanner(), ToolchainScanner()]
        var items: [Item] = []
        await withTaskGroup(of: [Item].self) { group in
            for scanner in scanners { group.addTask { await scanner.scan(context).items } }
            for await found in group { items += found }
        }
        // Tools' own commands (brew, npm…) work on the real home: only paths are judged here.
        let safe = items.filter(\.isSafeToClean).flatMap { item -> [String] in
            switch item.action {
            case .remove(let paths), .trash(let paths): paths
            default: []
            }
        }.filter { $0.hasPrefix(home + "/") }
        func taken(_ relative: String) -> Bool { safe.contains { home + "/" + relative == $0 || (home + "/" + relative).hasPrefix($0 + "/") } }
        let lost = traps.filter(taken)
        check(lost.isEmpty, "no Safe item takes the user's data: \(lost)")
        let missed = caches.filter { !taken($0) }
        check(missed.isEmpty, "caches still offered as Safe: \(missed)")
        check(!taken("Library/Caches/com.example.fresh.ShipIt/update/a"), "an update that just arrived stays")
        let tool = items.first { $0.id == "project:\(home)/Developer/tool/build" }
        check(tool?.safety == .review && tool.map(goesToTrash) == true, "a build folder nothing proves generated: Check, to the Trash")
        // Every Safe path passes the guard as well: nothing Safe is refused at cleanup.
        let refused = items.filter(\.isSafeToClean).flatMap { item -> [String] in
            guard case .remove(let paths) = item.action else { return [] }
            return paths.filter { $0.hasPrefix(home + "/") && PathGuard.check($0, roots: item.roots, home: home) != .allowed }
        }
        check(refused.isEmpty, "Safe items are cleanable: \(refused)")
        check(PackageCacheScanner.isDenoCache("npm") && PackageCacheScanner.isDenoCache("node_analysis_cache_v2-wal")
              && !PackageCacheScanner.isDenoCache("location_data") && !PackageCacheScanner.isDenoCache("latest.txt"), "Deno's cache names")

        // Git's word proves nothing: people keep pictures and films in an ignored `build` too.
        if let git = ToolLocator.usableGit() {
            let repo = home + "/Work/lib"
            write(repo + "/Package.swift")
            write(repo + "/build/a.o", bytes: 1_200_000)
            _ = await Shell.run(git, ["-C", repo, "init", "-q"])
            let before = await ProjectArtifactScanner().scan(ScanContext(home: home, projectRoots: [home + "/Work"])).items.first?.safety
            try? "build/\n".write(toFile: repo + "/.gitignore", atomically: true, encoding: .utf8)
            let after = await ProjectArtifactScanner().scan(ScanContext(home: home, projectRoots: [home + "/Work"])).items.first?.safety
            write(repo + "/build/XCBuildData/a")
            let proven = await ProjectArtifactScanner().scan(ScanContext(home: home, projectRoots: [home + "/Work"])).items.first?.safety
            check(before == .review && after == .review && proven == .safe,
                  "only a build tool's mark makes a build folder Safe: \([before, after, proven].map { String(describing: $0) })")
        }
    }

    static func goesToTrash(_ item: Item) -> Bool { if case .trash = item.action { true } else { false } }

    // MARK: Builds known by what they hold

    /// What `xcodebuild -derivedDataPath <path>` leaves.
    static func derivedData(_ path: String, workspace: String = "/w/Unity-iPhone.xcodeproj") {
        write(path + "/Build/Intermediates.noindex/a.o", bytes: 1_200_000)
        write(path + "/Logs/a.xcactivitylog")
        (["WorkspacePath": workspace, "LastAccessedDate": Date()] as NSDictionary).write(toFile: path + "/info.plist", atomically: true)
    }

    static func unityExport(_ path: String) {
        for folder in ["Unity-iPhone.xcodeproj", "Classes", "Data", "Libraries", "UnityFramework"] { write(path + "/\(folder)/a", bytes: 1_200_000) }
    }

    static func buildSignatures() async {
        let home = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: home) }
        let dev = home + "/Developer", game = dev + "/game", builds = game + "/Builds"
        write(game + "/ProjectSettings/ProjectVersion.txt")
        mkdir(game + "/Assets")
        derivedData(builds + "/DerivedData-iOS")
        derivedData(builds + "/anything")
        unityExport(builds + "/iOS")
        write(builds + "/store/iphone_1.jpg", bytes: 1_200_000)
        write(builds + "/iOS_BackUpThisFolder_ButDontShipItWithYourGame/a", bytes: 1_200_000)
        // Something of the user's beside Xcode's files, no info.plist, a plist that is not Xcode's.
        derivedData(builds + "/dd-shots")
        write(builds + "/dd-shots/screenshots/a.png", bytes: 1_200_000)
        write(builds + "/no-plist/Build/Intermediates.noindex/a", bytes: 1_200_000)
        derivedData(builds + "/other-plist")
        (["Name": "x"] as NSDictionary).write(toFile: builds + "/other-plist/info.plist", atomically: true)
        // `xcodebuild -derivedDataPath .` in a project: never the project itself.
        derivedData(dev + "/here")
        write(dev + "/here/App.xcodeproj/project.pbxproj")
        write(dev + "/here/Sources/main.swift", bytes: 1_200_000)
        // Unity's Xcode project without its Unity project: all its owner has.
        unityExport(dev + "/handed-over")
        // A `build` made of DerivedData folders only, one with archives, one with other files beside them.
        for project in ["app", "shipped", "mixed"] { write(dev + "/\(project)/project.yml") }
        derivedData(dev + "/app/build/sim")
        derivedData(dev + "/app/build/device")
        write(dev + "/app/build/device.log")
        derivedData(dev + "/shipped/build/dd")
        write(dev + "/shipped/build/dd/Build/Products/App.ipa")
        derivedData(dev + "/mixed/build/dd")
        write(dev + "/mixed/build/films/trailer.mov", bytes: 1_200_000)
        let context = ScanContext(home: home, projectRoots: [dev])
        let items = await ProjectArtifactScanner().scan(context).items
        func item(_ path: String) -> Item? { items.first { $0.id == "project:\(dev)/\(path)" } }
        let ids = items.map { String($0.id.dropFirst("project:\(dev)/".count)) }.sorted()
        check(ids == ["app/build", "game/Builds/DerivedData-iOS", "game/Builds/anything", "game/Builds/iOS", "mixed/build/dd", "shipped/build"],
              "builds known by what they hold, nothing beside them: \(ids)")
        for path in ["app/build", "game/Builds/DerivedData-iOS", "game/Builds/anything", "mixed/build/dd"] {
            check(item(path)?.safety == .safe && item(path).map(goesToTrash) == false, "\(path) is Safe")
        }
        check(item("shipped/build")?.safety == .caution && item("shipped/build").map(goesToTrash) == true, "a DerivedData folder holding an .ipa: Caution, to the Trash")
        check(item("game/Builds/iOS")?.safety == .review && item("game/Builds/iOS").map(goesToTrash) == true, "Unity's Xcode project: Check, to the Trash")
        check(item("game/Builds/iOS")?.blockedBy?.processNames == ["Unity"] && item("game/Builds/anything")?.blockedBy?.processNames == ["xcodebuild"],
              "Unity and xcodebuild block what they write")
        check(item("game/Builds/anything")?.group == "game" && item("game/Builds/anything")?.title == "Builds/anything", "named after its project, without Git too")
        if let derived = item("game/Builds/anything") {
            check(derived.markers == [builds + "/anything/info.plist"], "its info.plist is checked again")
            let outcome = await Cleaner.clean(derived, home: home)
            check(outcome.ok && !DiskUsage.exists(builds + "/anything") && DiskUsage.exists(builds + "/store/iphone_1.jpg"), "deleted alone: \(outcome.message)")
        }
        if let derived = item("game/Builds/DerivedData-iOS") {
            try? FileManager.default.removeItem(atPath: builds + "/DerivedData-iOS/info.plist")
            let outcome = await Cleaner.clean(derived, home: home)
            check(!outcome.ok && DiskUsage.exists(builds + "/DerivedData-iOS"), "no info.plist any more: refused")
        }
        // Tracked by Git: never offered.
        if let git = ToolLocator.usableGit() {
            _ = await Shell.run(git, ["init", "-q", dev + "/mixed"])
            _ = await Shell.run(git, ["-C", dev + "/mixed", "add", "-f", "build/dd/info.plist"])
            let tracked = await ProjectArtifactScanner().scan(context).items.first { $0.id == "project:\(dev)/mixed/build/dd" }
            check(tracked != nil && tracked?.action.isActionable == false, "a DerivedData folder Git tracks files in stays")
        }
    }

    // MARK: Claude Code's background tasks

    static func finishedJobs() async {
        let home = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: home) }
        let jobs = home + "/.claude/jobs"
        let now = Date()
        func job(_ id: String, state: String, days: Double, tmpDays: Double? = nil, extra: String = "") {
            write(jobs + "/\(id)/tmp/clone/a", bytes: 1_200_000)
            write(jobs + "/\(id)/timeline.jsonl")
            try? #"{"state":"\#(state)","name":"Task \#(id)"\#(extra)}"#.write(toFile: jobs + "/\(id)/state.json", atomically: true, encoding: .utf8)
            for (path, age) in [("tmp/clone/a", tmpDays ?? days), ("tmp/clone", tmpDays ?? days), ("tmp", tmpDays ?? days), ("state.json", days)] {
                try? FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-age * 86_400)], ofItemAtPath: jobs + "/\(id)/" + path)
            }
        }
        job("done1", state: "done", days: 20, extra: #","inFlight":{"tasks":0,"queued":0}"#)
        job("fail1", state: "failed", days: 9)
        job("work1", state: "working", days: 20)
        job("new01", state: "someday", days: 20)
        job("fresh", state: "done", days: 2)
        job("busy1", state: "done", days: 20, extra: #","inFlight":{"tasks":1,"queued":0}"#)
        job("used1", state: "done", days: 20, tmpDays: 1)
        job("pin01", state: "done", days: 20)
        // Talked to again two days ago, its files untouched.
        job("talk1", state: "done", days: 2, tmpDays: 20)
        try? #"["pin01"]"#.write(toFile: jobs + "/pins.json", atomically: true, encoding: .utf8)
        let found = AIToolsScanner.finishedJobs(jobs, now: now)
        check(found.map(\.name) == ["Task done1", "Task fail1"], "ended a week ago, untouched, not pinned: \(found.map(\.name))")
        let items = await AIToolsScanner().scan(ScanContext(home: home, now: now)).items
        let offered = items.filter { $0.id.hasPrefix("ai.claude.job:") }
        check(offered.count == 2 && offered.allSatisfy { $0.safety == .caution && goesToTrash($0) && $0.finderPaths.allSatisfy { $0.hasSuffix("/tmp") } },
              "only their working files, to the Trash: \(offered.map(\.finderPaths))")
        guard let item = offered.first(where: { $0.title == "Task done1" }) else { return }
        check(Cleaner.refusal(jobs + "/done1/tmp", of: item, home: home) == nil, "an ended task's files may go")
        // Resumed since the scan.
        try? #"{"state":"working"}"#.write(toFile: jobs + "/done1/state.json", atomically: true, encoding: .utf8)
        check(Cleaner.refusal(jobs + "/done1/tmp", of: item, home: home)?.contains("changed since the scan") == true, "a task resumed since keeps them")
    }

    // MARK: Folders Git does not keep

    static func outsideGit() async {
        guard let git = ToolLocator.usableGit() else { return }
        let home = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: home) }
        let repo = home + "/Developer/film"
        write(repo + "/package.json")
        write(repo + "/src/kept.bin", bytes: 3_000_000)
        write(repo + "/Recordings/a.mov", bytes: 3_000_000)
        write(repo + "/work/node_modules/a", bytes: 3_000_000)
        write(repo + "/work/package.json")
        write(repo + "/work/input/a.mov", bytes: 3_000_000)
        write(repo + "/work/notes/a.txt")
        write(repo + "/models/config.json")
        write(repo + "/models/model.safetensors", bytes: 3_000_000)
        write(repo + "/nested/.git/config")
        write(repo + "/nested/big.bin", bytes: 3_000_000)
        try? "Recordings/\nwork/\nmodels/\n".write(toFile: repo + "/.gitignore", atomically: true, encoding: .utf8)
        _ = await Shell.run(git, ["init", "-q", repo])
        _ = await Shell.run(git, ["-C", repo, "add", "src", "package.json", ".gitignore"])
        let context = ScanContext(home: home, projectRoots: [home + "/Developer"], fullDiskAccess: true)
        let walk = ProjectArtifactScanner().explore(home + "/Developer", context: context)
        check(walk.repositories.sorted() == [repo, repo + "/nested"], "repositories met on the way: \(walk.repositories)")
        let folders = await ProjectArtifactScanner.outsideGit([repo])
        check(Set([repo + "/Recordings", repo + "/work", repo + "/models"]).isSubset(of: folders) && !folders.contains(repo + "/src"),
              "ignored and unknown folders, not the ones Git keeps: \(folders)")
        let listed = walk.found.map(\.path) + walk.repositories
        let shown = folders.flatMap { LargeFilesScanner.unlisted($0, listed: listed, context: context, minimum: 2_000_000, minModel: 1_000_000) }.map(\.path)
        check(shown == [repo + "/Recordings", repo + "/work/input"], "without dependencies, models and other repositories: \(shown)")

        // A script beside films does not hide them, a real project does; in Downloads the script counts.
        let films = home + "/Films"
        write(films + "/cut.py")
        write(films + "/proxy/r2.mp4", bytes: 3_000_000)
        write(films + "/site/package.json")
        write(films + "/site/big.bin", bytes: 3_000_000)
        write(home + "/Films2/montage/cut.py")
        write(home + "/Films2/montage/proxy/r2.mp4", bytes: 3_000_000)
        let seen = [films, home + "/Films2"].flatMap { LargeFilesScanner.files(in: $0, minimum: 2_000_000, depth: 8, scriptsMakeProject: false) }.map(\.path)
        check(seen == [films + "/proxy/r2.mp4", home + "/Films2/montage/proxy/r2.mp4"], "films beside a script are listed: \(seen)")
        check(LargeFilesScanner.files(in: home + "/Films2", minimum: 2_000_000, depth: 8).isEmpty, "what a script may read is not offered in Downloads")
    }

    // MARK: Large files, duplicates, unused apps

    static func fakeIDE(_ app: String, bundleID: String, dataDirectory: String) {
        mkdir(app + "/Contents/Resources")
        (["CFBundleIdentifier": bundleID] as NSDictionary).write(toFile: app + "/Contents/Info.plist", atomically: true)
        try? #"{"dataDirectoryName":"\#(dataDirectory)"}"#.write(toFile: app + "/Contents/Resources/product-info.json", atomically: true, encoding: .utf8)
    }

    /// What tools keep for the user in folders that are otherwise generated, and programs still using them.
    static func dataInGenerated() async {
        let home = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: home) }
        let dev = home + "/Developer"
        for marker in ["godot/project.godot", "dart/pubspec.yaml", "grunt/terragrunt.hcl", "grunt2/terragrunt.hcl", "clion/CMakeLists.txt",
                       "android/app/build.gradle", "flutter/pubspec.yaml", "plain/build.gradle", "unity/ProjectSettings/a", "unity2/ProjectSettings/a"] {
            write(dev + "/" + marker)
        }
        write(dev + "/godot/.godot/export_credentials.cfg", bytes: 1_100_000)
        write(dev + "/dart/.dart_tool/sqflite_common_ffi/databases/notes.db", bytes: 1_100_000)
        write(dev + "/grunt/.terragrunt-cache/h1/h2/module/terraform.tfstate", bytes: 1_100_000)
        write(dev + "/grunt2/.terragrunt-cache/h1/h2/.terraform/terraform.tfstate", bytes: 1_100_000)
        write(dev + "/unity/Temp/__Backupscenes/0.backup", bytes: 1_100_000)
        write(dev + "/unity2/Temp/a", bytes: 1_100_000)
        write(dev + "/clion/cmake-build-debug/results.csv", bytes: 1_100_000)
        write(dev + "/android/app/build/intermediates/a", bytes: 1_100_000)
        write(dev + "/android/app/build/outputs/mapping/release/mapping.txt")
        write(dev + "/android/app/build/outputs/bundle/release/app-release.aab")
        write(dev + "/flutter/build/.last_build_id", bytes: 1_100_000)
        write(dev + "/flutter/build/app/outputs/bundle/release/app-release.aab")
        write(dev + "/plain/build/intermediates/a", bytes: 1_100_000)
        write(dev + "/plain/build/outputs/apk/debug/app-debug.apk")
        let items = await ProjectArtifactScanner().scan(ScanContext(home: home, projectRoots: [dev])).items
        func item(_ path: String) -> Item? { items.first { $0.id == "project:\(dev)/\(path)" } }
        for path in ["godot/.godot", "dart/.dart_tool", "grunt/.terragrunt-cache", "unity/Temp"] {
            check(item(path) != nil && item(path)?.action.isActionable == false, "\(path) holds the user's data: shown only")
        }
        check(item("grunt2/.terragrunt-cache")?.action.isActionable == true, "a backend's name is not a state")
        check(item("clion/cmake-build-debug")?.safety == .review && item("unity2/Temp")?.safety == .review, "folders programs write in are not Safe")
        check(item("unity2/Temp")?.blockedBy?.processNames == ["Unity"], "Unity blocks its folders")
        for path in ["android/app/build", "flutter/build"] {
            check(item(path)?.safety == .caution && item(path)?.badges.contains("Holds archives") == true, "\(path) holds a release: to the Trash")
        }
        check(item("plain/build")?.safety == .safe, "a debug build is Safe: \(String(describing: item("plain/build")?.safety))")
        // Breadth first: an archive near the top is seen before a deep tree uses up the limit.
        for index in 0..<30 { mkdir(dev + "/deep/build/a/b\(index)/c") }
        write(dev + "/deep/build/z/App.ipa")
        check(ProjectArtifactScanner.shippedFiles(dev + "/deep/build", limit: 5) == ["z/App.ipa"], "shallow folders are read first")

        // A repository's own config names a command for Git to run: a scan never runs it.
        if let git = ToolLocator.usableGit() {
            let hostile = dev + "/hostile", proof = home + "/executed"
            write(hostile + "/package.json")
            write(hostile + "/node_modules/a", bytes: 1_100_000)
            _ = await Shell.run(git, ["init", "-q", hostile])
            _ = await Shell.run(git, ["-C", hostile, "add", "package.json"])
            _ = await Shell.run(git, ["-C", hostile, "config", "core.fsmonitor", "touch '\(proof)'; false"])
            _ = await Shell.run(git, ["-C", hostile, "ls-files"])
            check(DiskUsage.exists(proof), "the trap works on a plain Git command")
            try? FileManager.default.removeItem(atPath: proof)
            let artifact = [(path: hostile + "/node_modules", project: hostile)]
            let tracked = await ProjectArtifactScanner.gitTracked(artifact), outside = await ProjectArtifactScanner.outsideGit([hostile])
            check(tracked.isEmpty && outside == [hostile + "/node_modules"] && !DiskUsage.exists(proof), "a scan runs no command of the project's: \(outside)")

            // A partial clone that lacks its .gitignore: Git would fetch it with the project's own ssh command.
            let partial = dev + "/partial"
            write(partial + "/sub/package.json")
            write(partial + "/sub/node_modules/a", bytes: 1_100_000)
            try? "node_modules/\n".write(toFile: partial + "/sub/.gitignore", atomically: true, encoding: .utf8)
            func inPartial(_ arguments: [String]) async -> String { await Shell.run(git, ["-C", partial] + arguments).stdout }
            _ = await Shell.run(git, ["init", "-q", partial])
            _ = await inPartial(["add", "sub/.gitignore"])
            let blob = await inPartial(["rev-parse", ":sub/.gitignore"]).trimmingCharacters(in: .whitespacesAndNewlines)
            _ = await inPartial(["update-index", "--skip-worktree", "sub/.gitignore"])
            try? FileManager.default.removeItem(atPath: partial + "/sub/.gitignore")
            try? FileManager.default.removeItem(atPath: partial + "/.git/objects/\(blob.prefix(2))/\(blob.dropFirst(2))")
            for (key, value) in [("core.repositoryformatversion", "1"), ("extensions.partialClone", "origin"), ("remote.origin.promisor", "true"),
                                 ("remote.origin.url", "ssh://nohost.invalid/x"), ("core.sshCommand", "touch '\(proof)'; false")] {
                _ = await inPartial(["config", key, value])
            }
            _ = await inPartial(["check-ignore", "--", partial + "/sub/node_modules"])
            check(DiskUsage.exists(proof), "the second trap works on a plain Git command")
            try? FileManager.default.removeItem(atPath: proof)
            let lacking = [(path: partial + "/sub/node_modules", project: partial)]
            _ = await ProjectArtifactScanner.gitTracked(lacking)
            _ = await ProjectArtifactScanner.outsideGit([partial])
            check(!DiskUsage.exists(proof), "a scan fetches nothing for a project")
        }

        // Servers name their build from the project folder, or not at all.
        check(RunningProcesses.relativePaths(in: ["node", ".output/server/index.mjs", "--port=1", "/abs/x", "https://a/b"], from: "/w/site")
              == ["/w/site/.output/server/index.mjs"], "relative arguments")

        // An extension only a profile lists is installed.
        let main = Data(#"[{"relativeLocation":"a.b-1.2.0"}]"#.utf8), profile = Data(#"[{"relativeLocation":"c.d-2.0.0"}]"#.utf8)
        check(AppCacheScanner.leftoverExtensions(folders: ["a.b-1.1.0", "a.b-1.2.0", "c.d-2.0.0"], extensionsJSON: main, profiles: [profile, Data("[]".utf8)],
                                                 obsolete: Data(#"{"c.d-2.0.0":true}"#.utf8)) == ["a.b-1.1.0"], "extensions of other profiles stay")
        check(AppCacheScanner.leftoverExtensions(folders: ["a.b-1.1.0"], extensionsJSON: main, profiles: [Data("x".utf8)], obsolete: nil) == nil,
              "a profile that cannot be read: nothing offered")
        check(ToolLocator.environment["HOMEBREW_NO_AUTOREMOVE"] == "1", "brew cleanup uninstalls nothing")

        // An app whose updates are listed apart still blocks the rest of its cache; a moved Deno folder is not swept.
        let writer = home + "/Library/Caches/com.example.writer"
        write(writer + "/org.sparkle-project.Sparkle/a", bytes: 1_100_000)
        write(writer + "/fsCachedData/a", bytes: 1_100_000)
        write(writer + "/Cache.db", bytes: 1_100_000)
        let rest = AppCacheScanner().sweep(home + "/Library/Caches", owned: [], claimed: [writer + "/org.sparkle-project.Sparkle"], group: "g")
        check(rest.count == 1 && rest[0].paths == [writer + "/Cache.db", writer + "/fsCachedData"] && rest[0].blockedBy?.bundleIDs == ["com.example.writer"],
              "the rest of an app's cache waits for the app: \(rest.map(\.paths))")
        check(AppCacheScanner.ownedDotCache.contains("deno"), "~/.cache/deno belongs to Deno's item")
    }

    static func largeFiles() async {
        let home = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: home) }
        let downloads = home + "/Downloads"
        write(downloads + "/report.pdf", bytes: 1_500_000)
        write(downloads + "/sub/report (1).pdf", bytes: 1_500_000)
        // The same file inside two folders is needed in both; a document that is a folder is not entered.
        write(downloads + "/Game v1.0/data/a.pak", bytes: 1_600_000)
        write(downloads + "/Game v2.0/data/a.pak", bytes: 1_600_000)
        write(downloads + "/Novel.scriv/draft.bin", bytes: 1_700_000)
        write(downloads + "/Novel copy.scriv/draft.bin", bytes: 1_700_000)
        write(downloads + "/other.bin", bytes: 1_500_000)
        // Same length, same first and last 64 KB, one byte apart in the middle: not a copy.
        var bytes = Data(repeating: 7, count: 1_500_000)
        bytes[700_000] = 8
        FileManager.default.createFile(atPath: downloads + "/almost.pdf", contents: bytes)
        try? FileManager.default.linkItem(atPath: downloads + "/almost.pdf", toPath: downloads + "/almost-link.pdf")
        write(downloads + "/project/package.json")
        write(downloads + "/project/report.pdf", bytes: 1_500_000)
        write(downloads + "/Photos.photoslibrary/report.pdf", bytes: 1_500_000)
        write(downloads + "/App (1).dmg", bytes: 1_500_000)
        try? FileManager.default.createSymbolicLink(atPath: downloads + "/link.pdf", withDestinationPath: downloads + "/report.pdf")
        try? FileManager.default.setAttributes([.creationDate: Date().addingTimeInterval(-1_000)], ofItemAtPath: downloads + "/sub/report (1).pdf")

        let files = LargeFilesScanner.files(in: downloads, minimum: 1_000_000, depth: 5)
        let names = Set(files.map { String($0.path.dropFirst(downloads.count + 1)) })
        check(names == ["report.pdf", "sub/report (1).pdf", "other.bin", "almost.pdf", "almost-link.pdf", "App (1).dmg", "Game v1.0/data/a.pak", "Game v2.0/data/a.pak"],
              "no project, library or link is entered: \(names.sorted())")
        let groups = await LargeFilesScanner.duplicates(files.filter { !$0.path.hasSuffix(".dmg") && !$0.path.hasSuffix("other.bin") }, root: downloads)
        check(groups.count == 1 && groups[0].kept.path == downloads + "/sub/report (1).pdf" && groups[0].copies.map(\.path) == [downloads + "/report.pdf"],
              "exact copies only, a loose one goes, the one in a folder stays: \(groups)")
        func file(_ path: String, _ age: Double) -> LargeFilesScanner.File {
            LargeFilesScanner.File(path: "/d/" + path, id: FileID(device: 1, inode: UInt64(age)), length: 1, allocated: 1, modified: .distantPast,
                                   created: Date(timeIntervalSince1970: age))
        }
        check(LargeFilesScanner.isOriginal(file("film.mov", 9), before: file("film (1).mov", 1), root: "/d")
              && LargeFilesScanner.isOriginal(file("Trip/a.mov", 9), before: file("Trip copy/a.mov", 1), root: "/d")
              && LargeFilesScanner.isOriginal(file("Trip/a (1).mov", 9), before: file("a.mov", 1), root: "/d"), "which copy stays")
        check(LargeFilesScanner.hasCopyName("/a/x (2).zip") && LargeFilesScanner.hasCopyName("/a/x copy 3.png") && LargeFilesScanner.hasCopyName("/a/x copie.png")
              && !LargeFilesScanner.hasCopyName("/a/photocopy.png") && !LargeFilesScanner.hasCopyName("/a/report (final).pdf"), "names of copies")

        let report = await LargeFilesScanner().scan(ScanContext(home: home, fullDiskAccess: true))
        let own = report.items.filter { $0.id != "large.sounds" }
        let actionable = own.filter(\.action.isActionable)
        check(actionable.count == 1 && actionable.allSatisfy { item in
            if case .trash = item.action { item.safety == .caution && item.unchanged?.isEmpty == false } else { false }
        }, "the user's files only ever go to the Trash, marked Caution: \(own.map(\.id))")
        guard let item = actionable.first else { return }
        let copy = item.finderPaths.first ?? ""
        check(Cleaner.refusal(copy, of: item, home: home) == nil, "an unchanged duplicate may go: \(Cleaner.refusal(copy, of: item, home: home) ?? "")")
        try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(100)], ofItemAtPath: copy)
        check(Cleaner.refusal(copy, of: item, home: home)?.contains("changed since the scan") == true, "one edited since the scan stays")
        var gone = item
        gone.unchanged = item.unchanged?.filter { $0.key != copy }
        try? FileManager.default.removeItem(atPath: (item.markers.first ?? ""))
        check(Cleaner.refusal(copy, of: gone, home: home)?.contains("gone since the scan") == true, "the last copy stays")
        // Two copies forgotten for a year: only one of them can go.
        let pair = makeTempDir()
        defer { try? FileManager.default.removeItem(atPath: pair) }
        for name in ["film.mov", "film (1).mov", "llama.gguf"] { write(pair + "/Downloads/" + name, bytes: 101_000_000) }
        let later = await LargeFilesScanner().scan(ScanContext(home: pair, fullDiskAccess: true, now: Date().addingTimeInterval(400 * 86_400)))
        let taken = later.items.filter(\.action.isActionable).flatMap(\.finderPaths)
        check(taken == [pair + "/Downloads/film (1).mov"], "every copy cannot go together, and models have their page: \(taken)")
        // Old dates, but copied here now.
        let old = [FileAttributeKey.modificationDate: Date().addingTimeInterval(-900 * 86_400), .creationDate: Date().addingTimeInterval(-900 * 86_400)]
        try? FileManager.default.removeItem(atPath: pair + "/Downloads/film (1).mov")
        try? FileManager.default.setAttributes(old, ofItemAtPath: pair + "/Downloads/film.mov")
        let today = await LargeFilesScanner().scan(ScanContext(home: pair, fullDiskAccess: true))
        check(!today.items.contains { $0.action.isActionable }, "a file added today is not forgotten: \(today.items.map(\.id))")
        let closed = await LargeFilesScanner().scan(ScanContext(home: home, fullDiskAccess: false))
        check(closed.items.allSatisfy { $0.id == "large.sounds" } && closed.notices.count == 1, "nothing is read without Full Disk Access")
    }

    static func applications() async {
        let now = Date()
        let long = now.addingTimeInterval(-200 * 86_400), recent = now.addingTimeInterval(-10 * 86_400)
        typealias Usage = ApplicationsScanner.Usage
        check(ApplicationsScanner.idleSince(Usage(lastOpened: long, added: recent), now: now) == long
              && ApplicationsScanner.idleSince(Usage(lastOpened: recent, added: long), now: now) == nil
              && ApplicationsScanner.idleSince(Usage(lastOpened: nil, added: long), now: now) == long
              && ApplicationsScanner.idleSince(Usage(), now: now) == nil, "idle apps; unknown dates say nothing")
        check(!ApplicationsScanner.isOffered(bundleID: "com.apple.Safari") && ApplicationsScanner.isOffered(bundleID: "com.apple.iMovieApp")
              && ApplicationsScanner.isOffered(bundleID: "com.vendor.App"), "macOS's own apps are left out")
        let items = await ApplicationsScanner().scan(ScanContext()).items
        check(items.allSatisfy { $0.action == .none }, "apps are shown, never deleted")
    }

    static func reviewList() {
        func item(_ id: String, _ category: CategoryID, _ size: Int64, _ safety: Safety, _ action: CleanAction? = nil) -> Item {
            Item(id: id, category: category, title: id, detail: "", size: size, safety: safety, action: action ?? .remove(["/x/" + id]))
        }
        let items = [item("cache", .apps, 5, .safe), item("volume", .docker, 1, .caution), item("small", .projects, 1, .review),
                     item("big", .projects, 9, .safe), item("archive", .xcode, 7, .caution), item("derived", .xcode, 2, .safe)]
        let list = ReviewList(items)
        check(list.caution.map(\.id) == ["archive", "volume"], "caution first, all pages together, largest first")
        check(list.pages.map(\.category) == [.xcode, .projects, .apps], "then the pages, in the rail's order")
        check(list.pages.map { $0.items.map(\.id) } == [["derived"], ["big", "small"], ["cache"]], "largest first in each page")
        let listed = list.caution + list.pages.flatMap(\.items)
        check(listed.count == items.count && Set(listed.map(\.id)) == Set(items.map(\.id)), "every item is listed once")
        check(ReviewList([]).caution.isEmpty && ReviewList([]).pages.isEmpty, "nothing checked")

        // What is checked on every page is reviewed together; an item a later scan only shows is left out.
        let store = ScanStore()
        store.states[.projects] = .init(report: ScanReport(items: [items[2], item("tracked", .projects, 4, .review, CleanAction.none)]))
        store.states[.apps] = .init(report: ScanReport(items: [items[0]]))
        store.selection = ["small", "cache", "tracked"]
        check(Set(store.selectedItems.map(\.id)) == ["small", "cache"], "selection of every page, actionable only")
    }

    static func safeOnly() {
        func item(_ id: String, _ safety: Safety, _ action: CleanAction) -> Item {
            Item(id: id, category: .apps, title: id, detail: "", size: 1, safety: safety, action: action)
        }
        let items = [item("safe", .safe, .remove(["/x/a"])), item("review", .review, .remove(["/x/b"])),
                     item("caution", .caution, .trash(["/x/c"])), item("shown", .safe, .none)]
        check(ScanStore.visible(items, ignored: [], neverTouch: [], safeOnly: true).map(\.id) == ["safe"], "Safe only")
        check(ScanStore.visible(items, ignored: [], neverTouch: []).count == 4, "everything")
        check(Set(CategoryID.allCases) == Set(Scanners.all.map(\.category)), "every category has its scanner")
    }
}
