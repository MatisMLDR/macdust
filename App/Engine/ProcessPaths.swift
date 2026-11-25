import Foundation

/// Pure rules on process paths and timing, free of AppKit so `Tests/run.sh` can compile them alone.
nonisolated enum ProcessPaths {
    /// The first `.app` in a path: a helper belongs to the app that ships it.
    /// `/Applications/Google Chrome.app/Contents/Frameworks/…/Google Chrome Helper.app/Contents/MacOS/…`
    /// → `/Applications/Google Chrome.app`
    static func outermostApp(in path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        var prefix = ""
        for component in path.split(separator: "/") {
            prefix += "/" + component
            if component.hasSuffix(".app") { return prefix }
        }
        return nil
    }

    /// `launchd_sim …/Devices/<UDID>/data/var/run/launchd_bootstrap.plist` → `…/Devices/<UDID>`
    /// (from StatsApp's `SimulatorSampler`).
    static func simulatorDeviceDirectory(arguments: [String]) -> String? {
        for argument in arguments {
            guard let range = argument.range(of: "/data/var/run/") else { continue }
            let directory = String(argument[..<range.lowerBound])
            guard UUID(uuidString: (directory as NSString).lastPathComponent) != nil else { continue }
            return directory
        }
        return nil
    }

    /// An app installed in a simulator by Xcode or simctl; nil for iOS's own processes.
    static func simulatorAppName(path: String) -> String? {
        guard let range = path.range(of: "/data/Containers/Bundle/Application/") else { return nil }
        let component = path[range.upperBound...].split(separator: "/").first { $0.hasSuffix(".app") }
        return component.map { String($0.dropLast(4)) }
    }
}
