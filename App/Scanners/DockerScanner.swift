import Foundation

/// One line of `docker system df --format '{{json .}}'`.
nonisolated struct DockerUsageRow: Sendable, Equatable {
    let type: String
    let totalCount: Int
    let active: Int
    let size: Int64
    let reclaimable: Int64

    static func parse(_ output: String) -> [DockerUsageRow] {
        output.split(separator: "\n").compactMap { line in
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let type = object["Type"] as? String else { return nil }
            let text = { (key: String) in (object[key] as? String) ?? "\(object[key] ?? "")" }
            return DockerUsageRow(type: type, totalCount: Int(text("TotalCount")) ?? 0, active: Int(text("Active")) ?? 0,
                                  size: Bytes.parse(text("Size")) ?? 0, reclaimable: Bytes.parse(text("Reclaimable")) ?? 0)
        }
    }
}

nonisolated struct DockerScanner: CategoryScanner {
    let category = CategoryID.docker
    static let desktop = "com.docker.docker"
    /// Apps that run a Docker engine: Docker Desktop, OrbStack, Rancher Desktop.
    static let engineApps: Set<String> = [desktop, "dev.kdrag0n.MacVirt", "io.rancherdesktop.app"]

    /// The notice shown when the docker CLI is there but its engine does not answer.
    static func isEngineDown(_ notice: Notice) -> Bool {
        notice.text == engineDownText
    }

    static var engineDownText: String {
        String(localized: "Docker is not running: start it to see its images, containers and volumes.")
    }

    static func engineAnswers() async -> Bool {
        guard ToolLocator.has("docker") else { return false }
        return await Shell.run("docker", ["info", "--format", "{{.ServerVersion}}"], timeout: 10).ok
    }

    func scan(_ context: ScanContext) async -> ScanReport {
        var report = await docker(context)
        report.items += await VirtualMachines.items(context)
        return report
    }

    /// `unix:///Users/me/.docker/run/docker.sock` is this Mac's engine; `tcp://`, `ssh://` an engine elsewhere.
    static func isLocalEndpoint(_ host: String) -> Bool {
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        return host.isEmpty || host.hasPrefix("unix://")
    }

    private func docker(_ context: ScanContext) async -> ScanReport {
        guard ToolLocator.has("docker") else { return ScanReport() }
        // The current context may point at a remote engine: pruning it would free nothing here.
        let endpoint = await Shell.run("docker", ["context", "inspect", "--format", "{{.Endpoints.docker.Host}}"], timeout: 10)
        if endpoint.ok, !Self.isLocalEndpoint(endpoint.stdout) {
            let host = endpoint.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            return ScanReport(notices: [Notice(text: String(localized: "Docker points to an engine on another machine (\(host)): its images and volumes are not on this Mac."))])
        }
        guard await Self.engineAnswers() else {
            let canLaunch = FileManager.default.fileExists(atPath: "/Applications/Docker.app")
            var report = ScanReport(notices: [Notice(
                text: Self.engineDownText,
                actionTitle: canLaunch ? String(localized: "Start Docker") : nil,
                action: canLaunch ? .openApp(bundleID: Self.desktop) : nil)])
            report.items = await diskImageItem(context).map { [$0] } ?? []
            return report
        }
        var items: [Item]
        let verbose = await Shell.run("docker", ["system", "df", "-v", "--format", "{{json .}}"], timeout: 120)
        if let details = DockerDetails.parse(verbose.stdout) {
            items = Self.items(details, context: context, builder: await Self.builderArguments())
        } else {
            items = await totals()
        }
        if let disk = await diskImageItem(context) { items.append(disk) }
        return ScanReport(items: items)
    }

    /// Older Docker versions without `system df -v` in JSON: one item per kind, cleaned with prune.
    private func totals() async -> [Item] {
        let df = await Shell.run("docker", ["system", "df", "--format", "{{json .}}"], timeout: 60)
        let rows = Dictionary(DockerUsageRow.parse(df.stdout).map { ($0.type, $0) }, uniquingKeysWith: { a, _ in a })
        var items: [Item] = []
        func add(_ type: String, id: String, title: String, safety: Safety, command: [String], note: String) {
            guard let row = rows[type], row.reclaimable > 0 else { return }
            items.append(Item(id: id, category: category, title: title,
                              detail: String(localized: "\(row.totalCount) in all, \(row.active) in use"),
                              size: row.reclaimable, safety: safety,
                              action: .run([Command("docker", command)]), note: note))
        }
        add("Build Cache", id: "docker.buildcache", title: String(localized: "Build cache"), safety: .safe,
            command: ["builder", "prune", "--all", "--force"],
            note: String(localized: "Layers kept to speed up docker build. The next build is slower."))
        add("Containers", id: "docker.containers", title: String(localized: "Stopped containers"), safety: .review,
            command: ["container", "prune", "--force"],
            note: String(localized: "Removes every stopped container and what was written inside it. Running containers stay."))
        add("Images", id: "docker.images", title: String(localized: "Unused images"), safety: .review,
            command: ["image", "prune", "--all", "--force"],
            note: String(localized: "Images no container uses. Pulled again by the next docker run."))
        return items
    }

    /// One item per container, image and volume, so each can be picked. A container goes before the image and the
    /// volumes it uses (`cleanupPhase`); what a running container uses is shown without an action.
    static func items(_ details: DockerDetails, context: ScanContext, builder: [String] = [], now: Date = Date()) -> [Item] {
        let category = CategoryID.docker
        var items: [Item] = []
        let running = String(localized: "Running")
        let inUse = String(localized: "In use")
        func names(_ containers: [DockerDetails.Container]) -> String {
            containers.map(\.name).sorted().joined(separator: ", ")
        }

        for container in details.containers {
            var badges = container.isRunning ? [running] : []
            if let dir = container.projectDirectory, Self.isGone(dir, context: context) { badges.append(String(localized: "Project gone")) }
            let detail = [container.project.map { String(localized: "Compose: \($0)") }, container.image, container.status]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            var item = Item(id: "docker.container:\(container.id)", category: category, title: container.name, detail: detail,
                            group: String(localized: "Containers"), size: container.size, lastUsed: container.created,
                            safety: container.isRunning ? .caution : .review,
                            action: container.isRunning ? .none : .run([Command("docker", ["container", "rm", container.id])]),
                            note: container.isRunning
                              ? String(localized: "Running: stop it first, in Docker Desktop or with docker stop.")
                              : String(localized: "What the container wrote outside its volumes is lost. Its image and volumes stay; docker compose up creates it again."),
                            badges: badges)
            // The Compose project folder, where docker-compose.yml says what the container is.
            if let dir = container.projectDirectory, !badges.contains(String(localized: "Project gone")),
               Self.canCheck(dir, context: context) {
                item.locations = [dir]
            }
            items.append(item)
        }

        for image in details.images {
            let users = details.containers.filter { image.isUsed(by: $0) }
            let runningUsers = users.filter(\.isRunning)
            var notes = [image.references.isEmpty
                ? String(localized: "Untagged: left behind by a newer pull or build of the same name.")
                : String(localized: "Pulled again by the next docker run or docker compose up.")]
            if image.shared > 0 {
                notes.append(String(localized: "\(Bytes.format(image.shared)) shared with other images stays."))
            }
            if !runningUsers.isEmpty {
                notes.append(String(localized: "Used by a running container (\(names(runningUsers))): stop and remove it first."))
            } else if !users.isEmpty {
                notes.append(String(localized: "Used by stopped container(s) \(names(users)): select them too, they are removed first."))
            }
            var badges: [String] = []
            if image.references.isEmpty { badges.append(String(localized: "Untagged")) }
            if !users.isEmpty { badges.append(runningUsers.isEmpty ? inUse : running) }
            let created = image.created.map { String(localized: "created \($0.formatted(.relative(presentation: .named)))") }
            let usage = users.isEmpty ? String(localized: "no container")
                : String(localized: "\(users.count) container(s)")
            let detail = ([image.references.dropFirst().joined(separator: ", ")] + [created, usage].compactMap { $0 })
                .filter { !$0.isEmpty }.joined(separator: " · ")
            var item = Item(id: "docker.image:\(image.id)", category: category,
                            title: image.references.first ?? String(localized: "Untagged image \(image.shortID)"),
                            detail: detail, group: String(localized: "Images"), size: image.unique, lastUsed: image.created,
                            safety: image.references.isEmpty ? .safe : .review,
                            action: runningUsers.isEmpty ? .run([Command("docker", ["image", "rm"] + image.removalArguments)]) : .none,
                            note: notes.joined(separator: " "), badges: badges)
            item.cleanupPhase = 1
            items.append(item)
        }

        for volume in details.volumes {
            let users = details.containers.filter { $0.mounts.contains(volume.name) }
            let runningUsers = users.filter(\.isRunning)
            var notes = [String(localized: "May hold a database or uploads. Deleted for good.")]
            if !runningUsers.isEmpty {
                notes.append(String(localized: "Used by a running container (\(names(runningUsers))): stop and remove it first."))
            } else if !users.isEmpty {
                notes.append(String(localized: "Used by stopped container(s) \(names(users)): select them too, they are removed first."))
            } else if volume.links > 0 {
                notes.append(String(localized: "Docker counts \(volume.links) container(s) using it: the removal fails while they exist."))
            }
            var badges: [String] = []
            if volume.isAnonymous { badges.append(String(localized: "Anonymous")) }
            if volume.links > 0 || !users.isEmpty { badges.append(runningUsers.isEmpty ? inUse : running) }
            let detail = volume.project.map { String(localized: "Compose: \($0)") }
                ?? (users.isEmpty ? String(localized: "Used by no container") : String(localized: "Used by \(names(users))"))
            var item = Item(id: "docker.volume:\(volume.name)", category: category,
                            title: volume.isAnonymous ? String(localized: "Anonymous volume \(String(volume.name.prefix(12)))") : volume.name,
                            detail: detail, group: String(localized: "Volumes"), size: volume.size, safety: .caution,
                            action: runningUsers.isEmpty ? .run([Command("docker", ["volume", "rm", volume.name])]) : .none,
                            note: notes.joined(separator: " "), badges: badges)
            item.cleanupPhase = 2
            items.append(item)
        }

        // Build cache entries are anonymous layers: grouped by age. What a week of builds used stays apart, so the
        // next builds stay fast unless the user wants that room too.
        let split = Self.buildCacheSplit(details.buildCache, now: now)
        for (part, entries) in [("old", split.old), ("recent", split.recent)] where !entries.isEmpty {
            let size = entries.reduce(Int64(0)) { $0 + $1.size }
            guard size > 0 else { continue }
            let kinds = Dictionary(grouping: entries, by: \.kind).map { kind, entries in
                (kind, entries.count, entries.reduce(Int64(0)) { $0 + $1.size })
            }.sorted { $0.2 > $1.2 }
            let detail = kinds.map { "\(Self.cacheKindName($0.0, count: $0.1)) · \(Bytes.format($0.2))" }.joined(separator: ", ")
            let old = part == "old"
            var item = Item(id: old ? "docker.buildcache" : "docker.buildcache.recent", category: category,
                            title: old ? String(localized: "Build cache unused for a week") : String(localized: "Recent build cache"),
                            detail: detail, group: String(localized: "Build cache"), size: size,
                            lastUsed: entries.compactMap(\.lastUsed).max(), safety: old ? .safe : .review,
                            action: .run([Command("docker", ["builder", "prune", "--force"] + builder
                                + (old ? ["--filter", "until=168h"] : ["--all"]))]),
                            note: old
                                ? String(localized: "\(entries.count) layers no build used for a week. Layers of this week's builds stay, so they stay fast.")
                                : String(localized: "\(entries.count) layers used by this week's builds: the next builds are slower. Also removes the older layers if they are still there. Cache in use by a running build stays."))
            item.cleanupPhase = old ? 3 : 4
            items.append(item)
        }
        return items
    }

    /// Unused cache entries: not used for 168 hours (what `--filter until=168h` prunes), and the others.
    static func buildCacheSplit(_ entries: [DockerDetails.CacheEntry], now: Date) -> (old: [DockerDetails.CacheEntry], recent: [DockerDetails.CacheEntry]) {
        let unused = entries.filter { !$0.inUse }
        let cutoff = now.addingTimeInterval(-168 * 3_600)
        return (unused.filter { ($0.lastUsed ?? .distantPast) < cutoff }, unused.filter { ($0.lastUsed ?? .distantPast) >= cutoff })
    }

    /// `--builder <context>`: the build cache `docker system df` measured is the one of the engine the context points
    /// to, while `docker builder prune` follows the selected buildx builder (maybe a container or a remote one).
    /// Empty when this docker has no buildx flag or the context name is odd.
    static func builderArguments() async -> [String] {
        let help = await Shell.run("docker", ["builder", "prune", "--help"], timeout: 10)
        guard help.stdout.contains("--builder") else { return [] }
        let context = await Shell.run("docker", ["context", "show"], timeout: 10)
        let name = context.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard context.ok, Self.isContextName(name) else { return [] }
        return ["--builder", name]
    }

    static func isContextName(_ name: String) -> Bool {
        guard let first = name.first, first.isLetter || first.isNumber else { return false }
        return name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }
    }

    /// BuildKit's cache record types, by what they hold.
    static func cacheKindName(_ kind: String, count: Int) -> String {
        switch kind {
        case "regular": String(localized: "\(count) layer(s)")
        case "source.local": String(localized: "\(count) build context(s)")
        case "frontend": String(localized: "\(count) Dockerfile frontend(s)")
        case "exec.cachemount": String(localized: "\(count) cache mount(s)")
        case "source.git.checkout": String(localized: "\(count) Git checkout(s)")
        default: "\(count) \(kind)"
        }
    }

    /// A Compose project folder that no longer exists. Folders macOS guards (Documents, Desktop, Downloads) are
    /// checked only with Full Disk Access, or the check would trigger a privacy prompt.
    private static func isGone(_ dir: String, context: ScanContext) -> Bool {
        canCheck(dir, context: context) && !DiskUsage.exists(dir)
    }

    private static func canCheck(_ dir: String, context: ScanContext) -> Bool {
        let guarded = ["Documents", "Desktop", "Downloads"].map { context.path($0) + "/" }
        return dir.hasPrefix(context.home + "/") && (context.fullDiskAccess || !guarded.contains(where: dir.hasPrefix))
    }

    /// Docker Desktop's virtual disk: pruning frees space inside it, and it shrinks over time.
    private func diskImageItem(_ context: ScanContext) async -> Item? {
        guard context.fullDiskAccess else { return nil }
        let path = context.path("Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw")
        guard let usage = await Parallel.run({ DiskUsage.measure(path) }) else { return nil }
        var item = Item(id: "docker.raw", category: category, title: String(localized: "Docker Desktop disk image"),
                        detail: DisplayPath.tilde(path), size: usage.allocated, safety: .caution, action: .none,
                        note: String(localized: "Holds every image, container and volume. Prune them above: the file then shrinks."))
        item.locations = [path]
        return item
    }
}
