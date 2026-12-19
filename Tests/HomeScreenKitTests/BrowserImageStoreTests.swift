import Foundation
import HomeScreenKit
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

    @Test func nativeSlotSharesBytesAndInvalidatesOldRevisions() throws {
        let images = BrowserImageStore(budget: 32)
        images.reset(1)
        images.retain([2], visible: 1)
        images.jpeg(Data([1]), at: 2)
        let first = try #require(images.residentJPEG(at: 2))
        let url = try #require(images.src(2).flatMap(URL.init(string:)))
        #expect(images.data(for: url) == first.data)
        images.jpeg(Data([1]), at: 2)
        #expect(images.residentJPEG(at: 2)?.revision == first.revision)
        images.jpeg(Data([2]), at: 2)
        #expect(images.residentJPEG(at: 2)?.revision != first.revision)
        #expect(images.data(for: url) == nil)
        images.reset(2)
        #expect(images.residentJPEG(at: 2) == nil)
    }
}
