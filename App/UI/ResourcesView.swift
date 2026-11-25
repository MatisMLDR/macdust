import AppKit
import SwiftUI

/// Memory of the running developer tools, refreshed every 3 s while shown.
struct ResourcesView: View {
    @Environment(ScanStore.self) private var store
    @State private var containers: [ContainerStat] = []
    @State private var focusedID: String?
    @State private var pending: ResourceGroup?
    @State private var stopping: [String: Date] = [:]
    @State private var message: String?

    private var snapshot: ResourceSnapshot { store.resources }
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    private var sections: [(title: String, groups: [ResourceGroup])] {
        [
            (String(localized: "Simulators"), snapshot.simulators),
            (String(localized: "Virtual machines and emulators"), snapshot.machines),
            (String(localized: "Apps"), Array(snapshot.apps.filter { !$0.pids.contains(ownPID) }.prefix(20))),
            (String(localized: "Command line processes over 50 MB"), Array(snapshot.processes.prefix(25))),
        ].filter { !$0.groups.isEmpty }
    }

    private var allGroups: [ResourceGroup] { sections.flatMap(\.groups) }
    private var focused: ResourceGroup? { allGroups.first { $0.id == focusedID } }

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(spacing: 14) {
                memoryCard
                listPanel
            }
            .frame(width: 400)
            .zIndex(1)  // above the bubble map's glow
            VStack(spacing: 10) {
                BubbleMap(bubbles: BubbleMap.top(allGroups.map { group in
                    Bubble(id: group.id, title: group.title, value: group.memory, valueText: Bytes.formatMemory(group.memory),
                           icon: icon(for: group), checked: false, focused: focusedID == group.id, dimmed: !group.isDevTool)
                }), focusedID: focusedID) { id in
                    withAnimation(.spring(duration: 0.45, bounce: 0.2)) { focusedID = id }
                }
                if let focused {
                    detail(focused)
                        .id(focused.id)
                        .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                }
                SelectionBar(count: 0, size: 0) {
                    Text("Updated \(snapshot.takenAt.formatted(date: .omitted, time: .standard))")
                        .font(.system(size: 12)).foregroundStyle(Theme.tertiaryText)
                } trailing: {
                    if let focused, canStop(focused) {
                        Button(actionTitle(for: focused)) { pending = focused }.buttonStyle(AccentButtonStyle())
                    }
                }
            }
        }
        .task {
            var tick = 0
            while !Task.isCancelled {
                await store.refreshResources()
                if tick % 4 == 0 { await refreshContainers() }
                tick += 1
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .confirmationDialog(pending.map { String(localized: "Stop \($0.title)?") } ?? "",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            presenting: pending) { group in
            Button(actionTitle(for: group), role: .destructive) { Task { await stop(group) } }
        } message: { group in
            Text(explanation(for: group))
        }
    }

    private var memoryCard: some View {
        let total = snapshot.physicalMemory
        let dev = snapshot.devMemory
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Memory").font(.system(size: 14, weight: .semibold))
                Spacer()
                Text("\(Bytes.formatMemory(dev)) of \(Bytes.formatMemory(total)) used by dev tools")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.14))
                    Capsule().fill(Theme.accent).frame(width: geometry.size.width * CGFloat(dev) / CGFloat(max(1, total)))
                }
            }
            .frame(height: 6)
        }
        .padding(16)
        .glassPanel()
    }

    private var listPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                if let message {
                    Text(message).font(.system(size: 12)).foregroundStyle(Theme.secondaryText).padding(.bottom, 6)
                }
                if snapshot.simulators.isEmpty {
                    sectionTitle(String(localized: "Simulators"))
                    Text("No simulator is running.").font(.system(size: 13)).foregroundStyle(Theme.secondaryText)
                        .padding(.horizontal, 10).padding(.bottom, 8)
                }
                ForEach(sections, id: \.title) { section in
                    sectionTitle(section.title)
                    ForEach(section.groups) { row($0) }
                }
                if !containers.isEmpty {
                    sectionTitle(String(localized: "Docker containers"))
                    ForEach(containers) { container in
                        HStack(spacing: 10) {
                            SymbolTile(symbol: "shippingbox", size: 26)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(container.name).font(.system(size: 14)).lineLimit(1)
                                Text("CPU \(container.cpu)").font(.system(size: 11)).foregroundStyle(Theme.tertiaryText)
                            }
                            Spacer()
                            Text(Bytes.formatMemory(container.memory)).font(.system(size: 13)).monospacedDigit()
                                .foregroundStyle(Theme.secondaryText)
                            Button("Stop") { Task { await stopContainer(container) } }.buttonStyle(GlassButtonStyle(compact: true))
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                    }
                }
            }
            .padding(12)
        }
        .frame(maxHeight: .infinity)
        .glassPanel()
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.tertiaryText)
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 2)
    }

    private func row(_ group: ResourceGroup) -> some View {
        HStack(spacing: 10) {
            IconView(source: icon(for: group), size: 28)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(group.title).font(.system(size: 14)).lineLimit(1)
                    if group.title.hasSuffix(" slim") { Tag(text: "simslim") } else if group.isDevTool { Tag(text: String(localized: "dev")) }
                }
                Text(group.subtitle).font(.system(size: 11)).foregroundStyle(Theme.tertiaryText).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Text(Bytes.formatMemory(group.memory)).font(.system(size: 13)).monospacedDigit().foregroundStyle(Theme.secondaryText)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(focusedID == group.id ? 0.16 : 0)))
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.spring(duration: 0.45, bounce: 0.2)) { focusedID = group.id } }
    }

    private func detail(_ group: ResourceGroup) -> some View {
        HStack(alignment: .top, spacing: 14) {
            IconView(source: icon(for: group), size: 46)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(group.title).font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Text(Bytes.formatMemory(group.memory)).font(.system(size: 15, weight: .semibold)).monospacedDigit()
                }
                Text(group.subtitle).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.secondaryText)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Text(explanation(for: group)).font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                if let since = stopping[group.id], Date().timeIntervalSince(since) > 5, canForce(group) {
                    Button("Force") { force(group) }.buttonStyle(GlassButtonStyle(compact: true))
                }
            }
        }
        .padding(16)
        .glassPanel(cornerRadius: 18)
    }

    private func icon(for group: ResourceGroup) -> IconSource {
        switch group.kind {
        case .simulator: .app(bundleID: "com.apple.iphonesimulator")
        case .virtualMachine:
            store.runningBundleIDs.contains(DockerScanner.desktop) ? .app(bundleID: DockerScanner.desktop) : .symbol("server.rack")
        case .emulator: .symbol("smartphone")
        case .app(let path, _): .file(path: path)
        case .process: .symbol("terminal")
        }
    }

    private func actionTitle(for group: ResourceGroup) -> String {
        switch group.kind {
        case .simulator: String(localized: "Shut down")
        case .virtualMachine: String(localized: "Quit Docker")
        case .emulator, .process: String(localized: "Stop")
        case .app: String(localized: "Quit")
        }
    }

    private func explanation(for group: ResourceGroup) -> String {
        switch group.kind {
        case .simulator:
            group.title.hasSuffix(" slim")
                ? String(localized: "A simslim simulator: another session may be using it.")
                : String(localized: "The simulator shuts down. Its apps and data stay.")
        case .virtualMachine: String(localized: "Docker Desktop quits and stops every container.")
        case .emulator: String(localized: "The emulator stops without saving its state.")
        case .app: String(localized: "The app is asked to quit, as with ⌘Q.")
        case .process: String(localized: "The process gets SIGTERM. Unsaved work in it may be lost.")
        }
    }

    private func canStop(_ group: ResourceGroup) -> Bool {
        if case .virtualMachine = group.kind { return store.runningBundleIDs.contains(DockerScanner.desktop) }
        return true
    }

    private func canForce(_ group: ResourceGroup) -> Bool {
        switch group.kind {
        case .app, .process, .emulator: true
        default: false
        }
    }

    private func stop(_ group: ResourceGroup) async {
        stopping[group.id] = Date()
        switch group.kind {
        case .simulator(let udid):
            let result = await Shell.run("xcrun", ["simctl", "shutdown", udid], timeout: 60)
            message = result.ok ? nil : result.summary
            await store.refreshResources()
            // The Simulator app stays open, holding memory, once no simulator is left.
            if store.resources.simulators.isEmpty {
                NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.iphonesimulator").forEach { $0.terminate() }
            }
        case .virtualMachine:
            NSRunningApplication.runningApplications(withBundleIdentifier: DockerScanner.desktop).forEach { $0.terminate() }
        case .app(_, let bundleID):
            let apps = group.pids.compactMap { NSRunningApplication(processIdentifier: $0) }
            if apps.isEmpty, let bundleID {
                NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).forEach { $0.terminate() }
            }
            apps.forEach { $0.terminate() }
        case .emulator, .process:
            group.pids.forEach { kill($0, SIGTERM) }
        }
        await store.refreshResources()
    }

    private func force(_ group: ResourceGroup) {
        switch group.kind {
        case .app: group.pids.compactMap { NSRunningApplication(processIdentifier: $0) }.forEach { $0.forceTerminate() }
        default: group.pids.forEach { kill($0, SIGKILL) }
        }
        stopping[group.id] = nil
    }

    private func refreshContainers() async {
        guard ToolLocator.has("docker"), store.runningBundleIDs.contains(DockerScanner.desktop) || !snapshot.machines.isEmpty
        else { containers = []; return }
        let result = await Shell.run("docker", ["stats", "--no-stream", "--format", "{{json .}}"], timeout: 15)
        containers = result.ok ? ContainerStat.parse(result.stdout).sorted { $0.memory > $1.memory } : []
    }

    private func stopContainer(_ container: ContainerStat) async {
        let result = await Shell.run("docker", ["stop", container.id], timeout: 60)
        message = result.ok ? nil : result.summary
        await refreshContainers()
    }
}
