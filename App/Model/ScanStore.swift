import AppKit
import Foundation
import Observation

/// One cleanup run: its items, their outcomes as they come, and the disk space gained.
@Observable
final class CleanupSession {
    let items: [Item]
    var outcomes: [String: CleanOutcome] = [:]
    var currentID: String?
    var finished = false
    /// Strictly free space gained (statfs delta): what really came back.
    var freedOnDisk: Int64 = 0
    /// Stop was pressed: the running item is interrupted, the ones after it are left alone.
    var stopping = false
    /// When the running item began, and what it is doing (refreshed twice a second).
    var startedAt: Date?
    var live = CleanProgress()
    /// Free space gained since the cleanup began, refreshed with `live`.
    var freedSoFar: Int64 = 0

    @ObservationIgnored var monitor: CleanMonitor?
    @ObservationIgnored var task: Task<CleanOutcome, Never>?

    init(items: [Item]) { self.items = items }

    var wasStopped: Bool { outcomes.values.contains(where: \.stopped) }

    var trashedSize: Int64 {
        items.filter { if case .trash = $0.action { outcomes[$0.id]?.ok == true } else { false } }.reduce(0) { $0 + $1.size }
    }

    var failures: [CleanOutcome] { outcomes.values.filter { !$0.ok && !$0.stopped } }
}

@Observable
final class ScanStore {
    struct CategoryState {
        var report = ScanReport()
        var scanning = false
        var scannedAt: Date?
        /// Shown from the last launch until this launch's scan replaces it: its items cannot be selected meanwhile.
        var fromLastLaunch = false
    }

    var states: [CategoryID: CategoryState] = [:]
    var selection: Set<String> = []
    var runningBundleIDs: Set<String> = []
    /// Kernel names of the user's processes, for apps without a bundle (`AppRef.processNames`).
    var runningProcessNames: Set<String> = []
    /// Executables, working folders and path arguments of the user's processes (`AppRef.folders`). Read before each
    /// scan and cleanup only: reading every process's arguments costs more than its name.
    var runningLocations: [String] = [] { didSet { busyFolders = [:] } }
    @ObservationIgnored private var busyFolders: [String: Bool] = [:]
    var fullDiskAccess = FullDiskAccess.isGranted()
    var cleanup: CleanupSession?
    var resources = ResourceSnapshot()
    var disk = DiskUsage.volumeSpace()
    let volumeName = DiskUsage.volumeName()
    let settings = AppSettings()

    /// True while MacDust waits for the Docker engine to answer after its app was started.
    var waitingForDocker = false

    @ObservationIgnored private var tasks: [CategoryID: Task<Void, Never>] = [:]
    @ObservationIgnored private var dockerWait: Task<Void, Never>?
    @ObservationIgnored private var appsObservation: NSKeyValueObservation?
    /// Whether an app running a Docker engine was open at the last check (nil before the first one).
    @ObservationIgnored private var dockerAppOpen: Bool?
    /// The last wait ended without an answer: scans no longer start a new one until Docker is started again.
    @ObservationIgnored private var dockerGaveUp = false
    /// Set by `restoreLastScan`: finished scans are kept for the next launch. A preview harness never writes them.
    @ObservationIgnored private var keepsResults = false
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    init() {
        refreshRunningApps()
        // KVO, not the launch notifications: those skip menu bar apps such as Docker Desktop.
        appsObservation = NSWorkspace.shared.observe(\.runningApplications, options: []) { [weak self] _, _ in
            Task { @MainActor in self?.refreshRunningApps() }
        }
    }

    /// Polls the engine after Docker's app starts (it answers 5 to 60 s later), then rescans the Docker category.
    func waitForDocker() {
        dockerWait?.cancel()
        waitingForDocker = true
        dockerGaveUp = false
        dockerWait = Task {
            var answered = false
            for _ in 0..<90 {
                try? await Task.sleep(for: .seconds(2))
                // A newer wait replaced this one, or Docker quit: it owns the state now.
                if Task.isCancelled { return }
                if await DockerScanner.engineAnswers() {
                    answered = true
                    break
                }
            }
            guard !Task.isCancelled else { return }
            dockerGaveUp = !answered
            waitingForDocker = false
            scan([.docker])
        }
    }

