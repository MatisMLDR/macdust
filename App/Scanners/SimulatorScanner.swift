import Foundation

/// `xcrun simctl list -j devices`
nonisolated struct SimDeviceList: Decodable, Sendable {
    struct Device: Decodable, Sendable {
        let udid: String
        let name: String
        let state: String
        let isAvailable: Bool?
        let availabilityError: String?
        let dataPath: String?
        let dataPathSize: Int64?
        let logPath: String?
        let logPathSize: Int64?
        let lastUsedAt: String?

        var isBooted: Bool { state == "Booted" }
        /// Made by simslim (`<App> slim`): a project or another session may rely on it.
        var isSimslim: Bool { name.hasSuffix(" slim") }
    }

    /// Keyed by runtime identifier (`com.apple.CoreSimulator.SimRuntime.iOS-27-2`).
    let devices: [String: [Device]]
}

/// `xcrun simctl runtime list -j`, keyed by the runtime's image identifier.
nonisolated struct SimRuntime: Decodable, Sendable {
    let identifier: String
    let build: String?
    let version: String?
    let runtimeIdentifier: String?
    let platformIdentifier: String?
    let sizeBytes: Int64?
    let deletable: Bool?
    let lastUsedAt: String?
    let state: String?
    /// The disk image or folder holding the runtime.
    let path: String?

    var platformName: String {
        switch platformIdentifier ?? "" {
        case let p where p.contains("watch"): "watchOS"
        case let p where p.contains("appletv"): "tvOS"
        case let p where p.contains("xr"): "visionOS"
        default: "iOS"
        }
    }

    /// `…SimRuntime.iOS-27-2-iPhone19-4` → `iPhone19-4`: a runtime for one new device model.
    var deviceSuffix: String? {
        guard let id = runtimeIdentifier, let version else { return nil }
        let base = "\(platformName)-" + version.replacingOccurrences(of: ".", with: "-")
        guard let range = id.range(of: base), id[range.upperBound...].hasPrefix("-") else { return nil }
        return String(id[range.upperBound...].dropFirst())
    }

    static func decodeList(_ data: Data) -> [SimRuntime] {
        ((try? JSONDecoder().decode([String: SimRuntime].self, from: data)) ?? [:]).values
            .sorted { ($0.version ?? "", $0.build ?? "") < ($1.version ?? "", $1.build ?? "") }
    }
}

