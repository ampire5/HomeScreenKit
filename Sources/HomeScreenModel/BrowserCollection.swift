import Foundation

/// One tab's collection, shared by hosts regardless of how its cards are drawn.
/// The host supplies listings and aliases a single instance for the lifetime of the tab.
@MainActor public final class BrowserCollection {
    public var history: BrowserHistory {
        didSet { if oldValue.current != history.current { folded = false } }
    }
    private var folded = false
    private var foldedCount: (revision: Int, count: Int)?
    public var visibleStart: Int {
        folded && containerCount < entries.count ? containerCount : 0
    }

    /// Keep a latent selection while folded. A new bulk selection uses only visible rows.
    @discardableResult public func setFoldersFolded(_ value: Bool) -> Bool {
        guard case .folder = location else { return false }
        let previous = visibleStart
        folded = value && containerCount > 0 && containerCount < entries.count
        return visibleStart != previous
    }

    public var visibleSelectionCount: Int {
        let start = visibleStart
        guard start > 0 else { return selection.ids.count }
        if let foldedCount, foldedCount.revision == selection.revision { return foldedCount.count }
        let count = selection.ids.lazy.filter { (self.indexByID[$0] ?? -1) >= start }.count
        foldedCount = (selection.revision, count)
        return count
    }

    public var visibleSelection: [BrowserEntry] {
        selection.orderedActionableIndices(indexByID: indexByID, visibleFrom: visibleStart).map { entries[$0] }
    }
    public var filter = BrowserFilter() {
        didSet { if oldValue != filter { invalidateOrder() } }
    }
    public package(set) var selection = BrowserSelection()
    // Separate user intent from automatic primary selection as partial listings arrive.
    package private(set) var selectionIntent = 0
    private var pendingBookmark: (value: BrowserSelection.Bookmark, revision: Int)?
    public var selectionBookmark: BrowserSelection.Bookmark? {
        if let saved = pendingBookmark, saved.revision == selection.revision { return saved.value }
        return selection.bookmark
    }

    package func resumeSelection(_ value: BrowserSelection.Bookmark?) {
        pendingBookmark = value.map { ($0, selection.revision) }
    }
    public private(set) var sortChoice = BrowserSortChoice(current: .standard)
    public package(set) var listing: BrowserListing?
    public package(set) var hasComplete = false
    public package(set) var heldSort: BrowserSort?
    public var shownSort: BrowserSort? { sortChoice.current.key == .name || hasComplete ? sortChoice.current : heldSort }
    public private(set) var entries: [BrowserEntry] = []
    public private(set) var containerCount = 0
    public private(set) var dateSections: [(title: String, count: Int)]?
    public private(set) var footer: (line: String, state: String?) = ("", nil)
    package private(set) var indexByID: [String: Int] = [:]
    package private(set) var indicesByURL: [URL: [Int]] = [:]
    public func index(of id: String) -> Int? { indexByID[id] }
    public var location: BrowserLocation { history.current }

    public init(start: BrowserLocation = .places) { history = BrowserHistory(start: start) }

    public func beginOrder(_ sort: BrowserSort) {
        invalidateOrder()
        sortChoice = BrowserSortChoice(current: sort)
        heldSort = sort.key == .name ? nil : .standard
    }

    /// Keep the previous order until attributes arrive for size/date sorting.
    @discardableResult
    public func chooseSort(_ key: BrowserSort.Key) -> BrowserSort {
        let before = shownSort
        let result = sortChoice.choose(key)
        heldSort = hasComplete ? nil : before
        if before != shownSort { invalidateOrder() }
        return result
    }

    /// Ignore a late partial response. Completion can change the order even when
    /// the selected sort field has not changed.
    @discardableResult
    public func accept(_ input: BrowserListing) -> Bool {
        guard input.complete || !hasComplete else { return false }
        listing = input
        hasComplete = input.complete
        return true
    }

    public struct Options: Sendable {
        public let noun: String?
        public let groupsByDate: Bool
        public let fileNoun: String
        public let preservesOrder: Bool
        public init(noun: String? = nil, groupsByDate: Bool = false, fileNoun: String = "photo", preservesOrder: Bool = false) {
            self.noun = noun
            self.groupsByDate = groupsByDate
            self.fileNoun = fileNoun
            self.preservesOrder = preservesOrder
        }
    }

    /// Build the two lookup tables alongside sorting, off the UI thread for large listings.
    public struct Snapshot: Sendable {
        public let entries: [BrowserEntry]
        public let containers: Int
        public let footer: String
        public let state: String?
        public let dateSections: [(title: String, count: Int)]?
        public let sort: BrowserSort
        fileprivate let index: [String: Int]
        fileprivate let urls: [URL: [Int]]
    }

    public nonisolated static func arrange(_ listing: BrowserListing, sort: BrowserSort, filter: BrowserFilter,
                                           info: Options = Options()) -> Snapshot {
        let ordered = filter.apply(info.preservesOrder ? listing.entries : sort.order(listing.entries))
        let containers = ordered.firstIndex { $0.isFile } ?? ordered.count
        let summary = BrowserSummary.footer(entries: listing.entries, filtered: filter.isActive ? ordered.count : nil,
                                            complete: listing.complete, more: listing.more, noun: info.noun,
                                            fileNoun: info.fileNoun)
        let groups = info.groupsByDate ? DateGroups.sections(ordered.map(\.date), now: Date(), calendar: .current) : nil
        var index: [String: Int] = [:], urls: [URL: [Int]] = [:]
        index.reserveCapacity(ordered.count)
        urls.reserveCapacity(ordered.count)
        for (i, entry) in ordered.enumerated() {
            if index[entry.id] == nil { index[entry.id] = i }
            urls[entry.url, default: []].append(i)
        }
        return Snapshot(entries: ordered, containers: containers, footer: summary.line, state: summary.state,
                        dateSections: groups, sort: sort, index: index, urls: urls)
    }

