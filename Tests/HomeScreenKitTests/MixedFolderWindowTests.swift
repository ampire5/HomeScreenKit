import AppKit
import Testing
@testable import HomeScreenKit
@testable import HomeScreenModel

@MainActor struct MixedFolderWindowTests {
    @Test func repeatedTransitionsKeepTheSameGridAndUseOnlyLivePictures() async throws {
        _ = NSApplication.shared
        let source = FakeHomeSource()
        let root = URL(fileURLWithPath: "/Volumes/T/x", isDirectory: true)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let home = HomeView(source: source)
        home.sidebarSearchEnabled = true
        let browser = home.browser
        browser.showsFolderSectionControls = true
        window.contentView = home
        defer { browser.stop(); window.close() }
        home.layoutSubtreeIfNeeded()
        let entries = (0..<100).map { BrowserFixtures.folder("Folder \($0)") } + BrowserFixtures.files(80)
        browser.show(.folder(root), selecting: nil)
        source.yield(root, entries, complete: true)
        await settle(seconds: 5) { browser.entries.count == entries.count }
        home.layoutSubtreeIfNeeded()
        let header = try #require(browser.shownHeaders.first)
        browser.scrollGrid(to: 1150)
        let origin = browser.scrollOffset
        #expect(origin > 0)
        let selected = try #require(browser.visibleIDs.first)
        browser.select(id: selected, scrolls: false)
        let context = try #require(CGContext(data: nil, width: 64, height: 36, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let picture = try #require(context.makeImage())
        var deliveries = 0
        browser.onSelectedCardPicture = { _ in deliveries += 1 }
        browser.setImage(picture, for: selected)
        #expect(browser.selectedCardPicture === picture)
        browser.setImage(picture, for: "unknown")
        #expect(deliveries == 1)
        func measure(_ button: NSButton) -> Double {
            let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            _ = button.sendAction(button.action, to: button.target)
            home.layoutSubtreeIfNeeded()
            return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e6
        }
        for _ in 0..<4 {
            let collapse = measure(header.toggle)
            #expect(header.folderControls?.collapsed == true)
            let expand = measure(header.toggle)
            #expect(abs(browser.scrollOffset - origin) < 1)
            let jump = measure(header.jump)
            #expect(header.folderControls?.returnsToFolders == true)
            let back = measure(header.jump)
            #expect(abs(browser.scrollOffset - origin) < 1)
            #expect(browser.selection == selected)
            #expect(browser.liveCardCount < entries.count)
            print("Folder controls CPU ms", collapse, expand, jump, back)
        }
        #expect(source.listed == [root])
    }
}
