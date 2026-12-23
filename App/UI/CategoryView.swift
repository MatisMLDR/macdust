import SwiftUI

struct CategoryView: View {
    @Environment(ScanStore.self) private var store
    let category: CategoryID

    enum SortOrder: String, CaseIterable { case size, name, lastUsed }

    @State private var search = ""
    @State private var group: String?
    @State private var family: ArtifactFamily?
    @State private var staleOnly = false
    @State private var sort = SortOrder.size
    @State private var focusedID: String?
    /// Sections whose items are listed: the page opens on the sections alone.
    @State private var opened: Set<ItemSection> = []
    /// Opens the review sheet.
    let review: () -> Void

    init(category: CategoryID, focus: String? = nil, review: @escaping () -> Void = {}) {
        self.category = category
        self.review = review
        _focusedID = State(initialValue: focus)
    }

    private var state: ScanStore.CategoryState? { store.states[category] }
    private var allItems: [Item] { store.items(in: category) }

    private var items: [Item] {
        var items = allItems
        if let group { items = items.filter { $0.group == group } }
        if let family { items = items.filter { $0.family == family } }
        if !search.isEmpty {
            items = items.filter { [$0.title, $0.detail, $0.groupName].contains { $0.localizedCaseInsensitiveContains(search) } }
        }
        if staleOnly, let date = Calendar.current.date(byAdding: .day, value: -store.settings.staleDays, to: Date()) {
            items = items.filter { $0.lastUsedOrder < date }
        }
        switch sort {
        case .size: return items.sorted { $0.size > $1.size }
        case .name: return items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .lastUsed: return items.sorted { $0.lastUsedOrder < $1.lastUsedOrder }
        }
    }

    /// The page's sections (Xcode, Simulators, Temporary files); nil: a plain list.
    private var sections: [(section: ItemSection, items: [Item])]? { ItemSection.split(items) }

    /// The sections are the page's groups: no menu to pick one.
    private var isSectioned: Bool { allItems.contains { $0.section != nil } }

    /// The items in the order of the list.
    private var listed: [Item] { sections.map { $0.flatMap(\.items) } ?? items }

    /// One section is shown, or a search looks in all of them: their items are always listed.
    private var alwaysOpen: Bool { group != nil || !search.isEmpty }

    /// Items MacDust only shows are dimmed among those it cleans, not on a page that holds nothing else (Applications).
    private var dimsShownOnly: Bool { allItems.contains(where: \.action.isActionable) }

    /// Temporary files: nothing to select, a restart frees them.
    private var freedByRestart: Bool { category == .temporary }

    private var selectedHere: [Item] { allItems.filter { store.selection.contains($0.id) } }
    private var focused: Item? { allItems.first { $0.id == focusedID } }
    private var groups: [String] {
        ItemSection.split(allItems)?.map(\.section.title) ?? Array(Set(allItems.compactMap(\.group))).sorted()
    }

    /// False for a section better kept: no button takes all of it.
    private func offersAll(_ group: String) -> Bool { allItems.first { $0.group == group }?.section?.offersAll != false }

    /// The families present (Projects: dependencies, builds, outputs, caches), in a fixed order.
    private var families: [ArtifactFamily] { ArtifactFamily.allCases.filter { family in allItems.contains { $0.family == family } } }

    /// Every item of a group that can be cleaned (all DerivedData folders…).
    private func selectable(in group: String) -> [Item] {
        allItems.filter { $0.group == group && store.canSelect($0) }
    }

    private func selectable(in family: ArtifactFamily) -> [Item] {
        allItems.filter { $0.family == family && store.canSelect($0) }
    }

    /// The items the group and family filters leave, search aside, that can be cleaned: "Select all" takes them.
    private var selectableInFilters: [Item] {
        allItems.filter { item in
            (group.map { item.group == $0 } ?? true) && (family.map { item.family == $0 } ?? true) && store.canSelect(item)
        }
    }

