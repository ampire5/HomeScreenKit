import Foundation
import Testing
@testable import HomeScreenModel

@Suite struct BrowserSelectionTests {
    private static let entries = ["folder-1", "folder-2", "photo-1", "photo-2", "photo-3"].enumerated().map { index, id in
        BrowserEntry(url: URL(fileURLWithPath: "/" + id), name: id, kind: index < 2 ? .folder : .file, key: id)
    }
    private static let indices = Dictionary(uniqueKeysWithValues: entries.enumerated().map { ($1.id, $0) })

    @MainActor @Test func resumeRangeAcrossPartialListingsUnlessUserSelects() throws {
        let collection = BrowserCollection()
        func deliver(_ count: Int, complete: Bool) {
            let listing = BrowserListing(entries: Array(Self.entries.prefix(count)), complete: complete)
            _ = collection.accept(listing)
            collection.submit(listing, sort: .standard, info: .init(preservesOrder: true)) {
                collection.install($0)
            }
        }
        deliver(5, complete: true)
        collection.select(.single, id: "photo-1")
        collection.select(.range, id: "photo-3")
        let data = try JSONEncoder().encode(collection.selectionBookmark)
        let saved = try JSONDecoder().decode(BrowserSelection.Bookmark.self, from: data)
        collection.reset()
        collection.resumeSelection(saved)
        deliver(3, complete: false)
        #expect(collection.selection.ids == ["photo-1"])
        deliver(5, complete: true)
        #expect(collection.selection.primaryID == "photo-3")
        #expect(collection.selection.ids == saved.ids)
        collection.select(.range, id: "photo-2")
        #expect(collection.selection.ids == ["photo-1", "photo-2"])
        collection.reset()
        collection.resumeSelection(saved)
        deliver(3, complete: false)
        collection.select(.single, id: "folder-2")
        deliver(5, complete: true)
        #expect(collection.selection.ids == ["folder-2"])
        collection.reset()
        collection.resumeSelection(saved)
        deliver(3, complete: false)
        let intent = collection.selectionIntent
        collection.select(.single, id: "photo-1")
        #expect(collection.selectionIntent != intent)
        deliver(5, complete: true)
        #expect(collection.selection.ids == ["photo-1"])
    }

    @Test func rangeShrinksToAnchorAndCanExtendExistingSelection() {
        var selection = BrowserSelection()
        selection.select("photo-1")
        let accepted1 = selection.selectRange(to: "photo-3", entries: Self.entries, indexByID: Self.indices, visibleFrom: 0)
        #expect(accepted1)
        #expect(selection.ids == ["photo-1", "photo-2", "photo-3"])
        let accepted2 = selection.selectRange(to: "photo-2", entries: Self.entries, indexByID: Self.indices, visibleFrom: 0)
        #expect(accepted2)
        #expect(selection.ids == ["photo-1", "photo-2"])
        #expect(selection.primaryID == "photo-2")

        selection.toggle("folder-1", entries: Self.entries, indexByID: Self.indices, visibleFrom: 0)
        let accepted3 = selection.selectRange(to: "folder-2", entries: Self.entries, indexByID: Self.indices,
                                      visibleFrom: 0, extending: true)
        #expect(accepted3)
        #expect(selection.ids == ["folder-1", "folder-2", "photo-1", "photo-2"])
        #expect(selection.orderedActionableIndices(indexByID: Self.indices, visibleFrom: 0) == [0, 1, 2, 3])
    }

    @Test func foldedFoldersStayRememberedButDoNotReceiveActions() {
        var selection = BrowserSelection()
        selection.select("photo-2")
        selection.toggle("folder-1", entries: Self.entries, indexByID: Self.indices, visibleFrom: 0)
        #expect(selection.primaryID == "folder-1")
        #expect(selection.actionableIndex(indexByID: Self.indices, visibleFrom: 2) == 3)
        #expect(selection.actionableIDs(indexByID: Self.indices, visibleFrom: 2) == ["photo-2"])
        #expect(selection.ids == ["folder-1", "photo-2"])
        let accepted4 = selection.selectRange(to: "folder-2", entries: Self.entries, indexByID: Self.indices, visibleFrom: 2)
        #expect(!accepted4)
        let accepted5 = selection.selectRange(to: "photo-3", entries: Self.entries, indexByID: Self.indices, visibleFrom: 2)
        #expect(accepted5)
        #expect(selection.ids == ["photo-2", "photo-3"])
    }

    @Test func removingPrimaryUsesLastSelectedEntryInListingOrder() {
        var selection = BrowserSelection()
        selection.select("photo-3")
        selection.toggle("photo-2", entries: Self.entries, indexByID: Self.indices, visibleFrom: 0)
        selection.toggle("photo-1", entries: Self.entries, indexByID: Self.indices, visibleFrom: 0)
        selection.toggle("photo-1", entries: Self.entries, indexByID: Self.indices, visibleFrom: 0)
        #expect(selection.primaryID == "photo-3")
        #expect(selection.ids == ["photo-2", "photo-3"])
        selection.toggle("photo-2", entries: Self.entries, indexByID: Self.indices, visibleFrom: 0)
        #expect(selection.primaryID == "photo-3")
        selection.toggle("photo-3", entries: Self.entries, indexByID: Self.indices, visibleFrom: 0)
        #expect(selection.primaryID == nil)
        #expect(selection.ids.isEmpty)
    }

    @Test func refreshedListingRemovesMissingSelectionIDsAndRepairsAnchor() {
        var selection = BrowserSelection()
        selection.select("folder-1")
        selection.selectRange(to: "photo-1", entries: Self.entries, indexByID: Self.indices, visibleFrom: 0)
        let remaining = Array(Self.entries.dropFirst(2))
        let indices = Dictionary(uniqueKeysWithValues: remaining.enumerated().map { ($1.id, $0) })
        let priorRevision = selection.revision
        selection.keepListed(in: indices)
        #expect(selection.ids == ["photo-1"])
        #expect(selection.revision == priorRevision + 1)
        selection.selectRange(to: "photo-3", entries: remaining, indexByID: indices, visibleFrom: 0)
        selection.selectRange(to: "photo-2", entries: remaining, indexByID: indices, visibleFrom: 0)
        #expect(selection.ids == ["photo-1", "photo-2"])
    }

    @Test func selectAllUsesVisibleEntriesAndClearInvalidatesRevision() {
        var selection = BrowserSelection()
        selection.select("photo-2")
        selection.select("photo-2")
        #expect(selection.revision == 1)
        selection.selectAll(entries: Self.entries, indexByID: Self.indices, visibleFrom: 2)
        #expect(selection.primaryID == "photo-2")
        #expect(selection.ids == ["photo-1", "photo-2", "photo-3"])
        #expect(selection.revision == 2)
        selection.clear()
        selection.clear()
        #expect(selection.ids.isEmpty)
        #expect(selection.primaryID == nil)
        #expect(selection.revision == 3)
    }
}
