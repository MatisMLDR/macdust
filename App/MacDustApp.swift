import SwiftUI

@main
struct MacDustApp: App {
    @State private var store: ScanStore = {
        DiskUsage.neverDownloadCloudFiles()
        let store = ScanStore()
        store.restoreLastScan()
        return store
    }()

    var body: some Scene {
        Window("MacDust", id: "main") {
            RootView()
                .environment(store)
                .frame(minWidth: 1120, minHeight: 700)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1320, height: 840)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Analysis") {
                Button("Analyze Everything") { store.scanAll() }
                    .keyboardShortcut("r")
                    .disabled(store.isScanning)
            }
        }
        Settings {
            SettingsView().environment(store)
        }
    }
}