    /// "Builds", "MacDust", "MacDust · Builds".
    private var filterName: String { [group, family?.title].compactMap { $0 }.joined(separator: " · ") }

    /// Safe items shown in the list that can be cleaned.
    private var safeShown: [Item] { items.filter { $0.safety == .safe && store.canSelect($0) } }

    private func allSelected(_ list: [Item]) -> Bool {
        !list.isEmpty && list.allSatisfy { store.selection.contains($0.id) }
    }

    /// Selects the items, or, when they all are already, unselects them: other checked items stay as they are.
    private func toggle(_ list: [Item]) {
        let ids = list.map(\.id)
        if allSelected(list) { store.selection.subtract(ids) } else { store.selection.formUnion(ids) }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(spacing: 14) {
                DiskCard(reclaimable: store.total(in: category), selected: ScanStore.total(selectedHere))
                listPanel
            }
            .frame(width: 400)
            .zIndex(1)  // above the bubble map's glow
            VStack(spacing: 10) {
                breadcrumb.zIndex(1)
                bubbles
                if let focused {
                    ItemDetailCard(item: focused)
                        .id(focused.id)
                        .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                                removal: .opacity))
                } else if let section = focusedSection {
                    SectionDetailCard(section: section, items: allItems.filter { $0.section == section }) {
                        withAnimation(.spring(duration: 0.45, bounce: 0.2)) {
                            group = section.title
                            focusedID = nil
                        }
                    }
                    .id(section)
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                }
                // The button cleans what is checked on every page, so the count beside it covers them all too.
                let selected = freedByRestart ? [] : store.selectedItems
                SelectionBar(count: selected.count, size: ScanStore.total(selected)) {
                    // A second click unselects what the first one selected.
                    if freedByRestart {
                        let size = store.informativeTotal(in: category)
                        if size > 0 {
                            Label("Restart your Mac to free \(Bytes.format(size))", systemImage: "arrow.clockwise")
                                .font(.system(size: 14, weight: .medium))
                        }
                    } else if group != nil || family != nil, group.map(offersAll) ?? true {
                        // A group or a family is shown: one click takes all of it (every DerivedData folder, every
                        // build of every project…).
                        let members = selectableInFilters
                        Button { toggle(members) } label: {
                            if allSelected(members) { Text("Deselect all: \(filterName)") } else { Text("Select all: \(filterName)") }
                        }
                        .buttonStyle(GlassButtonStyle())
                        .disabled(members.isEmpty)
                    } else {
                        Button { toggle(safeShown) } label: {
                            if allSelected(safeShown) { Text("Deselect safe items") } else { Text("Select safe items") }
                        }
                        .buttonStyle(GlassButtonStyle())
                        .disabled(safeShown.isEmpty)
                    }
                } trailing: {
                    if !freedByRestart { ReviewButton(action: review) }
                }
            }
        }
    }

    // MARK: Left panel

    private var listPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                IconView(source: Icons.source(for: category), size: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text(category.title).font(.system(size: 17, weight: .semibold))
                    HStack(spacing: 8) {
                        Text(Bytes.format(store.total(in: category) > 0 ? store.total(in: category) : store.informativeTotal(in: category)))
                            .monospacedDigit()
                        Rectangle().fill(Color.white.opacity(0.3)).frame(width: 1, height: 11)
                        Text("\(allItems.count) items")
                    }
                    .font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                if state?.scanning ?? true { ProgressView().controlSize(.small) }
            }
            HStack(spacing: 14) {
                if !freedByRestart { selectMenu }
                Menu {
                    Picker("Sort", selection: $sort) {
                        Text("Size").tag(SortOrder.size)
                        Text("Name").tag(SortOrder.name)
                        Text("Oldest first").tag(SortOrder.lastUsed)
                    }
                    .pickerStyle(.inline)
                } label: {
                    menuLabel(String(localized: "Sort:"), sortTitle)
                }
                .menuStyle(.button).buttonStyle(.plain).fixedSize()
                Spacer()
                if groups.count > 1, !isSectioned {
                    Menu {
                        Button("All groups") { group = nil }
                        Divider()
                        ForEach(groups, id: \.self) { name in Button(name) { group = name } }
                    } label: {
                        menuLabel(nil, group ?? String(localized: "All groups"))
                    }
                    .menuStyle(.button).buttonStyle(.plain).fixedSize()
                }
            }
            if families.count > 1 { familyBar }
            GlassSearchField(text: $search)
            if category == .projects {
                Toggle(isOn: $staleOnly) {
                    Text("Only projects untouched for \(store.settings.staleDays) days").font(.system(size: 12))
                }
                .toggleStyle(LabeledCheckboxStyle())
            }
            ForEach(state?.report.notices ?? [], id: \.self) { NoticeView(notice: $0) }
            if isSectioned, group != nil {
                Button("All sections", systemImage: "chevron.left") { showAllSections() }
                    .buttonStyle(GlassButtonStyle(compact: true))
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if let sections { sectionedList(sections) } else { ForEach(items) { row($0) } }
                    }
                }
                .onChange(of: focusedID, initial: true) { _, id in
                    guard let id else { return }
                    if let section = allItems.first(where: { $0.id == id })?.section, !opened.contains(section) {
                        withAnimation { _ = opened.insert(section) }
                    }
                    // Its row exists once the section is open.
                    Task { withAnimation { proxy.scrollTo(id) } }
                }
                .overlay {
                    if items.isEmpty, !(state?.scanning ?? true) {
                        Text(!search.isEmpty ? "No match" : store.settings.safeOnly ? "Nothing marked Safe here" : "Nothing to clean here")
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
        .glassPanel()
    }

    private var selectMenu: some View {
        Menu {
            Button("Safe items") {
                for item in items where item.safety == .safe && store.canSelect(item) { store.selection.insert(item.id) }
            }
            Button("Everything shown") { for item in items where store.canSelect(item) { store.selection.insert(item.id) } }
            if families.count > 1 {
                Section("By type") {
                    ForEach(families, id: \.self) { family in
                        let members = selectable(in: family)
                        Button {
                            store.selection.formUnion(members.map(\.id))
                        } label: {
                            Text(verbatim: "\(family.title) · \(members.count) · \(Bytes.format(ScanStore.total(members)))")
                        }
                        .disabled(members.isEmpty)
                    }
                }
            }
            if groups.count > 1 {
                Section("By group") {
                    ForEach(groups.filter(offersAll), id: \.self) { name in
                        let members = selectable(in: name)
                        Button {
                            store.selection.formUnion(members.map(\.id))
                        } label: {
                            Text(verbatim: "\(name) · \(members.count) · \(Bytes.format(ScanStore.total(members)))")
                        }
                        .disabled(members.isEmpty)
                    }
                }
            }
            Divider()
            Button("None") { store.selection.subtract(allItems.map(\.id)) }
        } label: {
            menuLabel(String(localized: "Select:"), String(localized: "Manually"))
        }
        .menuStyle(.button).buttonStyle(.plain).fixedSize()
    }

    private func row(_ item: Item) -> some View {
        ItemRow(item: item, isChecked: binding(for: item), selectable: store.canSelect(item),
                blockedBy: store.blockingApp(for: item), focused: focusedID == item.id,
                dimmed: !item.action.isActionable && dimsShownOnly) {
            withAnimation(.spring(duration: 0.45, bounce: 0.2)) { focusedID = item.id }
        }
        .id(item.id)
    }

    /// Under each verdict, its sections, each with what it is; its items are listed once it is opened.
    private func sectionedList(_ sections: [(section: ItemSection, items: [Item])]) -> some View {
        ForEach(Verdict.allCases, id: \.self) { verdict in
            let parts = sections.filter { $0.section.verdict == verdict }
            if !parts.isEmpty {
                VerdictHeader(verdict: verdict, size: parts.flatMap(\.items).reduce(0) { $0 + $1.size })
                ForEach(parts, id: \.section) { part in
                    sectionHeader(part.section, part.items).padding(.bottom, 4)
                    if alwaysOpen || opened.contains(part.section) {
                        ForEach(part.items) { row($0).padding(.leading, 10) }
                        Color.clear.frame(height: 6)
                    }
                }
            }
        }
    }

    private func sectionHeader(_ section: ItemSection, _ members: [Item]) -> some View {
        let selectable = members.filter(store.canSelect)
        let bubble = bubbleID(section, members)
        return SectionHeader(
            section: section, items: members, checkedCount: members.count { store.selection.contains($0.id) },
            isChecked: section.offersAll ? Binding(get: { allSelected(selectable) }, set: { _ in toggle(selectable) }) : nil,
            selectable: !selectable.isEmpty, open: alwaysOpen || opened.contains(section), focused: focusedID == bubble
        ) {
            if group != nil { return showAllSections() }
            guard !alwaysOpen else { return }
            withAnimation(.spring(duration: 0.35, bounce: 0.1)) {
                if opened.remove(section) == nil {
                    opened.insert(section)
                    focusedID = bubble
                }
            }
        }
        .id(Self.groupBubblePrefix + section.rawValue)
    }

    private func showAllSections() {
        withAnimation(.spring(duration: 0.45, bounce: 0.2)) {
            group = nil
            focusedID = nil
        }
    }

    /// One chip per family: Projects can show only its builds, only its dependencies…
    private var familyBar: some View {
        HStack(spacing: 6) {
            FilterChip(title: String(localized: "All"), selected: family == nil) { family = nil }
            ForEach(families, id: \.self) { kind in
                let members = allItems.filter { $0.family == kind }
                FilterChip(title: kind.title, selected: family == kind) { family = family == kind ? nil : kind }
                    .help("\(members.count) items · \(Bytes.format(ScanStore.total(members)))")
            }
            Spacer(minLength: 0)
        }
    }

    private var sortTitle: String {
        switch sort {
        case .size: String(localized: "Size")
        case .name: String(localized: "Name")
        case .lastUsed: String(localized: "Oldest first")
        }
    }

    private func menuLabel(_ label: String?, _ value: String) -> some View {
        HStack(spacing: 4) {
            if let label { Text(label).foregroundStyle(Theme.secondaryText) }
            Text(value).fontWeight(.medium)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.secondaryText)
        }
        .font(.system(size: 13))
        .foregroundStyle(.white)
    }

    private func binding(for item: Item) -> Binding<Bool> {
        Binding(get: { store.selection.contains(item.id) },
                set: { if $0 { store.selection.insert(item.id) } else { store.selection.remove(item.id) } })
    }

    // MARK: Right side

    private var breadcrumb: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                stepButton("chevron.left", by: -1)
                stepButton("chevron.right", by: 1)
            }
            HStack(spacing: 6) {
                let parts = breadcrumbParts
                ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                    if index > 0 { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.tertiaryText) }
                    HStack(spacing: 5) {
                        Image(systemName: index == 0 ? "internaldrive" : "folder.fill")
                            .font(.system(size: 12)).foregroundStyle(index == 0 ? .white.opacity(0.8) : Theme.mint)
                        Text(part).lineLimit(1)
                    }
                }
            }
            .font(.system(size: 13, weight: .medium))
            Spacer()
        }
        .frame(height: 30)
    }

    /// The focused item's folders, or the category.
    private var breadcrumbParts: [String] {
        let path: String? = {
            switch focused?.action {
            case .remove(let paths)?, .trash(let paths)?: paths.first
            default: nil
            }
        }()
        guard let path else { return [store.volumeName, category.title] + (focused.map { [$0.title] } ?? []) }
        let components = DisplayPath.tilde(path).split(separator: "/").map(String.init)
        let tail = components.count > 4 ? ["…"] + components.suffix(3) : components
        return [store.volumeName] + tail
    }

    private func stepButton(_ symbol: String, by offset: Int) -> some View {
        Button {
            let list = listed
            guard !list.isEmpty else { return }
            let index = list.firstIndex { $0.id == focusedID }.map { $0 + offset } ?? (offset > 0 ? 0 : list.count - 1)
            withAnimation(.spring(duration: 0.45, bounce: 0.2)) { focusedID = list[min(max(index, 0), list.count - 1)].id }
        } label: {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold))
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
    }

    /// A section is one bubble while every section is listed: many small folders read as one thing. With one section
    /// shown, or in a search, its items get their own bubbles.
    static let groupBubblePrefix = "group:"

    private func section(ofBubble id: String?) -> ItemSection? {
        guard let id, id.hasPrefix(Self.groupBubblePrefix) else { return nil }
        return ItemSection(rawValue: String(id.dropFirst(Self.groupBubblePrefix.count)))
    }

    /// The section whose bubble is focused.
    private var focusedSection: ItemSection? { section(ofBubble: focusedID) }

    /// A section of one item is that item's bubble.
    private func bubbleID(_ section: ItemSection, _ members: [Item]) -> String {
        members.count == 1 ? members[0].id : Self.groupBubblePrefix + section.rawValue
    }

    private var bubbleList: [Bubble] {
        guard !alwaysOpen, let sections else { return BubbleMap.top(items.filter { $0.size > 0 }.map(itemBubble)) }
        return BubbleMap.top(sections.compactMap { section, members in
            if members.count == 1 {
                guard members[0].size > 0 else { return nil }
                var bubble = itemBubble(members[0])
                bubble.verdict = section.verdict
                return bubble
            }
            let total = members.reduce(Int64(0)) { $0 + $1.size }
            guard total > 0 else { return nil }
            let selectable = members.filter(store.canSelect)
            let id = bubbleID(section, members)
            return Bubble(id: id, title: section.title, value: total, valueText: Bytes.format(total), icon: .symbol(section.symbol),
                          checked: allSelected(selectable), focused: focusedID == id, dimmed: selectable.isEmpty && dimsShownOnly,
                          verdict: section.verdict)
        })
    }

    private func itemBubble(_ item: Item) -> Bubble {
        Bubble(id: item.id, title: bubbleTitle(item), value: item.size, valueText: Bytes.format(item.size),
               icon: Icons.source(for: item), checked: store.selection.contains(item.id),
               focused: focusedID == item.id, dimmed: !store.canSelect(item) && (item.action.isActionable || dimsShownOnly))
    }

    @ViewBuilder private var bubbles: some View {
        let shown = bubbleList
        if shown.isEmpty {
            VStack(spacing: 10) {
                if state?.scanning ?? true {
                    ProgressView()
                    Text("Analyzing…").foregroundStyle(Theme.secondaryText)
                } else {
                    NothingHere()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            BubbleMap(bubbles: shown, focusedID: focusedID) { id in
                if let section = section(ofBubble: id) {
                    // The whole section is checked or unchecked, like one item, unless it is better kept.
                    withAnimation(.spring(duration: 0.45, bounce: 0.2)) { focusedID = id }
                    if section.offersAll { toggle(allItems.filter { $0.section == section && store.canSelect($0) }) }
                    return
                }
                guard let item = allItems.first(where: { $0.id == id }) else { return }
                withAnimation(.spring(duration: 0.45, bounce: 0.2)) { focusedID = id }
                if store.canSelect(item) { binding(for: item).wrappedValue.toggle() }
            }
        }
    }

    private func bubbleTitle(_ item: Item) -> String {
        guard category == .projects, let group = item.group else { return item.title }
        return group + "/" + ((item.title as NSString).lastPathComponent)
    }
}

/// A filter that is on or off, in a row of them (the families of Projects).
struct FilterChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(selected ? .white : Theme.secondaryText)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(selected ? Theme.mint.opacity(0.24) : Color.white.opacity(hovering ? 0.1 : 0.06)))
                .overlay(Capsule().strokeBorder(selected ? Theme.mint.opacity(0.5) : Color.white.opacity(0.1)))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { hovering = $0 }
    }
}

