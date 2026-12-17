import Foundation
import HomeScreenModel
import Testing

@MainActor struct BrowserDisclosureTests {
    @Test func foldedCommandsAndLocationChanges() {
        let root = URL(fileURLWithPath: "/Media")
        let folder = BrowserEntry(url: root.appendingPathComponent("Set"), name: "Set", kind: .folder)
        let clip = BrowserEntry(url: root.appendingPathComponent("Reel.mov"), name: "Reel.mov", kind: .file)
        let collection = BrowserCollection(start: .folder(root))
        let input = BrowserListing(entries: [folder, clip], complete: true)
        collection.install(BrowserCollection.arrange(input, sort: .standard, filter: BrowserFilter()))
        collection.select(.all)
        #expect(collection.setFoldersFolded(true))
        #expect(collection.visibleSelectionCount == 1)
        #expect(collection.visibleSelection.map(\.id) == [clip.id])
        #expect(!collection.select(.single, id: folder.id))
        collection.select(.all)
        collection.history.go(to: .places)
        #expect(collection.visibleStart == 0)
        #expect(collection.visibleSelection.map(\.id) == [clip.id])
    }
}
