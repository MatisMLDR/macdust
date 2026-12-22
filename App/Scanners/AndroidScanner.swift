import Foundation

/// Android Studio, the SDK, the emulator, Gradle and Kotlin/Native. Folders given by `ANDROID_HOME`,
/// `ANDROID_USER_HOME`, `ANDROID_AVD_HOME`, `GRADLE_USER_HOME` or `KONAN_DATA_DIR` in the shell files are followed.
/// SDK packages are deleted as folders: the SDK Manager finds packages by their `package.xml`, and `sdkmanager`
/// needs a Java runtime that an app opened from the Finder does not have.
nonisolated struct AndroidScanner: CategoryScanner {
    let category = CategoryID.android
    static let studio = AppRef(name: "Android Studio", bundleIDs: ["com.google.android.studio", "com.google.android.studio-EAP"])
    static let emulator = AppRef(name: "Android Emulator",
                                 processNames: ["qemu-system-aarch64", "qemu-system-x86_64", "emulator"])

    func scan(_ context: ScanContext) async -> ScanReport {
        let ides = IDEDataDirs.installed(home: context.home).filter { $0.bundleID?.hasPrefix("com.google.android.studio") == true
            || $0.dataDirectory?.hasPrefix("AndroidStudio") == true }
        var candidates = virtualDevices(context)
        for sdk in Self.sdkRoots(context, studio: ides) { candidates += sdkPackages(sdk) }
        candidates += gradle(context)
        candidates += kotlin(context)
        candidates += studioData(context, installed: ides)
        let userHome = Self.userHome(context)
        candidates.append(Candidate(id: "android.cache:.android/cache", category: category,
                                    title: String(localized: "Android cache"), paths: [userHome + "/cache"], safety: .safe,
                                    group: String(localized: "Caches"),
                                    note: String(localized: "Downloaded again by the next build. Stop running builds first."),
                                    blockedBy: Self.studio, roots: [userHome]))
        // Android Gradle Plugin's build cache before 4.1: nothing writes it any more.
        candidates.append(Candidate(id: "android.cache:.android/build-cache", category: category,
                                    title: String(localized: "Old Android build cache"), paths: [userHome + "/build-cache"],
                                    safety: .safe, group: String(localized: "Caches"),
                                    note: String(localized: "Written by Android Gradle Plugin versions before 4.1. Current builds do not use it."),
                                    blockedBy: Self.studio, roots: [userHome]))
        return ScanReport(items: await Measure.items(candidates))
    }

    // MARK: Locations

    /// `ANDROID_USER_HOME`, else `~/.android`.
    static func userHome(_ context: ScanContext) -> String {
        ShellProfile.paths(of: "ANDROID_USER_HOME", home: context.home).first ?? context.path(".android")
    }

    /// `ANDROID_AVD_HOME`, else `<user home>/avd`.
    static func avdRoot(_ context: ScanContext) -> String {
        ShellProfile.paths(of: "ANDROID_AVD_HOME", home: context.home).first ?? userHome(context) + "/avd"
    }

    /// The default SDK, the ones named in the shell files, and the one each Android Studio is set to.
    static func sdkRoots(_ context: ScanContext, studio: [IDEDataDirs.Installed]) -> [String] {
        var paths = [context.path("Library/Android/sdk")]
        paths += ShellProfile.paths(of: "ANDROID_HOME", home: context.home)
        paths += ShellProfile.paths(of: "ANDROID_SDK_ROOT", home: context.home)
        let support = context.path("Library/Application Support/Google")
        let configs = Set(studio.compactMap(\.dataDirectory))
            .union(DiskUsage.entries(support).filter { $0.hasPrefix("AndroidStudio") })
        for config in configs.sorted() {
            let xml = (try? String(contentsOfFile: support + "/" + config + "/options/other.xml", encoding: .utf8)) ?? ""
            if let path = sdkPath(otherXML: xml, home: context.home) { paths.append(path) }
        }
        var seen: Set<String> = []
        return paths.filter { path in
            guard path.hasPrefix(context.home + "/"), DiskUsage.isDirectory(path),
                  ["platform-tools", "build-tools", "system-images", "platforms", "ndk"].contains(where: { DiskUsage.exists(path + "/" + $0) })
            else { return false }
            let real = realpath(path, nil).map { pointer in defer { free(pointer) }; return String(cString: pointer) } ?? path
            return seen.insert(real).inserted
        }
    }

    /// `<property name="android.sdk.path" value="$USER_HOME$/Library/Android/sdk" />` in Studio's `options/other.xml`.
    static func sdkPath(otherXML xml: String, home: String) -> String? {
        guard let name = xml.range(of: "name=\"android.sdk.path\"") else { return nil }
        let elementStart = xml[..<name.lowerBound].range(of: "<", options: .backwards)?.lowerBound ?? name.lowerBound
        let elementEnd = xml[name.upperBound...].firstIndex(of: ">") ?? xml.endIndex
        let element = xml[elementStart..<elementEnd]
        guard let value = element.range(of: "value=\"") else { return nil }
        let rest = element[value.upperBound...]
        let path = String(rest.prefix { $0 != "\"" }).replacingOccurrences(of: "$USER_HOME$", with: home)
        return path.hasPrefix("/") ? path : nil
    }

    // MARK: Emulator

    /// The AVD an emulator process runs: `-avd Pixel_8` or `@Pixel_8`.
    static func runningAVDName(arguments: [String]) -> String? {
        if let index = arguments.firstIndex(of: "-avd"), index + 1 < arguments.count { return arguments[index + 1] }
        return arguments.dropFirst().first { $0.hasPrefix("@") && $0.count > 1 }.map { String($0.dropFirst()) }
    }

    private func virtualDevices(_ context: ScanContext) -> [Candidate] {
        let avdRoot = Self.avdRoot(context)
        let avds = DiskUsage.entries(avdRoot).filter { $0.hasSuffix(".avd") }
        guard !avds.isEmpty else { return [] }
        let running = Set(RunningProcesses.current().filter { Self.emulator.processNames.contains($0.name) }
            .compactMap { Self.runningAVDName(arguments: LibProc.arguments(of: $0.pid)) })
        var candidates: [Candidate] = []
        for avd in avds {
            let name = (avd as NSString).deletingPathExtension
            let isRunning = running.contains(name)
            let badges = isRunning ? [String(localized: "Running")] : []
            candidates.append(Candidate(id: "android.avd:\(name)", category: category, title: name,
                                        paths: [avdRoot + "/" + avd, avdRoot + "/" + name + ".ini"],
                                        safety: isRunning ? .caution : .review, method: .remove,
                                        group: String(localized: "Virtual devices"),
                                        note: String(localized: "Deletes the emulator and its data."), badges: badges,
                                        blockedBy: Self.emulator, roots: [avdRoot]))
            // `default_boot` is what the emulator saves on its own when it closes; any other one was saved by the user.
            let snapshots = avdRoot + "/" + avd + "/snapshots"
            let saved = Measure.subdirectories(snapshots).filter { ($0 as NSString).lastPathComponent != "default_boot" }
            candidates.append(Candidate(id: "android.snapshots:\(name)", category: category,
                                        title: String(localized: "Quick boot state of \(name)"),
                                        paths: [snapshots + "/default_boot"], safety: isRunning ? .caution : .safe,
                                        method: .remove, group: String(localized: "Emulator snapshots"),
                                        note: String(localized: "The state the emulator saves when it closes. It keeps its apps and data; its next start is a cold boot."),
                                        badges: badges, blockedBy: Self.emulator, roots: [snapshots]))
            candidates.append(Candidate(id: "android.savedsnapshots:\(name)", category: category,
                                        title: String(localized: "Snapshots you saved in \(name)"), paths: saved, safety: .caution,
                                        group: String(localized: "Emulator snapshots"),
                                        note: String(localized: "Emulator states you saved by hand: they cannot be made again. Goes to the Trash."),
                                        badges: badges, blockedBy: Self.emulator, roots: [snapshots]))
        }
        return candidates
    }

    // MARK: SDK

    /// `<localPackage path="ndk;26.1.10909125">` and `<display-name>NDK (Side by side) 26.1.10909125</display-name>`.
    static func packageInfo(xml: String) -> (path: String?, displayName: String?) {
        func value(after marker: String, until end: Character) -> String? {
            guard let range = xml.range(of: marker) else { return nil }
            let text = String(xml[range.upperBound...].prefix { $0 != end }).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
        return (value(after: "<localPackage path=\"", until: "\""), value(after: "<display-name>", until: "<"))
    }

    /// One folder per version: the newest is marked, the others are old versions.
    private struct PackageFolder {
        let folder: String
        let group: String
        let safety: Safety
        let note: String
    }

    private func sdkPackages(_ sdk: String) -> [Candidate] {
        let again = String(localized: "Downloaded again from the SDK Manager, or by Gradle, when a project needs this version.")
        let folders = [
            PackageFolder(folder: "ndk", group: "NDK", safety: .review, note: again),
            PackageFolder(folder: "build-tools", group: String(localized: "Build tools"), safety: .review, note: again),
            PackageFolder(folder: "platforms", group: String(localized: "Platforms"), safety: .review,
                          note: String(localized: "Needed to build a project whose compileSdk is this level: Gradle downloads it again.")),
            PackageFolder(folder: "sources", group: String(localized: "Sources"), safety: .review,
                          note: String(localized: "Android source code shown by Android Studio. Downloaded again from the SDK Manager.")),
            PackageFolder(folder: "cmake", group: "CMake", safety: .review, note: again),
            PackageFolder(folder: "cmdline-tools", group: String(localized: "Command-line tools"), safety: .review, note: again),
        ]
        var candidates: [Candidate] = []
        for spec in folders {
            let root = sdk + "/" + spec.folder
            var dirs = Measure.subdirectories(root)
            if spec.folder == "cmdline-tools" {
                // `latest` is the one in use; numbered folders are older copies kept by the SDK Manager.
                let hasLatest = dirs.contains { ($0 as NSString).lastPathComponent == "latest" }
                dirs = dirs.filter { ($0 as NSString).lastPathComponent != "latest" }
                if !hasLatest, let newest = Self.newest(dirs) { dirs.removeAll { $0 == newest } }
            }
            let newest = spec.folder == "cmdline-tools" ? nil : Self.newest(dirs)
            for path in dirs {
                let name = (path as NSString).lastPathComponent
                let xml = (try? String(contentsOfFile: path + "/package.xml", encoding: .utf8)) ?? ""
                let info = Self.packageInfo(xml: xml)
                let badge = path == newest ? String(localized: "Most recent") : String(localized: "Old version")
                candidates.append(Candidate(id: "android.sdk:\(path)", category: category,
                                            title: info.displayName ?? "\(spec.group) \(name)", paths: [path],
                                            safety: spec.safety, method: .remove, detail: info.path,
                                            group: spec.group, note: spec.note, badges: [badge],
                                            blockedBy: Self.studio, roots: [root]))
            }
        }
        candidates.append(Candidate(id: "android.sdk:\(sdk)/ndk-bundle", category: category,
                                    title: String(localized: "NDK (ndk-bundle)"), paths: [sdk + "/ndk-bundle"],
                                    safety: .review, method: .remove, group: "NDK",
                                    note: String(localized: "The NDK's old single location. Current Gradle versions use ndk/<version> instead."),
                                    badges: [String(localized: "Old version")], blockedBy: Self.studio, roots: [sdk]))
        candidates.append(Candidate(id: "android.sdk:\(sdk)/downloads", category: category,
                                    title: String(localized: "Unfinished SDK downloads"),
                                    paths: [sdk + "/.temp", sdk + "/.downloadIntermediates"], safety: .safe, method: .remove,
                                    group: String(localized: "Caches"),
                                    note: String(localized: "Left by interrupted SDK Manager downloads."),
                                    blockedBy: Self.studio, roots: [sdk]))
        candidates.append(Candidate(id: "android.sdk:\(sdk)/extras", category: category,
                                    title: String(localized: "Legacy support repositories"),
                                    paths: [sdk + "/extras/android/m2repository", sdk + "/extras/google/m2repository"],
                                    safety: .review, method: .remove, group: String(localized: "Extras"),
                                    note: String(localized: "Old offline copies of the support libraries. Gradle downloads them from Google's Maven repository now."),
                                    blockedBy: Self.studio, roots: [sdk + "/extras"]))
        candidates += systemImages(sdk)
        return candidates
    }

    private static func newest(_ paths: [String]) -> String? {
        paths.max { ToolLocator.compareVersions(($0 as NSString).lastPathComponent, ($1 as NSString).lastPathComponent) }
    }

    private func systemImages(_ sdk: String) -> [Candidate] {
        let images = sdk + "/system-images"
        var candidates: [Candidate] = []
        for api in Measure.subdirectories(images) {
            for tag in Measure.subdirectories(api) {
                for abi in Measure.subdirectories(tag) {
                    let parts = [api, tag, abi].map { ($0 as NSString).lastPathComponent }
                    candidates.append(Candidate(id: "android.image:\(sdk):\(parts.joined(separator: ";"))", category: category,
                                                title: parts.joined(separator: " · "), paths: [abi], safety: .review,
                                                method: .remove, detail: "system-images;" + parts.joined(separator: ";"),
                                                group: String(localized: "System images"),
                                                note: String(localized: "Downloaded again from the SDK Manager if a device needs it."),
                                                blockedBy: Self.studio, roots: [images]))
                }
            }
        }
        return candidates
    }

    // MARK: Gradle

    /// `gradle-8.7-bin` → `8.7`, `gradle-8.0-rc-1-all` → `8.0-rc-1`.
    static func gradleVersion(distFolder name: String) -> String? {
        guard name.hasPrefix("gradle-") else { return nil }
        var rest = name.dropFirst("gradle-".count)
        for suffix in ["-bin", "-all"] where rest.hasSuffix(suffix) { rest = rest.dropLast(suffix.count) }
        guard let first = rest.first, first.isNumber else { return nil }
        return String(rest)
    }

    /// `caches/8.7` holds one Gradle version's caches; `modules-2`, `jars-9`, `transforms-4` are shared.
    static func isVersionFolder(_ name: String) -> Bool {
        guard let first = name.first, first.isNumber else { return false }
        return name.contains(".")
    }

    private func gradle(_ context: ScanContext) -> [Candidate] {
        let home = ShellProfile.paths(of: "GRADLE_USER_HOME", home: context.home).first ?? context.path(".gradle")
        guard DiskUsage.isDirectory(home) else { return [] }
        let caches = home + "/caches"
        var byVersion: [String: [String]] = [:]
        for dist in Measure.subdirectories(home + "/wrapper/dists") {
            if let version = Self.gradleVersion(distFolder: (dist as NSString).lastPathComponent) {
                byVersion[version, default: []].append(dist)
            }
        }
        let cacheFolders = Measure.subdirectories(caches)
        for dir in cacheFolders where Self.isVersionFolder((dir as NSString).lastPathComponent) {
            byVersion[(dir as NSString).lastPathComponent, default: []].append(dir)
        }
        let newest = byVersion.keys.max { ToolLocator.compareVersions($0, $1) }
        var candidates = byVersion.map { version, paths in
            Candidate(id: "android.gradle:\(version)", category: category, title: "Gradle \(version)", paths: paths.sorted(),
                      safety: .review, group: "Gradle",
                      note: String(localized: "Downloaded again by the wrapper of a project that uses this version."),
                      badges: [version == newest ? String(localized: "Most recent") : String(localized: "Old version")],
                      // A daemon of this version runs from its wrapper folder.
                      blockedBy: AppRef(name: "Gradle \(version)", folders: paths),
                      roots: [home], lastUsed: paths.compactMap { DiskUsage.info($0)?.modified }.max())
        }
        // Daemons work in `daemon/<version>` and load their jars from `wrapper/dists`: while one runs, even idle,
        // its caches stay.
        let busy = AppRef(name: Self.studio.name, bundleIDs: Self.studio.bundleIDs, folders: [home])
        let shared = cacheFolders.filter { !Self.isVersionFolder(($0 as NSString).lastPathComponent) }
            + [home + "/native", home + "/.tmp"]
        candidates.append(Candidate(id: "android.cache:.gradle/caches", category: category,
                                    title: String(localized: "Gradle caches"), paths: shared, safety: .review,
                                    detail: DisplayPath.tilde(caches, home: context.home), group: String(localized: "Caches"),
                                    note: String(localized: "Downloaded again by the next build. Stop the Gradle daemons first (gradle --stop)."),
                                    blockedBy: busy, roots: [home]))
        candidates.append(Candidate(id: "android.cache:.gradle/daemon", category: category,
                                    title: String(localized: "Gradle daemon logs"),
                                    paths: [home + "/daemon", home + "/workers", home + "/notifications"], safety: .safe,
                                    group: String(localized: "Caches"),
                                    note: String(localized: "Logs and leftovers of the Gradle daemons. Stop them first (gradle --stop)."),
                                    blockedBy: busy, roots: [home]))
        return candidates
    }

    // MARK: Kotlin

    /// `kotlin-native-prebuilt-macos-aarch64-2.0.21` → `2.0.21`.
    static func konanVersion(_ name: String) -> String? {
        guard name.hasPrefix("kotlin-native-"), let last = name.split(separator: "-").last,
              let first = last.first, first.isNumber else { return nil }
        return String(last)
    }

    private func kotlin(_ context: ScanContext) -> [Candidate] {
        let konan = ShellProfile.paths(of: "KONAN_DATA_DIR", home: context.home).first ?? context.path(".konan")
        let group = "Kotlin/Native"
        let builds = Measure.subdirectories(konan).compactMap { path in
            Self.konanVersion((path as NSString).lastPathComponent).map { (path, $0) }
        }
        let newest = builds.max { ToolLocator.compareVersions($0.1, $1.1) }?.0
        var candidates = builds.map { path, version in
            Candidate(id: "android.konan:\(path)", category: category, title: "Kotlin/Native \(version)", paths: [path],
                      safety: .review, group: group,
                      note: String(localized: "Downloaded again by the next Kotlin Multiplatform build that needs this version."),
                      badges: [path == newest ? String(localized: "Most recent") : String(localized: "Old version")],
                      roots: [konan])
        }
        candidates.append(Candidate(id: "android.konan.dependencies", category: category,
                                    title: String(localized: "Kotlin/Native dependencies"), paths: [konan + "/dependencies"],
                                    safety: .review, group: group,
                                    note: String(localized: "Toolchains (LLVM, sysroots) downloaded again by the next Kotlin/Native build."),
                                    roots: [konan]))
        candidates.append(Candidate(id: "android.konan.cache", category: category,
                                    title: String(localized: "Kotlin/Native cache"), paths: [konan + "/cache"], safety: .safe,
                                    group: group, note: String(localized: "Rebuilt by the next build."), roots: [konan]))
        let kotlinSupport = context.path("Library/Application Support/kotlin")
        candidates.append(Candidate(id: "android.kotlin.daemon", category: category,
                                    title: String(localized: "Kotlin daemon logs"), paths: [kotlinSupport + "/daemon"],
                                    safety: .safe, group: String(localized: "Caches"),
                                    note: String(localized: "Logs of the Kotlin compiler daemon."), roots: [kotlinSupport]))
        return candidates
    }

    // MARK: Android Studio

    /// Studio keeps caches and settings per version (`AndroidStudio2024.2`). Folders of versions no longer installed
    /// are offered; when an installed Studio does not say which folder it uses, none is offered as old.
    private func studioData(_ context: ScanContext, installed: [IDEDataDirs.Installed]) -> [Candidate] {
        let known = !installed.contains { $0.dataDirectory == nil }
        let inUse = Set(installed.compactMap(\.dataDirectory))
        let oldBadge = installed.isEmpty ? String(localized: "Not installed") : String(localized: "Old version")
        let oldGroup = String(localized: "Old Android Studio versions")
        let caches = context.path("Library/Caches/Google")
        let support = context.path("Library/Application Support/Google")
        var candidates: [Candidate] = []
        for name in DiskUsage.entries(caches) where name.hasPrefix("AndroidStudio") && IDEDataDirs.isIDEDataDir(name) {
            let isCurrent = inUse.contains(name) || !known
            let folder = caches + "/" + name
            candidates.append(Candidate(id: "android.studio.caches:\(name)", category: category,
                                        title: isCurrent ? String(localized: "Android Studio caches")
                                            : String(localized: "Android Studio \(IDEDataDirs.version(of: name)) caches"),
                                        paths: isCurrent ? IDEDataDirs.rebuiltCachePaths(folder) : [folder],
                                        safety: isCurrent ? .safe : .caution,
                                        group: isCurrent ? String(localized: "Caches") : oldGroup,
                                        note: isCurrent
                                            ? String(localized: "Indexes, rebuilt at the next start. Local History and the file system records it depends on stay.")
                                            : String(localized: "Caches of a version that is no longer installed, with its Local History (the changes it recorded in your files). Goes to the Trash."),
                                        badges: isCurrent ? [] : [oldBadge], blockedBy: Self.studio, roots: isCurrent ? [folder] : [caches]))
        }
        guard known else { return candidates }
        for name in DiskUsage.entries(support) where name.hasPrefix("AndroidStudio") && IDEDataDirs.isIDEDataDir(name)
            && !inUse.contains(name) {
            candidates.append(Candidate(id: "android.studio.settings:\(name)", category: category,
                                        title: String(localized: "Android Studio \(IDEDataDirs.version(of: name)) settings"),
                                        paths: [support + "/" + name], safety: .caution, group: oldGroup,
                                        note: String(localized: "Settings and plugins of a version that is no longer installed. A newer Android Studio imports them at its first start. Goes to the Trash."),
                                        badges: [oldBadge], blockedBy: Self.studio, roots: [support]))
        }
        return candidates
    }
}