/// One line of the list: checkbox, icon, name, safety and size.
struct ItemRow: View {
    @Environment(ScanStore.self) private var store
    let item: Item
    let isChecked: Binding<Bool>
    let selectable: Bool
    let blockedBy: AppRef?
    let focused: Bool
    let dimmed: Bool
    let onFocus: () -> Void
    @State private var hovering = false

    private var isBuild: Bool { item.section == .xcodeGone || item.section == .xcodeBuilds }

    /// Its project, or where it is. Builds of one project differ by the folder it is in; an archive by its title and date.
    private var place: String {
        if item.category == .projects { return item.groupName }
        if isBuild { return (item.detail as NSString).deletingLastPathComponent }
        let isArchive = item.section == .xcodeArchives || item.section == .xcodeOldArchives
        return isArchive && lastUse != nil ? "" : item.detail
    }

    /// When it last served, where that tells which ones to pick: never cut, unlike the path after it.
    private var lastUse: String? { item.section?.showsLastUse == true ? item.lastUsed?.relativeText : nil }

    var body: some View {
        HStack(spacing: 10) {
            if item.action.isActionable { Toggle("", isOn: isChecked).toggleStyle(CheckboxStyle()).disabled(!selectable) }
            IconView(source: Icons.source(for: item), size: 28)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(item.title).font(.system(size: 14)).lineLimit(1).truncationMode(.middle)
                    // "Project gone" is the section's own title.
                    if let badge = item.badges.first, item.section != .xcodeGone { Tag(text: badge) }
                }
                HStack(spacing: 0) {
                    if let lastUse { Text(verbatim: place.isEmpty ? lastUse : lastUse + " · ").fixedSize() }
                    Text(place).truncationMode(isBuild ? .head : .middle)
                }
                .font(.system(size: 11)).foregroundStyle(Theme.tertiaryText).lineLimit(1)
            }
            Spacer(minLength: 6)
            if let blockedBy {
                Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(Theme.secondaryText)
                    .help("Quit \(blockedBy.name) first.")
            }
            if item.action.isActionable, item.section != nil {
                // Its section says whether it can go; the detail card and the review sheet keep the mark.
            } else if item.action.isActionable {
                Image(systemName: item.safety.symbol).font(.system(size: 11)).foregroundStyle(item.safety.color)
                    .help("\(item.safety.title): \(item.safety.explanation)")
            } else if item.section?.verdict != .restart {
                Image(systemName: "eye").font(.system(size: 11)).foregroundStyle(Theme.tertiaryText)
                    .help("Shown for information: MacDust does not clean it.")
            }
            Text((item.sizeIsEstimate ? "≤ " : "") + Bytes.format(item.size))
                .font(.system(size: 13)).monospacedDigit().foregroundStyle(Theme.secondaryText)
                .frame(minWidth: 64, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.white.opacity(focused ? 0.16 : hovering ? 0.06 : 0)))
        .contentShape(Rectangle())
        .onTapGesture(perform: onFocus)
        .onHover { hovering = $0 }
        .opacity(dimmed ? 0.6 : 1)
        .contextMenu {
            if !item.finderPaths.isEmpty {
                Button("Show in Finder", systemImage: "folder") { Finder.reveal(item.finderPaths) }
            }
            Button("Ignore", systemImage: "eye.slash") { store.ignore(item) }
        }
    }
}

