import Foundation

/// Finds command line tools. An app opened from the Finder gets a minimal PATH,
/// so the usual install folders are searched directly.
nonisolated enum ToolLocator {
    static let home = NSHomeDirectory()
    static let xcodeDeveloperDir = "/Applications/Xcode.app/Contents/Developer"

    static let searchPaths: [String] = {
        var paths = ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin"]
        if let node = nvmDefaultBin() { paths.append(node) }
        paths += [home + "/.bun/bin", home + "/.cargo/bin", home + "/go/bin", home + "/.local/bin",
                  home + "/Library/Android/sdk/platform-tools", home + "/Library/Android/sdk/cmdline-tools/latest/bin",
                  home + "/Library/Android/sdk/emulator", "/Applications/Docker.app/Contents/Resources/bin",
                  // Nix: the user's profile, the default profile of a multi-user install, nix-darwin.
                  home + "/.nix-profile/bin", "/nix/var/nix/profiles/default/bin", "/run/current-system/sw/bin",
                  "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        return paths
    }()

    static func path(of tool: String) -> String? {
        if tool.hasPrefix("/") { return FileManager.default.isExecutableFile(atPath: tool) ? tool : nil }
        return searchPaths.lazy.map { $0 + "/" + tool }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func has(_ tool: String) -> Bool { path(of: tool) != nil }

    /// Environment for child processes: the search paths, the folders the shell files move tools to, and Xcode
    /// when `xcode-select` points at the Command Line Tools (which have no simctl).
    static let environment: [String: String] = {
        var env = ProcessInfo.processInfo.environment
        // `npm cache clean` must clean the cache MacDust measured: the one `npm_config_cache` names in the shell files.
        for name in ShellProfile.locationVariables where env[name] == nil {
            if let value = ShellProfile.paths(of: name, home: home).first { env[name] = value }
        }
        env["PATH"] = searchPaths.joined(separator: ":")
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        env["HOMEBREW_NO_INSTALL_CLEANUP"] = "1"
        // `brew cleanup` would also uninstall formulae nothing depends on any more: those are an item of their own.
        env["HOMEBREW_NO_AUTOREMOVE"] = "1"
        env["NO_COLOR"] = "1"
        if env["DEVELOPER_DIR"] == nil, let dir = developerDir() { env["DEVELOPER_DIR"] = dir }
        return env
    }()

    static func developerDir() -> String? {
        let selected = (try? FileManager.default.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link")) ?? ""
        if !selected.isEmpty, !selected.contains("CommandLineTools") { return selected }
        return FileManager.default.fileExists(atPath: xcodeDeveloperDir) ? xcodeDeveloperDir : nil
    }

    /// A Git that runs without asking anything: one installed apart (Homebrew…), or Apple's `/usr/bin/git` when Xcode
    /// or the Command Line Tools are there. Without them, `/usr/bin/git` opens a dialog offering to install them.
    static func usableGit() -> String? {
        if let git = searchPaths.lazy.filter({ $0 != "/usr/bin" }).map({ $0 + "/git" })
            .first(where: { FileManager.default.isExecutableFile(atPath: $0) }) { return git }
        let tools = developerDir() != nil || FileManager.default.isExecutableFile(atPath: "/Library/Developer/CommandLineTools/usr/bin/git")
        return tools ? "/usr/bin/git" : nil
    }

    /// True once Xcode finished its first launch (license, system packages). Before that, simctl and xcodebuild may
    /// ask for an administrator password to install CoreSimulator: MacDust asks them nothing.
    static func xcodeIsReady() async -> Bool {
        guard developerDir() != nil else { return false }
        return await Shell.run("xcodebuild", ["-checkFirstLaunchStatus"], timeout: 30).ok
    }

    /// The Xcode app in use (`/Applications/Xcode.app`), so old copies can be told apart.
    static func activeXcode() -> String? {
        guard let dir = developerDir(), let range = dir.range(of: ".app/") else { return nil }
        return String(dir[..<range.lowerBound]) + ".app"
    }

    /// nvm's default Node (`~/.nvm/alias/default` holds `24` or `v24.1.0`).
    static func nvmDefaultBin() -> String? {
        nvmDefaultVersion().map { home + "/.nvm/versions/node/\($0)/bin" }
    }

    static func nvmDefaultVersion() -> String? {
        let versionsDir = home + "/.nvm/versions/node"
        let versions = DiskUsage.entries(versionsDir).filter { $0.hasPrefix("v") }
        guard !versions.isEmpty else { return nil }
        let alias = (try? String(contentsOfFile: home + "/.nvm/alias/default", encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let wanted = alias.hasPrefix("v") ? alias : "v" + alias
        let matching = versions.filter { $0 == wanted || $0.hasPrefix(wanted + ".") }
        return (matching.isEmpty ? versions : matching).max { compareVersions($0, $1) }
    }

    /// `v18.2.0` < `v24.1.0`, numerically.
    static func compareVersions(_ a: String, _ b: String) -> Bool {
        let parse = { (s: String) in s.drop { !$0.isNumber }.split(separator: ".").map { Int($0) ?? 0 } }
        return parse(a).lexicographicallyPrecedes(parse(b))
    }
}