nonisolated struct SimulatorScanner: CategoryScanner {
    let category = CategoryID.simulators

    static func xcrun(_ arguments: [String], timeout: TimeInterval = 900) -> Command {
        Command("xcrun", ["simctl"] + arguments, timeout: timeout)
    }

    func scan(_ context: ScanContext) async -> ScanReport {
        guard ToolLocator.developerDir() != nil else { return ScanReport() }
        guard await ToolLocator.xcodeIsReady() else { return ScanReport(notices: [Self.firstLaunchNotice]) }
        let deviceResult = await Shell.run("xcrun", ["simctl", "list", "-j", "devices"], timeout: 60)
        guard deviceResult.ok, let list = try? JSONDecoder().decode(SimDeviceList.self, from: Data(deviceResult.stdout.utf8))
        else {
            return ScanReport(notices: [Notice(text: String(localized: "simctl did not answer: \(deviceResult.summary)"))])
        }
        let runtimeResult = await Shell.run("xcrun", ["simctl", "runtime", "list", "-j"], timeout: 60)
        let runtimes = SimRuntime.decodeList(Data(runtimeResult.stdout.utf8))

        var items = runtimeItems(runtimes, list: list)
        items += deviceItems(list, context: context)
        let testDevices = context.path("Library/Developer/XCTestDevices")
        let cacheCandidates = [
            Candidate(id: "sim.caches", category: category, title: String(localized: "CoreSimulator caches"),
                      paths: [context.path("Library/Developer/CoreSimulator/Caches")], safety: .safe,
                      section: .simCaches,
                      note: String(localized: "Shared caches of the simulators, rebuilt at the next boot."),
                      blockedBy: Self.simulatorApp,
                      roots: [context.path("Library/Developer/CoreSimulator")]),
            Candidate(id: "sim.logs", category: category, title: String(localized: "Simulator logs"),
                      paths: [context.path("Library/Logs/CoreSimulator")], safety: .safe,
                      section: .simCaches, roots: [context.path("Library/Logs")]),
            // Parallel testing clones the simulators into their own device set.
            Candidate(id: "sim.testclones", category: category, title: String(localized: "Test clones"),
                      paths: [testDevices], safety: .safe,
                      method: .commands([Self.xcrun(["--set", testDevices, "delete", "all"])]),
                      section: .simCaches,
                      note: String(localized: "Copies of simulators made by parallel testing. Xcode makes them again at the next parallel test run."),
                      blockedBy: AppRef(name: "Simulator", bundleIDs: ["com.apple.iphonesimulator"], processNames: ["launchd_sim", "xcodebuild"]),
                      roots: [context.path("Library/Developer")]),
        ]
        items += await Measure.items(cacheCandidates + deviceCaches(list))
        return ScanReport(items: items)
    }

    /// The Simulator app, or any booted simulator (each runs a `launchd_sim`), even one started without the app.
    static let simulatorApp = AppRef(name: "Simulator", bundleIDs: ["com.apple.iphonesimulator"], processNames: ["launchd_sim"])

    static var firstLaunchNotice: Notice {
        Notice(text: String(localized: "Open Xcode once to finish its setup: until then, simulators cannot be listed without an administrator password."))
    }

    /// Folders inside a simulator that hold only what it downloads or writes as it runs: assets (voices, fonts,
    /// models), unified logs, the apps' caches, temporary files. Never `Containers` (the apps and their data).
    static let deviceCacheNames = ["Library/Caches", "private/var/MobileAsset/AssetsV2", "var/db/diagnostics",
                                     "var/db/uuidtext", "tmp"]

    /// The contents of those folders in every shut-down simulator: the folders stay.
    static func deviceCacheFolders(_ list: SimDeviceList) -> [String] {
        list.devices.values.joined().filter { $0.state == "Shutdown" && $0.isAvailable != false }
            .compactMap(\.dataPath).flatMap { data in deviceCacheNames.map { data + "/" + $0 } }
    }

    private func deviceCaches(_ list: SimDeviceList) -> [Candidate] {
        let folders = Self.deviceCacheFolders(list).filter(DiskUsage.isDirectory)
        guard !folders.isEmpty else { return [] }
        let devices = Set(folders.compactMap { folder in folder.range(of: "/data/").map { String(folder[..<$0.lowerBound]) } }).count
        return [Candidate(id: "sim.devicecaches", category: category,
                          title: String(localized: "Caches inside simulators"),
                          paths: folders.flatMap { folder in DiskUsage.entries(folder).map { folder + "/" + $0 } },
                          safety: .safe, method: .remove,
                          detail: String(localized: "\(devices) shut-down simulator(s)"), section: .simCaches,
                          note: String(localized: "Downloaded assets, logs, app caches and temporary files of the simulators that are shut down. Their apps and data stay. Rebuilt when they run again."),
                          blockedBy: Self.simulatorApp,
                          roots: folders)]
    }

    /// Runtimes another one replaces: same runtime identifier, a newer build that is ready (what `simctl runtime delete
    /// --outdated` removes).
    static func outdatedRuntimes(_ runtimes: [SimRuntime]) -> Set<String> {
        // Builds such as `24B5` and `24B119`: numeric parts compare as numbers.
        Set(runtimes.filter { runtime in
            runtimes.contains { other in
                other.runtimeIdentifier != nil && other.runtimeIdentifier == runtime.runtimeIdentifier && other.state == "Ready"
                    && (runtime.build ?? "").compare(other.build ?? "", options: .numeric) == .orderedAscending
            }
        }.map(\.identifier))
    }

    /// simctl can list one disk image twice, once `Ready` and once `Unusable` ("Cryptex Mount Preferred"), at the same
    /// path. Deleting the second would take the image the first runs on: only the one in use is listed.
    static func distinctRuntimes(_ runtimes: [SimRuntime]) -> [SimRuntime] {
        runtimes.filter { runtime in
            guard let path = runtime.path else { return true }
            let same = runtimes.filter { $0.path == path }
            return (same.first { $0.state == "Ready" } ?? same.first)?.identifier == runtime.identifier
        }
    }

    func runtimeItems(_ listed: [SimRuntime], list: SimDeviceList) -> [Item] {
        let runtimes = Self.distinctRuntimes(listed)
        let outdated = Self.outdatedRuntimes(runtimes)
        return runtimes.compactMap { runtime in
            // Another ready image of the same runtime keeps its simulators working when this one goes.
            // Without both paths, nothing says they are two images (`distinctRuntimes`).
            let twin = runtimes.contains { $0.identifier != runtime.identifier && $0.runtimeIdentifier == runtime.runtimeIdentifier
                && $0.runtimeIdentifier != nil && $0.state == "Ready" && $0.path != nil && runtime.path != nil }
            let devices = twin ? [] : list.devices[runtime.runtimeIdentifier ?? ""] ?? []
            let booted = devices.filter(\.isBooted)
            var badges: [String] = []
            // Any other state (being verified, installed or deleted) is not a reason to call it unusable.
            let unusable = runtime.state?.caseInsensitiveCompare("Unusable") == .orderedSame
            if unusable { badges.append(String(localized: "Unusable")) }
            if outdated.contains(runtime.identifier) { badges.append(String(localized: "Outdated")) }
            if devices.isEmpty, !twin { badges.append(String(localized: "Unused")) }
            if let suffix = runtime.deviceSuffix { badges.append(suffix) }
            let names = devices.map(\.name).sorted()
            var note = twin ? String(localized: "Another copy of this runtime stays: its simulators keep working.")
                : devices.isEmpty
                ? String(localized: "No simulator uses it.")
                : String(localized: "Used by \(devices.count) simulator(s): \(names.prefix(4).joined(separator: ", ")). They become unavailable.")
            if runtime.deviceSuffix != nil {
                note += " " + String(localized: "This runtime exists only for the device models that need it.")
            }
            let commands = booted.map { Self.xcrun(["shutdown", $0.udid]) } + [Self.xcrun(["runtime", "delete", runtime.identifier])]
            let section = devices.isEmpty ? ItemSection.simUnusedRuntimes : .simRuntimes
            let title = "\(runtime.platformName) \(runtime.version ?? "?")" + (runtime.build.map { " (\($0))" } ?? "")
            var item = Item(id: "sim.runtime:\(runtime.identifier)", category: category, title: title,
                            detail: runtime.runtimeIdentifier ?? runtime.identifier, group: section.title, section: section,
                            size: runtime.sizeBytes ?? 0, lastUsed: Dates.parseISO(runtime.lastUsedAt),
                            // Any runtime takes gigabytes to download again: Safe only when a ready copy of it stays.
                            safety: unusable && twin ? .safe : devices.isEmpty ? .review : .caution,
                            action: runtime.deletable == false ? .none : .run(commands), note: note, badges: badges)
            item.locations = [runtime.path].compactMap { $0 }
            return item
        }
    }

    /// `com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4` → `iOS 27.2 (iPhone19-4)`
    static func runtimeLabel(_ identifier: String) -> String {
        let name = identifier.split(separator: ".").last.map(String.init) ?? identifier
        let parts = name.split(separator: "-").map(String.init)
        guard let platform = parts.first else { return identifier }
        let numbers = parts.dropFirst().prefix { Int($0) != nil }
        let rest = parts.dropFirst(1 + numbers.count)
        return ([platform, numbers.joined(separator: ".")].filter { !$0.isEmpty }.joined(separator: " "))
            + (rest.isEmpty ? "" : " (\(rest.joined(separator: "-")))")
    }

    /// `…/Devices/<udid>/data` → `…/Devices/<udid>`: the folder holding the simulator.
    static func deviceFolder(_ device: SimDeviceList.Device) -> String? {
        device.dataPath.map { ($0 as NSString).deletingLastPathComponent }
    }

    func deviceItems(_ list: SimDeviceList, context: ScanContext) -> [Item] {
        let all = list.devices.flatMap { runtime, devices in devices.map { (runtime, $0) } }
        let unavailable = all.filter { $0.1.isAvailable == false }
        var items: [Item] = []
        if !unavailable.isEmpty {
            let size = unavailable.reduce(Int64(0)) { $0 + ($1.1.dataPathSize ?? 0) + ($1.1.logPathSize ?? 0) }
            var item = Item(id: "sim.unavailable", category: category,
                            title: String(localized: "Unavailable simulators (\(unavailable.count))"),
                            detail: unavailable.map(\.1.name).sorted().joined(separator: ", "),
                            group: ItemSection.simBroken.title, section: .simBroken, size: size, safety: .review,
                            action: .run([Self.xcrun(["delete", "unavailable"])]),
                            note: String(localized: "Their runtime is gone: they cannot boot. Installed again, it would bring them back with their apps and data."))
            item.locations = unavailable.compactMap { Self.deviceFolder($0.1) }
            items.append(item)
        }
        for (runtime, device) in all where device.isAvailable != false {
            let size = (device.dataPathSize ?? 0) + (device.logPathSize ?? 0)
            var badges: [String] = []
            if device.isBooted { badges.append(String(localized: "Running")) }
            let commands = (device.isBooted ? [Self.xcrun(["shutdown", device.udid])] : []) + [Self.xcrun(["delete", device.udid])]
            let section = device.isSimslim ? ItemSection.simDedicated : .simDevices
            var item = Item(id: "sim.device:\(device.udid)", category: category, title: device.name,
                            detail: Self.runtimeLabel(runtime), group: section.title, section: section,
                            size: size, lastUsed: Dates.parseISO(device.lastUsedAt),
                            safety: device.isSimslim || device.isBooted ? .caution : .review,
                            action: .run(commands),
                            note: device.isSimslim
                              ? String(localized: "Made by simslim for one app: another session may be using it.")
                              : String(localized: "Deletes the simulator with its apps and data. Recreate it in Xcode > Devices if needed."),
                            badges: badges)
            item.locations = [Self.deviceFolder(device)].compactMap { $0 }
            items.append(item)
        }
        return items
    }
}
