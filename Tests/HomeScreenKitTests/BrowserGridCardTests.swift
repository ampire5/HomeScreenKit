import Foundation
import HomeScreenModel
import HomeScreenKit
import Testing

@MainActor struct BrowserGridCardTests {
    @Test func rendersTabOwnedFactsAndMarksAcrossOcclusion() throws {
        let tab = BrowserTab()
        let listed = BrowserEntry(url: URL(fileURLWithPath: "/Media/clip.mov"), name: "clip.mov",
                                  kind: .file, facts: FileFacts(width: 1280, height: 720))
        let listing = BrowserListing(entries: [listed], complete: true)
        tab.collection.install(BrowserCollection.arrange(listing, sort: .standard, filter: .init()), selecting: listed.id)
        tab.cards.setFacts([listed.id: FileFacts(width: 1920, height: 1080)])
        tab.cards.setPhotoMarks(unseen: [listed.id], paired: [listed.id])
        tab.cards.setUnavailable(true, for: listed.id)
        tab.cards.lastOpenedID = listed.id
        tab.transition(to: .parked)
        tab.transition(to: .hidden)
        tab.transition(to: .visible)

        let entry = try #require(tab.cards.entry(listed.id, in: tab.collection))
        let marks = tab.cards.marks(listed.id, in: tab.collection)
        let item = BrowserGridCard.item(index: 3, entry: entry, marks: marks, isCollection: false, imageSource: "cover")
        #expect(item["detail"] as? String == "1920 × 1080")
        #expect(item["state"] as? String == "Unavailable")
        #expect(item["src"] as? String == "cover")
        for key in ["dimmed", "unavailable", "selected", "unseen", "paired", "last"] {
            #expect(item[key] as? Bool == true)
        }

        tab.cards.resetPlace()
        #expect(tab.cards.entry(listed.id, in: tab.collection) == listed)
        #expect(tab.cards.marks(listed.id, in: tab.collection) == .init(selected: true, lastOpened: true))
    }

    @Test func usesHostNounForFolderAndCollectionCounts() {
        let folder = BrowserEntry(url: URL(fileURLWithPath: "/Media", isDirectory: true), name: "Media",
                                  kind: .folder, count: 2, subtitle: "Screenings")
        let item = BrowserGridCard.item(index: 0, entry: folder, marks: .init(),
                                        isCollection: false, imageSource: nil, noun: "clip")
        #expect(item["folder"] as? Bool == true)
        #expect(item["detail"] as? String == "2 clips")

        let collection = BrowserGridCard.item(index: 0, entry: folder, marks: .init(),
                                              isCollection: true, imageSource: nil)
        #expect(collection["folder"] as? Bool == false)
        #expect(collection["detail"] as? String == "Screenings · 2 photos")
    }
}
