import Foundation
import HomeScreenModel

/// Map the renderer’s viewport indices to stable identities in one bounded window.
@MainActor public final class BrowserGridBridge {
    public let tab: BrowserTab
    public let images: BrowserImageStore
    public private(set) var generation = 0
    public private(set) var ids: [Int: String] = [:]
    public private(set) var byID: [String: Int] = [:]
    private var lastSequence = -1
    public private(set) var ranges = 0
    public private(set) var peakWindow = 0
    private struct Revision: Equatable {
        let id: String
        let date: Date?
        let size: Int64?
        let badge: String?
        init(_ entry: BrowserEntry) {
            id = entry.id
            date = entry.date
            size = entry.size
            badge = entry.badge
        }
    }
    private var revisions: [Int: Revision] = [:]

    public init(tab: BrowserTab, images: BrowserImageStore) {
        self.tab = tab
        self.images = images
    }

    private var nameBuffer = BrowserTypeSelect()
    private var nameLookup: Task<Void, Never>?

    public func cancelTyping() {
        nameLookup?.cancel()
        nameLookup = nil
        nameBuffer = BrowserTypeSelect()
    }

    /// The host validates focus on entry and again on delivery. A stale hit must
    /// never select a different item after a fold, tab switch or listing change.
    public func typeName(_ key: String, overviewKey: Bool, at now: TimeInterval,
                         overview: () -> Void, deliver: @escaping (String, Int) -> Void) {
        guard tab.phase == .visible, key.utf16.count <= 16, key.count == 1 else { return }
        if overviewKey && !nameBuffer.isTyping(at: now) { overview(); return }
        nameLookup?.cancel()
        let prefix = nameBuffer.type(key, at: now)
        if prefix.utf16.count > 512 { cancelTyping(); return }
        let collection = tab.collection
        let entries = collection.entries, first = collection.visibleStart
        guard first < entries.count else { return }
        let selected = collection.selection.primaryID.flatMap(collection.index(of:)) ?? (first - 1)
        let start = max(first, selected + (prefix.count > 1 ? 0 : 1))
        let epoch = tab.revision, listing = generation, revision = collection.selection.revision
        let worker = Task.detached(priority: .userInitiated) {
            BrowserTypeSelect.match(prefix, count: entries.count - first, from: start >= entries.count ? 0 : start - first) {
                entries[first + $0].name
            }
        }
        nameLookup = Task { [weak self] in
            let hit = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard let self, let hit, !Task.isCancelled, tab.revision == epoch, generation == listing,
                  collection.visibleStart == first, collection.selection.revision == revision else { return }
            let index = first + hit
            guard collection.index(of: entries[index].id) == index else { return }
            deliver(entries[index].id, index)
        }
    }

    public func reset() {
        cancelTyping()
        generation &+= 1
        lastSequence = -1
        ids.removeAll()
        byID.removeAll()
        revisions.removeAll()
        tab.images.invalidate()
        images.reset(generation)
    }

    /// Keep compressed slots only when all requested entries still match their revisions.
    public func advanceIfUnchanged() -> Bool {
        let entries = tab.collection.entries
        guard !revisions.isEmpty, revisions.allSatisfy({ i, stamp in
            entries.indices.contains(i) && stamp == Revision(entries[i])
        }) else { return false }
        generation &+= 1
        lastSequence = -1
        return true
    }

    public func snapshot(title: String, place: Int, moved: Bool, retaining: Bool,
                         anchor: BrowserAnchor?, phase: String, surface: String = "folder") -> [String: Any] {
        let collection = tab.collection
        let count = collection.entries.count
        return [
            "gen": generation, "title": title, "place": place, "surface": surface,
            "selectedCount": collection.visibleSelectionCount, "folded": collection.visibleStart > 0,
            "selection": collection.selection.primaryID.flatMap(collection.index(of:)) ?? -1,
            "total": count, "folders": surface == "folder" ? collection.containerCount : 0,
            "phase": phase, "retain": retaining, "changed": moved, "restore": anchor != nil || moved,
            "anchor": anchor?.target(count: count, index: collection.index(of:)) ?? -1,
            "offset": anchor?.offset ?? 0
        ]
    }

    public func scroll(_ msg: [String: Any]) {
        guard tab.phase == .visible, msg["gen"] as? Int == generation,
              let i = msg["anchor"] as? Int, let id = ids[i], tab.collection.index(of: id) == i,
              let top = msg["top"] as? Double, let y = msg["offset"] as? Double,
              top.isFinite, y.isFinite else { return }
        tab.rememberViewport(BrowserAnchor(id: id, offset: y, index: i), offset: top)
    }

    /// Install identities before reporting demand. A memory hit can call back synchronously.
    @discardableResult
    public func demand(generation gen: Int, sequence seq: Int, indices: [Int], visible: Int,
                       width: Double, coverWidth: CGFloat?, requestImages: Bool = true) -> Bool {
        let entries = tab.collection.entries
        guard tab.phase == .visible, gen == generation, seq > lastSequence,
              indices.count <= BrowserImageStore.maxItems, Set(indices).count == indices.count,
              indices.allSatisfy({ entries.indices.contains($0) }),
              (0...indices.count).contains(visible), (1...4096).contains(width) else { return false }
        lastSequence = seq
        ranges += 1
        peakWindow = max(peakWindow, indices.count)
        revisions = Dictionary(uniqueKeysWithValues: indices.map { ($0, Revision(entries[$0])) })
        ids = Dictionary(uniqueKeysWithValues: indices.map { ($0, entries[$0].id) })
        byID = Dictionary(ids.map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        images.retain(indices, visible: visible)
        let token = generation
        if requestImages {
            tab.requestImages(indices.map { entries[$0].id }, visible: visible, width: width,
                              coverWidth: coverWidth)
        }
        guard token == generation, tab.phase == .visible else { return false }
        return true
    }

}
