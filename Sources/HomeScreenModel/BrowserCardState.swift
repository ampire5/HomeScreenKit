import Foundation

public struct BrowserCardMarks: Equatable, Sendable {
    public let selected: Bool
    public let unseen: Bool
    public let paired: Bool
    public let lastOpened: Bool
    public let unavailable: Bool

    public init(selected: Bool = false, unseen: Bool = false, paired: Bool = false,
                lastOpened: Bool = false, unavailable: Bool = false) {
        self.selected = selected
        self.unseen = unseen
        self.paired = paired
        self.lastOpened = lastOpened
        self.unavailable = unavailable
    }
}

/// Facts and marks delivered after a listing, retained by the logical browser tab.
@MainActor public final class BrowserCardState {
    public var lastOpenedID: String?
    public var unreadable: UnreadableFiles?
    private var facts: [String: FileFacts] = [:]
    private var summaries: [String: CardSummary] = [:]
    private var unavailable: Set<String> = []
    private var unseen: Set<String> = []
    private var paired: Set<String> = []

    public init() {}

    public func entry(_ id: String, in collection: BrowserCollection) -> BrowserEntry? {
        guard let index = collection.index(of: id) else { return nil }
        var entry = withLatestFacts(collection.entries[index])
        entry.summary = summary(for: entry)
        entry.isDimmed = isDimmed(entry, summary: entry.summary)
        return entry
    }

    public func marks(_ id: String, in collection: BrowserCollection) -> BrowserCardMarks {
        let photo = photoMarks(id)
        let unreadable = collection.index(of: id).map { isUnavailable(collection.entries[$0]) } ?? false
        return BrowserCardMarks(selected: collection.selection.ids.contains(id), unseen: photo.unseen,
                                paired: photo.paired, lastOpened: lastOpenedID == id, unavailable: unreadable)
    }

    public func setFacts(_ new: [String: FileFacts]) {
        facts.merge(new) { _, latest in latest }
    }

    public func setSummary(_ summary: CardSummary?, for id: String, in collection: BrowserCollection) {
        guard let index = collection.index(of: id) else { return }
        summaries[id] = summary
        collection.updateSummary(summary, at: index)
    }

    public func setPhotoMarks(unseen: Set<String>, paired: Set<String>) {
        self.unseen = unseen
        self.paired = paired
    }

    @discardableResult
    public func setUnavailable(_ on: Bool, for id: String) -> Bool {
        if on { return unavailable.insert(id).inserted }
        return unavailable.remove(id) != nil
    }

    public func isUnavailable(_ entry: BrowserEntry) -> Bool {
        unavailable.contains(entry.id) || unreadable?.contains(entry) == true
    }

    public func resetPlace() {
        unavailable.removeAll()
        unseen.removeAll()
        paired.removeAll()
        facts.removeAll()
        resetSummaries()
    }

    package func resetSummaries() {
        summaries.removeAll()
    }

    package func photoMarks(_ id: String) -> (unseen: Bool, paired: Bool) {
        (unseen.contains(id), paired.contains(id))
    }

    package func withLatestFacts(_ listed: BrowserEntry) -> BrowserEntry {
        var entry = listed
        entry.facts = facts[entry.id] ?? entry.facts
        return entry
    }

    package func listedFacts(for entry: BrowserEntry) -> FileFacts? {
        entry.facts ?? facts[entry.id]
    }

    package func summary(for entry: BrowserEntry) -> CardSummary? {
        entry.summary ?? summaries[entry.id]
    }

    package func isDimmed(_ entry: BrowserEntry, summary: CardSummary?) -> Bool {
        entry.isDimmed || isUnavailable(entry)
            || (summary?.problem == .offline && entry.kind != .folder && entry.kind != .archive)
    }
}
