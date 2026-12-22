import Foundation
import Observation

/// The interface language: macOS's choice, or one forced for MacDust through its own `AppleLanguages` default.
nonisolated enum AppLanguage: String, CaseIterable, Sendable {
    case system, en, fr

    static let key = "AppleLanguages"

    /// The app domain's `AppleLanguages` value (nil when MacDust follows macOS).
    init(stored: [String]?) {
        let code = stored?.first?.lowercased() ?? ""
        if code.hasPrefix("fr") { self = .fr } else if code.hasPrefix("en") { self = .en } else { self = .system }
    }

    /// What to write in the app domain; nil removes the key.
    var stored: [String]? { self == .system ? nil : [rawValue] }
}

/// An item the user asked MacDust to leave alone: no longer listed, never cleaned. Kept by its ID (stable across scans).
nonisolated struct IgnoredItem: Codable, Sendable, Hashable, Identifiable {
    let id: String
    let title: String
    let category: CategoryID
    let detail: String
}

@Observable
final class AppSettings {
    private enum Key {
        static let roots = "projectRoots", excluded = "excludedPaths", stale = "staleDays", transcripts = "transcriptDays"
        static let ignored = "ignoredItems", safeOnly = "safeOnly"
    }

    var projectRoots: [String] { didSet { defaults.set(projectRoots, forKey: Key.roots) } }
    var excludedPaths: [String] { didSet { defaults.set(excludedPaths, forKey: Key.excluded) } }
    var staleDays: Int { didSet { defaults.set(staleDays, forKey: Key.stale) } }
    var transcriptDays: Int { didSet { defaults.set(transcriptDays, forKey: Key.transcripts) } }
    var ignoredItems: [IgnoredItem] {
        didSet { defaults.set(try? JSONEncoder().encode(ignoredItems), forKey: Key.ignored) }
    }
    /// Only items marked Safe are listed, counted and selectable, on every page.
    var safeOnly: Bool { didSet { defaults.set(safeOnly, forKey: Key.safeOnly) } }
    /// Takes effect at the next launch: Bundle picks its localization once.
    var language: AppLanguage {
        didSet {
            if let stored = language.stored { defaults.set(stored, forKey: AppLanguage.key) }
            else { defaults.removeObject(forKey: AppLanguage.key) }
        }
    }

    /// The choice this process started with: a different `language` needs a restart.
    @ObservationIgnored let launchLanguage: AppLanguage
    @ObservationIgnored private let defaults = UserDefaults.standard

    init() {
        let home = NSHomeDirectory()
        // Until the user edits the list, the home folders holding projects (found again at each launch).
        projectRoots = defaults.stringArray(forKey: Key.roots) ?? ProjectArtifactScanner.suggestedRoots(home: home)
        excludedPaths = defaults.stringArray(forKey: Key.excluded) ?? []
        staleDays = defaults.object(forKey: Key.stale) as? Int ?? 30
        transcriptDays = defaults.object(forKey: Key.transcripts) as? Int ?? 30
        ignoredItems = defaults.data(forKey: Key.ignored).flatMap { try? JSONDecoder().decode([IgnoredItem].self, from: $0) } ?? []
        safeOnly = defaults.bool(forKey: Key.safeOnly)
        // The app's own domain only: `defaults.array(forKey:)` would also return macOS's global list.
        let own = Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) }
        let chosen = AppLanguage(stored: own?[AppLanguage.key] as? [String])
        language = chosen
        launchLanguage = chosen
    }
}

nonisolated enum FullDiskAccess {
    /// The TCC database opens only with Full Disk Access; opening it never prompts.
    static func isGranted() -> Bool {
        let fd = open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        guard fd >= 0 else { return false }
        close(fd)
        return true
    }

    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
}
