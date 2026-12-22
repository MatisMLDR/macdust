import Foundation

/// Language versions installed side by side (Node, Python, Ruby, Rust, Java, Flutter, Swift, Go). The global or
/// default version of each manager is never offered. Folders given by `NVM_DIR`, `PYENV_ROOT`, `RUSTUP_HOME`… in the
/// shell files are followed.
nonisolated struct ToolchainScanner: CategoryScanner {
    let category = CategoryID.toolchains

    func scan(_ context: ScanContext) async -> ScanReport {
        var candidates = node(context)
        candidates += python(context)
        candidates += ruby(context)
        candidates += rust(context)
        candidates += versionManagers(context)
        // The JDK `java` runs by default (the newest one, unless JAVA_HOME says otherwise) is kept.
        let defaultJava = await Shell.run("/usr/libexec/java_home", [], timeout: 10)
        candidates += java(context, defaultHome: defaultJava.ok ? defaultJava.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : nil)
        candidates += flutter(context)
        candidates += swiftAndGo(context)
        return ScanReport(items: await Measure.items(candidates))
    }

    /// The folder an environment variable names in the shell files, else the default.
    static func folder(_ variable: String, default relative: String, context: ScanContext) -> String {
        ShellProfile.paths(of: variable, home: context.home).first ?? context.path(relative)
    }

    /// One candidate per version folder in `root`, except those in `keep`. The newest of all is marked
    /// "Most recent", the others "Old version". `key` turns a folder name into a comparable version.
    func versions(in root: String, keep: Set<String>, group: String, idPrefix: String, title: (String) -> String,
                  safety: Safety = .review, note: String, key: (String) -> String = { $0 },
                  command: ((String) -> Command)? = nil, badges: Bool = true) -> [Candidate] {
        let names = Measure.subdirectories(root).map { ($0 as NSString).lastPathComponent }
        let newest = names.max { ToolLocator.compareVersions(key($0), key($1)) }
        return names.filter { !keep.contains($0) }.map { name in
            let method: Candidate.Method = command.map { .commands([$0(name)]) } ?? .remove
            return Candidate(id: "\(idPrefix):\(root)/\(name)", category: category, title: title(name),
                             paths: [root + "/" + name], safety: safety, method: method, group: group, note: note,
                             badges: badges ? [name == newest ? String(localized: "Most recent") : String(localized: "Old version")] : [],
                             roots: [root])
        }
    }

    static func read(_ path: String) -> String {
        (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    }

    /// The folder a link resolves to, by name (`~/fvm/default` → `3.24.0`).
    static func linkTargetName(_ path: String) -> String? {
        guard DiskUsage.info(path)?.isSymlink == true,
              let target = try? FileManager.default.destinationOfSymbolicLink(atPath: path) else { return nil }
        return (DisplayPath.resolve(target, from: (path as NSString).deletingLastPathComponent) as NSString).lastPathComponent
    }

    // MARK: Node

    /// nvm's default version: `alias/default` holds `24`, `v24.1.0` or `lts/*`; the newest matching folder.
    static func nvmDefault(versions: [String], alias: String) -> String? {
        guard !versions.isEmpty else { return nil }
        let wanted = alias.hasPrefix("v") ? alias : "v" + alias
        let matching = versions.filter { $0 == wanted || $0.hasPrefix(wanted + ".") }
        return (matching.isEmpty ? versions : matching).max { ToolLocator.compareVersions($0, $1) }
    }

    private func node(_ context: ScanContext) -> [Candidate] {
        let nvm = Self.folder("NVM_DIR", default: ".nvm", context: context)
        let nvmVersions = nvm + "/versions/node"
        let installed = DiskUsage.entries(nvmVersions).filter { $0.hasPrefix("v") }
        let alias = Self.read(nvm + "/alias/default").trimmingCharacters(in: .whitespacesAndNewlines)
        let keep = Set([Self.nvmDefault(versions: installed, alias: alias)].compactMap { $0 })
        var candidates = versions(in: nvmVersions, keep: keep, group: "nvm", idPrefix: "tool.nvm", title: { "Node \($0)" },
                                  note: String(localized: "Not nvm's default version. Its global packages go with it."))
        candidates.append(Candidate(id: "tool.nvm.cache", category: category, title: String(localized: "nvm downloads"),
                                    paths: [nvm + "/.cache"], safety: .safe, group: "nvm",
                                    note: String(localized: "Archives kept after installing Node versions."), roots: [nvm]))

        let volta = Self.folder("VOLTA_HOME", default: ".volta", context: context)
        let platform = (try? JSONSerialization.jsonObject(with: Data(Self.read(volta + "/tools/user/platform.json").utf8))) as? [String: Any]
        let voltaDefault = ((platform?["node"] as? [String: Any])?["runtime"] as? String).map { [$0] } ?? []
        candidates += versions(in: volta + "/tools/image/node", keep: Set(voltaDefault), group: "Volta", idPrefix: "tool.volta",
                               title: { "Node \($0)" }, note: String(localized: "Not Volta's default Node. A project pinned to it downloads it again."))
        // Only the archives: `node/node-v<version>-npm` beside them names the npm of an installed Node, and Volta fails
        // without it.
        let inventory = volta + "/tools/inventory"
        let archives = Measure.subdirectories(inventory).flatMap { folder in
            DiskUsage.entries(folder).filter { $0.hasSuffix(".tar.gz") || $0.hasSuffix(".tgz") || $0.hasSuffix(".zip") }.map { folder + "/" + $0 }
        }
        candidates.append(Candidate(id: "tool.volta.inventory", category: category, title: String(localized: "Volta downloads"),
                                    paths: archives, safety: .safe, group: "Volta",
                                    note: String(localized: "Archives kept after installing tools."), roots: [volta + "/tools"]))

        for fnm in Set([Self.folder("FNM_DIR", default: "Library/Application Support/fnm", context: context),
                        context.path(".local/share/fnm")]).sorted() {
            let defaultLink = (try? FileManager.default.destinationOfSymbolicLink(atPath: fnm + "/aliases/default")) ?? ""
            let keep = defaultLink.split(separator: "/").map(String.init).drop { $0 != "node-versions" }.dropFirst().first
            candidates += versions(in: fnm + "/node-versions", keep: Set([keep].compactMap { $0 }), group: "fnm",
                                   idPrefix: "tool.fnm", title: { "Node \($0)" },
                                   note: String(localized: "Not fnm's default version. Its global packages go with it."))
        }
        return candidates
    }

    // MARK: Python

    /// `cpython-3.12.4-macos-aarch64-none` → `3.12.4`.
    static func uvPythonVersion(_ name: String) -> String {
        name.split(separator: "-").dropFirst().first.map(String.init) ?? name
    }

    private func python(_ context: ScanContext) -> [Candidate] {
        let pyenv = Self.folder("PYENV_ROOT", default: ".pyenv", context: context)
        let pyenvKeep = Set(Self.read(pyenv + "/version").split(whereSeparator: \.isWhitespace).map(String.init))
        var candidates = versions(in: pyenv + "/versions", keep: pyenvKeep, group: "pyenv", idPrefix: "tool.pyenv",
                                  title: { "Python \($0)" },
                                  note: String(localized: "Not pyenv's global version. Virtual environments made with it stop working."))

        // uv: one folder per patch version. Within a minor version, older patches are marked.
        let uv = Self.folder("UV_PYTHON_INSTALL_DIR", default: ".local/share/uv/python", context: context)
        let names = Measure.subdirectories(uv).map { ($0 as NSString).lastPathComponent }.filter { $0.contains("-") }
        let minor = { (name: String) in Self.uvPythonVersion(name).split(separator: ".").prefix(2).joined(separator: ".")
            + (name.split(separator: "-").first.map { "-" + $0 } ?? "") }
        let newestByMinor = Dictionary(grouping: names, by: minor).mapValues { group in
            group.max { ToolLocator.compareVersions(Self.uvPythonVersion($0), Self.uvPythonVersion($1)) }
        }
        candidates += names.map { name in
            Candidate(id: "tool.uv:\(name)", category: category, title: "Python \(Self.uvPythonVersion(name))",
                      paths: [uv + "/" + name], safety: .review, detail: name, group: "uv",
                      note: String(localized: "Installed by uv. Virtual environments made with it stop working until uv sync."),
                      badges: [newestByMinor[minor(name)] == name ? String(localized: "Most recent") : String(localized: "Old version")],
                      roots: [uv])
        }
        return candidates
    }

    // MARK: Ruby

    private func ruby(_ context: ScanContext) -> [Candidate] {
        let rbenv = Self.folder("RBENV_ROOT", default: ".rbenv", context: context)
        let rbenvKeep = Set(Self.read(rbenv + "/version").split(whereSeparator: \.isWhitespace).map(String.init))
        var candidates = versions(in: rbenv + "/versions", keep: rbenvKeep, group: "rbenv", idPrefix: "tool.rbenv",
                                  title: { "Ruby \($0)" },
                                  note: String(localized: "Not rbenv's global version. Its gems go with it."))
        candidates += versions(in: context.path(".rubies"), keep: [], group: "chruby", idPrefix: "tool.chruby",
                               title: { $0 }, note: String(localized: "A Ruby installed by ruby-install. Its gems go with it."))
        // rvm: `config/alias` holds `default=ruby-3.3.0`.
        let rvm = Self.folder("rvm_path", default: ".rvm", context: context)
        let rvmDefault = Self.read(rvm + "/config/alias").split(separator: "\n")
            .first { $0.hasPrefix("default=") }.map { String($0.dropFirst("default=".count)) }
        candidates += versions(in: rvm + "/rubies", keep: Set([rvmDefault].compactMap { $0 }), group: "rvm",
                               idPrefix: "tool.rvm", title: { $0 },
                               note: String(localized: "Not rvm's default Ruby. Its gems go with it."))
        return candidates
    }

    // MARK: Rust

    /// `default_toolchain = "stable-aarch64-apple-darwin"` and the toolchains under `[overrides]` in rustup's settings.
    static func rustupKept(settings: String) -> Set<String> {
        var kept: Set<String> = []
        var section = ""
        for raw in settings.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { section = line; continue }
            guard let equals = line.firstIndex(of: "=") else { continue }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            if (section.isEmpty && key == "default_toolchain") || section == "[overrides]" { kept.insert(value) }
        }
        return kept
    }

    private func rust(_ context: ScanContext) -> [Candidate] {
        let rustup = Self.folder("RUSTUP_HOME", default: ".rustup", context: context)
        let kept = Self.rustupKept(settings: Self.read(rustup + "/settings.toml"))
        let toolchains = rustup + "/toolchains"
        let names = Measure.subdirectories(toolchains).map { ($0 as NSString).lastPathComponent }
        // `stable` in the settings names the folder `stable-aarch64-apple-darwin`.
        let keep = Set(names.filter { name in kept.contains { name == $0 || name.hasPrefix($0 + "-") } })
        let hasRustup = ToolLocator.has("rustup") && rustup == context.path(".rustup")
        var candidates = versions(in: toolchains, keep: keep, group: "rustup", idPrefix: "tool.rustup", title: { $0 },
                                  note: String(localized: "Not rustup's default toolchain or a folder override. Installed again with rustup toolchain install."),
                                  command: hasRustup ? { Command("rustup", ["toolchain", "uninstall", $0]) } : nil, badges: false)
        candidates.append(Candidate(id: "tool.rustup.downloads", category: category, title: String(localized: "rustup downloads"),
                                    paths: [rustup + "/downloads", rustup + "/tmp"], safety: .safe, group: "rustup",
                                    note: String(localized: "Archives left after installing toolchains."), roots: [rustup]))
        return candidates
    }

    // MARK: asdf and mise

    /// Versions named in a `.tool-versions` file (`nodejs 20.11.0 18.19.0`) or in mise's `[tools]` table
    /// (`node = "20"`, `python = ["3.12", "3.11"]`), by tool.
    static func pinnedVersions(toolVersions: String, miseConfig: String) -> [String: Set<String>] {
        var pinned: [String: Set<String>] = [:]
        for line in toolVersions.split(separator: "\n") where !line.hasPrefix("#") {
            let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
            if parts.count >= 2 { pinned[parts[0], default: []].formUnion(parts.dropFirst()) }
        }
        var inTools = false
        for raw in miseConfig.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { inTools = line == "[tools]"; continue }
            guard inTools, let equals = line.firstIndex(of: "=") else { continue }
            let tool = line[..<equals].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            let values = line[line.index(after: equals)...].split { "[],\" ".contains($0) }.map(String.init)
            pinned[tool, default: []].formUnion(values)
        }
        return pinned
    }

    private func versionManagers(_ context: ScanContext) -> [Candidate] {
        let pinned = Self.pinnedVersions(toolVersions: Self.read(context.path(".tool-versions")),
                                         miseConfig: Self.read(context.path(".config/mise/config.toml")))
        var candidates: [Candidate] = []
        let managers = [("asdf", Self.folder("ASDF_DATA_DIR", default: ".asdf", context: context) + "/installs"),
                        ("mise", Self.folder("MISE_DATA_DIR", default: ".local/share/mise", context: context) + "/installs")]
        for (manager, installs) in managers {
            for toolPath in Measure.subdirectories(installs) {
                let tool = (toolPath as NSString).lastPathComponent
                let wanted = pinned[tool, default: []].union(tool == "nodejs" ? pinned["node", default: []] : [])
                let names = Measure.subdirectories(toolPath).map { ($0 as NSString).lastPathComponent }
                // `20` pins the newest 20.x installed.
                let keep = Set(wanted.compactMap { version in
                    names.filter { $0 == version || $0.hasPrefix(version + ".") }.max { ToolLocator.compareVersions($0, $1) }
                })
                candidates += versions(in: toolPath, keep: keep, group: manager, idPrefix: "tool.\(manager)",
                                       title: { "\(tool) \($0)" },
                                       note: String(localized: "Not a global version of \(manager). A project that pins it installs it again."))
            }
        }
        return candidates
    }

    // MARK: Java

    /// `JAVA_VERSION="21.0.1"` in a JDK's `release` file.
    static func javaVersion(release: String) -> String? {
        guard let range = release.range(of: "JAVA_VERSION=\"") else { return nil }
        return String(release[range.upperBound...].prefix { $0 != "\"" })
    }

    private func java(_ context: ScanContext, defaultHome: String?) -> [Candidate] {
        let javaHome = ShellProfile.paths(of: "JAVA_HOME", home: context.home) + [defaultHome].compactMap { $0 }
        let gradle = ShellProfile.paths(of: "GRADLE_USER_HOME", home: context.home).first ?? context.path(".gradle")
        let roots = [context.path("Library/Java/JavaVirtualMachines"), context.path(".jdks"), gradle + "/jdks"]
        let note = String(localized: "A project or an IDE set to this JDK has to pick another one, or download it again.")
        var candidates: [Candidate] = []
        for root in roots {
            for path in Measure.subdirectories(root) where !javaHome.contains(where: { $0 == path || $0.hasPrefix(path + "/") }) {
                let home = DiskUsage.isDirectory(path + "/Contents/Home") ? path + "/Contents/Home" : path
                let version = Self.javaVersion(release: Self.read(home + "/release"))
                let name = (path as NSString).lastPathComponent
                candidates.append(Candidate(id: "tool.jdk:\(path)", category: category,
                                            title: version.map { "JDK \($0)" } ?? name, paths: [path], safety: .review,
                                            detail: DisplayPath.tilde(path, home: context.home), group: "JDK", note: note,
                                            roots: [root]))
            }
        }
        // SDKMAN: one folder per tool (java, gradle, kotlin…), `current` links to the version in use.
        let sdkman = Self.folder("SDKMAN_DIR", default: ".sdkman", context: context)
        for toolPath in Measure.subdirectories(sdkman + "/candidates") {
            let tool = (toolPath as NSString).lastPathComponent
            let current = Self.linkTargetName(toolPath + "/current")
            candidates += versions(in: toolPath, keep: Set([current].compactMap { $0 }), group: "SDKMAN", idPrefix: "tool.sdkman",
                                   title: { "\(tool) \($0)" },
                                   note: String(localized: "Not SDKMAN's current version. Installed again with sdk install."))
        }
        candidates.append(Candidate(id: "tool.sdkman.archives", category: category, title: String(localized: "SDKMAN downloads"),
                                    paths: [sdkman + "/archives", sdkman + "/tmp"], safety: .safe, group: "SDKMAN",
                                    note: String(localized: "Archives left after installing tools."), roots: [sdkman]))
        return candidates
    }

    // MARK: Flutter

    private func flutter(_ context: ScanContext) -> [Candidate] {
        let fvm = Self.folder("FVM_CACHE_PATH", default: "fvm", context: context)
        let current = Self.linkTargetName(fvm + "/default")
        var candidates = versions(in: fvm + "/versions", keep: Set([current].compactMap { $0 }), group: "FVM", idPrefix: "tool.fvm",
                                  title: { "Flutter \($0)" },
                                  note: String(localized: "Not FVM's global version. A project pinned to it installs it again with fvm install."))
        // A Flutter SDK cloned in the home folder: `bin/cache` holds the Dart SDK and the engine.
        var sdks = ["flutter", "development/flutter", "Developer/flutter", "dev/flutter", "src/flutter"].map(context.path)
        if let tool = ToolLocator.path(of: "flutter"), let real = realpath(tool, nil) {
            sdks.append(((String(cString: real) as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent)
            free(real)
        }
        var seen: Set<String> = []
        for sdk in sdks where sdk.hasPrefix(context.home + "/") && !sdk.hasPrefix(fvm + "/") && seen.insert(sdk).inserted
            && DiskUsage.isDirectory(sdk + "/bin/cache") && DiskUsage.exists(sdk + "/bin/flutter") {
            candidates.append(Candidate(id: "tool.flutter.cache:\(sdk)", category: category,
                                        title: String(localized: "Flutter SDK cache"), paths: [sdk + "/bin/cache"],
                                        safety: .review, detail: DisplayPath.tilde(sdk, home: context.home), group: "Flutter",
                                        note: String(localized: "The Dart SDK and engine files, downloaded again by the next flutter command."),
                                        roots: [sdk + "/bin"]))
        }
        return candidates
    }

    // MARK: Swift and Go

    private func swiftAndGo(_ context: ScanContext) -> [Candidate] {
        let toolchains = context.path("Library/Developer/Toolchains")
        var candidates = Measure.subdirectories(toolchains).filter { $0.hasSuffix(".xctoolchain") }.map { path in
            Candidate(id: "tool.swift:\(path)", category: category,
                      title: ((path as NSString).lastPathComponent as NSString).deletingPathExtension, paths: [path],
                      safety: .review, group: "Swift",
                      note: String(localized: "A Swift toolchain from swift.org or swiftly. Xcode keeps its own."),
                      roots: [toolchains])
        }
        let sdk = context.path("sdk")
        candidates += versions(in: sdk, keep: [], group: "Go", idPrefix: "tool.go", title: { $0 },
                               note: String(localized: "A Go version installed with golang.org/dl. Installed again with go install."))
            .filter { ($0.paths.first.map { ($0 as NSString).lastPathComponent } ?? "").hasPrefix("go") }
        return candidates
    }
}