/// Everything about the focused item: where it is, how it is cleaned, what is lost.
struct ItemDetailCard: View {
    @Environment(ScanStore.self) private var store
    let item: Item

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            IconView(source: Icons.source(for: item), size: 46)
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text(item.title).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    ForEach(item.badges, id: \.self) { Tag(text: $0) }
                    Spacer()
                    Text((item.sizeIsEstimate ? "≤ " : "") + Bytes.format(item.size))
                        .font(.system(size: 15, weight: .semibold)).monospacedDigit()
                }
                Text(item.detail).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.secondaryText)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                HStack(spacing: 16) {
                    if item.action.isActionable { SafetyBadge(safety: item.safety) }
                    if let lastUsed = item.lastUsed {
                        Label(lastUsed.relativeText, systemImage: "clock").foregroundStyle(Theme.secondaryText)
                    }
                    method
                }
                .font(.system(size: 12))
                if item.action.isActionable {
                    Text(item.safety.explanation).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let note = item.note {
                    Text(note).font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    if !item.finderPaths.isEmpty { RevealButton(paths: item.finderPaths) }
                    Button("Ignore", systemImage: "eye.slash") { store.ignore(item) }
                        .buttonStyle(GlassButtonStyle(compact: true))
                        .help("MacDust stops listing it and never cleans it. Show it again in Settings.")
                    if let app = store.blockingApp(for: item) {
                        if app.canQuit {
                            Button("Quit \(app.name)") { store.quit(app) }.buttonStyle(GlassButtonStyle(compact: true))
                        } else {
                            Label("Close \(app.name) first.", systemImage: "lock.fill")
                                .font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                        }
                    }
                }
            }
        }
        .padding(16)
        .glassPanel(cornerRadius: 18)
    }

    @ViewBuilder private var method: some View {
        switch item.action {
        case .run(let commands):
            Label {
                Text(commands.last?.display ?? "").font(.system(size: 11, design: .monospaced)).lineLimit(1).truncationMode(.middle)
            } icon: {
                Image(systemName: "terminal")
            }
            .foregroundStyle(Theme.secondaryText)
            .help(commands.map(\.display).joined(separator: "\n"))
        case .remove: Label("Deleted for good", systemImage: "xmark.bin").foregroundStyle(Theme.secondaryText)
        case .trash: Label("Moved to the Trash", systemImage: "trash").foregroundStyle(Theme.secondaryText)
        case .none:
            if let verdict = item.section?.verdict, verdict == .restart {
                Label { Text(verdict.title) } icon: { Image(systemName: verdict.symbol).foregroundStyle(verdict.color) }
                    .foregroundStyle(Theme.secondaryText)
            } else {
                Label("Not cleaned", systemImage: "eye").foregroundStyle(Theme.tertiaryText)
            }
        }
    }
}

