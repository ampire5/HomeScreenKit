import AppKit
import Testing
@testable import HomeScreenKit

/// Optional local render. The ordinary suite exercises the same layout without writing files.
@MainActor struct FileViewPreviewTests {
    @Test func mixedFolderAtTwoWidths() async throws {
        _ = NSApplication.shared
        let source = FakeHomeSource()
        let folder = URL(fileURLWithPath: "/Volumes/T/x", isDirectory: true)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 804, height: 720),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let browser = HomeBrowserView(source: source)
        browser.appearance = NSAppearance(named: .darkAqua)
        browser.showsFolderSectionControls = true
        browser.allowsMultipleSelection = true
        window.appearance = browser.appearance
        window.contentView = browser
        window.toolbar = browser.nsToolbar
        window.backgroundColor = FileViewPalette.background
        defer { browser.stop(); window.close() }
        let files = BrowserFixtures.files(12)
        let entries = ["Coast", "Lake", "Hills"].map { BrowserFixtures.folder($0) } + files
        browser.show(.folder(folder), selecting: nil)
        source.yield(folder, entries)
        await settle { browser.entries.count == entries.count }
        browser.select(id: files[0].id, scrolls: false)
        browser.lastOpenedID = files[1].id
        browser.setPhotoMarks(unseen: [files[2].id], paired: [files[3].id])
        for width in [804, 380] {
            window.setContentSize(NSSize(width: width, height: 720))
            browser.style = width == 804 ? .aspect : .square
            window.contentView?.superview?.layoutSubtreeIfNeeded()
            browser.layoutSubtreeIfNeeded()
            let header = try #require(browser.workspaceControls)
            #expect(header.frame.height == header.height(at: browser.bounds.width))
            #expect(browser.scroll.frame.maxY <= header.frame.minY)
            #expect(!browser.liveIDs.isEmpty)
            guard let path = ProcessInfo.processInfo.environment["LOUPE_FILEVIEW_PREVIEW"] else { continue }
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            for (i, entry) in entries.enumerated() {
                let url = directory.appendingPathComponent(String(format: "demo/North Pass/%02d.jpg", i % 12 + 1))
                if let picture = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    browser.setImage(picture, for: entry.id)
                }
            }
            browser.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let bitmap = try #require(browser.bitmapImageRepForCachingDisplay(in: browser.bounds))
            browser.cacheDisplay(in: browser.bounds, to: bitmap)
            let data = try #require(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: directory.appendingPathComponent("fileview-\(width).png"))
        }
    }
}
