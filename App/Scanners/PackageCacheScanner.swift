import Foundation

nonisolated struct PackageCacheScanner: CategoryScanner {
    let category = CategoryID.packages

    /// A cache folder, cleaned with its tool when the tool is installed.
    struct Entry: Sendable {
        let id: String
        let title: String
        let paths: [String]
        let safety: Safety
        var tool: String? = nil
        var command: [String] = []
        /// Deleting the folder directly is fine when the tool is missing.
        var removableWithoutTool = true
        var note: String
        var estimate = false
        /// The tool waits while one of these runs.
        var blockedBy: AppRef? = nil
    }

    /// `~/Library/Caches` folders this category owns: `AppCacheScanner` skips them.
    static let libraryCaches: Set<String> = [
        "Homebrew", "pip", "pnpm", "Yarn", "node-gyp", "ms-playwright", "org.swift.swiftpm", "CocoaPods",
        "org.carthage.CarthageKit", "go-build", "typescript", "electron", "electron-builder", "deno", "bun",
        "pypoetry", "composer", "Coursier", "Cypress",
    ]

    static func entries() -> [Entry] {
        let rebuilt = String(localized: "Downloaded again when a project needs it.")
        return [
            Entry(id: "npm", title: "npm", paths: [".npm/_cacache"], safety: .safe, tool: "npm",
                  command: ["cache", "clean", "--force"], note: rebuilt),
            Entry(id: "npx", title: String(localized: "npx packages"), paths: [".npm/_npx"], safety: .safe, note: rebuilt),
            Entry(id: "npm-logs", title: String(localized: "npm logs"), paths: [".npm/_logs"], safety: .safe,
                  note: String(localized: "Old npm debug logs.")),
            Entry(id: "pnpm", title: String(localized: "pnpm store"), paths: ["Library/pnpm/store"], safety: .safe,
                  tool: "pnpm", command: ["store", "prune"], removableWithoutTool: false,
                  note: String(localized: "Prune removes only packages no project uses. Packages linked from a project stay on disk.")),
            Entry(id: "pnpm-cache", title: String(localized: "pnpm metadata"), paths: ["Library/Caches/pnpm"], safety: .safe,
                  note: rebuilt),
            Entry(id: "yarn", title: "Yarn", paths: ["Library/Caches/Yarn"], safety: .safe, tool: "yarn",
                  command: ["cache", "clean"], note: rebuilt),
            Entry(id: "yarn-berry", title: "Yarn Berry", paths: [".yarn/berry/cache"], safety: .safe, note: rebuilt),
            Entry(id: "bun", title: "Bun", paths: [".bun/install/cache"], safety: .safe, tool: "bun",
                  command: ["pm", "cache", "rm"], note: rebuilt),
            Entry(id: "node-gyp", title: String(localized: "node-gyp headers"), paths: ["Library/Caches/node-gyp"],
                  safety: .safe, note: rebuilt),
            Entry(id: "corepack", title: "Corepack", paths: [".cache/node/corepack"], safety: .safe, note: rebuilt),
            Entry(id: "pip", title: "pip", paths: ["Library/Caches/pip"], safety: .safe, tool: "pip3",
                  command: ["cache", "purge"], note: rebuilt),
            // uv cache clean waits, without a word, for every other uv process to let go of the cache: uvx servers
            // (MCP tools) and uv run can hold it for hours.
            Entry(id: "uv", title: "uv", paths: [".cache/uv"], safety: .review, tool: "uv", command: ["cache", "clean"],
                  removableWithoutTool: false,
                  note: String(localized: "uv copies packages into each virtual environment: they keep working. uv waits until no other uv process runs (uvx tools such as MCP servers, uv run)."),
                  blockedBy: AppRef(name: "uv", processNames: ["uv"])),
            Entry(id: "cocoapods", title: "CocoaPods", paths: ["Library/Caches/CocoaPods"], safety: .safe, tool: "pod",
                  command: ["cache", "clean", "--all"], note: rebuilt),
            Entry(id: "swiftpm", title: "Swift Package Manager", paths: ["Library/Caches/org.swift.swiftpm"],
                  safety: .safe, note: rebuilt),
            Entry(id: "carthage", title: "Carthage", paths: ["Library/Caches/org.carthage.CarthageKit"], safety: .safe,
                  note: rebuilt),
            Entry(id: "go-build", title: String(localized: "Go build cache"), paths: ["Library/Caches/go-build"],
                  safety: .safe, tool: "go", command: ["clean", "-cache"],
                  note: String(localized: "Rebuilt by the next go build.")),
            Entry(id: "go-mod", title: String(localized: "Go modules"), paths: ["go/pkg/mod"], safety: .review,
                  tool: "go", command: ["clean", "-modcache"], removableWithoutTool: false, note: rebuilt),
            Entry(id: "cargo-registry", title: String(localized: "Cargo registry"),
                  paths: [".cargo/registry/cache", ".cargo/registry/src", ".cargo/git/checkouts"], safety: .safe,
                  note: rebuilt),
            Entry(id: "maven", title: "Maven", paths: [".m2/repository"], safety: .review, note: rebuilt),
            Entry(id: "pub", title: String(localized: "Dart / Flutter pub"), paths: [".pub-cache"], safety: .review,
                  note: rebuilt),
            Entry(id: "puppeteer", title: String(localized: "Puppeteer browsers"), paths: [".cache/puppeteer"],
                  safety: .review, note: String(localized: "Downloaded again by the next npm install of Puppeteer.")),
            Entry(id: "prisma", title: String(localized: "Prisma engines"), paths: [".cache/prisma"], safety: .safe,
                  note: rebuilt),
            Entry(id: "typescript", title: String(localized: "TypeScript cache"), paths: ["Library/Caches/typescript"],
                  safety: .safe, note: rebuilt),
            Entry(id: "electron", title: String(localized: "Electron downloads"),
                  paths: ["Library/Caches/electron", "Library/Caches/electron-builder"], safety: .safe, note: rebuilt),
            Entry(id: "deno", title: "Deno", paths: ["Library/Caches/deno"], safety: .safe, note: rebuilt),
            Entry(id: "vercel-pkg", title: "pkg", paths: [".cache/pkg"], safety: .safe, note: rebuilt),
            Entry(id: "poetry", title: "Poetry", paths: ["Library/Caches/pypoetry/cache", "Library/Caches/pypoetry/artifacts"],
                  safety: .safe, note: rebuilt),
            Entry(id: "poetry-venvs", title: String(localized: "Poetry environments"),
                  paths: ["Library/Caches/pypoetry/virtualenvs"], safety: .review,
                  note: String(localized: "Virtual environments of your Poetry projects, recreated by poetry install.")),
            Entry(id: "pipenv", title: String(localized: "Pipenv environments"), paths: [".local/share/virtualenvs"],
                  safety: .review, note: String(localized: "Virtual environments of your Pipenv projects, recreated by pipenv install.")),
            Entry(id: "pre-commit", title: "pre-commit", paths: [".cache/pre-commit"], safety: .safe,
                  note: String(localized: "Hook environments, recreated at the next commit.")),
            Entry(id: "bundler", title: "Bundler", paths: [".bundle/cache"], safety: .safe, note: rebuilt),
            Entry(id: "nuget", title: "NuGet", paths: [".nuget/packages"], safety: .review, tool: "dotnet",
                  command: ["nuget", "locals", "global-packages", "--clear"], note: rebuilt),
            Entry(id: "composer", title: "Composer", paths: ["Library/Caches/composer", ".composer/cache"], safety: .safe,
                  note: rebuilt),
            Entry(id: "coursier", title: "Coursier", paths: ["Library/Caches/Coursier"], safety: .review, note: rebuilt),
            Entry(id: "sbt", title: "sbt / Ivy", paths: [".ivy2/cache", ".sbt/boot"], safety: .review, note: rebuilt),
            Entry(id: "stack", title: "Haskell Stack", paths: [".stack/programs", ".stack/snapshots", ".stack/pantry"],
                  safety: .review, note: rebuilt),
            Entry(id: "cabal", title: "Cabal", paths: [".cabal/packages"], safety: .safe, note: rebuilt),
            Entry(id: "ghcup", title: "GHCup", paths: [".ghcup/cache"], safety: .safe, note: rebuilt),
            Entry(id: "terraform", title: String(localized: "Terraform plugins"), paths: [".terraform.d/plugin-cache"],
                  safety: .safe, note: String(localized: "Providers downloaded again by terraform init.")),
        ]
    }

    func scan(_ context: ScanContext) async -> ScanReport {
        var candidates: [Candidate] = []
        for entry in Self.entries() {
            let paths = entry.paths.map(context.path)
            let toolPresent = entry.tool.map(ToolLocator.has) ?? false
            let method: Candidate.Method
            if let tool = entry.tool, toolPresent {
                method = .commands([Command(tool, entry.command)])
            } else if entry.removableWithoutTool {
                method = .remove
            } else {
                method = .none
            }
            var note = entry.note
            if case .none = method, let tool = entry.tool {
                note += " " + String(localized: "\(tool) was not found: nothing to run.")
            }
            candidates.append(Candidate(id: "pkg.\(entry.id)", category: category, title: entry.title, paths: paths,
                                        safety: entry.safety, method: method, note: note,
                                        blockedBy: entry.blockedBy, sizeIsEstimate: entry.estimate))
        }
        candidates += playwright(context)
        candidates += cypress(context)
        candidates += cocoaPodsRepos(context)
        candidates += conda(context)
        candidates += dartServer(context)
        var items = await Measure.items(candidates)
        items += await homebrew(context)
        return ScanReport(items: items)
    }

    /// Browser builds by revision (`chromium-1234`): the older revisions of each browser are flagged.
    private func playwright(_ context: ScanContext) -> [Candidate] {
        let root = context.path("Library/Caches/ms-playwright")
        let builds = Measure.subdirectories(root).map { ($0, ($0 as NSString).lastPathComponent) }
        let newest = Dictionary(grouping: builds) { $0.1.split(separator: "-").dropLast().joined(separator: "-") }
            .mapValues { group in group.max { ToolLocator.compareVersions($0.1, $1.1) }?.1 }
        return builds.map { path, name in
            let browser = name.split(separator: "-").dropLast().joined(separator: "-")
            let isOld = newest[browser] != name
            return Candidate(id: "pkg.playwright:\(name)", category: category, title: "Playwright \(name)", paths: [path],
                             safety: .review, group: "Playwright",
                             note: String(localized: "Reinstalled with npx playwright install."),
                             badges: isOld ? [String(localized: "Old version")] : [], roots: [root])
        }
    }

    /// Cypress keeps one binary per version (about 500 MB each).
    private func cypress(_ context: ScanContext) -> [Candidate] {
        let root = context.path("Library/Caches/Cypress")
        let versions = Measure.subdirectories(root)
        let newest = versions.max { ToolLocator.compareVersions(($0 as NSString).lastPathComponent, ($1 as NSString).lastPathComponent) }
        return versions.map { path in
            Candidate(id: "pkg.cypress:\((path as NSString).lastPathComponent)", category: category,
                      title: "Cypress \((path as NSString).lastPathComponent)", paths: [path], safety: .review, group: "Cypress",
                      note: String(localized: "Downloaded again by the next npm install of this Cypress version."),
                      badges: [path == newest ? String(localized: "Most recent") : String(localized: "Old version")], roots: [root])
        }
    }

    /// Spec repositories of CocoaPods. `master` is the old Git copy of every spec: CocoaPods uses the CDN (`trunk`)
    /// since 1.8.
    private func cocoaPodsRepos(_ context: ScanContext) -> [Candidate] {
        let root = context.path(".cocoapods/repos")
        return Measure.subdirectories(root).map { path in
            let name = (path as NSString).lastPathComponent
            return Candidate(id: "pkg.cocoapods.repo:\(name)", category: category,
                             title: String(localized: "CocoaPods repo \(name)"), paths: [path], safety: .review,
                             method: ToolLocator.has("pod") ? .commands([Command("pod", ["repo", "remove", name])]) : .remove,
                             group: "CocoaPods",
                             note: name == "master"
                                ? String(localized: "The old Git copy of every spec. CocoaPods uses the CDN since version 1.8.")
                                : String(localized: "Downloaded again by the next pod install that needs it."),
                             roots: [root])
        }
    }

    /// conda keeps every package it downloaded in `<install>/pkgs`; environments hard-link to them.
    private func conda(_ context: ScanContext) -> [Candidate] {
        let installs = ["miniconda3", "anaconda3", "miniforge3", "mambaforge", "opt/miniconda3", "opt/anaconda3",
                        "opt/miniforge3", ".conda"].map(context.path)
        return installs.filter { DiskUsage.isDirectory($0 + "/pkgs") }.map { base in
            let conda = base + "/bin/conda"
            let method: Candidate.Method = FileManager.default.isExecutableFile(atPath: conda)
                ? .commands([Command(conda, ["clean", "--all", "--yes"])]) : .none
            return Candidate(id: "pkg.conda:\(base)", category: category, title: String(localized: "conda packages"),
                             paths: [base + "/pkgs"], safety: .safe, method: method,
                             detail: DisplayPath.tilde(base + "/pkgs", home: context.home), group: "conda",
                             note: String(localized: "Packages kept after installing them. conda clean leaves the ones your environments use."),
                             roots: [base])
        }
    }

    /// The Dart analysis server's cache, used by Flutter and Dart editors.
    private func dartServer(_ context: ScanContext) -> [Candidate] {
        let root = context.path(".dartServer")
        return [Candidate(id: "pkg.dartServer", category: category, title: String(localized: "Dart analysis cache"),
                          paths: DiskUsage.entries(root).map { root + "/" + $0 }, safety: .safe, detail: "~/.dartServer",
                          note: String(localized: "Rebuilt by the Dart analysis server when an editor opens a project."),
                          roots: [root])]
    }

    private func homebrew(_ context: ScanContext) async -> [Item] {
        guard ToolLocator.has("brew") else { return [] }
        var items: [Item] = []
        let dryRun = await Shell.run("brew", ["cleanup", "-n", "--prune=all"], timeout: 180)
        let freed = Self.brewFreedBytes(dryRun.stdout)
        if let freed, freed > 0 {
            var item = Item(id: "pkg.brew", category: category, title: "Homebrew",
                            detail: String(localized: "Old versions, downloads and logs"), size: freed, safety: .safe,
                            action: .run([Command("brew", ["cleanup", "--prune=all"])]),
                            note: String(localized: "Installed formulae and casks stay. Measured with brew cleanup -n."))
            item.locations = [context.path("Library/Caches/Homebrew"), context.path("Library/Logs/Homebrew")]
                .filter(DiskUsage.exists)
            items.append(item)
        }
        let autoremove = await Shell.run("brew", ["autoremove", "-n"], timeout: 120)
        let formulae = Self.brewAutoremoveFormulae(autoremove.stdout)
        if !formulae.isEmpty {
            let cellar = FileManager.default.fileExists(atPath: "/opt/homebrew/Cellar") ? "/opt/homebrew/Cellar" : "/usr/local/Cellar"
            let size = await Parallel.map(formulae) { DiskUsage.measure(cellar + "/" + $0)?.allocated ?? 0 }.reduce(0, +)
            var item = Item(id: "pkg.brew.autoremove", category: category,
                            title: String(localized: "Unused Homebrew dependencies (\(formulae.count))"),
                            detail: formulae.joined(separator: ", "), size: size, safety: .review,
                            action: .run([Command("brew", ["autoremove"])]),
                            note: String(localized: "Installed only as dependencies of formulae that are gone."))
            item.locations = formulae.map { cellar + "/" + $0 }.filter(DiskUsage.exists)
            items.append(item)
        }
        return items
    }

    /// `==> This operation would free approximately 6.2GB of disk space.` (binary units)
    static func brewFreedBytes(_ output: String) -> Int64? {
        guard let range = output.range(of: "free approximately ") else { return nil }
        let rest = output[range.upperBound...].prefix { !$0.isWhitespace }
        return Bytes.parse(String(rest), base: 1024)
    }

    /// `==> Would autoremove 2 unneeded formulae:` followed by one name per line.
    static func brewAutoremoveFormulae(_ output: String) -> [String] {
        var names: [String] = []
        var listing = false
        for line in output.split(separator: "\n") {
            if line.hasPrefix("==>") { listing = line.contains("autoremove"); continue }
            if listing { names.append(line.trimmingCharacters(in: .whitespaces)) }
        }
        return names.filter { !$0.isEmpty }
    }
}
