import Foundation

/// A generated folder inside a project. It is recognised only next to a marker file
/// (`node_modules` beside `package.json`…), so a folder that merely shares the name is left alone.
nonisolated struct ArtifactRule: Sendable {
    struct Marker: Sendable {
        /// A file name, or `*.ext` for any name with that extension.
        let pattern: String
        let safety: Safety
    }

    let name: String
    let kind: String
    let family: ArtifactFamily
    let markers: [Marker]
    /// A file that must be inside the folder itself (`pyvenv.cfg` in a virtual environment).
    var inner: String? = nil
    /// The folder must sit in a folder of this name, and the markers beside that folder:
    /// `vendor/bundle` next to a `Gemfile`, `Carthage/Build` next to a `Cartfile`.
    var parent: String? = nil
    /// `name` is a prefix (`cmake-build-debug`, `cmake-build-release`).
    var isPrefix = false
    var note: String
}

nonisolated enum ArtifactRules {
    struct Match: Sendable {
        let rule: ArtifactRule
        let safety: Safety
        /// The sibling (or inner file) that matched.
        let markerName: String
        let markerIsInner: Bool
        /// The marker sits beside the parent folder (`vendor/bundle` and its `Gemfile`).
        var markerBesideParent = false
    }

    static let all: [ArtifactRule] = {
        let rebuilt = String(localized: "Rebuilt by the next build.")
        let reinstall = String(localized: "Reinstalled by npm, pnpm, yarn or bun install.")
        let output = String(localized: "Build output: may hold files you shipped (DMG, zip…). Goes to the Trash.")
        func node(_ safety: Safety) -> [ArtifactRule.Marker] { [.init(pattern: "package.json", safety: safety)] }
        let gradle: [ArtifactRule.Marker] = ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"]
            .map { .init(pattern: $0, safety: .safe) }
        let python: [ArtifactRule.Marker] = ["pyproject.toml", "setup.py", "setup.cfg"].map { .init(pattern: $0, safety: .safe) }
        var rules: [ArtifactRule] = [
            ArtifactRule(name: "node_modules", kind: String(localized: "Node dependencies"), family: .dependencies, markers: node(.review), note: reinstall),
            ArtifactRule(name: "Pods", kind: "CocoaPods", family: .dependencies, markers: [.init(pattern: "Podfile", safety: .review)],
                         note: String(localized: "Reinstalled by pod install.")),
            ArtifactRule(name: "target", kind: String(localized: "Rust / Maven build"), family: .builds,
                         markers: [.init(pattern: "Cargo.toml", safety: .review), .init(pattern: "pom.xml", safety: .safe)],
                         note: rebuilt),
            ArtifactRule(name: ".build", kind: String(localized: "SwiftPM build"), family: .builds,
                         markers: [.init(pattern: "Package.swift", safety: .safe)], note: rebuilt),
            ArtifactRule(name: "build", kind: String(localized: "Build"), family: .builds,
                         markers: [.init(pattern: "*.xcodeproj", safety: .safe), .init(pattern: "*.xcworkspace", safety: .safe),
                                   .init(pattern: "project.yml", safety: .safe), .init(pattern: "Package.swift", safety: .safe),
                                   .init(pattern: "pubspec.yaml", safety: .safe),
                                   // Programs run from CMake's build folder leave their files there.
                                   .init(pattern: "CMakeLists.txt", safety: .review),
                                   .init(pattern: "package.json", safety: .caution)] + gradle + python,
                         note: rebuilt),
            ArtifactRule(name: "DerivedData", kind: String(localized: "Xcode build"), family: .builds,
                         markers: [.init(pattern: "*.xcodeproj", safety: .safe), .init(pattern: "project.yml", safety: .safe)],
                         note: rebuilt),
            ArtifactRule(name: "dist", kind: String(localized: "Build output"), family: .outputs, markers: node(.caution) + python.map {
                .init(pattern: $0.pattern, safety: .caution) }, note: output),
            ArtifactRule(name: "out", kind: String(localized: "Build output"), family: .outputs, markers: node(.caution), note: output),
            ArtifactRule(name: ".venv", kind: String(localized: "Python environment"), family: .dependencies, markers: [], inner: "pyvenv.cfg",
                         note: String(localized: "Recreated with uv sync or pip install.")),
            ArtifactRule(name: "venv", kind: String(localized: "Python environment"), family: .dependencies, markers: [], inner: "pyvenv.cfg",
                         note: String(localized: "Recreated with uv sync or pip install.")),
            ArtifactRule(name: ".dart_tool", kind: "Dart", family: .builds, markers: [.init(pattern: "pubspec.yaml", safety: .safe)], note: rebuilt),
            ArtifactRule(name: ".gradle", kind: "Gradle", family: .caches, markers: gradle, note: rebuilt),
            ArtifactRule(name: ".cxx", kind: String(localized: "Android native build"), family: .builds, markers: gradle, note: rebuilt),
            ArtifactRule(name: ".zig-cache", kind: "Zig", family: .caches, markers: [.init(pattern: "build.zig", safety: .safe)], note: rebuilt),
            ArtifactRule(name: "zig-out", kind: "Zig", family: .builds, markers: [.init(pattern: "build.zig", safety: .safe)], note: rebuilt),
            ArtifactRule(name: "_build", kind: "Elixir", family: .builds, markers: [.init(pattern: "mix.exs", safety: .safe)], note: rebuilt),
            ArtifactRule(name: ".angular", kind: String(localized: "Angular cache"), family: .caches,
                         markers: [.init(pattern: "angular.json", safety: .safe)], note: rebuilt),
            ArtifactRule(name: ".externalNativeBuild", kind: String(localized: "Android native build"), family: .builds, markers: gradle, note: rebuilt),
            ArtifactRule(name: ".kotlin", kind: "Kotlin", family: .caches, markers: gradle, note: rebuilt),
            ArtifactRule(name: ".terraform", kind: "Terraform", family: .dependencies, markers: [.init(pattern: "*.tf", safety: .review)],
                         note: String(localized: "Providers and modules downloaded again by terraform init.")),
            ArtifactRule(name: "obj", kind: String(localized: ".NET / Unity build"), family: .builds,
                         markers: [.init(pattern: "*.csproj", safety: .safe), .init(pattern: "*.fsproj", safety: .safe),
                                   .init(pattern: "ProjectSettings", safety: .safe)], note: rebuilt),
            ArtifactRule(name: "bin", kind: String(localized: ".NET build"), family: .builds,
                         markers: [.init(pattern: "*.csproj", safety: .review), .init(pattern: "*.fsproj", safety: .review)],
                         note: rebuilt),
            ArtifactRule(name: ".stack-work", kind: "Haskell", family: .builds, markers: [.init(pattern: "stack.yaml", safety: .safe)], note: rebuilt),
            ArtifactRule(name: "dist-newstyle", kind: "Haskell", family: .builds,
                         markers: [.init(pattern: "cabal.project", safety: .safe), .init(pattern: "*.cabal", safety: .safe)],
                         note: rebuilt),
            ArtifactRule(name: "deps", kind: "Elixir", family: .dependencies, markers: [.init(pattern: "mix.exs", safety: .review)],
                         note: String(localized: "Reinstalled by mix deps.get.")),
            ArtifactRule(name: ".pio", kind: "PlatformIO", family: .builds, markers: [.init(pattern: "platformio.ini", safety: .safe)], note: rebuilt),
            ArtifactRule(name: ".wrangler", kind: "Cloudflare", family: .outputs, markers: node(.caution),
                         note: String(localized: "Local state of Cloudflare's dev server (D1, KV, R2 data). Goes to the Trash.")),
            ArtifactRule(name: ".godot", kind: "Godot", family: .caches, markers: [.init(pattern: "project.godot", safety: .review)],
                         note: String(localized: "Imported assets, rebuilt by Godot. The editor forgets the scenes and scripts left open and its breakpoints.")),
            ArtifactRule(name: "Library", kind: "Unity", family: .caches, markers: [.init(pattern: "ProjectSettings", safety: .review)],
                         note: String(localized: "Imported assets, rebuilt by Unity: the next opening of the project takes a while.")),
            // Unity empties it when it quits: one left behind often follows a crash.
            ArtifactRule(name: "Temp", kind: "Unity", family: .builds, markers: [.init(pattern: "ProjectSettings", safety: .review)], note: rebuilt),
            ArtifactRule(name: "Intermediate", kind: "Unreal", family: .builds, markers: [.init(pattern: "*.uproject", safety: .safe)], note: rebuilt),
            ArtifactRule(name: "DerivedDataCache", kind: "Unreal", family: .caches, markers: [.init(pattern: "*.uproject", safety: .review)],
                         note: String(localized: "Shaders and assets, rebuilt by Unreal: the next opening of the project takes a while.")),
            ArtifactRule(name: "vendor", kind: "Composer", family: .dependencies, markers: [.init(pattern: "composer.json", safety: .review)],
                         note: String(localized: "Reinstalled by composer install.")),
            ArtifactRule(name: "bundle", kind: "Bundler", family: .dependencies, markers: [.init(pattern: "Gemfile", safety: .review)], parent: "vendor",
                         note: String(localized: "Gems installed in the project. Reinstalled by bundle install.")),
            ArtifactRule(name: "Build", kind: "Carthage", family: .builds, markers: [.init(pattern: "Cartfile", safety: .safe)], parent: "Carthage",
                         note: String(localized: "Rebuilt by carthage build.")),
            ArtifactRule(name: "cmake-build-", kind: "CLion", family: .builds, markers: [.init(pattern: "CMakeLists.txt", safety: .review)],
                         isPrefix: true,
                         note: String(localized: "Rebuilt by the next build. Programs CLion runs work in this folder: files they wrote go too.")),
            ArtifactRule(name: ".terragrunt-cache", kind: "Terragrunt", family: .dependencies, markers: [.init(pattern: "terragrunt.hcl", safety: .review)],
                         note: String(localized: "Modules and providers downloaded again by terragrunt.")),
            ArtifactRule(name: ".nox", kind: String(localized: "Python environment"), family: .dependencies, markers: [.init(pattern: "noxfile.py", safety: .safe)],
                         note: String(localized: "Session environments, recreated by the next nox run.")),
        ]
        for name in [".next", ".nuxt", ".svelte-kit", ".turbo", ".parcel-cache", ".expo", ".vite", ".docusaurus",
                     "storybook-static", "coverage", ".nyc_output", ".output", ".astro"] {
            rules.append(ArtifactRule(name: name, kind: String(localized: "JavaScript cache"), family: .caches, markers: node(.safe), note: rebuilt))
        }
        for name in ["__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache", ".tox"] {
            rules.append(ArtifactRule(name: name, kind: String(localized: "Python cache"), family: .caches,
                                      markers: python + [.init(pattern: "*.py", safety: .safe), .init(pattern: "requirements.txt", safety: .safe)],
                                      note: rebuilt))
        }
        return rules
    }()

    /// Matched by what the folder holds (`BuildSignature`), not by its name.
    static let xcodeBuild = ArtifactRule(name: "DerivedData", kind: String(localized: "Xcode build"), family: .builds, markers: [],
                                         inner: "info.plist", note: String(localized: "Rebuilt by the next build."))
    static let unityExport = ArtifactRule(name: "Unity-iPhone", kind: String(localized: "Unity's Xcode project"), family: .builds, markers: [],
                                          inner: BuildSignature.unityProject,
                                          note: String(localized: "Written again by Unity's next iOS build. Changes made in Xcode are only here. Goes to the Trash."))

    static let byName: [String: ArtifactRule] = Dictionary(all.filter { !$0.isPrefix }.map { ($0.name, $0) },
                                                           uniquingKeysWith: { a, _ in a })
    static let prefixRules = all.filter(\.isPrefix)

    /// Folders not entered while looking for projects.
    static let skipped: Set<String> = [".git", ".hg", ".svn", "Library", "node_modules", ".Trash", ".cache", ".npm"]
    static let skippedExtensions: Set<String> = ["app", "xcodeproj", "xcworkspace", "xcassets", "xcarchive", "bundle",
                                                 "framework", "xcframework", "photoslibrary", "icon", "lproj", "docc"]

    static func matches(_ pattern: String, _ entry: String) -> Bool {
        if pattern.hasPrefix("*.") { return entry.hasSuffix(pattern.dropFirst()) && entry.count > pattern.count - 1 }
        return pattern == entry
    }

    /// The rule a folder follows, given its siblings. `inner` lists the folder's own entries and `parentSiblings`
    /// the entries beside its parent folder, read only when needed.
    static func match(name: String, siblings: [String], inner: () -> [String], parentName: String = "",
                      parentSiblings: () -> [String] = { [] }) -> Match? {
        guard let rule = byName[name] ?? prefixRules.first(where: { name.hasPrefix($0.name) && name.count > $0.name.count })
        else { return nil }
        if let file = rule.inner {
            return inner().contains(file) ? Match(rule: rule, safety: .review, markerName: file, markerIsInner: true) : nil
        }
        if let parent = rule.parent, parent != parentName { return nil }
        let candidates = rule.parent == nil ? siblings : parentSiblings()
        // The most careful matching marker wins: `build` beside package.json and project.yml stays caution.
        let found = rule.markers.compactMap { marker in
            candidates.first { matches(marker.pattern, $0) }.map { (marker, $0) }
        }
        guard let pick = found.max(by: { $0.0.safety < $1.0.safety }) else { return nil }
        return Match(rule: rule, safety: pick.0.safety, markerName: pick.1, markerIsInner: false,
                     markerBesideParent: rule.parent != nil)
    }
}
