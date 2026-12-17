import AppKit
import Testing
@testable import HomeScreenKit

@MainActor struct FileViewControlsTests {
    @Test func controlsStayAboveTheScrollViewAndWrap() async throws {
        let path = URL(fileURLWithPath: "/Volumes/T/x")
        let source = FakeHomeSource()
        let files = BrowserFixtures.files(100)
        let browser = HomeBrowserView(source: source)
        browser.showsFolderSectionControls = true
        browser.frame = NSRect(x: 0, y: 0, width: 900, height: 720)
        browser.show(.folder(path), selecting: nil)
        source.yield(path, files)
        await settle { browser.entries.count == files.count }
        browser.layoutSubtreeIfNeeded()

        let controls = try #require(browser.workspaceControls)
        #expect(controls.superview === browser)
        #expect(controls.frame.width == browser.bounds.width)
        #expect(browser.scroll.frame.maxY <= controls.frame.minY)
        let original = controls.frame
        browser.scrollGrid(to: 500)
        browser.layoutSubtreeIfNeeded()
        #expect(browser.scrollOffset > 0)
        #expect(controls.frame == original)

        browser.frame.size.width = 380
        browser.layoutSubtreeIfNeeded()
        #expect(controls.frame.width == 380)
        #expect(controls.frame.height > original.height)
        #expect(browser.scroll.frame.maxY <= controls.frame.minY)
        browser.show(.places, selecting: nil)
        browser.layoutSubtreeIfNeeded()
        #expect(controls.isHidden)
    }

    @Test func controlsUseBrowserActionsAndReportSelection() async throws {
        _ = NSApplication.shared
        let path = URL(fileURLWithPath: "/Volumes/T/x")
        let source = FakeHomeSource()
        let files = BrowserFixtures.files(6)
        let browser = HomeBrowserView(source: source)
        browser.allowsMultipleSelection = true
        browser.showsFolderSectionControls = true
        browser.frame = NSRect(x: 0, y: 0, width: 800, height: 720)
        browser.show(.folder(path), selecting: nil)
        source.yield(path, files)
        await settle { browser.entries.count == files.count }
        browser.layoutSubtreeIfNeeded()
        let controls = try #require(browser.workspaceControls)

        browser.onStyle = { [weak browser] style in browser?.style = style }
        controls.square.performClick(nil)
        #expect(browser.style == .square)

        controls.data.performClick(nil)
        #expect(!browser.showsCardData)
        controls.data.performClick(nil)
        #expect(browser.showsCardData)
        browser.selectAll(nil)
        #expect(controls.selected.stringValue == "6 selected")
    }

    @Test func headerRoutesFavoriteInspectorAndZoomThroughBrowser() throws {
        _ = NSApplication.shared
        let path = URL(fileURLWithPath: "/Volumes/T/Favorites")
        let source = FakeHomeSource()
        let browser = HomeBrowserView(source: source)
        browser.showsFolderSectionControls = true
        browser.frame = NSRect(x: 0, y: 0, width: 800, height: 720)
        var favorite = false
        browser.isFolderFavorite = { _ in favorite }
        browser.onToggleFolderFavorite = { [weak browser] folder in
            #expect(folder == path)
            favorite.toggle()
            browser?.refreshFolderFavorite()
        }
        browser.onToggleFileViewInspector = { [weak browser] in browser?.isFileViewInspectorVisible.toggle() }
        browser.show(.folder(path), selecting: nil)
        browser.layoutSubtreeIfNeeded()

        let controls = try #require(browser.workspaceControls)
        #expect(controls.favorite.state == .off)
        controls.favorite.performClick(nil)
        #expect(controls.favorite.state == .on)
        controls.inspector.performClick(nil)
        #expect(browser.isFileViewInspectorVisible)
        #expect(controls.inspector.state == .on)
        controls.zoom.doubleValue = 200
        NSApp.sendAction(try #require(controls.zoom.action), to: controls.zoom.target, from: controls.zoom)
        #expect(browser.cardSize == 200)
    }
}