/// Shows an item's files in the Finder before it is cleaned: one button, or a menu of its paths when it has several.
/// `iconOnly` draws just the folder symbol (with the label as its tooltip), for list rows.
struct RevealButton: View {
    let paths: [String]
    var iconOnly = false

    var body: some View {
        if paths.count == 1 {
            Button { Finder.reveal(paths) } label: { label }
                .buttonStyle(GlassButtonStyle(compact: true))
                .help(iconOnly ? DisplayPath.tilde(paths[0]) : "")
        } else {
            Menu {
                ForEach(paths.prefix(Finder.menuLimit), id: \.self) { path in
                    Button(DisplayPath.tilde(path)) { Finder.reveal([path]) }
                }
                if paths.count > Finder.menuLimit {
                    Text("and \(paths.count - Finder.menuLimit) more")
                }
                Divider()
                Button("Show All (\(min(paths.count, Finder.revealLimit)))") { Finder.reveal(paths) }
            } label: {
                HStack(spacing: iconOnly ? 4 : 6) {
                    label
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                }
            }
            .menuStyle(.button)
            .buttonStyle(GlassButtonStyle(compact: true))
            .fixedSize()
            .help(iconOnly ? String(localized: "Show in Finder") : "")
        }
    }

    @ViewBuilder private var label: some View {
        if iconOnly {
            Image(systemName: "folder").accessibilityLabel(Text("Show in Finder"))
        } else {
            Label("Show in Finder", systemImage: "folder")
        }
    }
}