    // MARK: Scanning

    var isScanning: Bool { states.values.contains { $0.scanning } }

    /// Shows the last launch's results at once (this launch's scan replaces them category by category) and keeps
    /// every new scan for the next launch.
    func restoreLastScan() {
        keepsResults = true
        for (id, entry) in ScanCache.load() where states[id] == nil {
            states[id] = CategoryState(report: entry.report, scannedAt: entry.scannedAt, fromLastLaunch: true)
        }
    }

    /// No scan of this launch has finished or is running: the window starts one.
    var needsLaunchScan: Bool {
        !isScanning && !states.values.contains { $0.scannedAt != nil && !$0.fromLastLaunch }
    }

    /// Writes the results a moment after the last change, off the main thread.
    private func keepResults() {
        guard keepsResults else { return }
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            let entries = states.compactMapValues { state in
                state.scannedAt.map { ScanCache.Entry(report: state.report, scannedAt: $0) }
            }
            await Parallel.run { ScanCache.save(entries) }
        }
    }
    var lastScan: Date? { states.values.compactMap(\.scannedAt).max() }

    func makeContext() -> ScanContext {
        fullDiskAccess = FullDiskAccess.isGranted()
        return ScanContext(projectRoots: settings.projectRoots, excludedPaths: settings.excludedPaths,
                           staleDays: settings.staleDays, transcriptDays: settings.transcriptDays,
                           fullDiskAccess: fullDiskAccess)
    }

    func scanAll() { scan(CategoryID.allCases) }

    func scan(_ categories: [CategoryID]) {
        refreshRunningApps()
        refreshRunningLocations()
        let context = makeContext()
        disk = DiskUsage.volumeSpace()
        for id in categories {
            guard let scanner = Scanners.all.first(where: { $0.category == id }) else { continue }
            tasks[id]?.cancel()
            states[id, default: CategoryState()].scanning = true
            tasks[id] = Task {
                let report = await Task.detached(priority: .userInitiated) { await scanner.scan(context) }.value
                guard !Task.isCancelled else { return }
                states[id] = CategoryState(report: report, scanning: false, scannedAt: Date())
                // Docker's app is open but its engine does not answer yet (it starts 5 to 60 s later): wait for it.
                if id == .docker, dockerAppOpen == true, !waitingForDocker, !dockerGaveUp,
                   report.notices.contains(where: DockerScanner.isEngineDown) {
                    waitForDocker()
                }
                // Items that lost their Safe mark in this scan are hidden by "Safe only", hence unchecked as well, and so
                // are those it only shows from now on (a build folder Git has come to track).
                let known = Set(actionableItems.map(\.id))
                selection.formIntersection(known)
                keepResults()
            }
        }
    }

    // MARK: Items

    /// What the scan found, less what the user ignored or put in a folder to never touch.
    /// With "Safe only", nothing but the items marked Safe.
    func items(in category: CategoryID) -> [Item] {
        Self.visible(states[category]?.report.items ?? [], ignored: Set(settings.ignoredItems.map(\.id)),
                     neverTouch: settings.excludedPaths, safeOnly: settings.safeOnly)
    }

    /// Items less the ignored ones and those whose every path lies in a "Never touch" folder.
    nonisolated static func visible(_ items: [Item], ignored: Set<String>, neverTouch: [String], safeOnly: Bool = false) -> [Item] {
        items.filter { item in
            (!safeOnly || item.isSafeToClean) && !ignored.contains(item.id)
                && (neverTouch.isEmpty || item.finderPaths.isEmpty || !item.finderPaths.allSatisfy { isInside($0, neverTouch) })
        }
    }

    nonisolated static func isInside(_ path: String, _ folders: [String]) -> Bool {
        folders.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    /// Why the user's settings forbid cleaning the item: ignored, or one of its paths in a "Never touch" folder.
    nonisolated static func settingsRefusal(_ item: Item, ignored: Set<String>, neverTouch: [String]) -> String? {
        if ignored.contains(item.id) { return String(localized: "You chose to ignore it.") }
        if item.finderPaths.contains(where: { isInside($0, neverTouch) }) {
            return String(localized: "It is in a folder you chose to never touch.")
        }
        return nil
    }

    func settingsRefusal(_ item: Item) -> String? {
        Self.settingsRefusal(item, ignored: Set(settings.ignoredItems.map(\.id)), neverTouch: settings.excludedPaths)
    }

    func ignore(_ item: Item) {
        guard !settings.ignoredItems.contains(where: { $0.id == item.id }) else { return }
        settings.ignoredItems.append(IgnoredItem(id: item.id, title: item.title, category: item.category, detail: item.detail))
        selection.remove(item.id)
    }

    /// "Safe only" on or off. What it hides is unchecked too: nothing out of sight is ever cleaned.
    func setSafeOnly(_ on: Bool) {
        settings.safeOnly = on
        if on { selection.formIntersection(allItems.map(\.id)) }
    }

    /// Every item marked Safe that can be cleaned now, on every page.
    var safeItems: [Item] { allItems.filter { $0.isSafeToClean && canSelect($0) } }

    func unignore(_ id: String) { settings.ignoredItems.removeAll { $0.id == id } }
    var allItems: [Item] { CategoryID.allCases.flatMap { items(in: $0) } }
    var actionableItems: [Item] { allItems.filter(\.action.isActionable) }

    /// What the listed items weigh when MacDust cleans none of them (unused apps, libraries): shown for information.
    func informativeTotal(in category: CategoryID) -> Int64 { items(in: category).reduce(0) { $0 + $1.size } }

    static func total(_ items: [Item]) -> Int64 { items.filter(\.action.isActionable).reduce(0) { $0 + $1.size } }

    func total(in category: CategoryID) -> Int64 { Self.total(items(in: category)) }

    /// Categories that found something, or are still looking.
    var visibleCategories: [CategoryID] {
        CategoryID.allCases.filter { id in
            guard let state = states[id] else { return true }
            if settings.safeOnly, !state.scanning { return !items(in: id).isEmpty }
            return state.scanning || !state.report.items.isEmpty || !state.report.notices.isEmpty
        }
    }

    /// What is checked, on every page: the review sheet lists all of it, whatever page opens it.
    var selectedItems: [Item] { actionableItems.filter { selection.contains($0.id) } }

    // MARK: Running apps

    func refreshRunningApps() {
        runningBundleIDs = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        runningProcessNames = RunningProcesses.names()
        // Docker started or quit outside MacDust: the Docker page follows.
        let dockerOpen = !runningBundleIDs.isDisjoint(with: DockerScanner.engineApps)
        let wasOpen = dockerAppOpen
        dockerAppOpen = dockerOpen
        guard let wasOpen, wasOpen != dockerOpen else { return }
        if dockerOpen {
            waitForDocker()
        } else {
            dockerWait?.cancel()
            waitingForDocker = false
            if states[.docker] != nil { scan([.docker]) }
        }
    }

    /// The app to close before this item can be cleaned, if it is open.
    func blockingApp(for item: Item) -> AppRef? {
        guard let app = item.blockedBy else { return nil }
        if app.bundleIDs.contains(where: runningBundleIDs.contains) || app.processNames.contains(where: runningProcessNames.contains) {
            return app
        }
        guard let folder = app.folders.first(where: isBusy) else { return nil }
        return AppRef(name: String(localized: "programs running from \(DisplayPath.tilde(folder))"))
    }

    /// Before a scan, a cleanup and when the review sheet opens.
    func refreshRunningLocations() { runningLocations = RunningProcesses.locations() }

    /// Rows ask in their body: the answer is kept until the next read of the processes.
    private func isBusy(_ folder: String) -> Bool {
        if let known = busyFolders[folder] { return known }
        let busy = RunningProcesses.isBusy(folder, in: runningLocations)
        busyFolders[folder] = busy
        return busy
    }

    func quit(_ app: AppRef) {
        for id in app.bundleIDs {
            NSRunningApplication.runningApplications(withBundleIdentifier: id).forEach { $0.terminate() }
        }
    }

    /// Items shown from the last launch wait for this launch's scan of their category: what they hold may have changed.
    func canSelect(_ item: Item) -> Bool { item.action.isActionable && states[item.category]?.fromLastLaunch != true }

    // MARK: Cleaning

    func clean(_ selected: [Item]) async {
        let items = selected.enumerated().sorted { ($0.element.cleanupPhase, $0.offset) < ($1.element.cleanupPhase, $1.offset) }
            .map(\.element)
        let session = CleanupSession(items: items)
        cleanup = session
        let before = DiskUsage.freeBytes()
        refreshRunningApps()
        refreshRunningLocations()
        let ticker = Task {
            while !Task.isCancelled {
                if let progress = session.monitor?.progress, progress != session.live { session.live = progress }
                session.freedSoFar = max(0, DiskUsage.freeBytes() - before)
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        for item in items {
            if session.stopping {
                session.outcomes[item.id] = CleanOutcome(itemID: item.id, ok: false, freed: 0, message: "", stopped: true)
                continue
            }
            session.currentID = item.id
            if let app = blockingApp(for: item) {
                session.outcomes[item.id] = CleanOutcome(itemID: item.id, ok: false, freed: 0,
                                                         message: String(localized: "Quit \(app.name) first."))
                continue
            }
            // The review sheet holds the items it opened with: one a later scan judged otherwise is not cleaned as before.
            if let current = states[item.category]?.report.items.first(where: { $0.id == item.id }),
               current.action != item.action || current.safety > item.safety {
                session.outcomes[item.id] = CleanOutcome(itemID: item.id, ok: false, freed: 0,
                                                         message: String(localized: "It changed since you selected it: check it again."))
                continue
            }
            if let reason = settingsRefusal(item) {
                session.outcomes[item.id] = CleanOutcome(itemID: item.id, ok: false, freed: 0, message: reason)
                continue
            }
            if let id = item.absentApp, AppCacheScanner.isInstalled(bundleID: id, resolve: AppCacheScanner.launchServicesKnows) {
                session.outcomes[item.id] = CleanOutcome(itemID: item.id, ok: false, freed: 0,
                                                         message: String(localized: "Its app is installed again: scan again."))
                continue
            }
            let monitor = CleanMonitor()
            session.monitor = monitor
            session.live = CleanProgress()
            session.startedAt = Date()
            let task = Task.detached(priority: .userInitiated) { await Cleaner.clean(item, monitor: monitor) }
            session.task = task
            session.outcomes[item.id] = await task.value
            session.task = nil
            session.monitor = nil
        }
        ticker.cancel()
        session.currentID = nil
        session.freedOnDisk = max(0, DiskUsage.freeBytes() - before)
        session.finished = true
        selection.subtract(items.map(\.id))
        var touched = Set(items.map(\.category))
        if items.contains(where: { if case .trash = $0.action { true } else { false } }) { touched.insert(.system) }
        scan(Array(touched))
    }

    /// Puts back what a cleanup moved to the Trash, logs it (the space counts again) and rescans its category.
    func putBack(_ entry: LogEntry, items: [TrashedPath]) -> [String] {
        let result = TrashRestore.putBack(items)
        if !result.restored.isEmpty {
            let share = entry.freed * Int64(result.restored.count) / Int64(max(1, entry.trashed?.count ?? 1))
            ActivityLog.append(LogEntry(date: Date(), category: entry.category, title: entry.title,
                                        action: "put back " + result.restored.map(\.original).joined(separator: ", "),
                                        ok: true, freed: -share,
                                        message: String(localized: "Put back: \(result.restored.count) item(s).")))
            if let category = CategoryID(rawValue: entry.category) { scan([category]) }
        }
        return result.failures
    }

    /// Interrupts the running item (a command like Ctrl-C; a folder being deleted is finished) and skips the rest.
    func stopCleanup() {
        guard let session = cleanup, !session.finished, !session.stopping else { return }
        session.stopping = true
        session.task?.cancel()
    }

    // MARK: Resources

    func refreshResources() async {
        resources = await Parallel.run { ResourceMonitor.snapshot() }
    }
}
