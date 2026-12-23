import Foundation

/// The review sheet's order. What may hold data that cannot be rebuilt comes first, from every page, so it is not lost in
/// a long list; the rest follows page by page, in the rail's order. The largest item is first in each part.
/// Every item given is in it exactly once: nothing is cleaned without being listed.
nonisolated struct ReviewList {
    struct Page: Identifiable {
        let category: CategoryID
        let items: [Item]
        var id: CategoryID { category }
    }

    let caution: [Item]
    let pages: [Page]

    init(_ items: [Item]) {
        let sorted = items.sorted { $0.size > $1.size }
        caution = sorted.filter { $0.safety == .caution }
        let rest = Dictionary(grouping: sorted.filter { $0.safety != .caution }, by: \.category)
        pages = CategoryID.allCases.compactMap { id in rest[id].map { Page(category: id, items: $0) } }
    }
}
