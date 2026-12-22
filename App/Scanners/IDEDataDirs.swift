import Foundation

/// IntelliJ-based IDEs (Android Studio, IntelliJ IDEA, PyCharm…) keep their caches, settings and logs in one folder
/// per version, named by the app's `dataDirectoryName` (`AndroidStudio2024.2`, `IntelliJIdea2025.1`).
/// The folders of versions that are no longer installed stay behind after each update.
nonisolated enum IDEDataDirs {
    struct Installed: Sendable, Hashable {
        let app: String
        let bundleID: String?
        let name: String
        /// nil when the app has no `product-info.json`: its folders cannot be told apart.
        let dataDirectory: String?
    }

    /// `AndroidStudio2024.2`, `AndroidStudioPreview2025.1`, `AndroidStudio4.2`, `PyCharmCE2024.3`: letters, then a
    /// dotted version.
    static func isIDEDataDir(_ name: String) -> Bool {
        let letters = name.prefix { $0.isLetter }
        let version = name.dropFirst(letters.count)
        guard !letters.isEmpty, let first = version.first, first.isNumber, version.contains(".") else { return false }
        return version.allSatisfy { $0.isNumber || $0 == "." }
    }

    /// What an IDE rebuilds alone in the cache folder of a version in use: indexes, the embedded browser's cache, the
    /// build server's. Not `caches`: it holds the IDE's file system records, and when their timestamp changes the IDE
    /// deletes its Local History (`ChangeListStorageImpl.initStorage`), the changes it recorded in the user's files. The
    /// other folders hold task contexts, coverage runs and more: they stay.
    static let rebuiltCaches = ["compile-server", "index", "jcef_cache"]

    static func rebuiltCachePaths(_ folder: String) -> [String] { rebuiltCaches.map { folder + "/" + $0 } }

    /// The version part of a data folder name: `AndroidStudio2024.2` → `2024.2`.
    static func version(of name: String) -> String {
        String(name.drop { $0.isLetter })
    }

    /// `dataDirectoryName` from an IDE's `product-info.json`.
    static func dataDirectoryName(productInfo data: Data) -> String? {
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return json?["dataDirectoryName"] as? String
    }

    /// IDE apps in /Applications, ~/Applications (and one folder down, as JetBrains Toolbox may place them) and
    /// Toolbox's own app folder.
    static func installed(home: String) -> [Installed] {
        var apps = InstalledApps.paths(home: home)
        apps += findApps(in: home + "/Library/Application Support/JetBrains/Toolbox/apps", depth: 5)
        return apps.compactMap { path in
            let resources = path + "/Contents/Resources/product-info.json"
            let plist = NSDictionary(contentsOfFile: path + "/Contents/Info.plist")
            let bundleID = plist?["CFBundleIdentifier"] as? String
            let hasProductInfo = FileManager.default.fileExists(atPath: resources)
            guard hasProductInfo || isIntelliJ(bundleID) else { return nil }
            let data = FileManager.default.contents(atPath: resources) ?? Data()
            return Installed(app: path, bundleID: bundleID,
                             name: ((path as NSString).lastPathComponent as NSString).deletingPathExtension,
                             dataDirectory: dataDirectoryName(productInfo: data))
        }
    }

    private static func isIntelliJ(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return bundleID.hasPrefix("com.jetbrains.") && bundleID != "com.jetbrains.toolbox"
            || bundleID.hasPrefix("com.google.android.studio")
    }

    private static func findApps(in dir: String, depth: Int) -> [String] {
        guard depth > 0 else { return [] }
        return DiskUsage.entries(dir).flatMap { name -> [String] in
            let path = dir + "/" + name
            if name.hasSuffix(".app") { return [path] }
            return DiskUsage.isDirectory(path) ? findApps(in: path, depth: depth - 1) : []
        }
    }
}

/// App bundles in /Applications and ~/Applications, and one folder down (`/Applications/Utilities`, Toolbox folders).
nonisolated enum InstalledApps {
    static func paths(home: String) -> [String] {
        var apps: [String] = []
        for root in ["/Applications", home + "/Applications"] {
            for name in DiskUsage.entries(root) {
                let path = root + "/" + name
                if name.hasSuffix(".app") { apps.append(path) } else if DiskUsage.isDirectory(path) {
                    apps += DiskUsage.entries(path).filter { $0.hasSuffix(".app") }.map { path + "/" + $0 }
                }
            }
        }
        return apps
    }

    /// Bundle IDs of the apps on this Mac: in the Applications folders (four levels down, for suites such as
    /// `/Applications/Unity/Hub/Editor/<version>/Unity.app`), and those Spotlight knows elsewhere, and the running ones.
    static func bundleIDs(home: String) -> Set<String> {
        var bundles: [String] = []
        func visit(_ dir: String, depth: Int) {
            for name in DiskUsage.entries(dir) where !name.hasPrefix(".") {
                let path = dir + "/" + name
                if name.hasSuffix(".app") { bundles.append(path) } else if depth < 4, let info = DiskUsage.info(path),
                    info.isDirectory, !info.isSymlink, (name as NSString).pathExtension.isEmpty {
                    visit(path, depth: depth + 1)
                }
            }
        }
        for root in ["/Applications", home + "/Applications"] { visit(root, depth: 1) }
        let spotlight = Process()
        spotlight.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        spotlight.arguments = ["-0", "kMDItemContentType == 'com.apple.application-bundle'"]
        let pipe = Pipe()
        spotlight.standardOutput = pipe
        spotlight.standardError = FileHandle.nullDevice
        if (try? spotlight.run()) != nil {
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            spotlight.waitUntilExit()
            bundles += String(decoding: data, as: UTF8.self).split(separator: "\0").map(String.init)
        }
        bundles += RunningProcesses.paths().compactMap { path in path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" } }
        return Set(bundles.compactMap { NSDictionary(contentsOfFile: $0 + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String })
    }
}
