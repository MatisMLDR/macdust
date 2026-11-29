import Foundation

/// Folders that tools are told to use through environment variables (`CLAUDE_CONFIG_DIR`, `ANDROID_HOME`…).
/// An app opened from the Finder does not get the shell's environment, so the shell startup files are read:
/// `export NAME=…`, `NAME=… command` (an alias or function), fish's `set -gx NAME …`.
nonisolated enum ShellProfile {
    static let files = [".zshenv", ".zprofile", ".zshrc", ".bash_profile", ".bashrc", ".profile",
                        ".config/fish/config.fish"]

    /// Variables that move the folders of the tools MacDust runs. Commands get them as the shell would give them.
    static let locationVariables = [
        "npm_config_cache", "NPM_CONFIG_CACHE", "PNPM_HOME", "YARN_CACHE_FOLDER", "BUN_INSTALL", "BUN_INSTALL_CACHE_DIR",
        "PIP_CACHE_DIR", "UV_CACHE_DIR", "XDG_CACHE_HOME", "XDG_DATA_HOME", "XDG_CONFIG_HOME", "CP_HOME_DIR", "GOPATH",
        "GOMODCACHE", "GOCACHE", "NUGET_PACKAGES", "HOMEBREW_CACHE", "LIMA_HOME", "COLIMA_HOME", "TART_HOME",
    ]

    /// The folder the shell files give to the first of `variables` that is set, with its suffix appended.
    static func folder(_ variables: [(name: String, suffix: String)], home: String) -> String? {
        for variable in variables {
            if let value = paths(of: variable.name, home: home).first { return value + variable.suffix }
        }
        return nil
    }

    /// The values given to `name` in the startup files: absolute folders under the home folder, without duplicates.
    static func paths(of name: String, home: String) -> [String] {
        var found: [String] = []
        for file in files {
            guard let text = try? String(contentsOfFile: home + "/" + file, encoding: .utf8) else { continue }
            for value in values(of: name, in: text, home: home) where !found.contains(value) && value.hasPrefix(home + "/") {
                found.append(value)
            }
        }
        return found
    }

    /// Every literal value assigned to `name` in a script, with `~`, `$HOME` and `${HOME}` expanded.
    /// Values holding another variable or a command substitution are skipped: they cannot be known here.
    static func values(of name: String, in text: String, home: String) -> [String] {
        var values: [String] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") { continue }
            for raw in assignments(of: name, in: line) + fishAssignments(of: name, in: line) {
                if let value = expand(raw, home: home), !values.contains(value) { values.append(value) }
            }
        }
        return values
    }

    /// `NAME=value`, `NAME="value"`, `NAME='value'`, anywhere on the line but not inside a longer name.
    private static func assignments(of name: String, in line: String) -> [String] {
        var found: [String] = []
        var searchStart = line.startIndex
        while let range = line.range(of: name + "=", range: searchStart..<line.endIndex) {
            searchStart = range.upperBound
            if range.lowerBound > line.startIndex {
                let before = line[line.index(before: range.lowerBound)]
                if before.isLetter || before.isNumber || before == "_" || before == "$" { continue }
            }
            found.append(word(at: range.upperBound, in: line))
        }
        return found
    }

    /// fish: `set -gx NAME value`, `set --export NAME value`.
    private static func fishAssignments(of name: String, in line: String) -> [String] {
        let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
        guard parts.first == "set" else { return [] }
        let rest = parts.dropFirst().drop { $0.hasPrefix("-") }
        guard rest.first == name, rest.count >= 2 else { return [] }
        let token = rest[rest.startIndex + 1]
        return [word(at: token.startIndex, in: token)]
    }

    /// The shell word starting at `index`: quoted, or up to a space or a separator.
    private static func word(at index: String.Index, in line: String) -> String {
        guard index < line.endIndex else { return "" }
        let first = line[index]
        if first == "\"" || first == "'" {
            let start = line.index(after: index)
            let end = line[start...].firstIndex(of: first) ?? line.endIndex
            return String(line[start..<end])
        }
        let end = line[index...].firstIndex { $0.isWhitespace || ";|&)".contains($0) } ?? line.endIndex
        return String(line[index..<end])
    }

    private static func expand(_ raw: String, home: String) -> String? {
        var value = raw
        if value == "~" || value.hasPrefix("~/") { value = home + value.dropFirst() }
        value = value.replacingOccurrences(of: "${HOME}", with: home).replacingOccurrences(of: "$HOME", with: home)
        if value.contains("$") || value.contains("`") || !value.hasPrefix("/") { return nil }
        while value.count > 1, value.hasSuffix("/") { value.removeLast() }
        return value
    }
}
