import Foundation
import HomeScreenModel

/// The web page sees only indices. Keep the corresponding identities for one bounded window.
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

    public func card(at index: Int, isCollection: Bool, noun: String) -> [String: Any]? {
        guard let id = ids[index], tab.collection.index(of: id) == index,
              let entry = tab.cards.entry(id, in: tab.collection) else { return nil }
        return BrowserGridCard.item(index: index, entry: entry, marks: tab.cards.marks(id, in: tab.collection),
                                    isCollection: isCollection, imageSource: images.src(index), noun: noun)
    }

    private var previousIDs: [Int: String] = [:]
    private var previousTabRevision: UInt64 = 0

    /// A pointer selection can race a refresh. Only the immediately preceding
    /// window is eligible, and only if the location, index and identity agree.
    public func refreshedSelection(_ message: [String: Any], place: Int) -> String? {
        guard tab.phase == .visible, message["op"] as? String == "select",
              message["place"] as? Int == place, message["keyboard"] as? Bool != true,
              message["cmd"] as? Bool != true, message["shift"] as? Bool != true,
              let version = message["gen"] as? Int, let i = message["i"] as? Int,
              i >= tab.collection.visibleStart else { return nil }
        let id: String?
        if version == generation { id = ids[i] }
        else if version == generation &- 1, previousTabRevision == tab.revision { id = previousIDs[i] }
        else { return nil }
        guard let id, tab.collection.index(of: id) == i else { return nil }
        return id
    }

    public func reset(samePlace: Bool = false) {
        previousIDs = samePlace ? ids : [:]
        previousTabRevision = tab.revision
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
        previousIDs = ids
        previousTabRevision = tab.revision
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

    public struct CardAction {
        public enum Kind: String { case select, open, newTab }
        public let kind: Kind
        public let id: String
        public let command: Bool
        public let shift: Bool

        public func command(multiple: Bool) -> BrowserCardCommand {
            BrowserCardCommand(multiple: multiple, middle: kind == .newTab,
                               command: command, shift: shift, double: kind == .open)
        }
    }

    /// Pointer actions refer to resident cards. Keyboard selection may travel past that
    /// window, but opening an offscreen item requires the current selection.
    public func action(_ msg: [String: Any], place: Int, keyboardFocused: Bool,
                       selectedID: String?) -> CardAction? {
        guard tab.phase == .visible, msg["gen"] as? Int == generation,
              let name = msg["op"] as? String, let kind = CardAction.Kind(rawValue: name),
              let i = msg["i"] as? Int, i >= tab.collection.visibleStart, tab.collection.entries.indices.contains(i) else { return nil }
        let id = tab.collection.entries[i].id
        if msg["keyboard"] as? Bool == true {
            guard keyboardFocused, msg["place"] as? Int == place,
                  kind == .select || selectedID == id || ids[i] == id else { return nil }
        } else {
            guard ids[i] == id, tab.collection.index(of: id) == i else { return nil }
        }
        return CardAction(kind: kind, id: id, command: msg["cmd"] as? Bool ?? false,
                          shift: msg["shift"] as? Bool ?? false)
    }

    public func scroll(_ msg: [String: Any]) {
        guard tab.phase == .visible, msg["gen"] as? Int == generation,
              let i = msg["anchor"] as? Int, let id = ids[i], tab.collection.index(of: id) == i,
              let top = msg["top"] as? Double, let y = msg["offset"] as? Double,
              top.isFinite, y.isFinite else { return }
        tab.rememberViewport(BrowserAnchor(id: id, offset: y, index: i), offset: top)
    }

    /// Install identities before reporting demand. A memory hit can call back synchronously.
    public func range(_ msg: [String: Any], requestImages: Bool = true,
                      stats: () -> [String: Any] = { [:] },
                      card: ((Int) -> [String: Any]?)? = nil) -> [String: Any]? {
        guard let gen = msg["gen"] as? Int, let seq = msg["seq"] as? Int,
              let indices = msg["indices"] as? [Int], let visible = msg["visible"] as? Int,
              let width = msg["width"] as? Double,
              demand(generation: gen, sequence: seq, indices: indices, visible: visible,
                     width: width, coverWidth: (msg["cover"] as? Double).map { CGFloat($0) },
                     requestImages: requestImages, message: msg) else { return nil }
        let entries = tab.collection.entries
        let items: [[String: Any]] = indices.compactMap { i in
            if let card { return card(i) }
            let entry = entries[i]
            return ["i": i, "name": entry.name, "folder": entry.isContainer,
                    "dimmed": entry.isDimmed, "selected": tab.collection.selection.ids.contains(entry.id),
                    "detail": entry.subtitle ?? "", "src": images.src(i) ?? ""]
        }
        return ["gen": generation, "seq": seq, "stats": stats(), "items": items]
    }

    /// Native viewports request the same bounded resident window without a web payload.
    @discardableResult
    public func demand(generation gen: Int, sequence seq: Int, indices: [Int], visible: Int,
                       width: Double, coverWidth: CGFloat?, requestImages: Bool = true,
                       message: [String: Any]? = nil) -> Bool {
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
        if let message { scroll(message) }
        let token = generation
        if requestImages {
            tab.requestImages(indices.map { entries[$0].id }, visible: visible, width: width,
                              coverWidth: coverWidth)
        }
        guard token == generation, tab.phase == .visible else { return false }
        return true
    }

    public func sidebarRange(_ msg: [String: Any], revision: Int, searchResults: [URL]? = nil,
                             searchIssue: String? = nil) -> [String: Any]? {
        let presentation = tab.sidebar.presentation
        let searching = searchResults != nil
        let matches = searchResults ?? []
        guard msg["rev"] as? Int == revision, let start = msg["start"] as? Int,
              start >= 0, start <= max(presentation.count, 101),
              let count = msg["count"] as? Int, (0...150).contains(count) else { return nil }
        let rows: [[String: Any]]
        if !searching {
            rows = presentation.rows(start: start, count: count).map { row in
                var values: [String: Any] = ["i": row.index, "current": row.isCurrent, "name": row.name,
                    "depth": row.depth, "expanded": row.isExpanded, "expandable": row.isExpandable,
                    "subtitle": row.subtitle, "kind": row.kind.rawValue, "dimmed": row.isDimmed, "loading": row.isLoading]
                values["favoriteID"] = presentation.favoriteDragIdentity(at: row.index)
                if case .heading(HomeSidebarSection.favoritesID, _, false) = presentation.line(at: row.index) {
                    values["favoriteHeading"] = true
                }
                return values
            }
        }
        else if let searchIssue { rows = [["i":0, "name":searchIssue, "depth":0, "kind":"section"]] }
        else {
            rows = matches.indices.dropFirst(start).prefix(count).map { i in
                ["i": i, "name": matches[i].lastPathComponent, "depth": 0, "expanded": false,
                 "expandable": false, "current": false, "subtitle": matches[i].deletingLastPathComponent().path,
                 "kind": "folder"]
            }
        }
        let first = msg["first"] as? Int ?? start
        let ancestors: [[String: Any]] = searching ? [] : presentation.ancestors(of: first).map {
            ["i": $0.index, "name": $0.name]
        }
        return ["rev": revision, "rows": rows, "first": first, "ancestors": ancestors] as [String: Any]
    }
}
