import SwiftUI

enum Route: Hashable {
    case dashboard, running, history
    case category(CategoryID)

    /// `MACDUST_ROUTE=projects` (a category), `running` or `history` opens that page at launch.
    init(launchArgument: String?) {
        switch launchArgument {
        case "running": self = .running
        case "history": self = .history
        case let value?: self = CategoryID(rawValue: value).map(Route.category) ?? .dashboard
        case nil: self = .dashboard
        }
    }

    /// Pages that list what can be cleaned: "Safe only" applies to them.
    var listsItems: Bool {
        switch self {
        case .dashboard, .category: true
        case .running, .history: false
        }
    }

    var title: String {
        switch self {
        case .dashboard: String(localized: "MacDust")
        case .running: String(localized: "Running now")
        case .history: String(localized: "History")
        case .category(let category): category.title
        }
    }
}

struct RootView: View {
    @Environment(ScanStore.self) private var store
    @State private var route = Route(launchArgument: ProcessInfo.processInfo.environment["MACDUST_ROUTE"])
    /// The window's frame in global coordinates: the dots' vignette follows it, in the background and in the bubble maps.
    @State private var window: CGRect?
    /// The window buttons' centre, from the window's top (`WindowConfigurator` measures it).
    @State private var buttonsCentre: CGFloat = 26
    /// The header's band: centred on the window buttons.
    private var titleBar: CGFloat { buttonsCentre * 2 }

    var body: some View {
        HStack(spacing: 0) {
            Rail(route: $route, top: titleBar)
            VStack(spacing: 0) {
                header.zIndex(1)  // above the bubble map's glow
                content
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                    .padding(.bottom, 18)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(route)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.985)), removal: .opacity))
            }
        }
        .ignoresSafeArea(.container, edges: .top)  // the header sits in the title bar, beside the window buttons
        .animation(.easeInOut(duration: 0.3), value: route)
        .foregroundStyle(.white)
        .environment(\.dotField, window)
        .backgroundPreferenceValue(DotHolesKey.self) { holes in AppBackground(holes: holes, field: window) }
        .background {
            Color.clear.ignoresSafeArea()
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { window = $0 }
        }
        .background(WindowConfigurator { buttonsCentre = $0 })
        .preferredColorScheme(.dark)
        .task {
            if store.needsLaunchScan { store.scanAll() }
        }
    }

    @ViewBuilder private var content: some View {
        switch route {
        case .dashboard: DashboardView(route: $route)
        case .running: ResourcesView()
        case .history: HistoryView()
        // `MACDUST_FOCUS=<item id>` focuses that item on its page (screenshots).
        case .category(let category): CategoryView(category: category, focus: ProcessInfo.processInfo.environment["MACDUST_FOCUS"])
        }
    }

    /// The title bar's band, centred on the window buttons: the page's title in the display font and, off the overview,
    /// the way back to it as the first step of a breadcrumb.
    private var header: some View {
        HStack(spacing: 8) {
            if route != .dashboard {
                OverviewCrumb { route = .dashboard }
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.tertiaryText)
            }
            Text(route.title).font(Theme.display(21)).lineLimit(1)
            Spacer(minLength: 16)
            if route.listsItems { SafeOnlySwitch().padding(.trailing, 8) }
            if store.isScanning {
                ProgressView().controlSize(.small)
                Text("Analyzing…").font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
            } else if let last = store.lastScan {
                Text("Analyzed \(last.relativeText)").font(.system(size: 12)).foregroundStyle(Theme.tertiaryText)
            }
            Button { store.scanAll() } label: {
                Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.white.opacity(0.12)))
            }
            .buttonStyle(.plain)
            .help("Analyze everything again (⌘R)")
            .disabled(store.isScanning || store.cleanup?.finished == false)
        }
        .padding(.horizontal, 20)
        .frame(height: titleBar)  // the window buttons are centred in the title bar
    }
}

/// "Overview" in the title's font, quieter, lit on hover: the way back from any page.
private struct OverviewCrumb: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text("Overview").font(Theme.display(16, weight: 500))
                .foregroundStyle(.white.opacity(hovering ? 0.95 : 0.6))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.white.opacity(hovering ? 0.1 : 0)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.leading, -8)  // the text, not its hover capsule, lines up with the panels below
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }
}

/// The column of icons on the left.
private struct Rail: View {
    @Environment(ScanStore.self) private var store
    @Binding var route: Route
    /// The header's height: the first button starts 10 pt below it, level with the page's first panel.
    let top: CGFloat

    var body: some View {
        VStack(spacing: 6) {
            Spacer().frame(height: top + 4)  // plus the stack's 6 pt spacing
            RailButton(symbol: "square.grid.2x2", title: String(localized: "Overview"), isSelected: route == .dashboard) {
                route = .dashboard
            }
            RailButton(symbol: "memorychip", title: String(localized: "Running now"), isSelected: route == .running) {
                route = .running
            }
            Capsule().fill(Color.white.opacity(0.12)).frame(width: 28, height: 1).padding(.vertical, 4)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 6) {
                    ForEach(store.visibleCategories) { category in
                        let total = store.total(in: category)
                        RailButton(symbol: category.symbol,
                                   title: category.title + (total > 0 ? " · " + Bytes.format(total) : ""),
                                   isSelected: route == .category(category),
                                   isBusy: store.states[category]?.scanning ?? true) {
                            route = .category(category)
                        }
                    }
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity)  // the scroll view's clip is the rail's edges, not the buttons'
            }
            Spacer(minLength: 6)
            RailButton(symbol: "clock.arrow.circlepath", title: String(localized: "History"), isSelected: route == .history) {
                route = .history
            }
            SettingsLink {
                Image(systemName: "gearshape").font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Settings")
        }
        .padding(.bottom, 12)
        .frame(width: 76)
        .background(Color.black.opacity(0.12))
    }
}

private struct RailButton: View {
    let symbol: String
    let title: String
    let isSelected: Bool
    var isBusy = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            // While its category is analyzed, the icon fades and the spinner takes its place, inside the button.
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.white.opacity(isSelected ? 1 : 0.78))
                .opacity(isBusy ? 0.2 : 1)
                .frame(width: 44, height: 44)
                .overlay {
                    if isBusy { ProgressView().controlSize(.small).transition(.opacity) }
                }
                .animation(.easeOut(duration: 0.25), value: isBusy)
                .background {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Color.white.opacity(isSelected ? 0.18 : hovering ? 0.08 : 0))
                        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(Color.white.opacity(isSelected ? 0.16 : 0)))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(title)
    }
}
