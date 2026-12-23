import SwiftUI

struct DashboardView: View {
    @Environment(ScanStore.self) private var store
    @Binding var route: Route
    /// Opens the review sheet.
    let review: () -> Void

    private var actionable: [Item] { store.actionableItems }

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(spacing: 14) {
                DiskCard(reclaimable: ScanStore.total(actionable), selected: ScanStore.total(store.selectedItems))
                summaryPanel
                if !store.fullDiskAccess { FullDiskAccessBanner() }
            }
            .frame(width: 380)
            .zIndex(1)  // above the bubble map's glow
            VStack(spacing: 8) {
                bubbles
                SelectionBar(count: store.selectedItems.count, size: ScanStore.total(store.selectedItems)) {
                    memoryPill
                } trailing: {
                    ReviewButton(action: review)
                }
            }
        }
        .task {
            while !Task.isCancelled {
                await store.refreshResources()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private var summaryPanel: some View {
        let categories = store.visibleCategories.map { ($0, store.total(in: $0)) }.sorted { $0.1 > $1.1 }
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("You can free").font(.system(size: 13)).foregroundStyle(Theme.secondaryText)
                HStack(spacing: 12) {
                    Text(Bytes.format(ScanStore.total(actionable)))
                        .font(.system(size: 40, weight: .bold)).monospacedDigit()
                        .contentTransition(.numericText())
                    if store.isScanning { ProgressView().controlSize(.small).transition(.opacity) }
                }
                .animation(.easeOut(duration: 0.3), value: store.isScanning)
                Text("\(actionable.count) items in \(categories.filter { $0.1 > 0 }.count) categories")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                restartLine
                HStack(alignment: .top, spacing: 18) {
                    ForEach(store.settings.safeOnly ? [.safe] : Safety.allCases, id: \.self) { safety in
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Image(systemName: safety.symbol).foregroundStyle(safety.color)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(Bytes.format(ScanStore.total(actionable.filter { $0.safety == safety }))).monospacedDigit()
                                Text(safety.title).font(.system(size: 11)).foregroundStyle(Theme.tertiaryText)
                            }
                        }
                        .help(safety.explanation)
                    }
                }
                .font(.system(size: 12, weight: .medium))
                .padding(.top, 6)
                safeButton.padding(.top, 8)
            }
            .padding(18)
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(categories, id: \.0) { category, total in
                        Button { route = .category(category) } label: {
                            HStack(spacing: 12) {
                                IconView(source: Icons.source(for: category), size: 30)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(category.title).font(.system(size: 14, weight: .medium))
                                    Text(count(category))
                                        .font(.system(size: 11)).foregroundStyle(Theme.tertiaryText)
                                }
                                Spacer()
                                if let state = store.states[category], state.scannedAt != nil {
                                    // Results of the last launch (or of the last scan) stay shown while it runs again.
                                    if state.scanning { ProgressView().controlSize(.small) }
                                    Text(weight(category, total: total))
                                        .font(.system(size: 13, weight: .medium)).monospacedDigit()
                                        .foregroundStyle(Theme.secondaryText)
                                } else {
                                    ProgressView().controlSize(.small)
                                }
                                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Theme.tertiaryText)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RowButtonStyle())
                        .help(category.summary)
                    }
                }
                .padding(8)
            }
        }
        .glassPanel()
    }

    /// What a restart frees by itself, apart from what MacDust can clean.
    @ViewBuilder private var restartLine: some View {
        let size = store.informativeTotal(in: .temporary)
        if size > 0 {
            Button { route = .category(.temporary) } label: {
                Label("\(Bytes.format(size)) more after a restart", systemImage: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.mint)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Swap and temporary files: macOS empties them when it starts.")
        }
    }

    /// Checks everything marked Safe on every page; a second click unchecks it. Other checks stay.
    private var safeButton: some View {
        let safe = store.safeItems
        let ids = Set(safe.map(\.id))
        let all = !ids.isEmpty && ids.isSubset(of: store.selection)
        return Button {
            if all { store.selection.subtract(ids) } else { store.selection.formUnion(ids) }
        } label: {
            if all { Text("Deselect safe items") } else { Text("Select every safe item · \(Bytes.format(ScanStore.total(safe)))") }
        }
        .buttonStyle(GlassButtonStyle(compact: true))
        .disabled(ids.isEmpty)
        .help("Only what apps and tools rebuild on their own. You review the list before anything is deleted.")
    }

    /// What a category weighs, or, when MacDust cleans none of it (unused apps…), what it shows.
    private func weight(_ category: CategoryID, total: Int64) -> String {
        if total > 0 { return Bytes.format(total) }
        let shown = store.informativeTotal(in: category)
        return shown > 0 ? "(" + Bytes.format(shown) + ")" : "—"
    }

    private func count(_ category: CategoryID) -> LocalizedStringKey {
        let items = store.items(in: category)
        if category == .temporary, !items.isEmpty { return "Gone after a restart" }
        let actionable = items.filter(\.action.isActionable).count
        return actionable == 0 && !items.isEmpty ? "\(items.count) to check by hand" : "\(actionable) items"
    }

    @ViewBuilder private var bubbles: some View {
        let items = store.visibleCategories.compactMap { category -> Bubble? in
            let total = store.total(in: category)
            guard total > 0 else { return nil }
            let selected = store.items(in: category).contains { store.selection.contains($0.id) }
            return Bubble(id: category.rawValue, title: category.title, value: total, valueText: Bytes.format(total),
                          icon: Icons.source(for: category), checked: selected)
        }
        if items.isEmpty {
            VStack(spacing: 10) {
                if store.isScanning {
                    ProgressView()
                    Text("Analyzing your Mac…").foregroundStyle(Theme.secondaryText)
                } else {
                    NothingHere()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            BubbleMap(bubbles: items) { id in
                if let category = CategoryID(rawValue: id) { route = .category(category) }
            }
        }
    }

    private var memoryPill: some View {
        Button { route = .running } label: {
            HStack(spacing: 8) {
                Image(systemName: "memorychip").foregroundStyle(Theme.mint)
                Text("Dev tools use \(Bytes.formatMemory(store.resources.devMemory)) of RAM")
                if !store.resources.simulators.isEmpty {
                    Text("· \(store.resources.simulators.count) simulator(s)").foregroundStyle(Theme.secondaryText)
                }
            }
            .font(.system(size: 13, weight: .medium))
        }
        .buttonStyle(GlassButtonStyle())
    }
}

/// A list row that lights up on hover.
struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        RowButtonBody(configuration: configuration)
    }
}

private struct RowButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @State private var hovering = false

    var body: some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(configuration.isPressed ? 0.14 : hovering ? 0.07 : 0)))
            .onHover { hovering = $0 }
    }
}
