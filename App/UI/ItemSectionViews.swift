import SwiftUI

extension Verdict {
    /// Green and yellow as in `Safety`; what to keep stays quiet, so the eye goes to what can go.
    var color: Color {
        switch self {
        case .remove: Safety.safe.color
        case .choose: Safety.review.color
        case .keep: Theme.secondaryText
        case .restart: Theme.mint
        }
    }

    var symbol: String {
        switch self {
        case .remove: "checkmark.circle.fill"
        case .choose: "questionmark.circle.fill"
        case .keep: "shield.fill"
        case .restart: "arrow.clockwise.circle.fill"
        }
    }
}

/// "You can delete", "Up to you", "Better keep", "Gone after a restart": the sections under it share that answer.
struct VerdictHeader: View {
    let verdict: Verdict
    let size: Int64

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: verdict.symbol).foregroundStyle(verdict.color)
            Text(verdict.title)
            Spacer()
            Text(Bytes.format(size)).monospacedDigit()
        }
        .font(.system(size: 13, weight: .semibold))
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A section of the list: what it is and whether it can go. A click shows or hides its items; the checkbox takes them
/// all, except where they are better kept or only shown.
struct SectionHeader: View {
    let section: ItemSection
    let items: [Item]
    let checkedCount: Int
    /// nil: its items are picked one by one.
    let isChecked: Binding<Bool>?
    let selectable: Bool
    let open: Bool
    let focused: Bool
    let onTap: () -> Void
    @State private var hovering = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            Button(action: onTap) { label }
                .buttonStyle(.plain)
                .accessibilityHint(open ? Text("Hide the list") : Text("Show the list"))
            // Over the button, not in it: a click on the checkbox does not open the section.
            if let isChecked {
                Toggle("", isOn: isChecked).toggleStyle(CheckboxStyle()).disabled(!selectable)
                    .accessibilityLabel(Text(section.title))
                    .frame(height: Self.rowHeight)
                    .padding(Self.inset)
            }
        }
        .onHover { hovering = $0 }
    }

    private static let inset: CGFloat = 10
    private static let rowHeight: CGFloat = 32

    private var label: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                if isChecked != nil { Color.clear.frame(width: 18, height: 18) }
                SymbolTile(symbol: section.symbol, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(section.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    HStack(spacing: 4) {
                        Text("\(items.count) items").foregroundStyle(Theme.tertiaryText)
                        if checkedCount > 0 { Text("· \(checkedCount) checked").foregroundStyle(Theme.orange) }
                    }
                    .font(.system(size: 11))
                }
                Spacer(minLength: 6)
                Text(Bytes.format(items.reduce(0) { $0 + $1.size }))
                    .font(.system(size: 13, weight: .medium)).monospacedDigit()
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.secondaryText)
                    .rotationEffect(.degrees(open ? 90 : 0))
            }
            .frame(height: Self.rowHeight)
            Text(section.explanation).font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Self.inset)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.white.opacity(focused ? 0.16 : hovering ? 0.1 : 0.06)))
        .contentShape(Rectangle())
    }
}

/// The focused section's bubble: what it holds, whether it can go, how much is checked, and where to look.
struct SectionDetailCard: View {
    @Environment(ScanStore.self) private var store
    let section: ItemSection
    let items: [Item]
    let showList: () -> Void

    /// The folder holding every item of the section, when they share one (`~/Library/Developer/Xcode/DerivedData`).
    private var commonFolder: String? {
        let parents = Set(items.compactMap { $0.finderPaths.first.map { ($0 as NSString).deletingLastPathComponent } })
        return parents.count == 1 ? parents.first : nil
    }

    var body: some View {
        let selected = items.filter { store.selection.contains($0.id) }
        HStack(alignment: .top, spacing: 14) {
            SymbolTile(symbol: section.symbol, size: 46)
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text(section.title).font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Text(Bytes.format(items.reduce(0) { $0 + $1.size })).font(.system(size: 15, weight: .semibold)).monospacedDigit()
                }
                HStack(spacing: 16) {
                    Label {
                        Text(section.verdict.title).foregroundStyle(Theme.secondaryText)
                    } icon: {
                        Image(systemName: section.verdict.symbol).foregroundStyle(section.verdict.color)
                    }
                    Group {
                        if section.verdict == .restart {
                            Text("\(items.count) items")
                        } else {
                            Text("\(items.count) items · \(selected.count) checked (\(Bytes.format(ScanStore.total(selected))))")
                        }
                    }
                    .foregroundStyle(Theme.secondaryText)
                }
                .font(.system(size: 12))
                Text(section.explanation).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                if section.verdict != .restart {
                    Text(section.offersAll ? "Click the bubble to check or uncheck all of it, or pick in the list."
                         : "Nothing here is checked for you: pick in the list if you are sure.")
                        .font(.system(size: 12)).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Button("Show the list", systemImage: "list.bullet", action: showList)
                        .buttonStyle(GlassButtonStyle(compact: true))
                    if let folder = commonFolder { RevealButton(paths: [folder]) }
                }
            }
        }
        .padding(16)
        .glassPanel(cornerRadius: 18)
    }
}
