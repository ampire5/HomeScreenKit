import Foundation
import Testing
import HomeScreenModel

@MainActor struct BrowserCollectionTests {
    private let root = URL(fileURLWithPath: "/Media", isDirectory: true)
    private func entry(_ name: String, kind: BrowserEntry.Kind = .file) -> BrowserEntry {
        BrowserEntry(url: root.appendingPathComponent(name, isDirectory: kind == .folder), name: name, kind: kind)
    }

    @Test func collectionWorksWithoutAViewAndRestoresTheSameSelectionAfterReordering() {
        let collection = BrowserCollection(start: .folder(root))
        let a = entry("Item 2"), b = entry("Item 10"), folder = entry("Folder", kind: .folder)
        let input = BrowserListing(entries: [b, a, folder], complete: true)
        collection.accept(input)
        collection.submit(input, sort: .standard, info: .init(fileNoun: "clip")) { collection.install($0) }
        #expect(collection.containerCount == 1)
        #expect(collection.index(of: a.id) == 1)
        collection.select(.single, id: a.id)
        collection.select(.range, id: b.id)
        #expect(collection.selection.ids == [a.id, b.id])
        let reverse = collection.chooseSort(.name)
        collection.submit(input, sort: reverse, info: .init()) { collection.install($0) }
        #expect(collection.index(of: b.id) == 1)
        #expect(collection.selection.primaryID == b.id)
        collection.filter = BrowserFilter(text: "Item 2")
        collection.submit(input, sort: reverse, info: .init()) { collection.install($0) }
        #expect(collection.selection.ids == [a.id])
        #expect(!collection.accept(BrowserListing(entries: [], complete: false)))
        collection.history.remember(selection: a.id, scroll: 33)
        collection.history.go(to: .folder(folder.url))
        collection.reset()
        #expect(collection.entries.isEmpty && !collection.filter.isActive && collection.selection.ids.isEmpty)
        _ = collection.history.back()
        #expect(collection.history.selection(for: collection.location) == a.id)
        #expect(collection.history.scroll(for: collection.location) == 33)
    }

    @Test func newerLocationSupersedesAnInFlightOrder() async {
        let collection = BrowserCollection()
        let input = BrowserListing(entries: (0...BrowserCollection.orderInlineLimit).map { entry("Item \($0)") }, complete: true)
        var stale = false
        collection.submit(input, sort: .standard, info: .init()) { _ in stale = true }
        collection.reset()
        let next = BrowserListing(entries: [entry("Latest")], complete: true)
        collection.submit(next, sort: .standard, info: .init()) { collection.install($0) }
        let deadline = ContinuousClock.now + .seconds(5)
        while collection.entries.isEmpty && ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(collection.entries.first?.name == "Latest")
        #expect(!stale)
    }

    @Test func exploringABranchDoesNotNavigateTheCollection() async throws {
        let nav = SidebarNavigation()
        nav.searchEnabled = true
        let child = entry("More", kind: .folder)
        let row = HomeSidebarRow(id: root.path, title: "Media", symbol: "folder", location: .folder(root), expandable: true)
        nav.setSections([HomeSidebarSection(id: "places", title: nil, rows: [row])], at: .places)
        nav.folders = { _ in [child] }
        let result = nav.perform(.toggle, at: 0)
        #expect(result == nil)
        let deadline = ContinuousClock.now + .seconds(2)
        while nav.presentation.count == 1 && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(nav.presentation.count == 2 && nav.presentation.currentLine == nil)
        #expect(nav.presentation.searchFolders("more") == [child.url])
        let destination = nav.perform(.newTab, at: 1)
        #expect(destination == .newTab(child.url))
        #expect(nav.presentation.currentLine == nil)
        guard case .here(let location, let branch) = nav.perform(.open, at: 1) else {
            Issue.record("Missing folder destination")
            return
        }
        nav.follow(location, root: branch)
        #expect(nav.presentation.currentLine == 1)
    }
}
