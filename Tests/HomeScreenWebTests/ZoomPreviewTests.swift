import Foundation
import HomeScreenWeb
import Testing

@MainActor struct ZoomPreviewTests {
    @Test func previewCannotEvictGridOrLeakBetweenPanels() throws {
        let images = BrowserImageStore(budget: 10)
        images.reset(1)
        images.retain([1], visible:1)
        let data = Data(repeating:1,count:8)
        images.jpeg(data,at:1)
        let grid = try #require(images.src(1).flatMap(URL.init(string:)))
        let peek = try #require(images.preview(data,group:"peek").flatMap(URL.init(string:)))
        let tab = try #require(images.preview(data,group:"overview").flatMap(URL.init(string:)))
        #expect(images.data(for:peek) == data)
        images.endPreview("peek")
        #expect(images.data(for:peek) == nil)
        #expect(images.data(for:tab) == data)
        #expect(images.data(for:grid) == data)
        images.pause()
        #expect(images.data(for:tab) == nil)
        #expect(images.data(for:grid) == data)
        #expect(images.preview(data,group:"thumb") == nil)
        #expect(images.preview(Data(),group:"peek") == nil)
    }

    @Test func limitsAndNoSlotReuse() throws {
        let images = BrowserImageStore()
        let chunk = Data(repeating: 3, count: 512 * 1024)
        let first = try #require(images.preview(chunk,group:"overview"))
        for _ in 1..<12 { #expect(images.preview(chunk,group:"overview") != nil) }
        #expect(images.preview(chunk,group:"peek") == nil)
        images.endPreview("overview")
        #expect(images.preview(chunk,group:"peek") != first)
        #expect(images.preview(chunk + Data([0]),group:"peek") == nil)
        for _ in 1..<58 { #expect(images.preview(Data([1]),group:"overview") != nil) }
        #expect(images.preview(Data([1]),group:"overview") == nil)
    }
}
