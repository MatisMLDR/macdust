import Foundation

/// Pure rules deciding whether a path may be deleted. Free of file system access,
/// so `Tests/run.sh` checks them alone. `Cleaner` adds the file system checks.
nonisolated enum PathGuard {
    enum Verdict: Equatable, Sendable {
        case allowed
        case refused(String)
    }

    static func check(_ path: String, roots: [String], home: String) -> Verdict {
        guard path.hasPrefix("/") else { return .refused("not an absolute path") }
        guard isStandard(path) else { return .refused("not a standard path") }
        let components = path.split(separator: "/").map(String.init)
        if components.contains(".git") { return .refused("inside a Git folder") }
        if isProtected(path, home: home) { return .refused("protected folder") }
        if path.hasPrefix(home + "/.claude/projects/"), components.contains("memory") {
            return .refused("Claude Code memory")
        }
        if touchesClaudeProject(components) { return .refused("Claude Code memory") }
        let validRoots = roots.filter { isValidRoot($0, home: home) }
        guard validRoots.contains(where: { path.hasPrefix($0 + "/") }) else {
            return .refused("outside the folders this item may touch")
        }
        return .allowed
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

    /// Trees never entered at all.
    static func protectedPrefixes(home: String) -> [String] {
        ["/System/", "/usr/", "/bin/", "/sbin/", "/private/etc/", "/Library/",
         home + "/.ssh/", home + "/.gnupg/", home + "/Library/Keychains/", home + "/Library/Mobile Documents/",
         home + "/Library/Mail/", home + "/Library/Messages/", home + "/Library/Photos/",
         home + "/Library/Preferences/", home + "/Documents/", home + "/Desktop/"]
    }

    static func isProtected(_ path: String, home: String) -> Bool {
        if protectedPaths(home: home).contains(path) { return true }
        return protectedPrefixes(home: home).contains { path.hasPrefix($0) }
    }

    /// A root must be a real folder under the home folder, or `/Applications` (old Xcode copies).
    static func isValidRoot(_ root: String, home: String) -> Bool {
        guard isStandard(root) else { return false }
        if root == "/Applications" { return true }
        guard root.hasPrefix(home + "/") else { return false }
        return !protectedPrefixes(home: home).contains { root.hasPrefix($0) || root + "/" == $0 }
    }
}
