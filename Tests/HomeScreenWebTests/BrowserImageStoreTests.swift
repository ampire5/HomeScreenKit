import Foundation
import HomeScreenWeb
import Testing

@MainActor @Suite struct BrowserImageStoreTests {
    @Test func windowRejectsRetiredURLsAndProtectsVisibleSlots() throws {
        let images = BrowserImageStore(budget: 10)
        images.reset(3)
        images.retain([1, 2, 3], visible: 1)
        images.jpeg(Data(repeating: 3, count: 6), at: 3)
        let old = try #require(images.src(3).flatMap(URL.init(string:)))
        images.jpeg(Data(repeating: 1, count: 6), at: 1)
        #expect(images.data(for: old) == nil)
        #expect(images.count == 1)
        let live = try #require(images.src(1).flatMap(URL.init(string:)))
        #expect(live.scheme == BrowserImageStore.scheme)
        images.jpeg(Data(repeating: 2, count: 6), at: 2)
        #expect(images.dropped == 1)
        #expect(images.data(for: live)?.count == 6)
        images.retain([3], visible: 1)
        #expect(images.bytes == 0)
        images.reset(4)
        images.retain([1], visible: 1)
        images.jpeg(Data(repeating: 1, count: 6), at: 1)
        #expect(images.data(for: live) == nil)
        #expect(images.peakBytes <= images.budget)
    }
}
