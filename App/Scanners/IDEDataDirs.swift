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
}
