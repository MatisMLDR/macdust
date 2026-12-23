import Foundation

nonisolated struct XcodeScanner: CategoryScanner {
    let category = CategoryID.xcode
    static let xcodeApp = AppRef(name: "Xcode", bundleIDs: ["com.apple.dt.Xcode"])

    func scan(_ context: ScanContext) async -> ScanReport {
        let xcode = context.path("Library/Developer/Xcode")
        // The compiler caches exist with the Command Line Tools alone.
        let compiler = Self.compilerTempFiles(context)
        guard DiskUsage.isDirectory(xcode) || ToolLocator.activeXcode() != nil else {
            return ScanReport(items: await Measure.items(compiler))
        }
        let locations = Self.locations(context)
        var candidates: [Candidate] = compiler
        for root in locations.derivedData { candidates += await derivedData(root, context: context) }
        candidates += deviceSupport(xcode)
        for root in locations.archives { candidates += archives(root) }
        candidates += caches(context)
        candidates += deviceSets(context)
        candidates += developerDiskImages()
        candidates += await components()
        candidates += oldXcodes()
        return ScanReport(items: await Measure.items(candidates))
    }

    /// Compilers that read and write the module cache while they run.
    static let compilerProcesses = ["clang", "clangd", "swift-frontend", "swiftc", "swift-build", "sourcekit-lsp",
                                    "SourceKitService", "xcodebuild", "XCBBuildService", "SWBBuildService"]

    /// In the user's cache and temp folders (`/private/var/folders/…`): the clang/Swift module cache of builds made
    /// outside Xcode (swift build, swiftc, clangd, SourceKit-LSP), and recordings Instruments left when it quit without
    /// saving them (a day old at least). `PathGuard.isAllowedTemp` allows these and nothing else there.
    static func compilerTempFiles(_ context: ScanContext, system: PathGuard.SystemTemp? = .current) -> [Candidate] {
        guard let system else { return [] }
        let clang = system.cache + "/clang"
        let dayAgo = context.now.addingTimeInterval(-86_400)
        let traces = DiskUsage.entries(system.temp).map { system.temp + "/" + $0 }.filter { path in
            guard PathGuard.isAllowedTemp(path, root: system.temp, in: system), let info = DiskUsage.info(path) else { return false }
            return !info.isDirectory && !info.isSymlink && info.modified < dayAgo
        }
        return [
            Candidate(id: "xcode.clang", category: .xcode, title: String(localized: "Clang and Swift module cache"),
                      paths: DiskUsage.entries(clang).map { clang + "/" + $0 }, safety: .safe, method: .remove,
                      detail: String(localized: "Builds outside Xcode (swift build, swiftc, SourceKit-LSP)"),
                      section: .xcodeCaches,
                      note: String(localized: "Precompiled modules, rebuilt by the next compile. Waits while a compiler or Xcode runs."),
                      blockedBy: AppRef(name: "Xcode", bundleIDs: ["com.apple.dt.Xcode"], processNames: compilerProcesses),
                      roots: [clang]),
            Candidate(id: "xcode.instruments", category: .xcode, title: String(localized: "Unsaved Instruments recordings"),
                      paths: traces, safety: .review, method: .remove,
                      detail: String(localized: "\(traces.count) recording(s) in the temporary folder"), section: .xcodeLogs,
                      note: String(localized: "Traces Instruments kept for documents closed without saving, at least a day old."),
                      blockedBy: AppRef(name: "Instruments", bundleIDs: ["com.apple.dt.Instruments"], processNames: ["xctrace"]),
                      roots: [system.temp]),
        ]
    }

    /// DerivedData and Archives folders: the defaults, and the ones chosen in Xcode's Locations settings when they are
    /// in the home folder.
    static func locations(_ context: ScanContext, preference: (String) -> String? = xcodePreference)
        -> (derivedData: [String], archives: [String]) {
        let xcode = context.path("Library/Developer/Xcode")
        func custom(_ key: String) -> [String] {
            guard var value = preference(key), !value.isEmpty else { return [] }
            if value == "~" || value.hasPrefix("~/") { value = context.home + value.dropFirst() }
            while value.count > 1, value.hasSuffix("/") { value.removeLast() }
            guard PathGuard.isValidRoot(value, home: context.home), canCheck(value, context: context) else { return [] }
            return [value]
        }
        func unique(_ paths: [String]) -> [String] { paths.reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
        return (unique([xcode + "/DerivedData"] + custom("IDECustomDerivedDataLocation")),
                unique([xcode + "/Archives"] + custom("IDECustomDistributionArchivesLocation")))
    }

    static func xcodePreference(_ key: String) -> String? {
        CFPreferencesCopyAppValue(key as CFString, "com.apple.dt.Xcode" as CFString) as? String
    }

    /// DerivedData's shared folders, by what they hold.
    static let derivedDataTitles: [String: String] = [
        "ModuleCache.noindex": String(localized: "Module cache"),
        "SDKExplicitPrecompiledModules": String(localized: "Precompiled SDK modules"),
        "SymbolCache.noindex": String(localized: "Symbol cache"),
        "SDKStatCaches.noindex": String(localized: "SDK stat cache"),
        "CompilationCache.noindex": String(localized: "Compilation cache"),
    ]

    /// A project's DerivedData folder, part by part: `Build` (products and intermediates), `Index.noindex`,
    /// `SourcePackages` (Swift packages checked out), `Logs`.
    static func derivedDataPart(_ name: String) -> String {
        switch name {
        case "Build": String(localized: "Build")
        case "Index.noindex", "Index": String(localized: "Index")
        case "SourcePackages": String(localized: "Packages")
        case "Logs": String(localized: "Logs")
        default: String(localized: "Other")
        }
    }

    /// Each folder is measured part by part (in parallel), so its note says what takes the space.
    private func derivedData(_ root: String, context: ScanContext) async -> [Candidate] {
        // A folder chosen in Xcode's settings may hold other things: only what Xcode writes there is taken
        // (a project's folder has an info.plist). Its items carry its path in their ID.
        let isDefault = root == context.path("Library/Developer/Xcode/DerivedData")
        let scope = isDefault ? "" : root + ":"
        let folders = Measure.subdirectories(root).filter { path in
            isDefault || Self.derivedDataTitles[(path as NSString).lastPathComponent] != nil
                || DiskUsage.exists(path + "/info.plist")
        }
        let parts = await Parallel.map(folders) { folder -> [(String, Int64)] in
            DiskUsage.entries(folder).map { name in (Self.derivedDataPart(name), DiskUsage.measure(folder + "/" + name)?.exclusive ?? 0) }
        }
        return zip(folders, parts).map { path, parts in
            let name = (path as NSString).lastPathComponent
            let info = Self.derivedDataInfo(path + "/info.plist")
            var badges: [String] = []
            var detail = DisplayPath.tilde(path)
            var title = Self.derivedDataTitles[name] ?? Self.projectName(fromDerivedDataFolder: name)
            var section = Self.derivedDataTitles[name] == nil ? ItemSection.xcodeBuilds : .xcodeCaches
            if let workspace = info.workspacePath {
                detail = DisplayPath.tilde(workspace)
                title = ((workspace as NSString).lastPathComponent as NSString).deletingPathExtension
                if Self.canCheck(workspace, context: context), !DiskUsage.exists(workspace) {
                    badges.append(String(localized: "Project gone"))
                    section = .xcodeGone
                }
            }
            var note = String(localized: "Xcode rebuilds it at the next build.")
            let sizes = Dictionary(parts, uniquingKeysWith: +).filter { $0.value >= 1_000_000 }.sorted { $0.value > $1.value }
            if sizes.count > 1 || (sizes.first.map { $0.key != String(localized: "Other") } ?? false) {
                note = sizes.map { "\($0.key) \(Bytes.format($0.value))" }.joined(separator: " · ") + ". " + note
            }
            return Candidate(id: "xcode.derived:\(scope)\(name)", category: category, title: title, paths: [path],
                             safety: .safe, detail: detail, section: section, note: note, badges: badges,
                             blockedBy: AppRef(name: title, folders: [path]),
                             roots: [root], lastUsed: info.lastAccessed, knownSize: parts.reduce(0) { $0 + $1.1 })
        }
    }

    /// Folders macOS guards (Documents, Desktop, Downloads) are checked only with Full Disk Access: otherwise the
    /// check would trigger a privacy prompt.
    static func canCheck(_ path: String, context: ScanContext) -> Bool {
        let guarded = ["Documents", "Desktop", "Downloads"].map { context.path($0) + "/" }
        return context.fullDiskAccess || !guarded.contains(where: path.hasPrefix)
    }

    /// Simulator device sets that Xcode keeps apart: SwiftUI previews and playgrounds. Emptied with simctl.
    private func deviceSets(_ context: ScanContext) -> [Candidate] {
        let previews = context.path("Library/Developer/Xcode/UserData/Previews")
        let playgrounds = context.path("Library/Developer/XCPGDevices")
        return [
            Candidate(id: "xcode.cache:Library/Developer/Xcode/UserData/Previews", category: category,
                      title: String(localized: "SwiftUI previews"), paths: [previews], safety: .safe,
                      method: .commands([Command("xcrun", ["simctl", "--set", "previews", "delete", "all"])]),
                      section: .xcodeCaches,
                      note: String(localized: "Simulators that run SwiftUI previews. Xcode makes them again at the next preview."),
                      blockedBy: Self.xcodeApp),
            Candidate(id: "xcode.cache:Library/Developer/XCPGDevices", category: category,
                      title: String(localized: "Playground devices"), paths: [playgrounds], safety: .safe,
                      method: .commands([Command("xcrun", ["simctl", "--set", playgrounds, "delete", "all"])]),
                      section: .xcodeCaches,
                      note: String(localized: "Simulators that run playgrounds. Xcode makes them again when a playground runs."),
                      blockedBy: Self.xcodeApp),
        ]
    }

    /// Developer disk images mounted on devices to debug them, kept in /Library/Developer/DeveloperDiskImages.
    private func developerDiskImages() -> [Candidate] {
        let root = "/Library/Developer/DeveloperDiskImages"
        guard DiskUsage.isDirectory(root) else { return [] }
        return [Candidate(id: "xcode.ddis", category: category, title: String(localized: "Developer disk images"),
                          paths: Measure.subdirectories(root), safety: .review,
                          method: .commands([Command("xcrun", ["devicectl", "manage", "ddis", "clean"])]),
                          detail: root, section: .xcodeDevices,
                          note: String(localized: "Mounted on a device to run and debug apps. Xcode downloads them again when a device connects (devicectl manage ddis update)."),
                          blockedBy: Self.xcodeApp)]
    }

    /// `xcodebuild -showComponent <name> -json`: `{"status": "installed", "assetPath": "…/x.asset/AssetData", …}`.
    static func componentInfo(_ json: String) -> (installed: Bool, assetPath: String?, version: String?) {
        let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
        return ((object["status"] as? String) == "installed", object["assetPath"] as? String, object["buildVersion"] as? String)
    }

    /// Components Xcode downloads on demand, deleted with `xcodebuild -deleteComponent`.
    private func components() async -> [Candidate] {
        guard await ToolLocator.xcodeIsReady() else { return [] }
        let specs: [(String, String, String)] = [
            ("metaltoolchain", String(localized: "Metal toolchain"),
             String(localized: "Compiles Metal shaders (.metal files). An app that has some cannot build until it is downloaded again (Xcode > Settings > Components, or xcodebuild -downloadComponent metaltoolchain).")),
            ("devicesupport", String(localized: "Device support component"),
             String(localized: "Support for newer device OS versions. Downloaded again by Xcode when a device needs it.")),
        ]
        var candidates: [Candidate] = []
        for (name, title, note) in specs {
            let result = await Shell.run("xcodebuild", ["-showComponent", name, "-json"], timeout: 60)
            let info = Self.componentInfo(result.stdout)
            guard info.installed, let asset = info.assetPath else { continue }
            // The `.asset` folder holds the component; `AssetData` is inside it.
            let folder = asset.hasSuffix("/AssetData") ? (asset as NSString).deletingLastPathComponent : asset
            candidates.append(Candidate(id: "xcode.component:\(name)", category: category,
                                        title: title + (info.version.map { " (\($0))" } ?? ""), paths: [folder],
                                        safety: .review, method: .commands([Command("xcodebuild", ["-deleteComponent", name])]),
                                        section: .xcodeComponents, note: note, blockedBy: Self.xcodeApp))
        }
        return candidates
    }

    /// `Mixette-abcdefghijklmnop` → `Mixette`
    static func projectName(fromDerivedDataFolder name: String) -> String {
        guard let dash = name.lastIndex(of: "-"), name.distance(from: dash, to: name.endIndex) > 10 else { return name }
        return String(name[..<dash])
    }

    static func derivedDataInfo(_ plistPath: String) -> (workspacePath: String?, lastAccessed: Date?) {
        guard let data = FileManager.default.contents(atPath: plistPath),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return (nil, nil) }
        return (plist["WorkspacePath"] as? String, plist["LastAccessedDate"] as? Date)
    }

    private func deviceSupport(_ xcode: String) -> [Candidate] {
        let platforms = ["iOS", "watchOS", "tvOS", "visionOS", "macOS"]
        return platforms.flatMap { platform -> [Candidate] in
            let root = xcode + "/\(platform) DeviceSupport"
            let versions = Measure.subdirectories(root)
            // `iPhone16,2 27.2 (24B119)`: the newest folder of each device model is marked.
            let byModel = Dictionary(grouping: versions) { Self.deviceModel(fromSupportFolder: ($0 as NSString).lastPathComponent) }
            let newestByModel = byModel.mapValues { group in
                group.max { (DiskUsage.info($0)?.modified ?? .distantPast) < (DiskUsage.info($1)?.modified ?? .distantPast) }
            }
            return versions.map { path in
                let newest = newestByModel[Self.deviceModel(fromSupportFolder: (path as NSString).lastPathComponent)] ?? nil
                return Candidate(id: "xcode.devicesupport:\(platform):\((path as NSString).lastPathComponent)", category: category,
                                 title: "\(platform) \((path as NSString).lastPathComponent)", paths: [path], safety: .review,
                                 section: .xcodeDevices,
                                 note: String(localized: "Symbols copied from a connected device. Xcode copies them again the next time that device is plugged in."),
                                 badges: path == newest ? [String(localized: "Most recent")] : [], roots: [root])
            }
        }
    }

    /// `iPhone16,2 27.2 (24B119)` → `iPhone16,2`; older folders (`17.4 (21E219)`) have no model.
    static func deviceModel(fromSupportFolder name: String) -> String {
        let first = name.split(separator: " ").first.map(String.init) ?? ""
        return first.contains(",") ? first : ""
    }

    private func archives(_ root: String) -> [Candidate] {
        let found = Measure.subdirectories(root).flatMap { day in
            Measure.subdirectories(day).filter { $0.hasSuffix(".xcarchive") }
                .map { (path: $0, info: Self.archiveInfo($0 + "/Info.plist")) }
        }
        let latest = Self.latestArchives(found)
        return found.map { path, info in
            Candidate(id: "xcode.archive:\(path)", category: category, title: Self.archiveTitle(path, info), paths: [path], safety: .caution,
                      section: latest.contains(path) ? .xcodeArchives : .xcodeOldArchives,
                      note: String(localized: "Holds the dSYMs needed to read crash reports of that build. Goes to the Trash."),
                      roots: [root], lastUsed: info.date)
        }
    }

    struct ArchiveInfo: Sendable {
        var name: String?
        var bundleID: String?
        var version: String?
        var build: String?
        var date: Date?
    }

    static func archiveInfo(_ plistPath: String) -> ArchiveInfo {
        guard let data = FileManager.default.contents(atPath: plistPath),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return ArchiveInfo() }
        let app = plist["ApplicationProperties"] as? [String: Any]
        return ArchiveInfo(name: plist["Name"] as? String, bundleID: app?["CFBundleIdentifier"] as? String,
                           version: app?["CFBundleShortVersionString"] as? String, build: app?["CFBundleVersion"] as? String,
                           date: plist["CreationDate"] as? Date)
    }

    /// The most recent archive of each app. The iOS and Mac versions of an app may share a bundle ID: the scheme's name
    /// tells them apart. An archive that does not say its app or its date counts as the latest: unknown means keep.
    static func latestArchives(_ archives: [(path: String, info: ArchiveInfo)]) -> Set<String> {
        let byApp = Dictionary(grouping: archives) { archive in
            archive.info.date == nil ? archive.path : archive.info.bundleID.map { $0 + "|" + (archive.info.name ?? "") } ?? archive.path
        }
        return Set(byApp.values.compactMap { group in
            group.max { ($0.info.date ?? .distantPast, $0.path) < ($1.info.date ?? .distantPast, $1.path) }?.path
        })
    }

    /// `Heal 1.5.3 (1350)`; the file's own name when it says something else than the scheme (`Oversteer 1.0.0 (3)`, whose
    /// scheme is `Unity-iPhone`).
    static func archiveTitle(_ path: String, _ info: ArchiveInfo) -> String {
        let file = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        guard let name = info.name, file.hasPrefix(name) else { return file }
        return [name, info.version, info.build.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")
    }

    private func caches(_ context: ScanContext) -> [Candidate] {
        // Xcode 26 writes device logs to DeviceLogs; older versions to "iOS Device Logs".
        let deviceLogs = Candidate(id: "xcode.cache:Library/Developer/Xcode/iOS Device Logs", category: category,
                                   title: String(localized: "iOS device logs"),
                                   paths: ["Library/Developer/Xcode/DeviceLogs", "Library/Developer/Xcode/iOS Device Logs"]
                                       .map(context.path),
                                   safety: .review, section: .xcodeLogs,
                                   note: String(localized: "Crash and diagnostic logs copied from your devices for the Organizer. Those the devices no longer keep are lost."),
                                   blockedBy: Self.xcodeApp,
                                   roots: [context.path("Library/Developer/Xcode")])
        let entries: [(String, String, String, Safety)] = [
            ("Library/Caches/com.apple.dt.Xcode", String(localized: "Xcode cache"), "Library/Caches", .safe),
            ("Library/Caches/com.apple.dt.xcodebuild", String(localized: "xcodebuild cache"), "Library/Caches", .safe),
            ("Library/Developer/Xcode/DocumentationCache", String(localized: "Documentation cache"),
             "Library/Developer/Xcode", .safe),
            ("Library/Developer/Xcode/Products", String(localized: "Exported products"), "Library/Developer/Xcode", .review),
            ("Library/Developer/Xcode/UserData/IB Support", String(localized: "Interface Builder cache"),
             "Library/Developer/Xcode/UserData", .safe),
        ]
        return [deviceLogs] + entries.map { relative, title, root, safety in
            Candidate(id: "xcode.cache:\(relative)", category: category, title: title,
                      paths: [context.path(relative)], safety: safety, section: safety == .safe ? .xcodeCaches : .xcodeLogs,
                      note: String(localized: "Rebuilt by Xcode when needed."), blockedBy: Self.xcodeApp,
                      roots: [context.path(root)])
        }
    }

    /// Copies such as `/Applications/Xcode-26.4.app` other than the one in use.
    private func oldXcodes() -> [Candidate] {
        let active = ToolLocator.activeXcode()
        // By bundle ID, not name: Xcodes.app (a version manager) starts with "Xcode" too.
        return DiskUsage.entries("/Applications")
            .filter { $0.hasPrefix("Xcode") && $0.hasSuffix(".app") }
            .map { "/Applications/" + $0 }
            .filter { $0 != active && Bundle(path: $0)?.bundleIdentifier == "com.apple.dt.Xcode" }
            .map { path in
                let version = Bundle(path: path)?.infoDictionary?["CFBundleShortVersionString"] as? String
                return Candidate(id: "xcode.app:\(path)", category: category,
                                 title: ((path as NSString).lastPathComponent as NSString).deletingPathExtension
                                    + (version.map { " (\($0))" } ?? ""),
                                 paths: [path], safety: .caution, section: .xcodeCopies,
                                 note: String(localized: "Not the Xcode in use. Goes to the Trash."),
                                 blockedBy: Self.xcodeApp, roots: ["/Applications"])
            }
    }
}
