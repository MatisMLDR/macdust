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
}
