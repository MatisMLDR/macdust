import Darwin
import Foundation

nonisolated struct ResourceGroup: Identifiable, Sendable, Hashable {
    enum Kind: Sendable, Hashable {
        case simulator(udid: String)
        case virtualMachine
        case emulator
        case app(path: String, bundleID: String?)
        case process
    }

    let id: String
    let kind: Kind
    var title: String
    var subtitle: String
    var memory: Int64
    var pids: [pid_t]
    var isDevTool: Bool
}

nonisolated struct ResourceSnapshot: Sendable {
    var simulators: [ResourceGroup] = []
    var machines: [ResourceGroup] = []
    var apps: [ResourceGroup] = []
    var processes: [ResourceGroup] = []
    var physicalMemory = Int64(ProcessInfo.processInfo.physicalMemory)
    var takenAt = Date()

    var devMemory: Int64 {
        (simulators + machines + apps + processes).filter(\.isDevTool).reduce(0) { $0 + $1.memory }
    }
}

/// Memory of the running developer tools, read with libproc (`phys_footprint`, as Activity Monitor shows).
nonisolated enum ResourceMonitor {
    static let devBundleIDs: Set<String> = [
        "com.apple.dt.Xcode", "com.apple.iphonesimulator", "com.docker.docker", "com.google.android.studio",
        "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed", "com.jetbrains.intellij",
        "com.jetbrains.intellij.ce", "com.jetbrains.fleet", "com.apple.dt.Instruments", "dev.orbstack.OrbStack",
        "com.openai.codex", "com.anthropic.claudefordesktop", "com.mitchellh.ghostty", "com.googlecode.iterm2",
        "dev.warp.Warp-Stable", "com.apple.Terminal",
    ]
    static let devCommands: Set<String> = [
        "node", "java", "python", "python3", "ruby", "ollama", "sourcekit-lsp", "swift-frontend", "clangd", "bun",
        "deno", "esbuild", "uv", "cargo", "rustc", "go", "gopls", "docker", "kubectl", "claude", "codex", "gradle",
        "qemu-system-aarch64", "qemu-system-x86_64", "xcodebuild", "swift-build", "watchman", "metro", "pnpm", "npm",
    ]

    struct Sample {
        let pid: pid_t
        let parent: pid_t
        let name: String
        let path: String
        let footprint: Int64
    }

    /// A process named after its version (Claude Code's `2.1.331`) takes the name of the tool that installed it:
    /// `~/.local/share/claude/versions/2.1.331` → `claude 2.1.331`.
    static func processTitle(name: String, path: String) -> String {
        guard !name.isEmpty, name.allSatisfy({ $0.isNumber || $0 == "." }) else { return name }
        var parts = path.split(separator: "/").map(String.init).dropLast()
        if parts.last == "versions" { parts = parts.dropLast() }
        return parts.last.map { "\($0) \(name)" } ?? name
    }

    static func snapshot(home: String = NSHomeDirectory()) -> ResourceSnapshot {
        let uid = getuid()
        var samples: [pid_t: Sample] = [:]
        for pid in LibProc.allPIDs() where pid > 0 {
            guard let info = LibProc.bsdInfo(of: pid), info.uid == uid else { continue }
            let footprint = LibProc.rusage(of: pid).map { Int64($0.ri_phys_footprint) } ?? 0
            samples[pid] = Sample(pid: pid, parent: info.parent, name: info.name, path: LibProc.path(of: pid), footprint: footprint)
        }

        // Each simulator runs its processes under its own launchd_sim.
        var simulatorOf: [pid_t: String] = [:]
        var simulatorNames: [String: String] = [:]
        for sample in samples.values where sample.name == "launchd_sim" {
            guard let dir = ProcessPaths.simulatorDeviceDirectory(arguments: LibProc.arguments(of: sample.pid)) else { continue }
            let udid = (dir as NSString).lastPathComponent
            simulatorOf[sample.pid] = udid
            let plist = (try? Data(contentsOf: URL(fileURLWithPath: dir + "/device.plist")))
                .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
            simulatorNames[udid] = plist?["name"] as? String ?? udid
        }
        func simulator(of pid: pid_t) -> String? {
            var current = pid
            for _ in 0..<64 {
                if let udid = simulatorOf[current] { return udid }
                guard let parent = samples[current]?.parent, parent > 1, parent != current else { return nil }
                current = parent
            }
            return nil
        }

        var groups: [String: ResourceGroup] = [:]
        func add(_ key: String, _ kind: ResourceGroup.Kind, title: String, subtitle: String, sample: Sample, dev: Bool) {
            if var group = groups[key] {
                group.memory += sample.footprint
                group.pids.append(sample.pid)
                groups[key] = group
            } else {
                groups[key] = ResourceGroup(id: key, kind: kind, title: title, subtitle: subtitle, memory: sample.footprint,
                                            pids: [sample.pid], isDevTool: dev)
            }
        }
        var bundleIDs: [String: String?] = [:]
        // macOS's own apps and daemons (Finder, Dock, WindowServer…) are not offered for quitting.
        let systemPrefixes = ["/System/", "/usr/libexec/", "/usr/sbin/", "/Library/Apple/"]
        for sample in samples.values {
            if systemPrefixes.contains(where: sample.path.hasPrefix), simulator(of: sample.pid) == nil,
               !sample.path.contains("com.apple.Virtualization.VirtualMachine") { continue }
            if let udid = simulator(of: sample.pid) {
                add("sim:\(udid)", .simulator(udid: udid), title: simulatorNames[udid] ?? udid, subtitle: udid,
                    sample: sample, dev: true)
            } else if sample.path.contains("com.apple.Virtualization.VirtualMachine") {
                add("vm", .virtualMachine, title: String(localized: "Virtual machines"),
                    subtitle: String(localized: "Docker Desktop, OrbStack, Colima, UTM…"), sample: sample, dev: true)
            } else if sample.name.hasPrefix("qemu-system") || sample.path.contains("/emulator/") {
                add("emu:\(sample.pid)", .emulator, title: String(localized: "Android emulator"),
                    subtitle: sample.path, sample: sample, dev: true)
            } else if let app = ProcessPaths.outermostApp(in: sample.path) {
                if bundleIDs[app] == nil { bundleIDs[app] = .some(Bundle(path: app)?.bundleIdentifier) }
                let bundleID = bundleIDs[app] ?? nil
                let title = ((app as NSString).lastPathComponent as NSString).deletingPathExtension
                add("app:\(app)", .app(path: app, bundleID: bundleID), title: title, subtitle: DisplayPath.tilde(app, home: home),
                    sample: sample, dev: bundleID.map(devBundleIDs.contains) ?? false)
            } else if sample.footprint > 50_000_000 {
                let isDev = devCommands.contains(sample.name) || sample.path.hasPrefix(home + "/.nvm")
                    || sample.path.hasPrefix("/opt/homebrew") || sample.path.hasPrefix(home + "/.local")
                let cwd = LibProc.workingDirectory(of: sample.pid).map { DisplayPath.tilde($0, home: home) }
                add("pid:\(sample.pid)", .process, title: Self.processTitle(name: sample.name, path: sample.path),
                    subtitle: [cwd, DisplayPath.tilde(sample.path, home: home)].compactMap { $0 }.joined(separator: " · "),
                    sample: sample, dev: isDev)
            }
        }
        var snapshot = ResourceSnapshot()
        let sorted = groups.values.sorted { $0.memory > $1.memory }
        for group in sorted {
            switch group.kind {
            case .simulator: snapshot.simulators.append(group)
            case .virtualMachine, .emulator: snapshot.machines.append(group)
            case .app: snapshot.apps.append(group)
            case .process: snapshot.processes.append(group)
            }
        }
        return snapshot
    }
}

/// `docker stats --no-stream --format '{{json .}}'`
nonisolated struct ContainerStat: Identifiable, Sendable, Hashable {
    let id: String
    let name: String
    let memory: Int64
    let cpu: String

    static func parse(_ output: String) -> [ContainerStat] {
        output.split(separator: "\n").compactMap { line in
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let id = object["ID"] as? String else { return nil }
            let usage = (object["MemUsage"] as? String)?.components(separatedBy: " / ").first ?? ""
            return ContainerStat(id: id, name: object["Name"] as? String ?? id,
                                 memory: Bytes.parse(usage.replacingOccurrences(of: "iB", with: "IB")) ?? 0,
                                 cpu: object["CPUPerc"] as? String ?? "")
        }
    }
}
