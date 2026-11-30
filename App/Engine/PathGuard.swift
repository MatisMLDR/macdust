import Foundation

/// Pure rules deciding whether a path may be deleted. Free of file system access,
/// so `Tests/run.sh` checks them alone. `Cleaner` adds the file system checks.
nonisolated enum PathGuard {
    enum Verdict: Equatable, Sendable {
        case allowed
        case refused(String)
    }

    /// The user's own folders under `/private/var/folders` (`getconf DARWIN_USER_CACHE_DIR`, `DARWIN_USER_TEMP_DIR`,
    /// and `X` beside them, where macOS keeps code-signing copies), real paths without the final slash.
    struct SystemTemp: Equatable, Sendable {
        let cache: String
        let temp: String
        let codeSign: String

        static let current: SystemTemp? = {
            func folder(_ name: Int32) -> String? {
                var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
                guard confstr(name, &buffer, buffer.count) > 0, let real = realpath(buffer, nil) else { return nil }
                defer { free(real) }
                return String(cString: real)
            }
            guard let cache = folder(_CS_DARWIN_USER_CACHE_DIR), let temp = folder(_CS_DARWIN_USER_TEMP_DIR),
                  cache.hasPrefix("/private/var/folders/") else { return nil }
            return SystemTemp(cache: cache, temp: temp, codeSign: (temp as NSString).deletingLastPathComponent + "/X")
        }()
    }

    /// What MacDust may delete under `/private/var/folders`, and nothing else there (Metro's cache, other temporary
    /// files): unsaved Instruments recordings right in the temp folder, the clang/Swift module cache, Metal shader caches
    /// (`<cache>/com.apple.metal`, `<cache>/<app>/com.apple.metal[fe]`, `gpuarchiver`), and the copies Chromium browsers
    /// leave for code signing (`X/<id>.code_sign_clone/code_sign_clone.*`). `root` is the item's root holding `path`.
    static func isAllowedTemp(_ path: String, root: String, in system: SystemTemp) -> Bool {
        guard path.hasPrefix(root + "/") else { return false }
        let inner = path.dropFirst(root.count + 1).split(separator: "/", omittingEmptySubsequences: false)
        let parent = (root as NSString).deletingLastPathComponent
        let name = (root as NSString).lastPathComponent
        if root == system.temp {
            guard inner.count == 1, let file = inner.first, file.hasPrefix("instruments"), file.hasSuffix(".ktrace") else { return false }
            let middle = file.dropFirst("instruments".count).dropLast(".ktrace".count)
            return (1...64).contains(middle.count) && middle.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        }
        if root == system.cache + "/clang" || root == system.cache + "/com.apple.metal" { return true }
        let metal: Set<String> = ["com.apple.metal", "com.apple.metalfe", "com.apple.gpuarchiver"]
        if metal.contains(name), (parent as NSString).deletingLastPathComponent == system.cache {
            return !(parent as NSString).lastPathComponent.contains("endpointsecurity")
        }
        if parent == system.codeSign, name.hasSuffix(".code_sign_clone"), name.count > ".code_sign_clone".count {
            return inner.first?.hasPrefix("code_sign_clone.") == true
        }
        return false
    }

    static func check(_ path: String, roots: [String], home: String, systemTemp: SystemTemp? = .current) -> Verdict {
        guard path.hasPrefix("/") else { return .refused("not an absolute path") }
        guard isStandard(path) else { return .refused("not a standard path") }
        let components = path.split(separator: "/").map(String.init)
        if components.contains(where: { $0.lowercased() == ".git" }) { return .refused("inside a Git folder") }
        if isProtected(path, home: home) { return .refused("protected folder") }
        if path.hasPrefix(home + "/.claude/projects/"), components.contains("memory") {
            return .refused("Claude Code memory")
        }
        if touchesClaudeProject(components) { return .refused("Claude Code memory") }
        guard isAllowedApplication(path) else { return .refused("an application MacDust does not offer") }
        let validRoots = roots.filter { isValidRoot($0, home: home) }
        if validRoots.contains(where: { path.hasPrefix($0 + "/") }) { return .allowed }
        if let systemTemp, roots.contains(where: { isStandard($0) && isAllowedTemp(path, root: $0, in: systemTemp) }) {
            return .allowed
        }
        return .refused("outside the folders this item may touch")
    }

    /// Any Claude Code config folder (`~/.claude`, or another one given by `CLAUDE_CONFIG_DIR`) keeps a project's
    /// memory in `projects/-Users-…/memory`: never that folder or what is inside, never the project folder itself.
    static func touchesClaudeProject(_ components: [String]) -> Bool {
        for index in components.indices where components[index] == "projects" {
            guard index + 1 < components.count, components[index + 1].hasPrefix("-") else { continue }
            if index + 2 == components.count || components[index + 2] == "memory" { return true }
        }
        return false
    }

    /// Absolute, no `.`/`..`/empty component, no trailing slash.
    static func isStandard(_ path: String) -> Bool {
        guard path.count > 1, !path.hasSuffix("/") else { return false }
        return !path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
            .contains { $0.isEmpty || $0 == "." || $0 == ".." }
    }

    /// Folders that are never deleted themselves.
    static func protectedPaths(home: String) -> Set<String> {
        let system = ["/", "/Applications", "/Library", "/System", "/Users", "/Volumes", "/private", "/usr",
                      "/bin", "/sbin", "/opt", "/opt/homebrew", "/etc", "/var", "/tmp", "/private/tmp", "/private/var"]
        let user = ["", "/Library", "/Library/Caches", "/Library/Application Support", "/Library/Developer",
                    "/Library/Developer/Xcode", "/Library/Developer/CoreSimulator", "/Library/Containers",
                    "/Library/Group Containers", "/Library/Logs", "/Library/Preferences", "/Documents", "/Desktop",
                    "/Downloads", "/Developer", "/Movies", "/Music", "/Pictures", "/Public", "/.Trash", "/.ssh",
                    "/.config", "/.claude", "/.claude/projects", "/.codex", "/.cache", "/.npm", "/.android",
                    "/.gradle", "/.cargo", "/go", "/.nvm", "/.ollama"]
        return Set(system + user.map { home + $0 })
    }

    /// Trees never entered at all. Pictures, Music and Movies hold the user's libraries: MacDust takes nothing there
    /// but DaVinci Resolve's render cache (`allowedInProtected`).
    static func protectedPrefixes(home: String) -> [String] {
        ["/System/", "/usr/", "/bin/", "/sbin/", "/private/etc/", "/Library/",
         home + "/.ssh/", home + "/.gnupg/", home + "/Library/Keychains/", home + "/Library/Mobile Documents/",
         home + "/Library/Mail/", home + "/Library/Messages/", home + "/Library/Photos/",
         home + "/Library/Preferences/", home + "/Documents/", home + "/Desktop/", home + "/Pictures/", home + "/Music/",
         home + "/Movies/"]
    }

    /// The exceptions inside a protected tree.
    static func allowedInProtected(home: String) -> [String] { [home + "/Movies/CacheClip"] }

    /// Bundles that are a user's library or project, wherever they are: never inside one.
    static let libraryExtensions: Set<String> = ["photoslibrary", "photolibrary", "musiclibrary", "tvlibrary", "fcpbundle",
                                                 "imovielibrary", "logicx", "band", "aplibrary", "migratedphotolibrary",
                                                 "keychain", "keychain-db"]

    /// Compared without case: APFS volumes usually ignore it, so `~/documents` is `~/Documents`.
    static func isProtected(_ path: String, home: String) -> Bool {
        let lower = path.lowercased()
        if protectedPaths(home: home).contains(where: { $0.lowercased() == lower }) { return true }
        if path.split(separator: "/").contains(where: { libraryExtensions.contains(($0 as NSString).pathExtension.lowercased()) }) {
            return true
        }
        if allowedInProtected(home: home).contains(where: { lower == $0.lowercased() || lower.hasPrefix($0.lowercased() + "/") }) {
            return false
        }
        return protectedPrefixes(home: home).contains { lower.hasPrefix($0.lowercased()) }
    }

    /// A root must be a real folder under the home folder, or `/Applications` (old Xcode copies, macOS installers).
    static func isValidRoot(_ root: String, home: String) -> Bool {
        guard isStandard(root) else { return false }
        if root == "/Applications" { return true }
        let lower = root.lowercased()
        guard lower.hasPrefix(home.lowercased() + "/") else { return false }
        if allowedInProtected(home: home).contains(where: { lower == $0.lowercased() }) { return true }
        if home.lowercased() + "/movies" == lower { return true }
        return !protectedPrefixes(home: home).contains { lower.hasPrefix($0.lowercased()) || lower + "/" == $0.lowercased() }
    }

    /// In `/Applications`, only an app right there that MacDust may offer: another copy of Xcode, a macOS installer.
    static func isAllowedApplication(_ path: String) -> Bool {
        guard path.hasPrefix("/Applications/") else { return true }
        let name = String(path.dropFirst("/Applications/".count))
        return !name.contains("/") && name.hasSuffix(".app") && (name.hasPrefix("Xcode") || name.hasPrefix("Install macOS"))
    }
}
