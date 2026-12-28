import AppKit
import Metal
import Testing
@testable import HomeScreenKit

@MainActor @Suite struct PosterPlaneTests {
    @Test func onlyReplacesNativePicturesWhileVisible() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let source = FakeHomeSource()
        let entries = BrowserFixtures.files(3)
        let view = await HomeBrowserViewTests().shown(source, entries)
        let window = NSWindow(contentRect: view.bounds, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = view
        view.windowVisibleForTests = true
        view.usesMetalPosters = true
        view.layoutSubtreeIfNeeded()
        for entry in entries { view.setImage(HomeScreenViewTests.image(), for: entry.id) }
        await settle(seconds: 5) { view.isShowingMetalPosters }
        let card = try #require(view.card(for: entries[0].id) as? PhotoCard)
        #expect(view.isShowingMetalPosters)
        #expect(card.inPosterPlane && card.pictureLayer.contents == nil)
        view.windowVisibleForTests = false
        view.windowVisibilityChanged()
        #expect(!view.isShowingMetalPosters)
        #expect(!card.inPosterPlane && card.pictureLayer.contents != nil)
        view.windowVisibleForTests = true
        view.windowVisibilityChanged()
        view.usesMetalPosters = false
        await settle()
        #expect(!view.isShowingMetalPosters)
        #expect(!card.inPosterPlane)
    }
}
