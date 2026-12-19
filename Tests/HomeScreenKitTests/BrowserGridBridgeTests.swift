import AppKit
import HomeScreenModel
import HomeScreenKit
import Testing

@MainActor @Suite(.serialized) struct BrowserGridBridgeTests {
    private func clips(_ count: Int) -> BrowserTab {
        let root = URL(fileURLWithPath: "/Media")
        let tab = BrowserTab(collection: BrowserCollection(start: .folder(root)))
        let entries = (0..<count).map { i in
            BrowserEntry(url: root.appendingPathComponent("clip-\(i).mov"), name: "Clip \(i)", kind: .file)
        }
        let listing = BrowserListing(entries: entries, complete: true)
        tab.collection.install(BrowserCollection.arrange(listing, sort: .standard, filter: BrowserFilter()))
        return tab
    }

    @Test func rejectsStaleAndUnboundedWindows() {
        let tab = clips(300)
        let grid = BrowserGridBridge(tab: tab, images: BrowserImageStore())
        grid.reset()
        let generation = grid.generation
        func submit(_ gen: Int, _ seq: Int, _ indices: [Int]) -> Bool {
            grid.demand(generation: gen, sequence: seq, indices: indices,
                        visible: 1, width: 144, coverWidth: nil)
        }
        #expect(submit(generation, 1, [0, 1]))
        #expect(tab.images.visibleIDs == [tab.collection.entries[0].id])
        grid.scroll(["gen": generation, "top": 42.0, "anchor": 0, "offset": 1.0])
        #expect(tab.anchor?.index == 0 && tab.scrollOffset == 42)
        #expect(!submit(generation, 1, [0, 1]))
        #expect(grid.advanceIfUnchanged())
        #expect(!submit(generation, 2, [1]))
        for indices in [[-1], [1,1], [300], Array(0...BrowserImageStore.maxItems)] {
            #expect(!submit(grid.generation, 2, indices))
        }
        #expect(grid.ids.count == 2 && grid.ranges == 1)
        tab.transition(to: .parked)
        #expect(!submit(grid.generation, 3, [2]))
        #expect(tab.images.request.ids.isEmpty)
        tab.collection.reset()
        #expect(!grid.advanceIfUnchanged())
    }

    @Test func typeAheadRejectsReplacedListingsAndParkedTabs() async throws {
        let tab = clips(40)
        let grid = BrowserGridBridge(tab: tab, images: BrowserImageStore())
        var hits: [Int] = []
        func type() {
            grid.typeName("c", overviewKey: false, at: 1, overview: {}) { _, index in hits.append(index) }
        }
        type()
        grid.reset()
        type()
        tab.transition(to: .parked)
        tab.transition(to: .visible)
        grid.cancelTyping()
        type()
        let deadline = ContinuousClock.now + .seconds(2)
        while hits.isEmpty && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(hits == [1])
    }

    @Test func replayLargeClipCollectionWithoutFrameCallbacks() throws {
        let tab = clips(10_000)
        defer { tab.transition(to: .closed) }
        let grid = BrowserGridBridge(tab: tab, images: BrowserImageStore())
        grid.reset()
        let bytes = Data(repeating: 1, count: 512)
        for step in 0..<300 {
            let start = (step * 37 % 100) * 100
            let indices = Array(start..<(start + 32))
            try #require(grid.demand(generation: grid.generation, sequence: step, indices: indices,
                                     visible: 20, width: 180, coverWidth: nil))
            grid.scroll(["gen": grid.generation, "top": Double(start), "anchor": start, "offset": 0.0])
            for i in indices { grid.images.jpeg(bytes, at: i) }
            #expect(grid.images.count == indices.count)
            #expect(grid.images.bytes == indices.count * bytes.count)
            #expect(tab.images.visibleIDs.count == 20)
            #expect(tab.anchor?.index == start)
        }
        #expect(grid.ranges == 300 && grid.peakWindow == 32)
    }

    @Test func nativeWindowUsesTheSameGenerationAndBounds() {
        let tab = clips(5)
        let grid = BrowserGridBridge(tab: tab, images: BrowserImageStore())
        grid.reset()
        let gen = grid.generation
        func submit(_ seq: Int, _ ids: [Int]) -> Bool {
            grid.demand(generation: gen, sequence: seq, indices: ids, visible: 1, width: 128, coverWidth: 160)
        }
        #expect(submit(1,[1,2]))
        #expect(tab.images.visibleIDs == [tab.collection.entries[1].id])
        #expect(!submit(1,[3]))
        #expect(!submit(2,[3,3]))
        #expect(!submit(2,[5]))
        grid.reset()
        #expect(!submit(3,[1]))
    }
}
