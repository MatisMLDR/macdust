import Foundation

/// Build folders recognised by what they hold: a script gives them any name (`xcodebuild -derivedDataPath
/// Builds/DerivedData-iOS`) and puts them beside files of the user's, so neither the name nor the parent tells.
nonisolated enum BuildSignature {
    /// All that Xcode and xcodebuild write at the top of a DerivedData folder.
    static let derivedDataEntries: Set<String> = ["Build", "Index.noindex", "Index", "Logs", "SourcePackages", "TestResults", "info.plist",
                                                  "ModuleCache.noindex", "SDKExplicitPrecompiledModules", "SDKStatCaches.noindex",
                                                  "CompilationCache.noindex", "SymbolCache.noindex", ".DS_Store"]

    /// Nothing at the top of `path` but what Xcode writes there. An unknown name (`ipa`, `screenshots`) may be the user's.
    static func holdsOnlyXcodeFiles(_ path: String) -> Bool {
        let entries = DiskUsage.entries(path)
        return !entries.isEmpty && entries.allSatisfy(derivedDataEntries.contains)
    }

    /// A DerivedData folder, whatever its name. `xcodebuild -derivedDataPath .` turns the project's own folder into one:
    /// the other files there rule it out.
    static func isDerivedData(_ path: String) -> Bool {
        DiskUsage.isDirectory(path + "/Build/Intermediates.noindex") && holdsOnlyXcodeFiles(path)
            && XcodeScanner.derivedDataInfo(path + "/info.plist").workspacePath != nil
    }

    static let unityProject = "Unity-iPhone.xcodeproj"

    /// The Xcode project Unity writes for iOS, inside the Unity project that can write it again. One found alone may be
    /// all its owner has.
    static func isUnityExport(_ path: String, scanRoot: String) -> Bool {
        guard [unityProject, "Classes", "Data", "Libraries"].allSatisfy({ DiskUsage.isDirectory(path + "/" + $0) }) else { return false }
        var folder = (path as NSString).deletingLastPathComponent
        while folder == scanRoot || folder.hasPrefix(scanRoot + "/") {
            if DiskUsage.exists(folder + "/ProjectSettings/ProjectVersion.txt"), DiskUsage.isDirectory(folder + "/Assets") { return true }
            folder = (folder as NSString).deletingLastPathComponent
        }
        return false
    }
}
