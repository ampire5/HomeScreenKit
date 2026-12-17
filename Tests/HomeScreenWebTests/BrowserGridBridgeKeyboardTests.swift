import Foundation
import HomeScreenModel
import HomeScreenWeb
import Testing

@MainActor struct BrowserGridBridgeKeyboardTests {
    @Test func resolvesCurrentVisibleEntriesOutsideTheResidentWindow() {
        let folder = URL(fileURLWithPath: "/Media")
        let tab = BrowserTab(collection: BrowserCollection(start: .folder(folder)))
        let entries = (0..<200).map { index in
            BrowserEntry(url: folder.appendingPathComponent("clip-\(index).mov"),
                         name: "Clip \(index)", kind: .file)
        }
        let listing = BrowserListing(entries: entries, complete: true)
        tab.collection.install(BrowserCollection.arrange(listing, sort: .standard, filter: BrowserFilter()))
        let bridge = BrowserGridBridge(tab: tab, images: BrowserImageStore())
        bridge.reset()
        let unavailable = Set([80, 90].map { tab.collection.entries[$0].id })

        func resolve(_ indices: [Int], gen: Int? = nil, place: Int = 3, focused: Bool = true) -> Int? {
            let msg: [String: Any] = ["gen": gen ?? bridge.generation, "place": place, "indices": indices]
            return bridge.keyboardDestination(msg, place: 3, keyboardFocused: focused, firstVisibleIndex: 2,
                                              isUnavailable: { unavailable.contains($0.id) })?["i"] as? Int
        }

        #expect(bridge.ids.isEmpty)
        #expect(resolve([80, 90, 100, 110]) == 100)
        #expect(resolve([90, 80, 70, 60]) == 70)
        #expect(resolve([80, 90]) == -1)
        #expect(resolve([2]) == 2)
        #expect(resolve([1, 2]) == nil)
        #expect(resolve([199, 200]) == nil)
        #expect(resolve([]) == nil)
        #expect(resolve(Array(2...65)) == 2)
        #expect(resolve(Array(2...66)) == nil)
        #expect(resolve([4], gen: bridge.generation - 1) == nil)
        #expect(resolve([4], place: 4) == nil)
        #expect(resolve([4], focused: false) == nil)

        tab.transition(to: .parked)
        #expect(resolve([4]) == nil)
    }
}
