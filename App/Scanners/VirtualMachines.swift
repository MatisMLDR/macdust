import Foundation

/// One virtual machine as a tool lists it: `limactl list --json`, `colima list --json` (one object per line),
/// `podman machine list --format json`, `tart list --format json` (arrays). Keys differ in case between tools.
nonisolated struct VMRow: Sendable, Equatable {
    let name: String
    let running: Bool
    /// Lima gives the instance folder.
    var dir: String? = nil

    static func parse(_ output: String) -> [VMRow] {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        var objects: [[String: Any]] = []
        if trimmed.hasPrefix("["), let array = (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) as? [[String: Any]] {
            objects = array
        } else {
            objects = trimmed.split(separator: "\n").compactMap {
                (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any]
            }
        }
        return objects.compactMap { object in
            func value(_ key: String) -> Any? { object[key] ?? object[key.prefix(1).uppercased() + key.dropFirst()] }
            guard var name = value("name") as? String, !name.isEmpty else { return nil }
            if name.hasSuffix("*") { name.removeLast() }
            let status = ((value("status") ?? value("state")) as? String)?.lowercased()
            let running = (value("running") as? Bool) ?? (status == "running")
            return VMRow(name: name, running: running, dir: value("dir") as? String)
        }
    }
}

/// Virtual machines of Lima, Colima, Podman and Tart, listed by their own tool and deleted with it. Running ones are
/// shown without an action. Parallels, UTM and OrbStack disks are shown for information: delete them in their app.
nonisolated enum VirtualMachines {
    static func items(_ context: ScanContext) async -> [Item] {
        var candidates: [Candidate] = []
        let note = String(localized: "A virtual machine with everything installed in it. Deleted for good with its tool.")
        let running = String(localized: "Running: stop it first.")

        if ToolLocator.has("limactl") {
            for vm in VMRow.parse(await Shell.run("limactl", ["list", "--json"], timeout: 30).stdout) {
                candidates.append(machine(id: "vm.lima:\(vm.name)", title: vm.name, group: "Lima", paths: [vm.dir].compactMap { $0 },
                                          vm: vm, command: Command("limactl", ["delete", vm.name]), note: vm.running ? running : note))
            }
        }
        if ToolLocator.has("colima") {
            let lima = (ShellProfile.folder([("COLIMA_HOME", "")], home: context.home) ?? context.path(".colima")) + "/_lima"
            for vm in VMRow.parse(await Shell.run("colima", ["list", "--json"], timeout: 30).stdout) {
                let instance = vm.name == "default" ? "colima" : "colima-" + vm.name
                candidates.append(machine(id: "vm.colima:\(vm.name)", title: vm.name, group: "Colima",
                                          paths: [lima + "/" + instance, lima + "/_disks/" + instance], vm: vm,
                                          command: Command("colima", ["delete", "--profile", vm.name, "--force"]),
                                          note: vm.running ? running : note))
            }
        }
        if ToolLocator.has("podman") {
            let machines = (ShellProfile.folder([("XDG_DATA_HOME", "")], home: context.home) ?? context.path(".local/share"))
                + "/containers/podman/machine"
            let files = Measure.subdirectories(machines).flatMap { provider in DiskUsage.entries(provider).map { provider + "/" + $0 } }
            for vm in VMRow.parse(await Shell.run("podman", ["machine", "list", "--format", "json"], timeout: 30).stdout) {
                candidates.append(machine(id: "vm.podman:\(vm.name)", title: vm.name, group: "Podman",
                                          paths: files.filter { ($0 as NSString).lastPathComponent.hasPrefix(vm.name) }, vm: vm,
                                          command: Command("podman", ["machine", "rm", "-f", vm.name]),
                                          note: vm.running ? running : note))
            }
        }
        let tart = ShellProfile.folder([("TART_HOME", "")], home: context.home) ?? context.path(".tart")
        if ToolLocator.has("tart") {
            for vm in VMRow.parse(await Shell.run("tart", ["list", "--format", "json"], timeout: 30).stdout) {
                candidates.append(machine(id: "vm.tart:\(vm.name)", title: vm.name, group: "Tart", paths: [tart + "/vms/" + vm.name],
                                          vm: vm, command: Command("tart", ["delete", vm.name]), note: vm.running ? running : note))
            }
        }
        candidates.append(Candidate(id: "vm.tart.cache", category: .docker, title: String(localized: "Tart image cache"),
                                    paths: DiskUsage.entries(tart + "/cache").map { tart + "/cache/" + $0 }, safety: .review,
                                    detail: DisplayPath.tilde(tart + "/cache", home: context.home), group: "Tart",
                                    note: String(localized: "Images pulled from registries. Downloaded again by tart clone or tart pull; a VM run straight from an image needs it."),
                                    roots: [tart + "/cache"]))
        candidates.append(Candidate(id: "vm.lima.cache", category: .docker, title: String(localized: "Lima downloads"),
                                    paths: [context.path("Library/Caches/lima")], safety: .safe, group: "Lima",
                                    note: String(localized: "Disk images kept after creating machines. Downloaded again for a new one."),
                                    roots: [context.path("Library/Caches")]))

        // Shown only: these apps manage their own machines.
        let parallels = context.path("Parallels")
        candidates += DiskUsage.entries(parallels).filter { $0.hasSuffix(".pvm") }.map { name in
            info(id: "vm.parallels:\(name)", title: (name as NSString).deletingPathExtension, group: "Parallels",
                 path: parallels + "/" + name)
        }
        if context.fullDiskAccess {
            let utm = context.path("Library/Containers/com.utmapp.UTM/Data/Documents")
            candidates += DiskUsage.entries(utm).filter { $0.hasSuffix(".utm") }.map { name in
                info(id: "vm.utm:\(name)", title: (name as NSString).deletingPathExtension, group: "UTM", path: utm + "/" + name)
            }
            let orbstack = context.path("Library/Group Containers/HUQAAYT2C6.dev.orbstack/data")
            candidates.append(info(id: "vm.orbstack", title: String(localized: "OrbStack disk image"), group: "OrbStack",
                                   path: orbstack + "/data.img"))
        }
        return await Measure.items(candidates)
    }

    private static func machine(id: String, title: String, group: String, paths: [String], vm: VMRow, command: Command,
                                note: String) -> Candidate {
        Candidate(id: id, category: .docker, title: title, paths: paths, safety: .caution,
                  method: vm.running ? .none : .commands([command]), group: group, note: note,
                  badges: vm.running ? [String(localized: "Running")] : [], sizeIsEstimate: true)
    }

    private static func info(id: String, title: String, group: String, path: String) -> Candidate {
        Candidate(id: id, category: .docker, title: title, paths: [path], safety: .caution, method: .none, group: group,
                  note: String(localized: "A virtual machine. Delete it from its app, which also frees its snapshots."))
    }
}
