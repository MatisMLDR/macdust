import SwiftUI

/// What the review sheet opens on: the items checked at that moment.
struct ConfirmRequest: Identifiable {
    let items: [Item]
    var id: String { items.map(\.id).joined(separator: "|") }
}

/// The main button of the pages. Whatever the page, it reviews what is checked on all of them, like the rail's bubble.
struct ReviewButton: View {
    @Environment(ScanStore.self) private var store
    let action: () -> Void

    var body: some View {
        Button("Review and clean…", action: action)
            .buttonStyle(AccentButtonStyle())
            .disabled(store.selectedItems.isEmpty || store.cleanup?.finished == false)
            .help("Everything you checked, on every page: review and clean it (⌘↩)")
    }
}

/// Lists exactly what will run and what will be deleted, then follows the cleanup.
/// Caution items come first, then a section per page (`ReviewList`); a section's checkbox takes or leaves all of it.
/// Every item keeps its checkbox: unchecking one here unchecks it on its page too, and it stays listed (dimmed) so it
/// can be checked again. Only the checked ones are cleaned.
struct ConfirmSheet: View {
    @Environment(ScanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let items: [Item]

    @State private var acknowledged = false
    @State private var started = false

    private var chosen: [Item] { items.filter { store.selection.contains($0.id) } }
    private var cautious: [Item] { chosen.filter { $0.safety == .caution } }
    private var blockingApps: [AppRef] {
        var seen: [AppRef] = []
        for item in chosen { if let app = store.blockingApp(for: item), !seen.contains(app) { seen.append(app) } }
        return seen
    }

    var body: some View {
        Group {
            if started, let session = store.cleanup {
                ProgressPane(session: session, stop: store.stopCleanup) {
                    store.cleanup = nil
                    dismiss()
                }
            } else {
                confirmation
            }
        }
        .foregroundStyle(.white)
        .frame(width: 660, height: 600)
        .background(AppBackground())
        .preferredColorScheme(.dark)
        // A dev server started since the scan blocks its node_modules: say so before the cleanup refuses it.
        .onAppear { store.refreshRunningLocations() }
    }

    private var confirmation: some View {
        let list = ReviewList(items)
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Clean \(chosen.count) item(s)").font(.system(size: 22, weight: .bold))
                if chosen.isEmpty {
                    Text("Nothing is checked. Check an item to clean it.").foregroundStyle(Theme.secondaryText)
                } else {
                    Text("About \(Bytes.format(ScanStore.total(chosen))) will be freed. Read what follows before going on.")
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !blockingApps.isEmpty {
                        section("Close these apps first", symbol: "lock.fill") {
                            ForEach(blockingApps, id: \.self) { app in
                                HStack {
                                    if let id = app.bundleIDs.first { IconView(source: .app(bundleID: id), size: 22) }
                                    Text(app.name)
                                    Spacer()
                                    if app.canQuit {
                                        Button("Quit \(app.name)") { store.quit(app) }.buttonStyle(GlassButtonStyle(compact: true))
                                    }
                                }
                            }
                        }
                    }
                    if !list.caution.isEmpty {
                        section(list.caution) {
                            Label { Text("Caution: may hold data that cannot be rebuilt") } icon: {
                                Image(systemName: Safety.caution.symbol).foregroundStyle(Safety.caution.color)
                            }
                        } row: { item in row(item, page: item.category.title) }
                    }
                    ForEach(list.pages) { page in
                        section(page.items) { Label(page.category.title, systemImage: page.category.symbol) } row: { item in row(item) }
                    }
                }
            }
            if !cautious.isEmpty {
                // The window's bottom edge is warm (ember, brown): coral text on it is barely readable, so the warning
                // sits on a dark plate, in white, with the coral kept for the icon and the border.
                Toggle(isOn: $acknowledged) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: Safety.caution.symbol).foregroundStyle(Safety.caution.color)
                        Text("I understand that \(cautious.count) item(s) marked Caution may hold data that cannot be rebuilt.")
                            .foregroundStyle(.white)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 13, weight: .medium))
                }
                .toggleStyle(LabeledCheckboxStyle())
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Safety.caution.color.opacity(0.7), lineWidth: 1))
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(GlassButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Clean") {
                    started = true
                    let checked = chosen
                    Task { await store.clean(checked) }
                }
                .buttonStyle(AccentButtonStyle())
                .disabled(chosen.isEmpty || (!cautious.isEmpty && !acknowledged))
            }
        }
        .padding(24)
        // Checking another Caution item again asks for the acknowledgement again.
        .onChange(of: cautious.map(\.id)) { acknowledged = false }
    }

    private func section<Content: View>(_ title: LocalizedStringKey, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondaryText)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(cornerRadius: 16)
    }

    /// Items under a header whose checkbox takes or leaves all of them, with the size of the checked ones.
    private func section<Title: View, Row: View>(_ members: [Item], @ViewBuilder title: () -> Title,
                                                 @ViewBuilder row: @escaping (Item) -> Row) -> some View {
        let checked = members.filter { store.selection.contains($0.id) }
        let all = checked.count == members.count
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Toggle("", isOn: Binding(get: { all }, set: { on in
                    if on { store.selection.formUnion(members.map(\.id)) } else { store.selection.subtract(members.map(\.id)) }
                }))
                .toggleStyle(CheckboxStyle())
                .help(all ? Text("Leave all of these out") : Text("Clean all of these"))
                title().font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("\(checked.count) of \(members.count)").font(.system(size: 12)).foregroundStyle(Theme.tertiaryText)
                if !checked.isEmpty { Text(Bytes.format(ScanStore.total(checked))).font(.system(size: 13, weight: .semibold)) }
            }
            .monospacedDigit()
            Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1)
            ForEach(members) { row($0) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(cornerRadius: 16)
    }

    /// `page`: where the item comes from, when its section mixes several pages.
    private func row(_ item: Item, page: String? = nil) -> some View {
        let checked = store.selection.contains(item.id)
        return HStack(alignment: .top, spacing: 8) {
            Toggle("", isOn: Binding(get: { store.selection.contains(item.id) },
                                     set: { if $0 { store.selection.insert(item.id) } else { store.selection.remove(item.id) } }))
                .toggleStyle(CheckboxStyle())
                .padding(.top, 2)
                .help(checked ? Text("Leave this item out") : Text("Clean this item too"))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    IconView(source: Icons.source(for: item), size: 22)
                    Text(item.title).lineLimit(1).truncationMode(.middle)
                    Image(systemName: item.safety.symbol).font(.system(size: 11)).foregroundStyle(item.safety.color)
                        .help(item.safety.title)
                    if let page { Tag(text: page) }
                    Spacer()
                    if !item.finderPaths.isEmpty { RevealButton(paths: item.finderPaths, iconOnly: true) }
                    Text(Bytes.format(item.size)).monospacedDigit().foregroundStyle(Theme.secondaryText)
                }
                method(item).padding(.leading, 30)
            }
            .opacity(checked ? 1 : 0.45)
        }
    }

    /// Exactly what cleaning the item does: its commands, or its paths and whether they are deleted or go to the Trash.
    @ViewBuilder private func method(_ item: Item) -> some View {
        switch item.action {
        case .run(let commands):
            ForEach(commands, id: \.self) { command in
                Text("$ " + command.display).font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.secondaryText).textSelection(.enabled)
            }
        case .remove(let all):
            Label("Deleted for good", systemImage: "xmark.bin").font(.system(size: 11, weight: .medium))
            paths(all)
        case .trash(let all):
            Label("Moved to the Trash", systemImage: "trash").font(.system(size: 11, weight: .medium))
            paths(all)
        case .none:
            Label("Not cleaned", systemImage: "eye").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.tertiaryText)
        }
    }

    @ViewBuilder private func paths(_ all: [String]) -> some View {
        ForEach(all.prefix(4), id: \.self) { path in
            Text(DisplayPath.tilde(path)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.secondaryText)
                .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
        }
        if all.count > 4 {
            Text("and \(all.count - 4) more").font(.system(size: 11)).foregroundStyle(Theme.tertiaryText)
        }
    }
}

