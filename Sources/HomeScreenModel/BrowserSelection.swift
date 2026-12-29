/// Selection in listing order, identified by stable browser entry IDs. A folded leading section
/// remains selected until the user acts on the visible entries or the listing removes its IDs.
public struct BrowserSelection: Sendable {
    public private(set) var primaryID: String?
    public private(set) var ids: Set<String> = []
    public private(set) var revision = 0
    private var anchorID: String?

    public init() {}

    /// Stable identities only. Revisions belong to the receiving collection.
    public struct Bookmark: Codable, Equatable, Sendable {
        public let primary: String
        public let ids: Set<String>
        fileprivate let anchor: String?
    }

    public var bookmark: Bookmark? {
        guard ids.count > 1, let primaryID else { return nil }
        return Bookmark(primary: primaryID, ids: ids, anchor: anchorID)
    }

    mutating func restore(_ saved: Bookmark, indexByID: [String: Int]) {
        let available = saved.ids.count <= indexByID.count
            ? saved.ids.filter { indexByID[$0] != nil }
            : Set(indexByID.keys.lazy.filter { saved.ids.contains($0) })
        guard !available.isEmpty else { return }
        let primary = available.contains(saved.primary) ? saved.primary :
            available.min { indexByID[$0, default: .max] < indexByID[$1, default: .max] }
        anchorID = saved.anchor.flatMap { available.contains($0) ? $0 : nil } ?? primary
        update(primary: primary, ids: available)
    }

    package mutating func clear() {
        anchorID = nil
        update(primary: nil, ids: [])
    }

    package mutating func select(_ id: String) {
        anchorID = id
        update(primary: id, ids: [id])
    }

    /// Retain the selected primary and surviving IDs after a listing is refreshed.
    /// The caller decides which entry to select when the old primary has disappeared.
    package mutating func keepListed(in indexByID: [String: Int]) {
        guard let primaryID, indexByID[primaryID] != nil else { return }
        if let anchorID, indexByID[anchorID] == nil { self.anchorID = primaryID }
        update(primary: primaryID, ids: ids.filter { indexByID[$0] != nil })
    }

    /// Returns false when the destination is missing from the visible listing.
    @discardableResult
    package mutating func selectRange(to id: String, entries: [BrowserEntry], indexByID: [String: Int],
                                      visibleFrom: Int, extending: Bool = false) -> Bool {
        guard let end = Self.visibleIndex(id, indexByID: indexByID, visibleFrom: visibleFrom) else { return false }
        let anchor = anchorID.flatMap { Self.visibleIndex($0, indexByID: indexByID, visibleFrom: visibleFrom) }
        guard let start = anchor ?? actionableIndex(indexByID: indexByID, visibleFrom: visibleFrom) else {
            select(id)
            return true
        }
        let range = min(start, end)...max(start, end)
        let rangeIDs = Set(entries[range].lazy.map(\.id))
        let selection = extending ? actionableIDs(indexByID: indexByID, visibleFrom: visibleFrom).union(rangeIDs) : rangeIDs
        update(primary: id, ids: selection)
        return true
    }

    package mutating func toggle(_ id: String, entries: [BrowserEntry], indexByID: [String: Int], visibleFrom: Int) {
        var selection = actionableIDs(indexByID: indexByID, visibleFrom: visibleFrom)
        if selection.remove(id) != nil {
            let last = selection.lazy.compactMap { indexByID[$0] }.max().map { entries[$0].id }
            let primary = actionableIndex(indexByID: indexByID, visibleFrom: visibleFrom).map { entries[$0].id }
            anchorID = primary == id ? last : primary
        } else {
            selection.insert(id)
            anchorID = id
        }
        update(primary: anchorID, ids: selection)
    }

    package mutating func selectAll(entries: [BrowserEntry], indexByID: [String: Int], visibleFrom: Int) {
        let visible = entries.dropFirst(visibleFrom)
        let primary = actionableIndex(indexByID: indexByID, visibleFrom: visibleFrom).map { entries[$0].id }
        anchorID = primary ?? visible.first?.id
        update(primary: anchorID, ids: Set(visible.lazy.map(\.id)))
    }

    package func actionableIDs(indexByID: [String: Int], visibleFrom: Int) -> Set<String> {
        visibleFrom == 0 ? ids : ids.filter { Self.visibleIndex($0, indexByID: indexByID, visibleFrom: visibleFrom) != nil }
    }

    package func actionableIndex(indexByID: [String: Int], visibleFrom: Int) -> Int? {
        primaryID.flatMap { Self.visibleIndex($0, indexByID: indexByID, visibleFrom: visibleFrom) }
            ?? ids.lazy.compactMap { Self.visibleIndex($0, indexByID: indexByID, visibleFrom: visibleFrom) }.min()
    }

    package func orderedActionableIndices(indexByID: [String: Int], visibleFrom: Int) -> [Int] {
        ids.compactMap { Self.visibleIndex($0, indexByID: indexByID, visibleFrom: visibleFrom) }.sorted()
    }

    private static func visibleIndex(_ id: String, indexByID: [String: Int], visibleFrom: Int) -> Int? {
        guard let index = indexByID[id], index >= visibleFrom else { return nil }
        return index
    }

    private mutating func update(primary: String?, ids: Set<String>) {
        guard primaryID != primary || self.ids != ids else { return }
        primaryID = primary
        self.ids = ids
        revision &+= 1
    }
}
