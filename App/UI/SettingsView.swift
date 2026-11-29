import AppKit
import SwiftUI

struct SettingsView: View {
    @Environment(ScanStore.self) private var store

    var body: some View {
        @Bindable var settings = store.settings
        Form {
            Section {
                Picker("Language", selection: $settings.language) {
                    Text("Automatic (macOS)").tag(AppLanguage.system)
                    // Each language in its own words, whatever the interface language.
                    Text(verbatim: "English").tag(AppLanguage.en)
                    Text(verbatim: "Français").tag(AppLanguage.fr)
                }
                if settings.language != settings.launchLanguage {
                    HStack {
                        Text("MacDust restarts to use the new language.").foregroundStyle(.secondary)
                        Spacer()
                        Button("Restart MacDust") { Relaunch.now() }
                            .disabled(store.cleanup?.finished == false)
                    }
                }
            }
            Section {
                FolderList(paths: $settings.projectRoots)
            } header: {
                Text("Project folders")
            } footer: {
                Text("Searched for node_modules, builds and other generated folders, 8 levels deep. Until you change the list, the home folders that hold projects are searched.")
                    .foregroundStyle(.secondary)
            }
            Section {
                FolderList(paths: $settings.excludedPaths)
            } header: {
                Text("Never touch")
            } footer: {
                Text("These folders are skipped by the search for projects and models.").foregroundStyle(.secondary)
            }
            Section("Ages") {
                Stepper("A project is untouched after \(settings.staleDays) days", value: $settings.staleDays, in: 7...365, step: 7)
                Stepper("Offer transcripts older than \(settings.transcriptDays) days", value: $settings.transcriptDays,
                        in: 7...365, step: 7)
            }
            Section("Full Disk Access") {
                HStack {
                    Image(systemName: store.fullDiskAccess ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(store.fullDiskAccess ? Safety.safe.color : .secondary)
                    Text(store.fullDiskAccess ? "Granted" : "Not granted")
                    Spacer()
                    Button("Open Privacy Settings") { NSWorkspace.shared.open(FullDiskAccess.settingsURL) }
                }
                Text("Needed only to measure the Trash, Docker Desktop's disk image and sandboxed apps.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .frame(width: 520, height: 540)
        .background(AppBackground())
        .preferredColorScheme(.dark)
        .tint(Theme.orange)
        .onDisappear { store.scanAll() }
    }
}

enum Relaunch {
    /// Opens a new instance of the app, then quits this one once it is on its way. No shell.
    static func now() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { app, _ in
            guard app != nil else { return }
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}

private struct FolderList: View {
    @Binding var paths: [String]

    var body: some View {
        ForEach(paths, id: \.self) { path in
            HStack {
                Image(systemName: "folder").foregroundStyle(.secondary)
                Text(DisplayPath.tilde(path))
                Spacer()
                Button(role: .destructive) { paths.removeAll { $0 == path } } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
            }
        }
        Button("Add Folder…") {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.allowsMultipleSelection = true
            guard panel.runModal() == .OK else { return }
            for url in panel.urls where !paths.contains(url.path) { paths.append(url.path) }
        }
    }
}