private struct ProgressPane: View {
    let session: CleanupSession
    let stop: () -> Void
    let done: () -> Void
    /// Bright enough to read on the window's warm bottom edge (the darker #D03B3B was not).
    private static let failure = Safety.caution.color

    private var title: LocalizedStringKey {
        if session.finished { session.wasStopped ? "Stopped" : "Done" } else { session.stopping ? "Stopping…" : "Cleaning…" }
    }

    private var currentItem: Item? { session.items.first { $0.id == session.currentID } }

    /// The item being cleaned on top, so its progress stays in sight, then those waiting, then the finished ones in the
    /// order they ended: each one drops to the bottom when it is done.
    private var ordered: [Item] {
        let pending = session.items.filter { session.outcomes[$0.id] == nil }
        let finished = session.items.filter { session.outcomes[$0.id] != nil }
        return pending.filter { $0.id == session.currentID } + pending.filter { $0.id != session.currentID } + finished
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 22, weight: .bold))
                if session.finished {
                    Text("\(Bytes.format(session.freedOnDisk)) freed on disk.").font(.system(size: 15, weight: .medium))
                    if session.trashedSize > 0 {
                        Text("\(Bytes.format(session.trashedSize)) moved to the Trash: empty it (System category) to free that space too.")
                            .foregroundStyle(Theme.secondaryText)
                    }
                } else {
                    ProgressView(value: Double(session.outcomes.count), total: Double(max(1, session.items.count)))
                        .tint(Theme.orange)
                    Text("Item \(min(session.outcomes.count + 1, session.items.count)) of \(session.items.count) · \(Bytes.format(session.freedSoFar)) freed on disk so far")
                        .font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.secondaryText)
                }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(ordered) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 10) {
                                    status(item)
                                    IconView(source: Icons.source(for: item), size: 22)
                                    Text(item.title).lineLimit(1)
                                    Spacer()
                                    Text(Bytes.format(item.size)).monospacedDigit().foregroundStyle(Theme.secondaryText)
                                }
                                if let outcome = session.outcomes[item.id] {
                                    if outcome.stopped {
                                        stopped(item, outcome)
                                    } else if !outcome.ok {
                                        errorMessage(outcome.message)
                                    }
                                } else if session.currentID == item.id, !session.finished {
                                    LiveStep(item: item, session: session).padding(.leading, 32)
                                }
                            }
                            .padding(12)
                            .glassPanel(cornerRadius: 14)
                            .id(item.id)
                        }
                    }
                    .animation(.smooth(duration: 0.4), value: ordered.map(\.id))
                }
                // Brings the new running item back into view if the list was scrolled down.
                .onChange(of: session.currentID) { _, id in
                    guard let id else { return }
                    withAnimation(.smooth(duration: 0.4)) { proxy.scrollTo(id, anchor: .top) }
                }
            }
            HStack(alignment: .center, spacing: 12) {
                if !session.finished {
                    Text(stopHint).font(.system(size: 11)).foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if session.finished {
                    Button("Done", action: done).buttonStyle(AccentButtonStyle()).keyboardShortcut(.defaultAction)
                } else {
                    Button(session.stopping ? "Stopping…" : "Stop", action: stop).buttonStyle(GlassButtonStyle())
                        .disabled(session.stopping)
                }
            }
        }
        .padding(24)
    }

    private var stopHint: LocalizedStringKey {
        guard session.stopping else {
            return "Stop leaves the items not started untouched. A running command is interrupted like Ctrl-C; a folder being deleted is finished first."
        }
        if let item = currentItem, case .run = item.action { return "Waiting for the command to stop." }
        return "Finishing the folder being deleted, then stopping."
    }

    @ViewBuilder private func stopped(_ item: Item, _ outcome: CleanOutcome) -> some View {
        if outcome.message.isEmpty {
            Text("Not started: left untouched.").font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
        } else if case .run = item.action {
            Text("Interrupted: part of it may already be cleaned. Clean it again to finish.")
                .font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
            monospaced(outcome.message)
        } else {
            Text(outcome.message).font(.system(size: 12)).foregroundStyle(Theme.secondaryText).textSelection(.enabled)
        }
    }

    /// Why an item failed, on a dark plate like the live output, so it reads on any part of the background.
    private func errorMessage(_ text: String) -> some View {
        Text(text).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.9))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Self.failure.opacity(0.5), lineWidth: 1))
    }

    private func monospaced(_ text: String) -> some View {
        Text(text).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.secondaryText)
            .textSelection(.enabled)
    }

    @ViewBuilder private func status(_ item: Item) -> some View {
        if let outcome = session.outcomes[item.id] {
            if outcome.stopped {
                Image(systemName: "stop.circle.fill").foregroundStyle(Theme.secondaryText).help("Stopped")
            } else {
                Image(systemName: outcome.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .foregroundStyle(outcome.ok ? Safety.safe.color : Self.failure)
                    .help(outcome.ok ? "Done" : "Failed")
            }
        } else if session.currentID == item.id, !session.finished {
            ProgressView().controlSize(.small)
        } else {
            Image(systemName: "circle").foregroundStyle(Theme.tertiaryText)
        }
    }
}

