import Foundation
import HomeScreenModel
import Testing

@MainActor struct BrowserTabTests {
    @Test func listingFeedbackIsTabOwnedAcrossParkingAndRendererChanges() {
        let tab = BrowserTab()
        #expect(tab.listingStatus.phase == .loading)
        #expect(tab.listingStatus.isWaiting)
        #expect(tab.listingStatus.emptyMessage == nil)
        let partial = BrowserListing(entries: [], complete: false, more: true)
        tab.collection.accept(partial)
        #expect(tab.listingStatus.phase == .partial)
        #expect(tab.listingStatus.isWaiting)

        let complete = BrowserListing(entries: [], complete: true)
        tab.listingEmptyHint = "This folder is empty"
        tab.collection.accept(complete)
        tab.usingCachedListing = true
        tab.transition(to: .parked)
        #expect(tab.listingStatus.phase == .cached)
        #expect(!tab.listingStatus.isWaiting)
        tab.usingCachedListing = false
        #expect(tab.listingStatus.phase == .complete)
        #expect(tab.listingStatus.emptyMessage == "This folder is empty")
        tab.collection.filter = BrowserFilter(text: "clip")
        #expect(tab.listingStatus.emptyMessage == "No matching items")
        tab.transition(to: .visible)
        #expect(tab.listingStatus.emptyMessage == "No matching items")

        tab.collection.reset()
        tab.listingFailureReason = "Connection lost"
        tab.transition(to: .hidden)
        #expect(tab.listingStatus.phase == .failed)
        #expect(tab.listingStatus.failureReason == "Connection lost")
        #expect(!tab.listingStatus.isWaiting)
        #expect(tab.listingStatus.emptyMessage == nil)
    }

    @Test func parentAndHistoryReturnArrivalWithoutAppKit() throws {
        let folder = URL(fileURLWithPath: "/Media/Clips", isDirectory: true)
        let tab = BrowserTab(collection: BrowserCollection(start: .folder(folder)))
        let clip = BrowserEntry(url: folder.appendingPathComponent("clip.mov"), name: "clip.mov", kind: .file)
        let listing = BrowserListing(entries: [clip], complete: true)
        tab.collection.install(BrowserCollection.arrange(listing, sort: .standard, filter: .init()), selecting: clip.id)
        let up = try #require(tab.navigate(.up(parent: .places), offset: 92))
        #expect(up.location == .places && up.selection == folder.path && up.scroll == nil)
        tab.collection.reset()
        let back = try #require(tab.navigate(.back, offset: 17))
        #expect(back.location == .folder(folder) && back.selection == clip.id && back.scroll == 92)
        #expect(tab.navigate(.forward, offset: 8)?.scroll == 17)
        tab.transition(to: .closed)
        #expect(tab.navigate(.back, offset: 0) == nil)
    }

    @Test func parkingPreservesContextAndReissuesOnlyVisibleDemand() {
        let tab = BrowserTab(), other = BrowserTab()
        let entry = BrowserEntry(url: URL(fileURLWithPath: "/Media/clip.mov"), name: "clip.mov", kind: .file)
        let listing = BrowserListing(entries: [entry], complete: true)
        tab.collection.filter = BrowserFilter(text: "clip")
        tab.collection.install(BrowserCollection.arrange(listing, sort: .standard, filter: tab.collection.filter), selecting: entry.id)
        let anchor = BrowserAnchor(id: entry.id, offset: 2, index: 0)
        tab.rememberViewport(anchor, offset: 120)
        var requests: [[String]] = []
        tab.images.deliver = { requests.append($0.ids) }
        func request() { tab.requestImages([entry.id], visible: 1, width: 200) }
        request()
        tab.transition(to: .parked)
        request()
        #expect(!tab.transition(to: .parked))
        tab.transition(to: .hidden)
        request()
        #expect(other.phase == .visible && other.revision == 0)
        #expect(requests == [[entry.id], []])
        tab.transition(to: .visible)
        request()
        #expect(tab.collection.selection.primaryID == entry.id)
        #expect(tab.collection.filter.isActive && tab.anchor == anchor && tab.scrollOffset == 120)
        #expect(requests == [[entry.id], [], [entry.id]])
        tab.transition(to: .closed)
        #expect(!tab.transition(to: .visible))
        request()
        #expect(requests == [[entry.id], [], [entry.id], []])
    }

    @Test func closeCancelsWorkWhileParkingKeepsTheSubscription() async {
        let tab = BrowserTab()
        let (stream, continuation) = AsyncThrowingStream<BrowserListing, Error>.makeStream()
        tab.listings.subscribe(to: stream, onListing: { _ in Issue.record("Late listing") },
                               onCompletion: { _ in Issue.record("Late completion") })
        tab.transition(to: .parked)
        #expect(tab.listings.isListing)
        tab.transition(to: .closed)
        #expect(!tab.listings.isListing)
        continuation.yield(BrowserListing(entries: [], complete: true))
        continuation.finish()
        await Task.yield()
    }
}
