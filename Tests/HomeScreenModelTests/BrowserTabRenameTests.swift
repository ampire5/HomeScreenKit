import Foundation
import HomeScreenModel
import Testing

@MainActor struct BrowserTabRenameTests {
    private func entry(_ name: String, kind: BrowserEntry.Kind = .file) -> BrowserEntry {
        BrowserEntry(url: URL(fileURLWithPath: "/Media").appendingPathComponent(name),
                     name: name, kind: kind, canRename: true)
    }

    private func tab(_ entries: [BrowserEntry]) -> BrowserTab {
        let tab = BrowserTab()
        let listing = BrowserListing(entries: entries, complete: true)
        tab.collection.accept(listing)
        tab.collection.install(BrowserCollection.arrange(listing, sort: .standard, filter: .init()),
                               selecting: entries.first?.id)
        return tab
    }

    @Test func nameRangeLeavesExtensionAndUsesUTF16() {
        #expect(BrowserTab.renameRange(for: "IMG_1.jpg", isFile: true).length == 5)
        #expect(BrowserTab.renameRange(for: "noext", isFile: true).length == 5)
        #expect(BrowserTab.renameRange(for: "a.b.zip", isFile: false).length == 7)
        #expect(BrowserTab.renameRange(for: "😀.mov", isFile: true).length == 2)
    }

    @Test func staleRevisionCannotCallSource() async {
        let original = entry("a.mov"), sibling = entry("b.mov")
        let tab = tab([original, sibling])
        let revision = tab.collection.selection.revision
        tab.collection.select(.single, id: sibling.id)
        tab.collection.select(.single, id: original.id)
        await #expect(throws: CancellationError.self) {
            _ = try await tab.commitPilotRename(id: original.id, revision: revision, name: "c.mov") { _, _ in
                Issue.record("Stale edits must not call the rename source")
                return original
            }
        }
    }

    @Test func renameKeepsNewSelectionAndIgnoresResultsAfterReset() async throws {
        let original = entry("a.mov"), sibling = entry("b.mov"), renamed = entry("c.mov")
        let tab = tab([original, sibling])
        let result = try await tab.commitPilotRename(id: original.id, revision: tab.collection.selection.revision,
                                                    name: renamed.name) { source, name in
            #expect(source.id == original.id && name == renamed.name)
            tab.collection.select(.single, id: sibling.id)
            return renamed
        }
        let change = try #require(result)
        #expect(change.listing.entries.map(\.id) == [renamed.id, sibling.id])
        #expect(change.selecting == nil)
        tab.presentPilotRename(change) {}
        #expect(tab.collection.selection.primaryID == sibling.id)

        let stale = try await tab.commitPilotRename(id: sibling.id, revision: tab.collection.selection.revision,
                                                   name: original.name) { _, _ in
            tab.resetListing()
            return original
        }
        #expect(stale == nil)
    }
}
