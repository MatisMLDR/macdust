import Darwin
import Foundation

/// The current user's processes, read with libproc.
nonisolated enum RunningProcesses {
    struct Process: Sendable {
        let pid: pid_t
        /// The kernel's short name ("qemu-system-aarch64").
        let name: String
        let path: String
    }

    static func current() -> [Process] {
        let uid = getuid()
        return LibProc.allPIDs().compactMap { pid in
            guard let info = LibProc.bsdInfo(of: pid), info.uid == uid else { return nil }
            return Process(pid: pid, name: info.name, path: LibProc.path(of: pid))
        }
    }

    static func names() -> Set<String> { Set(current().map(\.name)) }

    /// Executables in use, so a version folder or binary that a process runs is not offered.
    static func paths() -> Set<String> { Set(current().map(\.path).filter { !$0.isEmpty }) }

    /// Where the user's processes run: executables, working folders and the paths in their arguments
    /// (`node ~/app/node_modules/.bin/vite`, `-cp ~/.gradle/wrapper/dists/…/gradle-launcher.jar`). For `AppRef.folders`.
    static func locations() -> [String] {
        let uid = getuid()
        var found: Set<String> = []
        for pid in LibProc.allPIDs() {
            guard let info = LibProc.bsdInfo(of: pid), info.uid == uid else { continue }
            let path = LibProc.path(of: pid)
            if !path.isEmpty { found.insert(path) }
            if let directory = LibProc.workingDirectory(of: pid), directory != "/" { found.insert(directory) }
            for argument in LibProc.arguments(of: pid) { found.formUnion(absolutePaths(in: argument)) }
        }
        return found.sorted()
    }

    /// `/a/b`, `--flag=/a/b` and class paths `/a.jar:/b.jar` give their absolute paths.
    static func absolutePaths(in argument: String) -> [String] {
        let value = argument.hasPrefix("-") ? (argument.split(separator: "=", maxSplits: 1).dropFirst().first.map(String.init) ?? "") : argument
        return value.split(separator: ":").map(String.init).filter { $0.hasPrefix("/") && $0.count > 1 }
    }

    /// True when one of `locations` is `folder` or lies inside it.
    static func isBusy(_ folder: String, in locations: [String]) -> Bool {
        locations.contains { $0 == folder || $0.hasPrefix(folder + "/") }
    }
}
