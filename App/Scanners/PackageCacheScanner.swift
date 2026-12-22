import Foundation

nonisolated struct PackageCacheScanner: CategoryScanner {
    let category = CategoryID.packages

    /// A folder's default place, relative to the home folder, and the variables that move it: the first one the shell
    /// files set wins, with its suffix (`XDG_CACHE_HOME` + `/uv`).
    struct Place: Sendable, ExpressibleByStringLiteral {
        let relative: String
        var moved: [(name: String, suffix: String)] = []

        init(stringLiteral relative: String) { self.relative = relative }
        init(_ relative: String, _ moved: (name: String, suffix: String)...) {
            self.relative = relative
            self.moved = moved
        }

        func path(_ context: ScanContext) -> String {
            ShellProfile.folder(moved, home: context.home) ?? context.path(relative)
        }
    }

    /// A cache folder, cleaned with its tool when the tool is installed.
    struct Entry: Sendable {
        let id: String
        let title: String
        let paths: [Place]
        let safety: Safety
        var tool: String? = nil
        var command: [String] = []
        /// Deleting the folder directly is fine when the tool is missing.
        var removableWithoutTool = true
        var note: String
        var estimate = false
        /// The tool waits while one of these runs.
        var blockedBy: AppRef? = nil
        /// Programs run from the folder itself (`npx` MCP servers): the item waits while one runs.
        var usedInPlace = false
    }

    /// `~/Library/Caches` folders this category owns: `AppCacheScanner` skips them.
    static let libraryCaches: Set<String> = [
        "Homebrew", "pip", "pnpm", "Yarn", "node-gyp", "ms-playwright", "org.swift.swiftpm", "CocoaPods",
        "org.carthage.CarthageKit", "go-build", "typescript", "electron", "electron-builder", "deno", "bun",
        "pypoetry", "composer", "Coursier", "Cypress", "mise",
    ]

    static func entries() -> [Entry] {
        let rebuilt = String(localized: "Downloaded again when a project needs it.")
        return [
            Entry(id: "npm", title: "npm", paths: [Place(".npm/_cacache", ("npm_config_cache", "/_cacache"), ("NPM_CONFIG_CACHE", "/_cacache"))], safety: .safe, tool: "npm",
                  command: ["cache", "clean", "--force"], note: rebuilt),
            // MCP servers started with `npx -y …` run from this folder for as long as their client is open.
            Entry(id: "npx", title: String(localized: "npx packages"), paths: [Place(".npm/_npx", ("npm_config_cache", "/_npx"), ("NPM_CONFIG_CACHE", "/_npx"))], safety: .safe,
                  note: String(localized: "Downloaded again by the next npx command. Programs started with npx (MCP servers…) run from here: close them first."),
                  usedInPlace: true),
            Entry(id: "npm-logs", title: String(localized: "npm logs"), paths: [Place(".npm/_logs", ("npm_config_cache", "/_logs"), ("NPM_CONFIG_CACHE", "/_logs"))], safety: .safe,
                  note: String(localized: "Old npm debug logs.")),
            Entry(id: "pnpm", title: String(localized: "pnpm store"), paths: [Place("Library/pnpm/store", ("PNPM_HOME", "/store"), ("XDG_DATA_HOME", "/pnpm/store"))], safety: .safe,
                  tool: "pnpm", command: ["store", "prune"], removableWithoutTool: false,
                  note: String(localized: "Prune removes only packages no project uses. Packages linked from a project stay on disk.")),
            Entry(id: "pnpm-cache", title: String(localized: "pnpm metadata"), paths: [Place("Library/Caches/pnpm", ("XDG_CACHE_HOME", "/pnpm"))], safety: .safe,
                  note: rebuilt),
            Entry(id: "yarn", title: "Yarn", paths: [Place("Library/Caches/Yarn", ("YARN_CACHE_FOLDER", ""))], safety: .safe, tool: "yarn",
                  command: ["cache", "clean"], note: rebuilt),
            // Plug'n'Play projects read their packages straight from this cache (Yarn 4's global cache).
            Entry(id: "yarn-berry", title: "Yarn Berry", paths: [Place(".yarn/berry/cache", ("YARN_GLOBAL_FOLDER", "/cache"))], safety: .review,
                  note: String(localized: "Plug'n'Play projects load their packages from this cache: run yarn install in them again afterwards.")),
            Entry(id: "bun", title: "Bun", paths: [Place(".bun/install/cache", ("BUN_INSTALL_CACHE_DIR", ""), ("BUN_INSTALL", "/install/cache"))], safety: .safe, tool: "bun",
                  command: ["pm", "cache", "rm"], note: rebuilt),
            // `~/.node-gyp` is where node-gyp kept the headers before it moved them to the Caches folder.
            Entry(id: "node-gyp", title: String(localized: "node-gyp headers"), paths: ["Library/Caches/node-gyp", ".node-gyp"],
                  safety: .safe, note: rebuilt),
            Entry(id: "corepack", title: "Corepack", paths: [Place(".cache/node/corepack", ("COREPACK_HOME", ""), ("XDG_CACHE_HOME", "/node/corepack"))], safety: .safe, note: rebuilt),
            Entry(id: "pip", title: "pip", paths: [Place("Library/Caches/pip", ("PIP_CACHE_DIR", ""))], safety: .safe, tool: "pip3",
                  command: ["cache", "purge"], note: rebuilt),
            // uv cache clean waits, without a word, for every other uv process to let go of the cache: uvx servers
            // (MCP tools) and uv run can hold it for hours.
            Entry(id: "uv", title: "uv", paths: [Place(".cache/uv", ("UV_CACHE_DIR", ""), ("XDG_CACHE_HOME", "/uv"))], safety: .review, tool: "uv", command: ["cache", "clean"],
                  removableWithoutTool: false,
                  note: String(localized: "uv copies packages into each virtual environment: they keep working. uv waits until no other uv process runs (uvx tools such as MCP servers, uv run)."),
                  blockedBy: AppRef(name: "uv", processNames: ["uv"])),
            Entry(id: "cocoapods", title: "CocoaPods", paths: ["Library/Caches/CocoaPods"], safety: .safe, tool: "pod",
                  command: ["cache", "clean", "--all"], note: rebuilt),
            Entry(id: "swiftpm", title: "Swift Package Manager", paths: ["Library/Caches/org.swift.swiftpm"],
                  safety: .safe, note: rebuilt),
            Entry(id: "carthage", title: "Carthage", paths: ["Library/Caches/org.carthage.CarthageKit"], safety: .safe,
                  note: rebuilt),
            Entry(id: "go-build", title: String(localized: "Go build cache"), paths: [Place("Library/Caches/go-build", ("GOCACHE", ""))],
                  safety: .safe, tool: "go", command: ["clean", "-cache"],
                  note: String(localized: "Rebuilt by the next go build.")),
            Entry(id: "go-mod", title: String(localized: "Go modules"), paths: [Place("go/pkg/mod", ("GOMODCACHE", ""), ("GOPATH", "/pkg/mod"))], safety: .review,
                  tool: "go", command: ["clean", "-modcache"], removableWithoutTool: false, note: rebuilt),
            Entry(id: "cargo-registry", title: String(localized: "Cargo registry"),
                  paths: [Place(".cargo/registry/cache", ("CARGO_HOME", "/registry/cache")),
                          Place(".cargo/registry/src", ("CARGO_HOME", "/registry/src")),
                          Place(".cargo/git/checkouts", ("CARGO_HOME", "/git/checkouts"))], safety: .safe,
                  note: rebuilt),
            // `mvn install` puts the user's own builds here too: they come back only from their sources.
            Entry(id: "maven", title: "Maven", paths: [".m2/repository"], safety: .caution,
                  note: String(localized: "Downloaded again by the next build. Artifacts you installed yourself with mvn install come back only from their sources: goes to the Trash.")),
            // Never all of `.pub-cache`: `bin` and `global_packages` are tools installed with `dart pub global activate`,
            // and older Dart kept the pub.dev login (`credentials.json`) there.
            Entry(id: "pub", title: String(localized: "Dart / Flutter pub"),
                  paths: ["hosted", "git", "_temp"].map { Place(".pub-cache/" + $0, ("PUB_CACHE", "/" + $0)) }, safety: .review,
                  note: String(localized: "Packages downloaded again by the next pub get. Tools installed with pub global activate stay.")),
            Entry(id: "puppeteer", title: String(localized: "Puppeteer browsers"), paths: [Place(".cache/puppeteer", ("PUPPETEER_CACHE_DIR", ""))],
                  safety: .review, note: String(localized: "Downloaded again by the next npm install of Puppeteer.")),
            Entry(id: "prisma", title: String(localized: "Prisma engines"), paths: [".cache/prisma"], safety: .safe,
                  note: rebuilt),
            Entry(id: "typescript", title: String(localized: "TypeScript cache"), paths: ["Library/Caches/typescript"],
                  safety: .safe, note: rebuilt),
            Entry(id: "electron", title: String(localized: "Electron downloads"),
                  paths: [Place("Library/Caches/electron", ("ELECTRON_CACHE", "")),
                         Place("Library/Caches/electron-builder", ("ELECTRON_BUILDER_CACHE", ""))], safety: .safe, note: rebuilt),
            Entry(id: "vercel-pkg", title: "pkg", paths: [Place(".cache/pkg", ("PKG_CACHE_PATH", ""))], safety: .safe, note: rebuilt),
            Entry(id: "poetry", title: "Poetry", paths: [Place("Library/Caches/pypoetry/cache", ("POETRY_CACHE_DIR", "/cache")),
                                         Place("Library/Caches/pypoetry/artifacts", ("POETRY_CACHE_DIR", "/artifacts"))],
                  safety: .safe, note: rebuilt),
            Entry(id: "poetry-venvs", title: String(localized: "Poetry environments"),
                  paths: [Place("Library/Caches/pypoetry/virtualenvs", ("POETRY_VIRTUALENVS_PATH", ""), ("POETRY_CACHE_DIR", "/virtualenvs"))], safety: .review,
                  note: String(localized: "Virtual environments of your Poetry projects, recreated by poetry install.")),
            Entry(id: "pipenv", title: String(localized: "Pipenv environments"), paths: [Place(".local/share/virtualenvs", ("WORKON_HOME", ""), ("XDG_DATA_HOME", "/virtualenvs"))],
                  safety: .review, note: String(localized: "Virtual environments of your Pipenv projects, recreated by pipenv install.")),
            Entry(id: "pre-commit", title: "pre-commit", paths: [Place(".cache/pre-commit", ("PRE_COMMIT_HOME", ""), ("XDG_CACHE_HOME", "/pre-commit"))], safety: .safe,
                  note: String(localized: "Hook environments, recreated at the next commit.")),
            Entry(id: "bundler", title: "Bundler", paths: [Place(".bundle/cache", ("BUNDLE_USER_CACHE", ""), ("BUNDLE_USER_HOME", "/cache"))], safety: .safe, note: rebuilt),
            Entry(id: "nuget", title: "NuGet", paths: [Place(".nuget/packages", ("NUGET_PACKAGES", ""))], safety: .review, tool: "dotnet",
                  command: ["nuget", "locals", "global-packages", "--clear"], note: rebuilt),
            Entry(id: "composer", title: "Composer", paths: [Place("Library/Caches/composer", ("COMPOSER_CACHE_DIR", ""), ("COMPOSER_HOME", "/cache")),
                         Place(".composer/cache", ("COMPOSER_CACHE_DIR", ""), ("COMPOSER_HOME", "/cache"))], safety: .safe,
                  note: rebuilt),
            Entry(id: "coursier", title: "Coursier", paths: [Place("Library/Caches/Coursier", ("COURSIER_CACHE", ""))], safety: .review, note: rebuilt),
            Entry(id: "sbt", title: "sbt / Ivy", paths: [".ivy2/cache", ".sbt/boot"], safety: .review, note: rebuilt),
            Entry(id: "stack", title: "Haskell Stack", paths: [Place(".stack/programs", ("STACK_ROOT", "/programs")), Place(".stack/snapshots", ("STACK_ROOT", "/snapshots")),
                         Place(".stack/pantry", ("STACK_ROOT", "/pantry"))],
                  safety: .review, note: rebuilt),
            Entry(id: "cabal", title: "Cabal", paths: [Place(".cabal/packages", ("CABAL_DIR", "/packages"))], safety: .safe, note: rebuilt),
            Entry(id: "ghcup", title: "GHCup", paths: [Place(".ghcup/cache", ("GHCUP_INSTALL_BASE_PREFIX", "/.ghcup/cache"))], safety: .safe, note: rebuilt),
            Entry(id: "terraform", title: String(localized: "Terraform plugins"), paths: [Place(".terraform.d/plugin-cache", ("TF_PLUGIN_CACHE_DIR", ""))],
                  safety: .review, note: String(localized: "Projects link to the providers in this folder: run terraform init in them again afterwards.")),
            // Expo's global caches: Expo Go builds, APKs, simulator apps, templates. `state.json` (the session) stays.
            Entry(id: "expo", title: String(localized: "Expo caches"),
                  paths: ["expo-go", "android-apk-cache", "ios-simulator-app-cache", "native-modules-cache", "schema-cache",
                          "template-cache", "versions-cache"].map { Place(stringLiteral: ".expo/" + $0) },
                  safety: .safe, note: String(localized: "Expo Go builds, apps and templates, downloaded again by Expo when it needs them.")),
            Entry(id: "mise", title: String(localized: "mise downloads"), paths: [Place("Library/Caches/mise", ("MISE_CACHE_DIR", ""))],
                  safety: .safe, tool: "mise", command: ["cache", "clear"], note: rebuilt),
            Entry(id: "pyenv-cache", title: String(localized: "pyenv downloads"), paths: [Place(".pyenv/cache", ("PYENV_ROOT", "/cache"))],
                  safety: .safe, note: String(localized: "Python source archives kept after building a version. Installed versions stay.")),
            Entry(id: "rbenv-cache", title: String(localized: "rbenv downloads"), paths: [Place(".rbenv/cache", ("RBENV_ROOT", "/cache"))],
                  safety: .safe, note: String(localized: "Ruby source archives kept after building a version. Installed versions stay.")),
            Entry(id: "opam", title: String(localized: "opam downloads"), paths: [Place(".opam/download-cache", ("OPAMROOT", "/download-cache"))],
                  safety: .safe, note: rebuilt),
            Entry(id: "gem-specs", title: String(localized: "RubyGems index"), paths: [Place(".gem/specs", ("GEM_SPEC_CACHE", ""))],
                  safety: .safe, note: rebuilt),
            Entry(id: "cpan", title: String(localized: "CPAN build folders"), paths: [".cpan/build"], safety: .safe,
                  note: String(localized: "Perl modules unpacked to build them. Installed modules and downloaded sources stay.")),
            Entry(id: "hex", title: String(localized: "Hex cache"), paths: [Place(".hex/cache", ("HEX_HOME", "/cache"))], safety: .safe,
                  note: rebuilt),
            Entry(id: "kube", title: String(localized: "kubectl cache"), paths: [".kube/cache/discovery", ".kube/cache/http"],
                  safety: .safe, note: String(localized: "API descriptions cached by kubectl, fetched again at the next command.")),
            Entry(id: "sonar", title: String(localized: "SonarQube scanner cache"), paths: [".sonar/cache"], safety: .safe,
                  note: String(localized: "Analyzers downloaded again by the next scan. Certificates in .sonar/ssl stay.")),
            Entry(id: "cloud-logs", title: String(localized: "Cloud CLI logs"),
                  paths: [Place(".config/gcloud/logs", ("CLOUDSDK_CONFIG", "/logs")), Place(".azure/logs", ("AZURE_CONFIG_DIR", "/logs"))],
                  safety: .safe, note: String(localized: "Command logs of gcloud and az.")),
        ]
    }

    func scan(_ context: ScanContext) async -> ScanReport {
        var candidates: [Candidate] = []
        for entry in Self.entries() {
            var paths = entry.paths.map { $0.path(context) }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            var roots: [String]? = nil
            let toolPresent = entry.tool.map(ToolLocator.has) ?? false
            var method: Candidate.Method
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
            // A variable in the shell files may point a cache at a folder that holds other things: tools such as
            // uv, yarn or go empty their whole cache folder.
            if let unsafe = paths.first(where: { Self.isUnsafeCacheFolder($0, home: context.home) }) {
                method = .none
                note = String(localized: "Its folder, \(DisplayPath.tilde(unsafe, home: context.home)), is not only a cache: MacDust leaves it alone.")
            }
            let blockedBy = entry.usedInPlace ? AppRef(name: entry.title, folders: paths) : entry.blockedBy
            if case .remove = method { (paths, roots) = Self.deletable(paths, home: context.home) }
            candidates.append(Candidate(id: "pkg.\(entry.id)", category: category, title: entry.title, paths: paths,
                                        safety: entry.safety, method: method, note: note,
                                        blockedBy: blockedBy, roots: roots, sizeIsEstimate: entry.estimate))
        }
        candidates += playwright(context)
        candidates += cypress(context)
        candidates += cocoaPodsRepos(context)
        candidates += conda(context)
        candidates += dartServer(context)
        candidates += deno(context)
        var items = await Measure.items(candidates)
        items += await homebrew(context)
        items += await nix()
        return ScanReport(items: items)
    }

    /// Store paths that no profile, generation or GC root uses. `nix-store --gc` deletes only those: rollback
    /// generations stay (never `nix-collect-garbage -d`). The store is outside home: the command does the work.
    private func nix() async -> [Item] {
        guard ToolLocator.has("nix-store") else { return [] }
        let dead = await Shell.run("nix-store", ["--gc", "--print-dead"], timeout: 300)
        guard dead.ok else { return [] }
        let paths = Self.nixDeadPaths(dead.stdout)
        guard !paths.isEmpty else { return [] }
        // Files deduplicated by `nix-store --optimise` are hard links into /nix/store/.links: an upper bound.
        let size = await Parallel.map(paths) { DiskUsage.measure($0)?.allocated ?? 0 }.reduce(0, +)
        guard size >= 1_000_000 else { return [] }
        var item = Item(id: "pkg.nix", category: category, title: String(localized: "Unused Nix store paths"),
                        detail: String(localized: "\(paths.count) store path(s) nothing refers to"), size: size, safety: .review,
                        action: .run([Command("nix-store", ["--gc"], timeout: 1800)]),
                        note: String(localized: "Deleted by nix-store --gc. Your profiles and their rollback generations stay."))
        item.sizeIsEstimate = true
        return [item]
    }

    /// `nix-store --gc --print-dead`: one `/nix/store/<hash>-<name>` per line, after a header on stderr.
    static func nixDeadPaths(_ output: String) -> [String] {
        output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("/nix/store/") && $0.count > 11 && !$0.dropFirst(11).contains("/") }
    }

    /// A cache folder MacDust must not empty: a protected one (Documents, Developer…, or inside them), a visible folder
    /// right in home (`~/Projects`), or one holding a Git repository.
    static func isUnsafeCacheFolder(_ path: String, home: String) -> Bool {
        let parent = (path as NSString).deletingLastPathComponent
        if PathGuard.isProtected(path, home: home) || path == home || !path.hasPrefix(home + "/") { return true }
        if parent == home, !(path as NSString).lastPathComponent.hasPrefix(".") { return true }
        return DiskUsage.exists(path + "/.git")
    }

    /// A folder right in the home folder (`~/.pub-cache`, or where a variable moved a cache) cannot have the home
    /// folder as its root: its contents go instead, and it stays.
    static func deletable(_ paths: [String], home: String) -> (paths: [String], roots: [String]) {
        var deleted: [String] = []
        var roots: [String] = []
        for path in paths {
            let parent = (path as NSString).deletingLastPathComponent
            if parent == home {
                deleted += DiskUsage.entries(path).map { path + "/" + $0 }
                roots.append(path)
            } else {
                deleted.append(path)
                roots.append(parent)
            }
        }
        return (deleted, roots)
    }

    /// Browser builds by revision (`chromium-1234`): the older revisions of each browser are flagged.
    private func playwright(_ context: ScanContext) -> [Candidate] {
        let root = Place("Library/Caches/ms-playwright", ("PLAYWRIGHT_BROWSERS_PATH", "")).path(context)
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
        let root = Place("Library/Caches/Cypress", ("CYPRESS_CACHE_FOLDER", "")).path(context)
        let versions = Measure.subdirectories(root)
        let newest = versions.max { ToolLocator.compareVersions(($0 as NSString).lastPathComponent, ($1 as NSString).lastPathComponent) }
        return versions.map { path in
            Candidate(id: "pkg.cypress:\((path as NSString).lastPathComponent)", category: category,
                      title: "Cypress \((path as NSString).lastPathComponent)", paths: [path], safety: .review, group: "Cypress",
                      note: String(localized: "Downloaded again by the next npm install of this Cypress version."),
                      badges: [path == newest ? String(localized: "Most recent") : String(localized: "Old version")], roots: [root])
        }
    }

    /// Spec repositories of CocoaPods. The Git copy of every spec (`master`, or any name cloned from
    /// github.com/CocoaPods/Specs) is the old way: CocoaPods uses the CDN (`trunk`) since 1.8.
    private func cocoaPodsRepos(_ context: ScanContext) -> [Candidate] {
        let root = Place(".cocoapods/repos", ("CP_HOME_DIR", "/repos")).path(context)
        return Measure.subdirectories(root).map { path in
            let name = (path as NSString).lastPathComponent
            return Candidate(id: "pkg.cocoapods.repo:\(name)", category: category,
                             title: String(localized: "CocoaPods repo \(name)"), paths: [path], safety: .review,
                             method: ToolLocator.has("pod") ? .commands([Command("pod", ["repo", "remove", name])]) : .remove,
                             group: "CocoaPods",
                             note: Self.isSpecsClone(path)
                                ? String(localized: "The old Git copy of every spec. CocoaPods uses the CDN since version 1.8.")
                                : String(localized: "Downloaded again by the next pod install that needs it."),
                             roots: [root])
        }
    }

    /// The Git copy of CocoaPods' every spec, whatever the repo was named when it was added.
    static func isSpecsClone(_ repo: String) -> Bool {
        if (repo as NSString).lastPathComponent == "master" { return true }
        let config = (try? String(contentsOfFile: repo + "/.git/config", encoding: .utf8)) ?? ""
        return config.lowercased().contains("github.com/cocoapods/specs")
    }

    /// conda keeps every package it downloaded in `<install>/pkgs`; environments hard-link to them.
    /// Installs are wherever the user put them: conda lists each one it created in `~/.conda/environments.txt`.
    private func conda(_ context: ScanContext) -> [Candidate] {
        let installs = (["miniconda3", "anaconda3", "miniforge3", "mambaforge", "opt/miniconda3", "opt/anaconda3",
                         "opt/miniforge3", ".conda"].map(context.path) + Self.condaInstalls(context))
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return installs.filter { DiskUsage.isDirectory($0 + "/pkgs") }.map { base in
            let conda = base + "/bin/conda"
            let method: Candidate.Method = FileManager.default.isExecutableFile(atPath: conda)
                ? .commands([Command(conda, ["clean", "--all", "--yes"])]) : .none
            return Candidate(id: "pkg.conda:\(base)", category: category, title: String(localized: "conda packages"),
                             paths: [base + "/pkgs"], safety: .review, method: method,
                             detail: DisplayPath.tilde(base + "/pkgs", home: context.home), group: "conda",
                             note: String(localized: "Packages kept after installing them. conda clean leaves the ones your environments use."),
                             roots: [base])
        }
    }

    /// Base installs from conda's list of environments (`<install>/envs/<name>` lines are environments of one).
    static func condaInstalls(_ context: ScanContext) -> [String] {
        let list = (try? String(contentsOfFile: context.path(".conda/environments.txt"), encoding: .utf8)) ?? ""
        return list.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .map { line in line.range(of: "/envs/").map { String(line[..<$0.lowerBound]) } ?? line }
            .filter { $0.hasPrefix(context.home + "/") && PathGuard.isStandard($0) }
    }

    /// The Dart analysis server's cache, used by Flutter and Dart editors.
    private func dartServer(_ context: ScanContext) -> [Candidate] {
        let root = context.path(".dartServer")
        return [Candidate(id: "pkg.dartServer", category: category, title: String(localized: "Dart analysis cache"),
                          paths: DiskUsage.entries(root).map { root + "/" + $0 }, safety: .safe, detail: "~/.dartServer",
                          note: String(localized: "Rebuilt by the Dart analysis server when an editor opens a project."),
                          roots: [root])]
    }

    /// What Deno downloads and compiles, by name: `DENO_DIR` also holds `location_data` (the `localStorage` and
    /// `Deno.openKv()` databases of the user's scripts) and the REPL's history, which stay. So does any other name.
    static let denoCaches: Set<String> = ["deps", "remote", "npm", "gen", "registries"]

    static func isDenoCache(_ name: String) -> Bool {
        denoCaches.contains(name) || name.range(of: #"^[a-z_]+_cache_v\d+(-shm|-wal)?$"#, options: .regularExpression) != nil
    }

    private func deno(_ context: ScanContext) -> [Candidate] {
        let root = Place("Library/Caches/deno", ("DENO_DIR", "")).path(context)
        guard !Self.isUnsafeCacheFolder(root, home: context.home) else { return [] }
        return [Candidate(id: "pkg.deno", category: category, title: "Deno",
                          paths: DiskUsage.entries(root).filter(Self.isDenoCache).sorted().map { root + "/" + $0 }, safety: .safe,
                          method: .remove, detail: DisplayPath.tilde(root, home: context.home),
                          note: String(localized: "Modules downloaded again when a script needs them. The databases of your scripts (localStorage, Deno KV) stay."),
                          blockedBy: AppRef(name: "Deno", processNames: ["deno"], folders: [root]), roots: [root])]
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
            item.locations = [Place("Library/Caches/Homebrew", ("HOMEBREW_CACHE", "")).path(context),
                              context.path("Library/Logs/Homebrew")]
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
