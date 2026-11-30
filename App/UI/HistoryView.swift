import AppKit
import SwiftUI

struct HistoryView: View {
    @Environment(ScanStore.self) private var store
    @State private var entries: [LogEntry] = []
    @State private var focusedID: LogEntry.ID?
    @State private var putBackFailures: [String] = []
    /// Bumped after a Put Back: what is still in the Trash is read again.
    @State private var trashCheck = 0

    private var focused: LogEntry? { entries.first { $0.id == focusedID } ?? entries.first }
    private static let failure = Color(red: 0xD0 / 255, green: 0x3B / 255, blue: 0x3B / 255)

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Freed with MacDust").font(.system(size: 13)).foregroundStyle(Theme.secondaryText)
                    Text(Bytes.format(entries.filter(\.ok).reduce(0) { $0 + $1.freed }))
                        .font(.system(size: 34, weight: .bold)).monospacedDigit()
                    Text("\(entries.count) cleanup(s), \(entries.filter { !$0.ok }.count) failed")
                        .font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassPanel()
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(entries) { entry in
                            HStack(spacing: 10) {
                                Image(systemName: entry.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                    .foregroundStyle(entry.ok ? Safety.safe.color : Self.failure)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(entry.title).font(.system(size: 14)).lineLimit(1)
                                    Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                                        .font(.system(size: 11)).foregroundStyle(Theme.tertiaryText)
                                }
                                Spacer()
                                Text(Bytes.format(entry.freed)).font(.system(size: 13)).monospacedDigit()
                                    .foregroundStyle(Theme.secondaryText)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.white.opacity(focused?.id == entry.id ? 0.16 : 0)))
                            .contentShape(Rectangle())
                            .onTapGesture { focusedID = entry.id }
                        }
                    }
                    .padding(10)
                }
                .frame(maxHeight: .infinity)
                .overlay {
                    if entries.isEmpty {
                        Text("Your cleanups will be listed here.").font(.system(size: 13)).foregroundStyle(Theme.tertiaryText)
                    }
                }
                .glassPanel()
            }
            .frame(width: 400)
            VStack(alignment: .leading, spacing: 12) {
                if let entry = focused {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(entry.title).font(.system(size: 20, weight: .semibold))
                            Spacer()
                            Text(Bytes.format(entry.freed)).font(.system(size: 20, weight: .semibold)).monospacedDigit()
                        }
                        Text(entry.date.formatted(date: .complete, time: .standard)).foregroundStyle(Theme.secondaryText)
                        Text(entry.action).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.2)))
                        ScrollView {
                            Text(entry.message).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.secondaryText)
                                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        putBack(entry)
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .glassPanel()
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "clock").font(.system(size: 34)).foregroundStyle(Theme.mint)
                        Text("Nothing cleaned yet").foregroundStyle(Theme.secondaryText)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                SelectionBar(count: 0, size: 0) {
                    EmptyView()
                } trailing: {
                    Button("Show the log in Finder") {
                        NSWorkspace.shared.selectFile(ActivityLog.path, inFileViewerRootedAtPath: "")
                    }
                    .buttonStyle(GlassButtonStyle())
                    .disabled(entries.isEmpty)
                }
            }
        }
        .task(id: store.cleanup?.finished) { entries = ActivityLog.load() }
        .onChange(of: focusedID) { putBackFailures = [] }
    }

    /// What this cleanup moved to the Trash, and a Put Back button while some of it is still there.
    @ViewBuilder private func putBack(_ entry: LogEntry) -> some View {
        let trashed = entry.trashed ?? []
        if !trashed.isEmpty {
            let home = NSHomeDirectory()
            let waiting = trashed.filter { _ = trashCheck; return TrashRestore.canPutBack($0, home: home) }
            HStack(spacing: 10) {
                Image(systemName: "trash").foregroundStyle(Theme.secondaryText)
                Text(waiting.isEmpty
                     ? String(localized: "Nothing of it is left in the Trash to put back.")
                     : String(localized: "\(waiting.count) of \(trashed.count) item(s) still in the Trash."))
                    .font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                Spacer()
                Button("Put Back", systemImage: "arrow.uturn.backward") {
                    putBackFailures = store.putBack(entry, items: waiting)
                    trashCheck += 1
                    entries = ActivityLog.load()
                }
                .buttonStyle(GlassButtonStyle(compact: true))
                .disabled(waiting.isEmpty)
                .help("Moves them back where they were, like the Finder's Put Back.")
            }
            ForEach(putBackFailures, id: \.self) { failure in
                Text(failure).font(.system(size: 11)).foregroundStyle(Theme.secondaryText)
            }
        }
    }
}
