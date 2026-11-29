import CoreServices
import Foundation

nonisolated struct AppCacheScanner: CategoryScanner {
    let category = CategoryID.apps

    struct App: Sendable {
        let name: String
        let bundleIDs: [String]
        /// Chromium/Electron profile folders, relative to home: their caches are found inside.
        var chromium: [String] = []
        /// Folders that are caches as a whole.
        var caches: [String] = []
        /// Folders worth keeping: offline media.
        var cautious: [(path: String, note: String)] = []
        /// Tools the app downloads again when it needs them (language servers…): a separate, costlier item.
        var downloads: [String] = []
        /// Sandboxed apps keep caches in their container: read only with Full Disk Access.
        var needsFullDiskAccess = false
    }

    /// Cache folder names inside a Chromium profile.
    static let chromiumCacheNames: Set<String> = [
        "Cache", "Code Cache", "GPUCache", "DawnCache", "DawnGraphiteCache", "DawnWebGPUCache", "GPUPersistentCache",
        "GraphiteDawnCache", "GrShaderCache", "ShaderCache", "component_crx_cache", "extensions_crx_cache",
        "CacheStorage", "ScriptCache", "CachedData", "CachedExtensionVSIXs", "CachedProfilesData", "logs", "Crashpad",
    ]

    static let catalog: [App] = {
        func electron(_ name: String, _ ids: [String], support: String, caches: [String] = []) -> App {
            App(name: name, bundleIDs: ids, chromium: ["Library/Application Support/" + support],
                caches: ids.flatMap { ["Library/Caches/\($0)", "Library/Caches/\($0).ShipIt"] } + caches)
        }
        return [
            electron("Notion", ["notion.id"], support: "Notion", caches: ["Library/Caches/notion-updater"]),
            electron("Claude", ["com.anthropic.claudefordesktop"], support: "Claude"),
            electron("ChatGPT / Codex", ["com.openai.codex"], support: "Codex", caches: ["Library/Caches/Codex"]),
            App(name: "ChatGPT", bundleIDs: ["com.openai.chat"], caches: ["Library/Caches/com.openai.chat"]),
            electron("Slack", ["com.tinyspeck.slackmacgap"], support: "Slack"),
            electron("Discord", ["com.hnc.Discord"], support: "discord"),
            electron("Visual Studio Code", ["com.microsoft.VSCode"], support: "Code"),
            electron("Cursor", ["com.todesktop.230313mzl4w4u92"], support: "Cursor"),
            electron("Figma", ["com.figma.Desktop"], support: "Figma", caches: ["Library/Caches/com.figma.agent"]),
            electron("Obsidian", ["md.obsidian"], support: "obsidian"),
            electron("Postman", ["com.postmanlabs.mac"], support: "Postman"),
            electron("Bruno", ["com.usebruno.app"], support: "bruno"),
            electron("Linear", ["com.linear"], support: "Linear"),
            electron("Microsoft Teams", ["com.microsoft.teams2"], support: "Microsoft/Teams"),
            App(name: "Spotify", bundleIDs: ["com.spotify.client"], caches: ["Library/Caches/com.spotify.client"],
                cautious: [("Library/Application Support/Spotify/PersistentCache",
                            String(localized: "Music downloaded for offline listening, and the streaming cache."))]),
            App(name: "Google Chrome", bundleIDs: ["com.google.Chrome"], chromium: ["Library/Application Support/Google/Chrome"],
                caches: ["Library/Caches/Google/Chrome"]),
            App(name: "Brave", bundleIDs: ["com.brave.Browser"],
                chromium: ["Library/Application Support/BraveSoftware/Brave-Browser"], caches: ["Library/Caches/BraveSoftware"]),
            App(name: "Microsoft Edge", bundleIDs: ["com.microsoft.edgemac"],
                chromium: ["Library/Application Support/Microsoft Edge"], caches: ["Library/Caches/Microsoft Edge"]),
            App(name: "Vivaldi", bundleIDs: ["com.vivaldi.Vivaldi"], chromium: ["Library/Application Support/Vivaldi"],
                caches: ["Library/Caches/Vivaldi"]),
            App(name: "Zen", bundleIDs: ["app.zen-browser.zen"], caches: ["Library/Caches/zen"]),
            App(name: "Arc", bundleIDs: ["company.thebrowser.Browser"], chromium: ["Library/Application Support/Arc/User Data"],
                caches: ["Library/Caches/Arc", "Library/Caches/company.thebrowser.Browser"]),
            App(name: "Firefox", bundleIDs: ["org.mozilla.firefox"], caches: ["Library/Caches/Firefox"]),
            App(name: "Zed", bundleIDs: ["dev.zed.Zed"], caches: ["Library/Caches/Zed"],
                downloads: ["languages", "node", "copilot", "prettier", "debug_adapters"].map { "Library/Application Support/Zed/" + $0 }),
            App(name: "Ghostty", bundleIDs: ["com.mitchellh.ghostty"], caches: ["Library/Caches/com.mitchellh.ghostty"]),
            App(name: "Zoom", bundleIDs: ["us.zoom.xos"], caches: ["Library/Caches/us.zoom.xos"]),
            App(name: "Telegram", bundleIDs: ["ru.keepcoder.Telegram"],
                caches: ["Library/Group Containers/6N38VWS5BX.ru.keepcoder.Telegram/stable/account-*/postbox/media"],
                needsFullDiskAccess: true),
            App(name: "WhatsApp", bundleIDs: ["net.whatsapp.WhatsApp"],
                caches: ["Library/Containers/net.whatsapp.WhatsApp/Data/Library/Caches"], needsFullDiskAccess: true),
        ]
    }()

    func scan(_ context: ScanContext) async -> ScanReport {
        var candidates: [Candidate] = []
        var claimed: Set<String> = []
        let known = Set(Self.catalog.flatMap(\.bundleIDs))
        let apps = Self.catalog + Self.electronApps(home: context.home, known: known)
        for app in apps where !app.needsFullDiskAccess || context.fullDiskAccess {
            let ref = AppRef(name: app.name, bundleIDs: app.bundleIDs)
            var paths = app.caches.flatMap { expand(context.path($0)) }
            for profile in app.chromium { paths += Self.chromiumCaches(in: context.path(profile)) }
            paths = paths.filter(DiskUsage.isDirectory)
            claimed.formUnion(paths)
            candidates.append(Candidate(id: "app:\(app.name)", category: category, title: app.name, paths: paths,
                                        safety: .safe, detail: String(localized: "\(paths.count) cache folder(s)"),
                                        group: String(localized: "Apps"),
                                        note: String(localized: "Rebuilt by the app. Close it first."), blockedBy: ref,
                                        roots: [context.home + "/Library"]))
            for (relative, note) in app.cautious {
                candidates.append(Candidate(id: "app:\(app.name):\(relative)", category: category,
                                            title: String(localized: "\(app.name) offline data"),
                                            paths: [context.path(relative)], safety: .caution, group: String(localized: "Apps"),
                                            note: note, blockedBy: ref))
            }
            if !app.downloads.isEmpty {
                let paths = app.downloads.map(context.path)
                claimed.formUnion(paths)
                candidates.append(Candidate(id: "app:\(app.name):downloads", category: category,
                                            title: String(localized: "\(app.name) language servers"), paths: paths,
                                            safety: .review, group: String(localized: "Apps"),
                                            note: String(localized: "Language servers and runtimes the app downloads again when a file needs them."),
                                            blockedBy: ref))
            }
        }
        candidates += davinci(context)
        candidates += jetBrains(context)
        candidates += editorExtensions(context)
        candidates += removedAppContainers(context)
        candidates += otherCaches(context, claimed: claimed)
        return ScanReport(items: await Measure.items(candidates))
    }

    // MARK: Discovered apps

    /// Electron apps not in the catalog (Antigravity, Windsurf, Kiro…): their Chromium profile is the
    /// `Application Support` folder named like the app, found by its real name on disk.
    static func electronApps(home: String, known: Set<String>) -> [App] {
        let support = home + "/Library/Application Support"
        let folders = DiskUsage.entries(support)
        var seen = known
        return InstalledApps.paths(home: home).compactMap { path in
            guard DiskUsage.isDirectory(path + "/Contents/Frameworks/Electron Framework.framework"),
                  let plist = NSDictionary(contentsOfFile: path + "/Contents/Info.plist"),
                  let id = plist["CFBundleIdentifier"] as? String, !id.hasPrefix("com.apple."), seen.insert(id).inserted
            else { return nil }
            let names = [plist["CFBundleDisplayName"], plist["CFBundleName"], plist["CFBundleExecutable"]].compactMap { $0 as? String }
                + [((path as NSString).lastPathComponent as NSString).deletingPathExtension]
            let folder = names.lazy.compactMap { name in folders.first { $0.caseInsensitiveCompare(name) == .orderedSame } }.first
            return App(name: names.first ?? id, bundleIDs: [id], chromium: folder.map { ["Library/Application Support/" + $0] } ?? [],
                       caches: ["Library/Caches/\(id)", "Library/Caches/\(id).ShipIt"])
        }
    }

    /// DaVinci Resolve's render cache, in its default media storage folder.
    private func davinci(_ context: ScanContext) -> [Candidate] {
        let movies = context.path("Movies")
        return [Candidate(id: "app.davinci.cacheclip", category: category, title: String(localized: "DaVinci Resolve render cache"),
                          paths: [movies + "/CacheClip"], safety: .safe, group: String(localized: "Apps"),
                          note: String(localized: "Render cache, rebuilt when the timeline plays."),
                          blockedBy: AppRef(name: "DaVinci Resolve",
                                            bundleIDs: ["com.blackmagic-design.DaVinciResolve", "com.blackmagic-design.DaVinciResolveLite"]),
                          roots: [movies])]
    }

    /// JetBrains IDEs keep caches and settings per version (`IntelliJIdea2025.1`), like Android Studio.
    private func jetBrains(_ context: ScanContext) -> [Candidate] {
        let installed = IDEDataDirs.installed(home: context.home).filter { $0.bundleID?.hasPrefix("com.jetbrains.") == true }
        let known = !installed.contains { $0.dataDirectory == nil }
        let inUse = Dictionary(installed.compactMap { ide in ide.dataDirectory.map { ($0, ide) } }, uniquingKeysWith: { a, _ in a })
        let oldBadge = installed.isEmpty ? String(localized: "Not installed") : String(localized: "Old version")
        let oldGroup = String(localized: "Old JetBrains versions")
        let caches = context.path("Library/Caches/JetBrains")
        let support = context.path("Library/Application Support/JetBrains")
        var candidates: [Candidate] = []
        for name in DiskUsage.entries(caches) where IDEDataDirs.isIDEDataDir(name) {
            let product = String(name.prefix { $0.isLetter })
            if let ide = inUse[name] {
                candidates.append(Candidate(id: "app.jetbrains.caches:\(name)", category: category,
                                            title: String(localized: "\(ide.name) caches"), paths: [caches + "/" + name], safety: .safe,
                                            group: "JetBrains",
                                            note: String(localized: "Indexes and caches, rebuilt at the next start: the IDE indexes your projects again."),
                                            blockedBy: AppRef(name: ide.name, bundleIDs: [ide.bundleID].compactMap { $0 }), roots: [caches]))
            } else {
                candidates.append(Candidate(id: "app.jetbrains.caches:\(name)", category: category,
                                            title: String(localized: "\(product) \(IDEDataDirs.version(of: name)) caches"),
                                            paths: [caches + "/" + name], safety: .safe, group: known ? oldGroup : "JetBrains",
                                            note: String(localized: "Indexes and caches, rebuilt at the next start: the IDE indexes your projects again."),
                                            badges: known ? [oldBadge] : [], roots: [caches]))
            }
        }
        guard known else { return candidates }
        for name in DiskUsage.entries(support) where IDEDataDirs.isIDEDataDir(name) && inUse[name] == nil {
            let product = String(name.prefix { $0.isLetter })
            candidates.append(Candidate(id: "app.jetbrains.settings:\(name)", category: category,
                                        title: String(localized: "\(product) \(IDEDataDirs.version(of: name)) settings"),
                                        paths: [support + "/" + name], safety: .caution, group: oldGroup,
                                        note: String(localized: "Settings and plugins of a version that is no longer installed. A newer version imports them at its first start. Goes to the Trash."),
                                        badges: [oldBadge], roots: [support]))
        }
        return candidates
    }

    /// Editors built on VS Code keep each extension version in its own folder; `extensions.json` lists the ones in use.
    static let editors: [(folder: String, name: String, bundleIDs: [String])] = [
        (".vscode", "Visual Studio Code", ["com.microsoft.VSCode"]),
        (".vscode-insiders", "VS Code Insiders", ["com.microsoft.VSCodeInsiders"]),
        (".cursor", "Cursor", ["com.todesktop.230313mzl4w4u92"]),
        (".windsurf", "Windsurf", ["com.exafunction.windsurf"]),
        (".antigravity", "Antigravity", ["com.google.antigravity"]),
        (".vscode-oss", "VSCodium", ["com.vscodium"]),
    ]

    /// Extension folders that `extensions.json` does not list, plus those in `.obsolete` (removed, waiting for the
    /// editor to delete them). nil when the list cannot be read or is empty: nothing can be told apart then.
    static func leftoverExtensions(folders: [String], extensionsJSON: Data, obsolete: Data?) -> [String]? {
        guard let list = (try? JSONSerialization.jsonObject(with: extensionsJSON)) as? [[String: Any]], !list.isEmpty else { return nil }
        var referenced: Set<String> = []
        for entry in list {
            if let relative = entry["relativeLocation"] as? String { referenced.insert(relative) }
            if let location = entry["location"] as? [String: Any],
               let path = (location["path"] as? String) ?? (location["fsPath"] as? String) {
                referenced.insert((path as NSString).lastPathComponent)
            }
        }
        let removed = Set((((try? JSONSerialization.jsonObject(with: obsolete ?? Data())) as? [String: Any]) ?? [:]).keys)
        return folders.filter { !referenced.contains($0) || removed.contains($0) }.sorted()
    }

    private func editorExtensions(_ context: ScanContext) -> [Candidate] {
        Self.editors.compactMap { editor in
            let root = context.path(editor.folder + "/extensions")
            guard let json = FileManager.default.contents(atPath: root + "/extensions.json") else { return nil }
            let folders = Measure.subdirectories(root).map { ($0 as NSString).lastPathComponent }
            guard let leftovers = Self.leftoverExtensions(folders: folders, extensionsJSON: json,
                                                          obsolete: FileManager.default.contents(atPath: root + "/.obsolete")),
                  !leftovers.isEmpty else { return nil }
            return Candidate(id: "app.extensions:\(editor.folder)", category: category,
                             title: String(localized: "Old \(editor.name) extensions (\(leftovers.count))"),
                             paths: leftovers.map { root + "/" + $0 }, safety: .safe, method: .remove,
                             detail: leftovers.prefix(3).joined(separator: ", "), group: String(localized: "Editor extensions"),
                             note: String(localized: "Older versions and removed extensions the editor no longer lists. Installed extensions stay."),
                             blockedBy: AppRef(name: editor.name, bundleIDs: editor.bundleIDs), roots: [root])
        }
    }

    /// True when Launch Services knows an app with this bundle ID or one of its prefixes: app extensions and
    /// helpers have IDs prefixed by their app's.
    static func isInstalled(bundleID: String, resolve: (String) -> Bool) -> Bool {
        var parts = bundleID.split(separator: ".")
        while parts.count >= 2 {
            if resolve(parts.joined(separator: ".")) { return true }
            parts.removeLast()
        }
        return false
    }

    static func launchServicesKnows(_ bundleID: String) -> Bool {
        guard let urls = LSCopyApplicationURLsForBundleIdentifier(bundleID as CFString, nil)?.takeRetainedValue() else { return false }
        return CFArrayGetCount(urls) > 0
    }

    /// Sandboxed apps keep their data in `~/Library/Containers/<bundle ID>`, which stays after the app is deleted.
    /// Read only with Full Disk Access: macOS asks before an app reads another app's container.
    private func removedAppContainers(_ context: ScanContext) -> [Candidate] {
        guard context.fullDiskAccess else { return [] }
        let root = context.path("Library/Containers")
        return Measure.subdirectories(root).compactMap { path in
            let id = (path as NSString).lastPathComponent
            guard !id.hasPrefix("com.apple."), id.contains("."),
                  !Self.isInstalled(bundleID: id, resolve: Self.launchServicesKnows) else { return nil }
            return Candidate(id: "app.container:\(id)", category: category, title: id, paths: [path], safety: .caution,
                             group: String(localized: "Containers of removed apps"),
                             note: String(localized: "Data of an app that is no longer installed, or that sits on a disk that is not connected. Goes to the Trash."),
                             roots: [root], minSize: 10_000_000)
        }
    }

    /// `account-*` globs on the last component but one.
    private func expand(_ path: String) -> [String] {
        guard path.contains("*") else { return [path] }
        var results = [""]
        for component in path.split(separator: "/").map(String.init) {
            results = results.flatMap { base -> [String] in
                guard component.contains("*") else { return [base + "/" + component] }
                let prefix = String(component.prefix { $0 != "*" })
                return DiskUsage.entries(base.isEmpty ? "/" : base).filter { $0.hasPrefix(prefix) }.map { base + "/" + $0 }
            }
        }
        return results
    }

    /// Cache folders in a Chromium profile: at its top, in `Default/`, `Profile N/`, `Partitions/<name>/`,
    /// `Service Worker/` and `DesktopProfile/<version>/`. Never inside a cache, never elsewhere.
    static func chromiumCaches(in support: String) -> [String] {
        var found: [String] = []
        func visit(_ dir: String, depth: Int) {
            let parentName = (dir as NSString).lastPathComponent
            for name in DiskUsage.entries(dir) {
                let path = dir + "/" + name
                guard DiskUsage.isDirectory(path) else { continue }
                if chromiumCacheNames.contains(name) {
                    found.append(path)
                    continue
                }
                guard depth < 3 else { continue }
                let isContainer = ["Default", "Partitions", "Service Worker", "DesktopProfile"].contains(name)
                    || name.hasPrefix("Profile ")
                if isContainer || ["Partitions", "DesktopProfile"].contains(parentName) {
                    visit(path, depth: depth + 1)
                }
            }
        }
        if DiskUsage.isDirectory(support) { visit(support, depth: 0) }
        return found
    }

    /// `~/.cache` folders handled by another category: the sweep skips them.
    static let ownedDotCache: Set<String> = {
        let fromPackages = PackageCacheScanner.entries().flatMap(\.paths).map(\.relative).filter { $0.hasPrefix(".cache/") }
            .compactMap { $0.split(separator: "/").dropFirst().first.map(String.init) }
        return Set(fromPackages).union(["huggingface", "whisper", "lm-studio", "codex-runtimes", "torch"])
    }()

    /// Other cache folders over 100 MB in `~/Library/Caches` (Apple's own are left to macOS) and `~/.cache`.
    /// A folder that holds a path claimed elsewhere (`Google/Chrome`) is opened: its other subfolders are listed
    /// one by one. Per-version IDE folders (`AndroidStudio2024.2`) belong to their scanners.
    private func otherCaches(_ context: ScanContext, claimed: Set<String>) -> [Candidate] {
        let library = context.path("Library/Caches")
        let owned = PackageCacheScanner.libraryCaches.union(["com.apple.dt.Xcode", "claude-cli-nodejs", "ms-playwright",
                                                             "llama.cpp", "lima"])
        let dotCache = context.path(".cache")
        return sweep(library, owned: owned, claimed: claimed, group: String(localized: "Other caches"))
            + sweep(dotCache, owned: Self.ownedDotCache, claimed: claimed, group: String(localized: "Other caches (~/.cache)"))
    }

    func sweep(_ root: String, owned: Set<String>, claimed: Set<String>, group: String) -> [Candidate] {
        func candidate(_ path: String, root: String) -> Candidate {
            let name = (path as NSString).lastPathComponent
            let bundleLike = name.split(separator: ".").count >= 3
            return Candidate(id: "app.cache:\(path)", category: category, title: name, paths: [path], safety: .review,
                             detail: DisplayPath.tilde(path), group: group,
                             note: String(localized: "A cache folder: its app rebuilds it. Check the name before deleting."),
                             blockedBy: bundleLike ? AppRef(name: name, bundleIDs: [name]) : nil, roots: [root],
                             minSize: 100_000_000)
        }
        func isFree(_ path: String) -> Bool {
            let name = (path as NSString).lastPathComponent
            return !claimed.contains(path) && !name.hasPrefix("com.apple.") && !IDEDataDirs.isIDEDataDir(name)
        }
        var candidates: [Candidate] = []
        for path in Measure.subdirectories(root) {
            let name = (path as NSString).lastPathComponent
            guard !owned.contains(name), isFree(path) else { continue }
            if claimed.contains(where: { $0.hasPrefix(path + "/") }) || Self.vendorFolders.contains(name) {
                for child in Measure.subdirectories(path) where isFree(child)
                    && !claimed.contains(where: { $0.hasPrefix(child + "/") }) {
                    candidates.append(candidate(child, root: path))
                }
            } else {
                candidates.append(candidate(path, root: root))
            }
        }
        return candidates
    }

    /// Folders shared by one vendor's apps: their subfolders are separate caches.
    static let vendorFolders: Set<String> = ["Google", "JetBrains", "Microsoft", "Adobe", "BraveSoftware"]
}
