import Foundation

nonisolated enum CategoryID: String, CaseIterable, Codable, Sendable, Identifiable, Hashable {
    case xcode, simulators, android, docker, packages, toolchains, projects, apps, aiTools, aiModels, files, largeFiles, applications, temporary, system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .xcode: String(localized: "Xcode")
        case .simulators: String(localized: "Simulators")
        case .android: String(localized: "Android")
        case .docker: String(localized: "Containers & VMs")
        case .packages: String(localized: "Package managers")
        case .toolchains: String(localized: "Toolchains")
        case .projects: String(localized: "Projects")
        case .apps: String(localized: "App caches")
        case .aiTools: String(localized: "AI tools")
        case .aiModels: String(localized: "AI models")
        case .files: String(localized: "Installers & backups")
        case .largeFiles: String(localized: "Large files")
        case .applications: String(localized: "Applications")
        case .temporary: String(localized: "Temporary files")
        case .system: String(localized: "System")
        }
    }

    var symbol: String {
        switch self {
        case .xcode: "hammer"
        case .simulators: "iphone"
        case .android: "smartphone"
        case .docker: "shippingbox"
        case .packages: "archivebox"
        case .toolchains: "wrench.and.screwdriver"
        case .projects: "folder"
        case .apps: "square.stack.3d.up"
        case .aiTools: "terminal"
        case .aiModels: "brain"
        case .files: "externaldrive"
        case .largeFiles: "doc.on.doc"
        case .applications: "square.grid.3x3"
        case .temporary: "hourglass"
        case .system: "trash"
        }
    }

    var summary: String {
        switch self {
        case .xcode: String(localized: "DerivedData, device support files, archives and Xcode caches.")
        case .simulators: String(localized: "Simulator runtimes and devices, removed with simctl.")
        case .android: String(localized: "Virtual devices and snapshots, SDK packages, Gradle, Kotlin/Native and old Android Studio data.")
        case .docker: String(localized: "Docker images, containers, volumes and build cache, and the virtual machines of Lima, Colima, Podman and Tart.")
        case .packages: String(localized: "Caches of Homebrew, npm, pnpm, Yarn, pip, uv, Poetry, conda, CocoaPods, SwiftPM, Go, Cargo…")
        case .toolchains: String(localized: "Old versions of Node, Python, Ruby, Rust, Java, Flutter and Swift installed side by side.")
        case .projects: String(localized: "node_modules, builds and other generated folders in your projects.")
        case .apps: String(localized: "Caches of browsers, editors, Electron apps, games and other apps, and data of removed apps.")
        case .aiTools: String(localized: "Claude Code and Codex caches, old transcripts, sessions and versions for every config folder, and old builds of other agent tools.")
        case .aiModels: String(localized: "Downloaded models: Hugging Face, Ollama, LM Studio, Whisper, FluidAudio, llama.cpp, Chrome…")
        case .files: String(localized: "Installers and unfinished downloads, macOS installers, iPhone and iPad backups, device software and opened Mail attachments.")
        case .largeFiles: String(localized: "Downloads you forgot, exact duplicates, big files in your folders and the libraries your apps manage.")
        case .applications: String(localized: "Apps you have not opened for months, and the biggest ones.")
        case .temporary: String(localized: "What a restart frees by itself: swap and temporary files.")
        case .system: String(localized: "Trash, logs and crash reports.")
        }
    }
}