/// What the running item is doing: its command and last output lines, or the files deleted so far, and for how long.
private struct LiveStep: View {
    let item: Item
    let session: CleanupSession

    private var isCommand: Bool { if case .run = item.action { true } else { false } }
    private var isDeletion: Bool { if case .remove = item.action { true } else { false } }

    var body: some View {
        let live = session.live
        VStack(alignment: .leading, spacing: 5) {
            if !live.step.isEmpty {
                HStack(spacing: 6) {
                    Text(live.step).font(.system(size: 11, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                    if live.stepCount > 1 {
                        Text("\(live.stepNumber) of \(live.stepCount)").font(.system(size: 11)).monospacedDigit()
                            .foregroundStyle(Theme.tertiaryText)
                    }
                }
                .foregroundStyle(Theme.secondaryText)
            }
            if isDeletion {
                ProgressView(value: Double(min(live.bytes, item.size)), total: Double(max(1, item.size))).tint(Theme.orange)
                Text("\(live.files) files deleted · \(Bytes.format(live.bytes))")
                    .font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.secondaryText)
            }
            if !live.lines.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(live.lines.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(size: 11, design: .monospaced)).lineLimit(2).truncationMode(.tail)
                    }
                }
                .foregroundStyle(.white.opacity(0.85))
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(timing(at: context.date)).font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.tertiaryText)
            }
        }
    }

    private func timing(at now: Date) -> String {
        let running = String(localized: "Running for \(Self.duration(since: session.startedAt, now: now))")
        guard isCommand else { return running }
        guard let last = session.live.lastOutput else { return running + " · " + String(localized: "no output yet") }
        guard now.timeIntervalSince(last) >= 10 else { return running }
        return running + " · " + String(localized: "no output for \(Self.duration(since: last, now: now))")
    }

    private static func duration(since start: Date?, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start ?? now)))
        return Duration.seconds(seconds).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}
