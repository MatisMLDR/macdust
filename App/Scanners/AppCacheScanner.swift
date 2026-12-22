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
        var safety = Safety.safe
        /// Said instead of "Rebuilt by the app."
        var note: String? = nil
    }

    /// Cache folder names inside a Chromium profile. Never `Service Worker/ScriptCache` nor `Database`: extensions
    /// (Manifest V3) keep their background scripts there and stop working without them.
    static let chromiumCacheNames: Set<String> = [
        "Cache", "Code Cache", "GPUCache", "DawnCache", "DawnGraphiteCache", "DawnWebGPUCache", "GPUPersistentCache",
        "GraphiteDawnCache", "GrShaderCache", "ShaderCache", "component_crx_cache", "extensions_crx_cache",
        "CacheStorage", "CachedData", "CachedExtensionVSIXs", "CachedProfilesData", "logs", "Crashpad",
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
                caches: ["Library/Caches/Google/Chrome", "Library/Application Support/Google/GoogleUpdater/crx_cache"]),
            App(name: "Brave", bundleIDs: ["com.brave.Browser"],
                chromium: ["Library/Application Support/BraveSoftware/Brave-Browser"], caches: ["Library/Caches/BraveSoftware"]),
            App(name: "Microsoft Edge", bundleIDs: ["com.microsoft.edgemac"],
                chromium: ["Library/Application Support/Microsoft Edge"], caches: ["Library/Caches/Microsoft Edge"]),
            App(name: "Vivaldi", bundleIDs: ["com.vivaldi.Vivaldi"], chromium: ["Library/Application Support/Vivaldi"],
                caches: ["Library/Caches/Vivaldi"]),
            App(name: "Zen", bundleIDs: ["app.zen-browser.zen"], caches: ["Library/Caches/zen"]),
            App(name: "Google Chrome Beta", bundleIDs: ["com.google.Chrome.beta"],
                chromium: ["Library/Application Support/Google/Chrome Beta"], caches: ["Library/Caches/Google/Chrome Beta"]),
            App(name: "Google Chrome Dev", bundleIDs: ["com.google.Chrome.dev"],
                chromium: ["Library/Application Support/Google/Chrome Dev"], caches: ["Library/Caches/Google/Chrome Dev"]),
            App(name: "Google Chrome Canary", bundleIDs: ["com.google.Chrome.canary"],
                chromium: ["Library/Application Support/Google/Chrome Canary"], caches: ["Library/Caches/Google/Chrome Canary"]),
            App(name: "Chrome for Testing", bundleIDs: ["com.google.chrome.for.testing"],
                chromium: ["Library/Application Support/Google/Chrome for Testing"], caches: ["Library/Caches/Google/Chrome for Testing"]),
            App(name: "Chromium", bundleIDs: ["org.chromium.Chromium"], chromium: ["Library/Application Support/Chromium"],
                caches: ["Library/Caches/Chromium"]),
            App(name: "Microsoft Edge Beta", bundleIDs: ["com.microsoft.edgemac.Beta"],
                chromium: ["Library/Application Support/Microsoft Edge Beta"], caches: ["Library/Caches/Microsoft Edge Beta"]),
            App(name: "Microsoft Edge Dev", bundleIDs: ["com.microsoft.edgemac.Dev"],
                chromium: ["Library/Application Support/Microsoft Edge Dev"], caches: ["Library/Caches/Microsoft Edge Dev"]),
            App(name: "Microsoft Edge Canary", bundleIDs: ["com.microsoft.edgemac.Canary"],
                chromium: ["Library/Application Support/Microsoft Edge Canary"], caches: ["Library/Caches/Microsoft Edge Canary"]),
            App(name: "Brave Beta", bundleIDs: ["com.brave.Browser.beta"],
                chromium: ["Library/Application Support/BraveSoftware/Brave-Browser-Beta"]),
            App(name: "Brave Nightly", bundleIDs: ["com.brave.Browser.nightly"],
                chromium: ["Library/Application Support/BraveSoftware/Brave-Browser-Nightly"]),
            App(name: "Dia", bundleIDs: ["company.thebrowser.dia"],
                chromium: ["Library/Application Support/Dia/User Data", "Library/Caches/Dia/User Data"],
                caches: ["Library/Caches/company.thebrowser.dia"]),
            App(name: "Comet", bundleIDs: ["ai.perplexity.comet"], chromium: ["Library/Application Support/Comet"],
                caches: ["Library/Caches/Comet"]),
            App(name: "Opera", bundleIDs: ["com.operasoftware.Opera"],
                chromium: ["Library/Application Support/com.operasoftware.Opera"], caches: ["Library/Caches/com.operasoftware.Opera"]),
            App(name: "Opera GX", bundleIDs: ["com.operasoftware.OperaGX"],
                chromium: ["Library/Application Support/com.operasoftware.OperaGX"], caches: ["Library/Caches/com.operasoftware.OperaGX"]),
            App(name: "Helium", bundleIDs: ["net.imput.helium"], chromium: ["Library/Application Support/net.imput.helium"],
                caches: ["Library/Caches/net.imput.helium"]),
            App(name: "Yandex Browser", bundleIDs: ["ru.yandex.desktop.yandex-browser"],
                chromium: ["Library/Application Support/Yandex/YandexBrowser"], caches: ["Library/Caches/Yandex/YandexBrowser"]),
            App(name: "Orion", bundleIDs: ["com.kagi.kagimacOS"], caches: ["Library/Caches/com.kagi.kagimacOS"]),
            // Safari's cache folder is read only with Full Disk Access.
            App(name: "Safari", bundleIDs: ["com.apple.Safari"], caches: ["Library/Caches/com.apple.Safari"], needsFullDiskAccess: true),
            App(name: "Arc", bundleIDs: ["company.thebrowser.Browser"], chromium: ["Library/Application Support/Arc/User Data"],
                caches: ["Library/Caches/Arc", "Library/Caches/company.thebrowser.Browser"]),
            App(name: "Firefox", bundleIDs: ["org.mozilla.firefox"], caches: ["Library/Caches/Firefox"]),
            App(name: "Zed", bundleIDs: ["dev.zed.Zed"], caches: ["Library/Caches/Zed"],
                downloads: ["languages", "node", "copilot", "prettier", "debug_adapters"].map { "Library/Application Support/Zed/" + $0 }),
            App(name: "Ghostty", bundleIDs: ["com.mitchellh.ghostty"], caches: ["Library/Caches/com.mitchellh.ghostty"]),
            App(name: "Zoom", bundleIDs: ["us.zoom.xos"], caches: ["Library/Caches/us.zoom.xos"]),
            App(name: "Telegram", bundleIDs: ["ru.keepcoder.Telegram"],
                caches: ["Library/Group Containers/6N38VWS5BX.ru.keepcoder.Telegram/stable/account-*/postbox/media"],
                needsFullDiskAccess: true, safety: .review,
                note: String(localized: "Photos, videos and files of your chats, downloaded again from Telegram's cloud when you open them. Those of secret chats are not in the cloud: save the ones you want first.")),
            App(name: "WhatsApp", bundleIDs: ["net.whatsapp.WhatsApp"],
                caches: ["Library/Containers/net.whatsapp.WhatsApp/Data/Library/Caches"], needsFullDiskAccess: true),
            // Chrome profiles that agents drive. No bundle ID: Antigravity's own Electron caches stay found by
            // `electronApps`. The Chrome using a profile names it in `--user-data-dir`, which blocks the item.
            App(name: "Antigravity Browser", bundleIDs: [], chromium: [".gemini/antigravity-browser-profile"]),
            App(name: "Chrome DevTools MCP", bundleIDs: [], chromium: [".cache/chrome-devtools-mcp/chrome-profile"]),
        ]
    }()

    func scan(_ context: ScanContext) async -> ScanReport {
        var candidates: [Candidate] = []
        var claimed: Set<String> = []
        let known = Set(Self.catalog.flatMap(\.bundleIDs))
        let apps = Self.catalog + Self.electronApps(home: context.home, known: known)
        for app in apps where !app.needsFullDiskAccess || context.fullDiskAccess {
            // A browser started on one of these profiles (`--user-data-dir=…`, Playwright, an agent) blocks it too.
            let ref = AppRef(name: app.name, bundleIDs: app.bundleIDs, folders: app.chromium.map(context.path))
            // `CacheStorage` is not a browser cache but data: what a site or web app saved to work offline.
            let inProfiles = app.chromium.flatMap { Self.chromiumCaches(in: context.path($0)) }
            let offline = inProfiles.filter { $0.hasSuffix("/CacheStorage") }
            let paths = (app.caches.flatMap { expand(context.path($0)) } + inProfiles.filter { !$0.hasSuffix("/CacheStorage") })
                .filter(DiskUsage.isDirectory)
            claimed.formUnion(paths + offline)
            candidates.append(Candidate(id: "app:\(app.name)", category: category, title: app.name, paths: paths,
                                        safety: app.safety, detail: String(localized: "\(paths.count) cache folder(s)"),
                                        group: String(localized: "Apps"),
                                        note: app.note ?? String(localized: "Rebuilt by the app. Close it first."), blockedBy: ref,
                                        // Profiles outside Library (`~/.gemini/…`) are roots of their own.
                                        roots: [context.home + "/Library"]
                                            + app.chromium.map(context.path).filter { !$0.hasPrefix(context.home + "/Library/") }))
            candidates.append(Candidate(id: "app:\(app.name):offline", category: category,
                                        title: String(localized: "\(app.name) offline web content"), paths: offline, safety: .review,
                                        detail: "CacheStorage", group: String(localized: "Apps"),
                                        note: String(localized: "What sites and web apps saved to work offline. Most download it again when you open them online; what you chose to keep offline in one of them goes too."),
                                        blockedBy: ref,
                                        roots: [context.home + "/Library"]
                                            + app.chromium.map(context.path).filter { !$0.hasPrefix(context.home + "/Library/") }))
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
        candidates += toolboxBuilds(context)
        candidates += editorExtensions(context)
        candidates += removedAppContainers(context)
        candidates += Self.metalCaches(context)
        candidates += Self.codeSignClones()
        candidates += adobeMediaCache(context)
        candidates += steam(context)
        candidates += otherGames(context)
        candidates += gameEngines(context)
        // Before the updates: a removed app's whole cache folder is one of its leftovers, its updates included.
        let leftovers = removedAppData(context, claimed: claimed)
        claimed.formUnion(leftovers.flatMap(\.paths))
        candidates += leftovers
        let updates = appUpdates(context, claimed: claimed)
        claimed.formUnion(updates.flatMap(\.paths))
        candidates += updates
        if context.fullDiskAccess {
            candidates += sandboxedCaches(context, claimed: claimed)
            candidates += groupContainerCaches(context, claimed: claimed)
            candidates += runawayCaches(context)
        }
        candidates += otherCaches(context, claimed: claimed)
        return ScanReport(items: await Measure.items(candidates))
    }

    // MARK: Media and games

    /// Premiere Pro, After Effects, Media Encoder and Audition share a media cache (conformed audio, peak files,
    /// indexes), rebuilt when a project opens. Blocked while any Adobe app runs.
    private func adobeMediaCache(_ context: ScanContext) -> [Candidate] {
        let common = context.path("Library/Application Support/Adobe/Common")
        let adobe = InstalledApps.paths(home: context.home).compactMap { NSDictionary(contentsOfFile: $0 + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String }
            .filter { $0.hasPrefix("com.adobe.") }
        return [Candidate(id: "app.adobe.mediacache", category: category, title: String(localized: "Adobe media cache"),
                          paths: [common + "/Media Cache Files", common + "/Media Cache"], safety: .safe, method: .remove,
                          group: String(localized: "Apps"),
                          note: String(localized: "Conformed audio, waveforms and indexes of your video projects, rebuilt when a project opens. Close Adobe apps first."),
                          blockedBy: AppRef(name: "Adobe", bundleIDs: adobe), roots: [common])]
    }

    /// Steam's caches: store pages, downloads in progress' chunks, logs, shaders compiled for each game. Never
    /// `steamapps/common` (the games) nor saves.
    private func steam(_ context: ScanContext) -> [Candidate] {
        let root = context.path("Library/Application Support/Steam")
        return [Candidate(id: "app.steam", category: category, title: "Steam",
                          paths: ["appcache", "depotcache", "htmlcache", "config/htmlcache", "logs", "steamapps/shadercache"].map { root + "/" + $0 },
                          safety: .review, method: .remove, detail: String(localized: "Store, download and shader caches"),
                          group: String(localized: "Apps"),
                          note: String(localized: "Rebuilt by Steam. Games compile their shaders again at their next start. Games and saves stay."),
                          blockedBy: AppRef(name: "Steam", bundleIDs: ["com.valvesoftware.steam"], processNames: ["steam_osx"]),
                          roots: [root, root + "/config", root + "/steamapps"])]
    }

    /// Battle.net's caches, and Minecraft's web caches and its logs and crash reports older than a week. Never worlds,
    /// saves, mods or resource packs.
    private func otherGames(_ context: ScanContext) -> [Candidate] {
        let battle = context.path("Library/Application Support/Battle.net")
        let minecraft = context.path("Library/Application Support/minecraft")
        let weekAgo = context.now.addingTimeInterval(-7 * 86_400)
        let oldLogs = ["logs", "crash-reports"].flatMap { folder in
            DiskUsage.entries(minecraft + "/" + folder).flatMap { SystemScanner.oldEntries(minecraft + "/" + folder + "/" + $0, before: weekAgo) }
        }
        return [
            Candidate(id: "app.battlenet", category: category, title: "Battle.net",
                      paths: [context.path("Library/Caches/com.blizzard.Battle.net"), battle + "/Cache"], safety: .safe,
                      method: .remove, group: String(localized: "Apps"),
                      note: String(localized: "Rebuilt by Battle.net. Installed games stay."),
                      blockedBy: AppRef(name: "Battle.net", bundleIDs: ["net.battle.app", "net.battle.bootstrapper"],
                                        processNames: ["Battle.net", "Battle.net Helper", "Agent"]),
                      roots: [context.path("Library/Caches"), battle]),
            // The game runs in Java with its working folder in `minecraft`: that blocks it too.
            Candidate(id: "app.minecraft", category: category, title: "Minecraft",
                      paths: [minecraft + "/webcache", minecraft + "/webcache2"] + oldLogs, safety: .safe, method: .remove,
                      detail: String(localized: "Launcher web cache, logs and crash reports"), group: String(localized: "Apps"),
                      note: String(localized: "The launcher's web cache, and logs and crash reports older than a week. Worlds, saves and mods stay."),
                      blockedBy: AppRef(name: "Minecraft", bundleIDs: ["com.mojang.minecraftlauncher"], folders: [minecraft]),
                      roots: [minecraft, minecraft + "/logs", minecraft + "/crash-reports"]),
        ]
    }

    /// What Unity and Unreal keep for every project: Unity's package and build cache, Unreal's shared derived data.
    private func gameEngines(_ context: ScanContext) -> [Candidate] {
        let unity = context.path("Library/Unity")
        let unreal = context.path("Library/Application Support/Epic/UnrealEngine/Common")
        return [
            Candidate(id: "app.unity.cache", category: category, title: String(localized: "Unity shared cache"), paths: [unity + "/cache"],
                      safety: .review, group: String(localized: "Apps"),
                      note: String(localized: "Packages and build data shared by your Unity projects, downloaded or built again when a project opens. Licenses stay."),
                      blockedBy: AppRef(name: "Unity", processNames: ["Unity", "Unity Hub"], folders: [unity + "/cache"]), roots: [unity]),
            Candidate(id: "app.unreal.ddc", category: category, title: String(localized: "Unreal derived data"),
                      paths: [unreal + "/DerivedDataCache"], safety: .review, group: String(localized: "Apps"),
                      note: String(localized: "Shaders and assets, rebuilt by Unreal: the next opening of the project takes a while."),
                      blockedBy: AppRef(name: "Unreal Editor", processNames: ["UnrealEditor"], folders: [unreal]), roots: [unreal]),
        ]
    }

    /// Updates apps downloaded to install themselves, left once installed: Sparkle's folder in the app's cache, and
    /// Squirrel's `<bundle ID>.ShipIt`. Unchanged for two days: one just prepared, waiting for the app to quit, stays.
    private func appUpdates(_ context: ScanContext, claimed: Set<String>) -> [Candidate] {
        let caches = context.path("Library/Caches")
        let cutoff = context.now.addingTimeInterval(-2 * 86_400)
        var paths: [String] = []
        for name in DiskUsage.entries(caches) where !name.hasPrefix(".") && !name.hasPrefix("com.apple.") {
            let sparkle = caches + "/" + name + "/org.sparkle-project.Sparkle"
            if name.hasSuffix(".ShipIt") { paths.append(caches + "/" + name) } else if DiskUsage.isDirectory(caches + "/" + name) { paths.append(sparkle) }
        }
        let old = paths.filter { path in
            DiskUsage.isDirectory(path) && !Measure.changed(path, since: cutoff)
                && !claimed.contains { path == $0 || path.hasPrefix($0 + "/") }
        }.sorted()
        guard !old.isEmpty else { return [] }
        return [Candidate(id: "app.updates", category: category, title: String(localized: "Downloaded app updates"), paths: old,
                          safety: .safe, method: .remove, detail: String(localized: "Downloaded updates of \(old.count) app(s)"),
                          group: String(localized: "Other caches"),
                          note: String(localized: "Updates your apps downloaded more than two days ago. One that was not installed yet is downloaded again."),
                          blockedBy: AppRef(name: String(localized: "an app update"), folders: old),
                          roots: Array(Set(old.map { ($0 as NSString).deletingLastPathComponent })))]
    }

    // MARK: Containers (Full Disk Access)

    /// Words in a group container's name that mean it holds secrets (password managers): only its logs are offered.
    static let secretWords = ["1password", "agilebits", "bitwarden", "dashlane", "lastpass", "keepass", "enpass", "nordpass",
                              "protonpass", "keychain", "authenticator"]

    /// The vendor part of an app group: `6N38VWS5BX.ru.keepcoder.Telegram` and `group.ru.keepcoder.x` give `ru.keepcoder`.
    /// nil when the name carries none (`UBF8T346G9.ms`): then the owning app cannot be told.
    static func groupVendor(_ name: String) -> String? {
        var parts = name.split(separator: ".").map(String.init)
        if parts.first == "group" { parts.removeFirst() } else if let team = parts.first, team.count == 10,
            team.allSatisfy({ $0.isUppercase || $0.isNumber }) { parts.removeFirst() }
        guard parts.count >= 3 else { return nil }
        return parts[0] + "." + parts[1]
    }

    /// Folders apps of one vendor share (`~/Library/Group Containers/<team>.<id>`): their `Logs`, and unless the name
    /// says they hold secrets, `Caches` and `tmp`. Apple's are left out, Safari extensions' too (touching them can open
    /// Safari), and those whose owner cannot be told (their app could not block the cleanup while it runs).
    private func groupContainerCaches(_ context: ScanContext, claimed: Set<String>) -> [Candidate] {
        let root = context.path("Library/Group Containers")
        let containers = Measure.subdirectories(root)
        guard !containers.isEmpty else { return [] }
        let installed = InstalledApps.bundleIDs(home: context.home)
        return containers.compactMap { container in
            let name = (container as NSString).lastPathComponent
            let lower = name.lowercased()
            guard !name.hasPrefix("com.apple."), !name.hasPrefix("group.com.apple."), !name.hasPrefix("systemgroup."),
                  !lower.contains(".com.apple."), !lower.contains("safari"), let vendor = Self.groupVendor(name) else { return nil }
            let secret = Self.secretWords.contains { lower.contains($0) }
            let folders = (["Logs", "Library/Logs"] + (secret ? [] : ["Caches", "Library/Caches", "tmp", "Library/tmp"]))
                .map { container + "/" + $0 }.filter(DiskUsage.isDirectory)
            let paths = folders.flatMap { folder in DiskUsage.entries(folder).map { folder + "/" + $0 } }
                .filter { path in !claimed.contains(path) && !claimed.contains { $0.hasPrefix(path + "/") || path.hasPrefix($0 + "/") } }
            guard !paths.isEmpty else { return nil }
            let owners = installed.filter { $0 == vendor || $0.hasPrefix(vendor + ".") }.sorted()
            return Candidate(id: "app.groupcache:\(name)", category: category, title: name, paths: paths, safety: .review,
                             method: .remove, detail: DisplayPath.tilde(container, home: context.home),
                             group: String(localized: "Caches of shared app containers"),
                             note: secret ? String(localized: "Logs of apps that keep secrets here: only the logs are offered.")
                                : String(localized: "Caches, temporary files and logs shared by one vendor's apps, rebuilt by them. Close them first."),
                             blockedBy: AppRef(name: vendor, bundleIDs: owners), roots: folders, minSize: 20_000_000)
        }
    }

    /// `Data/Library/Caches` of each sandboxed app still installed (Office, messaging apps…), 20 MB or more. Apple's
    /// own and libraries of virtual machines or games are left out.
    private func sandboxedCaches(_ context: ScanContext, claimed: Set<String>) -> [Candidate] {
        let root = context.path("Library/Containers")
        return Measure.subdirectories(root).compactMap { container in
            let id = (container as NSString).lastPathComponent
            let caches = container + "/Data/Library/Caches"
            guard !id.hasPrefix("com.apple."), !Self.libraryContainers.contains(id), !claimed.contains(caches),
                  Self.isInstalled(bundleID: id, resolve: Self.launchServicesKnows), DiskUsage.isDirectory(caches) else { return nil }
            return Candidate(id: "app.containercache:\(id)", category: category, title: id,
                             paths: DiskUsage.entries(caches).map { caches + "/" + $0 }, safety: .review, method: .remove,
                             detail: DisplayPath.tilde(caches, home: context.home), group: String(localized: "Caches of sandboxed apps"),
                             note: String(localized: "The app's cache folder: the app rebuilds it. Close it first."),
                             blockedBy: AppRef(name: id, bundleIDs: [id]), roots: [caches], minSize: 20_000_000)
        }
    }

    /// Caches macOS fails to prune in some cases, up to hundreds of GB: Handoff's shared clipboard (items older than an
    /// hour) and wallpaper renders (older than a week; the newest of each screen size and the newest overall stay).
    /// Listed only when they grew large.
    private func runawayCaches(_ context: ScanContext) -> [Candidate] {
        let pasteboard = context.path("Library/Group Containers/group.com.apple.coreservices.useractivityd/shared-pasteboard")
        let hourAgo = context.now.addingTimeInterval(-3_600)
        let clips = DiskUsage.entries(pasteboard).map { pasteboard + "/" + $0 }
            .filter { DiskUsage.info($0).map { !$0.isSymlink && $0.modified < hourAgo } ?? false }
        let wallpapers = context.path("Library/Containers/com.apple.wallpaper.agent/Data/Library/Caches/com.apple.wallpaper.caches")
        let renders = DiskUsage.entries(wallpapers).filter { $0.hasPrefix("extension-") }.flatMap { folder in
            Self.oldWallpaperRenders(DiskUsage.entries(wallpapers + "/" + folder).map { wallpapers + "/" + folder + "/" + $0 },
                                     before: context.now.addingTimeInterval(-7 * 86_400)) { DiskUsage.info($0)?.modified ?? .distantFuture }
        }
        return [
            Candidate(id: "app.handoffclipboard", category: category, title: String(localized: "Handoff clipboard"), paths: clips,
                      safety: .safe, method: .remove, group: String(localized: "Other caches"),
                      note: String(localized: "Items copied between your devices, more than an hour old. macOS normally removes them."),
                      roots: [pasteboard], minSize: 100_000_000),
            Candidate(id: "app.wallpaperrenders", category: category, title: String(localized: "Wallpaper renders"), paths: renders,
                      safety: .safe, method: .remove, group: String(localized: "Other caches"),
                      note: String(localized: "Old renders of your wallpapers, more than a week old. The current ones stay."),
                      roots: renders.map { ($0 as NSString).deletingLastPathComponent }, minSize: 200_000_000),
        ]
    }

    /// `<sha256>-<width>-<height>-<n>-<hex>.bmp` renders older than `cutoff`, except the newest of each size and the
    /// newest of all.
    static func oldWallpaperRenders(_ paths: [String], before cutoff: Date, modified: (String) -> Date) -> [String] {
        let renders = paths.filter { $0.hasSuffix(".bmp") }
        let size = { (path: String) -> String in
            let parts = ((path as NSString).lastPathComponent as NSString).deletingPathExtension.split(separator: "-")
            return parts.count >= 3 ? "\(parts[1])x\(parts[2])" : path
        }
        var keep = Set(Dictionary(grouping: renders, by: size).values.compactMap { $0.max { modified($0) < modified($1) } })
        if let newest = renders.max(by: { modified($0) < modified($1) }) { keep.insert(newest) }
        return renders.filter { !keep.contains($0) && modified($0) < cutoff }.sorted()
    }

    // MARK: System temporary folders

    /// Metal shader caches the GPU driver keeps per app in the user's cache folder, rebuilt when the app draws again.
    /// Only those unchanged for a day: an app drawing now keeps its own.
    static func metalCaches(_ context: ScanContext, system: PathGuard.SystemTemp? = .current) -> [Candidate] {
        guard let system else { return [] }
        let dayAgo = context.now.addingTimeInterval(-86_400)
        let folders = (DiskUsage.entries(system.cache).flatMap { app in
            ["com.apple.metal", "com.apple.metalfe", "com.apple.gpuarchiver"].map { system.cache + "/" + app + "/" + $0 }
        } + [system.cache + "/com.apple.metal"]).filter(DiskUsage.isDirectory)
        let paths = folders.flatMap { folder in DiskUsage.entries(folder).map { folder + "/" + $0 } }.filter { path in
            folders.contains { PathGuard.isAllowedTemp(path, root: $0, in: system) } && !Measure.changed(path, since: dayAgo)
        }
        return [Candidate(id: "app.metal", category: .apps, title: String(localized: "Metal shader caches"), paths: paths,
                          safety: .safe, method: .remove, detail: String(localized: "Compiled GPU shaders of your apps"),
                          group: String(localized: "Other caches"),
                          note: String(localized: "Shaders compiled for your apps' graphics, unchanged for a day. Compiled again when an app needs them."),
                          roots: folders)]
    }

    /// Chromium browsers copy their app into `X/<bundle ID>.code_sign_clone/code_sign_clone.<random>` while they run, so
    /// an update cannot change the code under them, and delete the copy when they quit. A crash leaves it, 0.5 to 2 GB
    /// each. Only copies holding exactly one app of that bundle ID; blocked while the browser runs.
    static func codeSignClones(system: PathGuard.SystemTemp? = .current) -> [Candidate] {
        guard let system else { return [] }
        return DiskUsage.entries(system.codeSign).filter { $0.hasSuffix(".code_sign_clone") }.compactMap { name in
            let root = system.codeSign + "/" + name
            let id = String(name.dropLast(".code_sign_clone".count))
            var appName = id
            let copies = Measure.subdirectories(root).filter { copy in
                let apps = DiskUsage.entries(copy).filter { $0.hasSuffix(".app") }
                guard apps.count == 1, PathGuard.isAllowedTemp(copy, root: root, in: system),
                      let plist = NSDictionary(contentsOfFile: copy + "/" + apps[0] + "/Contents/Info.plist"),
                      plist["CFBundleIdentifier"] as? String == id else { return false }
                appName = (apps[0] as NSString).deletingPathExtension
                return true
            }
            guard !copies.isEmpty else { return nil }
            return Candidate(id: "app.codesignclone:\(id)", category: .apps,
                             title: String(localized: "\(appName) copies left after a crash"), paths: copies, safety: .safe,
                             method: .remove, detail: String(localized: "\(copies.count) copy(ies) of the app"),
                             group: String(localized: "Other caches"),
                             note: String(localized: "Copies of the app the browser makes while it runs and deletes when it quits. These were left by a crash. They share blocks with the app, so less may be freed."),
                             blockedBy: AppRef(name: appName, bundleIDs: [id], folders: copies), roots: [root], sizeIsEstimate: true)
        }
    }

    // MARK: Removed apps

    /// A bundle ID as apps name their folders: three or more parts (`com.vendor.App`), letters, digits, `-` and `_`.
    static func isBundleIDName(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count >= 3 && parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        } && parts[0].first?.isLetter == true
    }

    /// True when `id` may belong to one of `installed`: the same ID, a helper of an installed app
    /// (`com.vendor.App.helper`), or the start of an installed app's ID (`com.unity3d.UnityEditor` for
    /// `com.unity3d.UnityEditor5.x`). In doubt, the data is kept.
    static func belongs(_ id: String, to installed: Set<String>) -> Bool {
        if installed.contains(id) { return true }
        var parts = id.split(separator: ".")
        while parts.count > 2 {
            parts.removeLast()
            if installed.contains(parts.joined(separator: ".")) { return true }
        }
        return installed.contains { $0.hasPrefix(id) }
    }

    /// Launch agents and daemons that name an ID or a folder: their app's data is in use even without an app bundle.
    static func launchJobReferences(home: String) -> [String] {
        ["/Library/LaunchAgents", "/Library/LaunchDaemons", home + "/Library/LaunchAgents"].flatMap { dir in
            DiskUsage.entries(dir).filter { $0.hasSuffix(".plist") }.flatMap { name -> [String] in
                guard let plist = NSDictionary(contentsOfFile: dir + "/" + name) else { return [String((name as NSString).deletingPathExtension)] }
                let label = (plist["Label"] as? String).map { [$0] } ?? []
                let program = (plist["Program"] as? String).map { [$0] } ?? []
                return label + program + ((plist["ProgramArguments"] as? [String]) ?? [])
            }
        }
    }

    /// Library folders named by a bundle ID, left behind by apps that are gone: caches, logs, window state, web data and
    /// Application Support. Offered only when no installed or running app, helper or launch job claims the ID, and
    /// nothing in them changed for 30 days (an app on a disk that is not connected, or just removed and coming back,
    /// keeps them). Application Support holds data: those go to the Trash. Checked again at cleanup (`absentApp`).
    private func removedAppData(_ context: ScanContext, claimed: Set<String>) -> [Candidate] {
        let places: [(folder: String, suffix: String, safety: Safety)] = [
            ("Library/Caches", "", .safe), ("Library/Logs", "", .safe), ("Library/Saved Application State", ".savedState", .safe),
            ("Library/HTTPStorages", "", .review), ("Library/WebKit", "", .review), ("Library/Application Support", "", .caution),
        ]
        let owned = PackageCacheScanner.libraryCaches
        var found: [String: [(path: String, safety: Safety)]] = [:]
        for place in places {
            let root = context.path(place.folder)
            for name in DiskUsage.entries(root) where name.hasSuffix(place.suffix) {
                let id = String(name.dropLast(place.suffix.count))
                let path = root + "/" + name
                guard Self.isBundleIDName(id), !id.hasPrefix("com.apple."), !owned.contains(id), !claimed.contains(path),
                      !claimed.contains(where: { $0.hasPrefix(path + "/") }), let info = DiskUsage.info(path), !info.isSymlink
                else { continue }
                found[id, default: []].append((path, place.safety))
            }
        }
        guard !found.isEmpty else { return [] }
        let installed = InstalledApps.bundleIDs(home: context.home)
        let jobs = Self.launchJobReferences(home: context.home)
        let cutoff = context.now.addingTimeInterval(-30 * 86_400)
        return found.compactMap { id, entries in
            guard !Self.belongs(id, to: installed), !Self.isInstalled(bundleID: id, resolve: Self.launchServicesKnows),
                  !jobs.contains(where: { $0 == id || $0.hasPrefix(id + ".") || $0.contains("/" + id + "/") }),
                  !entries.contains(where: { Measure.changed($0.path, since: cutoff) }) else { return nil }
            let safety = entries.map(\.safety).max() ?? .review
            let paths = entries.map(\.path).sorted()
            return Candidate(id: "app.removed:\(id)", category: category, title: id, paths: paths, safety: safety,
                             detail: paths.map { DisplayPath.tilde(($0 as NSString).deletingLastPathComponent, home: context.home) }
                                .joined(separator: ", "),
                             group: String(localized: "Data of removed apps"),
                             note: safety == .caution
                                ? String(localized: "Left by an app that is no longer installed, untouched for 30 days. Includes its Application Support data: goes to the Trash.")
                                : String(localized: "Caches, logs and web data left by an app that is no longer installed, untouched for 30 days."),
                             blockedBy: AppRef(name: id, bundleIDs: [id]), roots: paths.map { ($0 as NSString).deletingLastPathComponent },
                             absentApp: id)
        }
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
                          paths: [movies + "/CacheClip"], safety: .review, group: String(localized: "Apps"),
                          note: String(localized: "Render cache, rebuilt when the timeline plays. Optimized media are kept there too: Resolve makes them again from the original footage, which takes a while."),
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
            let folder = caches + "/" + name
            if known, inUse[name] == nil {
                candidates.append(Candidate(id: "app.jetbrains.caches:\(name)", category: category,
                                            title: String(localized: "\(product) \(IDEDataDirs.version(of: name)) caches"),
                                            paths: [folder], safety: .caution, group: oldGroup,
                                            note: String(localized: "Caches of a version that is no longer installed, with its Local History (the changes it recorded in your files). Goes to the Trash."),
                                            badges: [oldBadge], roots: [caches]))
            } else {
                // When an installed IDE does not say which folder it uses, any JetBrains app may use this one.
                let ide = inUse[name]
                candidates.append(Candidate(id: "app.jetbrains.caches:\(name)", category: category,
                                            title: ide.map { String(localized: "\($0.name) caches") }
                                                ?? String(localized: "\(product) \(IDEDataDirs.version(of: name)) caches"),
                                            paths: IDEDataDirs.rebuiltCachePaths(folder), safety: .safe, group: "JetBrains",
                                            note: String(localized: "Indexes, rebuilt at the next start. Local History and the file system records it depends on stay."),
                                            blockedBy: AppRef(name: ide?.name ?? "JetBrains",
                                                              bundleIDs: ide.map { [$0.bundleID].compactMap { $0 } } ?? installed.compactMap(\.bundleID)),
                                            roots: [folder]))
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

    /// Builds JetBrains Toolbox kept after an update (`apps/<product>/ch-<n>/<build>`): all but the one `current`
    /// leads to and the newest. Plugin folders and other names stay.
    static func oldToolboxBuilds(channel: String, builds: [String], current: String?, modified: (String) -> Date) -> [String] {
        let candidates = builds.filter { name in
            name.first?.isNumber == true && !name.hasPrefix("plugins") && channel + "/" + name != current
        }
        let newest = candidates.max { modified($0) < modified($1) }
        return candidates.filter { $0 != newest }.sorted()
    }

    private func toolboxBuilds(_ context: ScanContext) -> [Candidate] {
        let apps = context.path("Library/Application Support/JetBrains/Toolbox/apps")
        let running = RunningProcesses.paths()
        var candidates: [Candidate] = []
        for product in Measure.subdirectories(apps) {
            for channel in Measure.subdirectories(product) where (channel as NSString).lastPathComponent.hasPrefix("ch-") {
                let link = channel + "/current"
                let current: String? = DiskUsage.info(link)?.isSymlink == true
                    ? (try? FileManager.default.destinationOfSymbolicLink(atPath: link)).map { DisplayPath.resolve($0, from: channel) }
                    : DiskUsage.isDirectory(link) ? link : nil
                let builds = Measure.subdirectories(channel).map { ($0 as NSString).lastPathComponent }
                let old = Self.oldToolboxBuilds(channel: channel, builds: builds, current: current) {
                    DiskUsage.info(channel + "/" + $0)?.modified ?? .distantPast
                }.filter { build in !running.contains { $0.hasPrefix(channel + "/" + build + "/") } }
                for build in old {
                    let name = (product as NSString).lastPathComponent
                    let path = channel + "/" + build
                    candidates.append(Candidate(id: "app.toolbox:\(path)", category: category, title: "\(name) \(build)",
                                                paths: [path], safety: .review, method: .remove,
                                                group: String(localized: "Old JetBrains versions"),
                                                note: String(localized: "A previous build JetBrains Toolbox keeps to roll back to. The build in use stays."),
                                                badges: [String(localized: "Old version")],
                                                blockedBy: AppRef(name: name, folders: [path]), roots: [channel]))
                }
            }
        }
        return candidates
    }

    /// Editors built on VS Code keep each extension version in its own folder; `extensions.json` lists the ones in use.
    /// `support` is the editor's folder in Application Support, where each profile lists its own extensions.
    static let editors: [(folder: String, name: String, bundleIDs: [String], support: String)] = [
        (".vscode", "Visual Studio Code", ["com.microsoft.VSCode"], "Code"),
        (".vscode-insiders", "VS Code Insiders", ["com.microsoft.VSCodeInsiders"], "Code - Insiders"),
        (".cursor", "Cursor", ["com.todesktop.230313mzl4w4u92"], "Cursor"),
        (".windsurf", "Windsurf", ["com.exafunction.windsurf"], "Windsurf"),
        (".antigravity", "Antigravity", ["com.google.antigravity"], "Antigravity"),
        (".vscode-oss", "VSCodium", ["com.vscodium"], "VSCodium"),
    ]

    /// Extension folders that neither `extensions.json` nor any profile's list names, plus those in `.obsolete` (removed,
    /// waiting for the editor to delete them) that no profile names. nil when a list cannot be read or the main one is
    /// empty: nothing can be told apart then.
    static func leftoverExtensions(folders: [String], extensionsJSON: Data, profiles: [Data] = [], obsolete: Data?) -> [String]? {
        guard let main = extensionReferences(extensionsJSON), !main.isEmpty else { return nil }
        var inProfiles: Set<String> = []
        for profile in profiles {
            guard let names = extensionReferences(profile) else { return nil }
            inProfiles.formUnion(names)
        }
        let removed = Set((((try? JSONSerialization.jsonObject(with: obsolete ?? Data())) as? [String: Any]) ?? [:]).keys)
        return folders.filter { !inProfiles.contains($0) && (!main.contains($0) || removed.contains($0)) }.sorted()
    }

    /// The extension folders a list names; nil when it cannot be read.
    private static func extensionReferences(_ json: Data) -> Set<String>? {
        guard let list = (try? JSONSerialization.jsonObject(with: json)) as? [[String: Any]] else { return nil }
        var referenced: Set<String> = []
        for entry in list {
            if let relative = entry["relativeLocation"] as? String { referenced.insert(relative) }
            if let location = entry["location"] as? [String: Any],
               let path = (location["path"] as? String) ?? (location["fsPath"] as? String) {
                referenced.insert((path as NSString).lastPathComponent)
            }
        }
        return referenced
    }

    private func editorExtensions(_ context: ScanContext) -> [Candidate] {
        Self.editors.compactMap { editor in
            let root = context.path(editor.folder + "/extensions")
            guard let json = FileManager.default.contents(atPath: root + "/extensions.json") else { return nil }
            let folders = Measure.subdirectories(root).map { ($0 as NSString).lastPathComponent }
            // A profile without a list of its own uses the main one.
            let profiles = Measure.subdirectories(context.path("Library/Application Support/\(editor.support)/User/profiles"))
                .map { $0 + "/extensions.json" }.filter(DiskUsage.exists).map { FileManager.default.contents(atPath: $0) ?? Data() }
            guard let leftovers = Self.leftoverExtensions(folders: folders, extensionsJSON: json, profiles: profiles,
                                                          obsolete: FileManager.default.contents(atPath: root + "/.obsolete")),
                  !leftovers.isEmpty else { return nil }
            return Candidate(id: "app.extensions:\(editor.folder)", category: category,
                             title: String(localized: "Old \(editor.name) extensions (\(leftovers.count))"),
                             paths: leftovers.map { root + "/" + $0 }, safety: .review, method: .remove,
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

    /// Containers that hold virtual machine disks or game libraries, not caches: never offered, even when their app
    /// is gone (it may come back, and the disks are the user's work).
    static let libraryContainers: Set<String> = ["com.utmapp.UTM", "com.isaacmarovitz.Whisky", "org.openemu.OpenEmu"]

    /// Sandboxed apps keep their data in `~/Library/Containers/<bundle ID>`, which stays after the app is deleted.
    /// Read only with Full Disk Access: macOS asks before an app reads another app's container.
    private func removedAppContainers(_ context: ScanContext) -> [Candidate] {
        guard context.fullDiskAccess else { return [] }
        let root = context.path("Library/Containers")
        return Measure.subdirectories(root).compactMap { path in
            let id = (path as NSString).lastPathComponent
            guard !id.hasPrefix("com.apple."), id.contains("."),
                  !Self.isInstalled(bundleID: id, resolve: Self.launchServicesKnows) else { return nil }
            // Just removed, or its app is on a disk that is not connected: not yet.
            guard !Measure.changed(path, since: context.now.addingTimeInterval(-30 * 86_400)) else { return nil }
            if Self.libraryContainers.contains(id) {
                return Candidate(id: "app.container:\(id)", category: category, title: id, paths: [path], safety: .review,
                                 method: .none, group: String(localized: "Containers of removed apps"),
                                 note: String(localized: "Holds virtual machines or games, not caches: MacDust leaves it alone. Reinstall the app to manage them."),
                                 roots: [root], minSize: 10_000_000)
            }
            return Candidate(id: "app.container:\(id)", category: category, title: id, paths: [path], safety: .caution,
                             group: String(localized: "Containers of removed apps"),
                             note: String(localized: "Data of an app that is no longer installed (or that sits on a disk that is not connected), untouched for 30 days. Goes to the Trash."),
                             roots: [root], minSize: 10_000_000, absentApp: id)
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
    /// `Service Worker/` and `DesktopProfile/<version>/`, and `CacheStorage` alone in `WebStorage/<n>/` (VS Code's
    /// webviews, where the rest is extension data). Never inside a cache, never elsewhere.
    static func chromiumCaches(in support: String) -> [String] {
        var found: [String] = []
        func visit(_ dir: String, depth: Int) {
            let parentName = (dir as NSString).lastPathComponent
            let inWebStorage = ((dir as NSString).deletingLastPathComponent as NSString).lastPathComponent == "WebStorage"
            for name in DiskUsage.entries(dir) {
                let path = dir + "/" + name
                guard DiskUsage.isDirectory(path) else { continue }
                if inWebStorage {
                    if name == "CacheStorage" { found.append(path) }
                    continue
                }
                if chromiumCacheNames.contains(name) {
                    found.append(path)
                    continue
                }
                guard depth < 3 else { continue }
                let isContainer = ["Default", "Partitions", "Service Worker", "DesktopProfile", "WebStorage"].contains(name)
                    || name.hasPrefix("Profile ")
                if isContainer || ["Partitions", "DesktopProfile", "WebStorage"].contains(parentName) {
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
        return Set(fromPackages).union(["huggingface", "whisper", "lm-studio", "codex-runtimes", "torch", "chrome-devtools-mcp", "deno"])
    }()

    /// Other cache folders over 20 MB in `~/Library/Caches` (Apple's own are left to macOS) and `~/.cache`.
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
        func isBundleLike(_ name: String) -> Bool { name.split(separator: ".").count >= 3 }
        func candidate(_ path: String, paths: [String]? = nil, root: String) -> Candidate {
            let name = (path as NSString).lastPathComponent
            return Candidate(id: "app.cache:\(path)", category: category, title: name, paths: paths ?? [path], safety: .review,
                             detail: DisplayPath.tilde(path), group: group,
                             note: String(localized: "A cache folder: its app rebuilds it. Check the name before deleting."),
                             blockedBy: isBundleLike(name) ? AppRef(name: name, bundleIDs: [name]) : nil, roots: [root],
                             minSize: 20_000_000)
        }
        func isFree(_ path: String) -> Bool {
            let name = (path as NSString).lastPathComponent
            return !claimed.contains(path) && !name.hasPrefix("com.apple.") && !IDEDataDirs.isIDEDataDir(name)
        }
        var candidates: [Candidate] = []
        for path in Measure.subdirectories(root) {
            let name = (path as NSString).lastPathComponent
            guard !owned.contains(name), isFree(path) else { continue }
            let holdsClaimed = claimed.contains { $0.hasPrefix(path + "/") }
            if holdsClaimed, isBundleLike(name) {
                // One app's folder, part of it listed elsewhere (its updates): the rest is one item, blocked by that app.
                let rest = DiskUsage.entries(path).map { path + "/" + $0 }
                    .filter { entry in !claimed.contains { $0 == entry || $0.hasPrefix(entry + "/") } }
                if !rest.isEmpty { candidates.append(candidate(path, paths: rest.sorted(), root: path)) }
            } else if holdsClaimed || Self.vendorFolders.contains(name) {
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