    // Same crossover as the existing browser's ordering benchmarks.
    public nonisolated static let orderInlineLimit = 2_000
    private var working = false
    private var epoch = 0
    private var pending: (@MainActor () -> Void)?
    public func invalidateOrder() {
        epoch &+= 1
        pending = nil
    }

    /// Keep a single active sort and the most recent pending input per tab.
    public func submit(_ input: BrowserListing, sort: BrowserSort, info: Options,
                       publish: @escaping @MainActor (Snapshot) -> Void) {
        if working {
            pending = { [weak self] in self?.submit(input, sort: sort, info: info, publish: publish) }
            return
        }
        let filter = filter
        if input.entries.count <= Self.orderInlineLimit {
            publish(Self.arrange(input, sort: sort, filter: filter, info: info))
            return
        }
        working = true
        let token = epoch
        Task { [weak self] in
            let snapshot = await Task.detached(priority: .userInitiated) {
                Self.arrange(input, sort: sort, filter: filter, info: info)
            }.value
            guard let self else { return }
            if token == epoch { publish(snapshot) }
            working = false
            let next = pending
            pending = nil
            next?()
        }
    }

    public func reset(keepingFilter: Bool = false) {
        invalidateOrder()
        listing = nil
        hasComplete = false
        heldSort = nil
        if !keepingFilter { filter = BrowserFilter() }
        pendingBookmark = nil
        selection.clear()
        foldedCount = nil
        entries = []
        containerCount = 0
        dateSections = nil
        footer = ("", nil)
        indexByID = [:]
        indicesByURL = [:]
    }

    public enum SelectionAction { case single, toggle, range, extendingRange, all, clear }

    @discardableResult
    public func select(_ action: SelectionAction, id: String? = nil, visibleFrom requestedOffset: Int? = nil) -> Bool {
        let offset = requestedOffset ?? visibleStart
        guard entries.indices.contains(offset) || offset == entries.count else { return false }
        switch action {
        case .clear: selection.clear()
        case .all: selection.selectAll(entries: entries, indexByID: indexByID, visibleFrom: offset)
        default:
            guard let id, let index = indexByID[id], index >= offset else { return false }
            switch action {
            case .single: selection.select(id)
            case .toggle: selection.toggle(id, entries: entries, indexByID: indexByID, visibleFrom: offset)
            case .range, .extendingRange:
                selection.selectRange(to: id, entries: entries, indexByID: indexByID, visibleFrom: offset, extending: action == .extendingRange)
            default: return false
            }
        }
        // A deliberate click on the already selected row also supersedes restoration.
        selectionIntent &+= 1
        pendingBookmark = nil
        return true
    }

    /// Install one complete presentation atomically. Preserve the active range by
    /// identity or choose the nearest surviving row if its primary disappeared.
    public func install(_ snapshot: Snapshot, selecting preferred: String? = nil) {
        let restore = pendingBookmark.flatMap { $0.revision == selection.revision ? $0.value : nil }
        pendingBookmark = nil
        let oldIndex = selection.primaryID.flatMap { indexByID[$0] } ?? 0
        var next = snapshot.entries
        for (i, entry) in next.enumerated() {
            guard let old = indexByID[entry.id], entries[old].url == entry.url,
                  let date = entries[old].lastViewedAt, entry.lastViewedAt.map({ $0 < date }) ?? true else { continue }
            next[i].lastViewedAt = date
        }
        foldedCount = nil
        entries = next
        indexByID = snapshot.index
        indicesByURL = snapshot.urls
        containerCount = snapshot.containers
        dateSections = snapshot.dateSections
        footer = (snapshot.footer, snapshot.state)
        defer {
            // A streamed prefix may omit selected entries. Retry only while the
            // user has left the selection untouched and the listing is provisional.
            if let restore, preferred == nil || preferred == restore.primary {
                selection.restore(restore, indexByID: indexByID)
                if !hasComplete || listing?.isProvisional == true {
                    pendingBookmark = (restore, selection.revision)
                }
            }
        }
        if let preferred, indexByID[preferred] != nil {
            selection.select(preferred)
        } else if let id = selection.primaryID, indexByID[id] != nil {
            selection.keepListed(in: indexByID)
        } else if !entries.isEmpty {
            selection.select(entries[min(oldIndex, entries.count - 1)].id)
        } else {
            selection.clear()
        }
    }

    package func updateSummary(_ value: CardSummary?, at index: Int) { entries[index].summary = value }
    /// Update every alias in display order. Out-of-order history replies cannot regress a date.
    @discardableResult public func updateLastViewed(_ value: Date, for url: URL) -> [String] {
        var changed: [String] = []
        for i in indicesByURL[url] ?? [] {
            guard entries[i].isFile, entries[i].lastViewedAt.map({ $0 < value }) ?? true else { continue }
            entries[i].lastViewedAt = value
            changed.append(entries[i].id)
        }
        return changed
    }
}
