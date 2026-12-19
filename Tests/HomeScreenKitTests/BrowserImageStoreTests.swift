import Foundation
import HomeScreenKit
import Testing

@MainActor @Suite struct BrowserImageStoreTests {
    @Test func windowEvictsPrefetchAndProtectsVisibleSlots() {
        let images = BrowserImageStore(budget: 10)
        images.reset(3)
        images.retain([1, 2, 3], visible: 1)
        images.jpeg(Data(repeating: 3, count: 6), at: 3)
        images.jpeg(Data(repeating: 1, count: 6), at: 1)
        #expect(images.residentJPEG(at: 3) == nil)
        #expect(images.count == 1)
        images.jpeg(Data(repeating: 2, count: 6), at: 2)
        #expect(images.dropped == 1)
        #expect(images.residentJPEG(at: 1)?.data == Data(repeating: 1, count: 6))
        images.retain([3], visible: 1)
        #expect(images.bytes == 0)
        images.reset(4)
        images.retain([1], visible: 1)
        images.jpeg(Data(repeating: 1, count: 6), at: 1)
        #expect(images.peakBytes <= images.budget)
    }

    @Test func nativeSlotSharesBytesAndInvalidatesOldRevisions() throws {
        let images = BrowserImageStore(budget: 32)
        images.reset(1)
        images.retain([2], visible: 1)
        images.jpeg(Data([1]), at: 2)
        let first = try #require(images.residentJPEG(at: 2))
        images.jpeg(Data([1]), at: 2)
        #expect(images.residentJPEG(at: 2)?.revision == first.revision)
        images.jpeg(Data([2]), at: 2)
        #expect(images.residentJPEG(at: 2)?.revision != first.revision)
        images.reset(2)
        #expect(images.residentJPEG(at: 2) == nil)
    }
}
