import Foundation

nonisolated enum Bytes {
    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func formatMemory(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory)
    }

    /// `1.23GB`, `512MB`, `3.4kB`, `0B` as printed by Docker (decimal units), with an optional
    /// ` (45%)` after it. Homebrew prints binary units: pass `base: 1024`.
    static func parse(_ text: String, base: Double = 1000) -> Int64? {
        let token = text.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? ""
        let number = token.prefix { $0.isNumber || $0 == "." }
        guard let value = Double(number) else { return nil }
        let unit = token.dropFirst(number.count).uppercased()
        let powers: [String: Double] = ["B": 0, "": 0, "KB": 1, "K": 1, "MB": 2, "M": 2, "GB": 3, "G": 3,
                                        "TB": 4, "T": 4, "KIB": 1, "MIB": 2, "GIB": 3, "TIB": 4]
        guard let power = powers[unit] else { return nil }
        let effectiveBase = unit.hasSuffix("IB") ? 1024 : base
        return Int64(value * pow(effectiveBase, power))
    }
}

nonisolated enum DisplayPath {
    /// `/Users/x/Library/Caches` → `~/Library/Caches`
    static func tilde(_ path: String, home: String = NSHomeDirectory()) -> String {
        path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    /// A link target made absolute against its folder, `.` and `..` resolved by name only.
    /// (`standardizingPath` would also drop `/private` from `/private/var/…`.)
    static func resolve(_ target: String, from directory: String) -> String {
        let joined = target.hasPrefix("/") ? target : directory + "/" + target
        var parts: [Substring] = []
        for part in joined.split(separator: "/") {
            if part == "." { continue }
            if part == ".." { _ = parts.popLast() } else { parts.append(part) }
        }
        return "/" + parts.joined(separator: "/")
    }
}

nonisolated enum Dates {
    static func parseISO(_ text: String?) -> Date? {
        guard let text else { return nil }
        return try? Date(text, strategy: .iso8601)
    }

    static func daysSince(_ date: Date, now: Date = Date()) -> Int {
        max(0, Int(now.timeIntervalSince(date) / 86_400))
    }
}
