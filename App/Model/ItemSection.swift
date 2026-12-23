import Foundation

/// What to do with a section of a page: the question its user asks first.
nonisolated enum Verdict: Int, Sendable, Hashable, CaseIterable, Comparable {
    /// Made again alone. Its sections hold `.safe` items only (checked in `sections`).
    case remove
    /// Depends on what the user still uses: they pick, item by item.
    case choose
    /// Something else needs it, or it cannot be made again. No button of its own takes the whole section.
    case keep
    /// Shown only: macOS frees it at the next start.
    case restart

    static func < (a: Verdict, b: Verdict) -> Bool { a.rawValue < b.rawValue }

    var title: String {
        switch self {
        case .remove: String(localized: "You can delete")
        case .choose: String(localized: "Up to you")
        case .keep: String(localized: "Better keep")
        case .restart: String(localized: "Gone after a restart")
        }
    }
}

/// A part of the Xcode, Simulators or Temporary files page: things of one kind, with what they are and whether they can go,
/// in words that need no knowledge of Xcode's or macOS's folders. In the order they are listed under their verdict.
nonisolated enum ItemSection: String, Sendable, Hashable, Codable, CaseIterable {
    case xcodeGone, xcodeBuilds, xcodeCaches
    case xcodeDevices, xcodeOldArchives, xcodeCopies, xcodeComponents, xcodeLogs
    case xcodeArchives
    case simCaches
    case simUnusedRuntimes, simBroken, simDevices
    case simDedicated, simRuntimes
    case tempSwap, tempFiles, tempOpen

    var verdict: Verdict {
        switch self {
        case .xcodeGone, .xcodeBuilds, .xcodeCaches, .simCaches: .remove
        case .xcodeDevices, .xcodeOldArchives, .xcodeCopies, .xcodeComponents, .xcodeLogs, .simUnusedRuntimes, .simBroken, .simDevices: .choose
        case .xcodeArchives, .simDedicated, .simRuntimes: .keep
        case .tempSwap, .tempFiles, .tempOpen: .restart
        }
    }

    /// One click may take the whole section.
    var offersAll: Bool { verdict == .remove || verdict == .choose }

    var title: String {
        switch self {
        case .xcodeGone: String(localized: "Deleted projects")
        case .xcodeBuilds: String(localized: "Builds of your projects")
        case .xcodeCaches: String(localized: "Caches")
        case .xcodeDevices: String(localized: "Support for your devices")
        case .xcodeOldArchives: String(localized: "Older archives")
        case .xcodeCopies: String(localized: "Other Xcode copies")
        case .xcodeComponents: String(localized: "Downloaded components")
        case .xcodeLogs: String(localized: "Logs and exports")
        case .xcodeArchives: String(localized: "Latest archives")
        case .simCaches: String(localized: "Caches and logs")
        case .simUnusedRuntimes: String(localized: "Unused system versions")
        case .simBroken: String(localized: "Simulators that no longer start")
        case .simDevices: String(localized: "Your simulators")
        case .simDedicated: String(localized: "Simulators made for one app")
        case .simRuntimes: String(localized: "System versions in use")
        case .tempSwap: String(localized: "Swap")
        case .tempFiles: String(localized: "Files of macOS and your apps")
        case .tempOpen: String(localized: "Deleted files still open")
        }
    }

    var explanation: String {
        switch self {
        case .xcodeGone: String(localized: "Builds of projects you deleted or moved. Nothing uses them.")
        case .xcodeBuilds: String(localized: "Xcode makes them again by itself (DerivedData). The next build just takes longer.")
        case .xcodeCaches: String(localized: "Working files of Xcode and the compiler, made again when needed.")
        case .xcodeDevices: String(localized: "Copied from each device you plugged in. Delete those of devices you no longer have: the others come back when plugged in.")
        case .xcodeOldArchives: String(localized: "Earlier builds of your apps. Keep any that is live on the App Store or TestFlight: its crash reports need it.")
        case .xcodeCopies: String(localized: "Versions of Xcode other than the one in use. Keep one only if a project still needs it.")
        case .xcodeComponents: String(localized: "Parts of Xcode some apps need to build. If yours do, Xcode will have to download them again.")
        case .xcodeLogs: String(localized: "Device logs, unsaved Instruments recordings and exported products. Delete them if you no longer need them.")
        case .xcodeArchives: String(localized: "The last build you archived for each app. Its crash reports cannot be read without it.")
        case .simCaches: String(localized: "Temporary files of the simulators. Your simulators, their apps and their data stay.")
        case .simUnusedRuntimes: String(localized: "No simulator uses these iOS, watchOS… versions. To test on one again, you will have to download it (several GB).")
        case .simBroken: String(localized: "Their system version was removed. Delete them, unless you plan to install it again.")
        case .simDevices: String(localized: "Each one holds its apps and their data. Delete those you no longer open: Xcode can create a new, empty one.")
        case .simDedicated: String(localized: "Made by simslim for one project, with its app and data. Delete one only when its project is over.")
        case .simRuntimes: String(localized: "The iOS, watchOS… versions your simulators run on. Without one, its simulators no longer start.")
        case .tempSwap: String(localized: "Memory that no longer fits in RAM, written to disk. Quitting big apps can shrink it too.")
        case .tempFiles: String(localized: "Working files in macOS's temporary folders. If you put something of yours there, move it before you restart.")
        case .tempOpen: String(localized: "Deleted, but a running app still uses them. Quitting it gives the space back too.")
        }
    }

    var symbol: String {
        switch self {
        case .xcodeGone: "folder.badge.questionmark"
        case .xcodeBuilds: "hammer.fill"
        case .xcodeCaches, .simCaches: "bolt.fill"
        case .xcodeDevices: "cable.connector"
        case .xcodeOldArchives: "clock.arrow.circlepath"
        case .xcodeCopies: "square.on.square"
        case .xcodeComponents: "shippingbox.fill"
        case .xcodeLogs: "doc.text.fill"
        case .xcodeArchives: "archivebox.fill"
        case .simUnusedRuntimes: "moon.zzz.fill"
        case .simBroken: "iphone.slash"
        case .simDevices: "iphone"
        case .simDedicated: "app.badge.fill"
        case .simRuntimes: "gearshape.fill"
        case .tempSwap: "memorychip.fill"
        case .tempFiles: "hourglass"
        case .tempOpen: "lock.doc.fill"
        }
    }

    /// The last use tells which ones to pick.
    var showsLastUse: Bool {
        switch self {
        case .xcodeGone, .xcodeBuilds, .xcodeDevices, .xcodeOldArchives, .xcodeArchives, .simDevices, .simDedicated: true
        default: false
        }
    }

    /// The sections present among `items`, in order: by verdict, then as declared. nil when an item has none (other
    /// categories): the page is then a plain list, so nothing goes missing.
    static func split(_ items: [Item]) -> [(section: ItemSection, items: [Item])]? {
        guard !items.isEmpty, items.allSatisfy({ $0.section != nil }) else { return nil }
        let members = Dictionary(grouping: items) { $0.section! }
        return Verdict.allCases.flatMap { verdict in
            allCases.filter { $0.verdict == verdict }.compactMap { section in members[section].map { (section, $0) } }
        }
    }
}
