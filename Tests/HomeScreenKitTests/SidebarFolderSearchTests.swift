import AppKit
import Testing
@testable import HomeScreenKit
@testable import HomeScreenModel

@MainActor @Suite struct SidebarFolderSearchTests {
    private let volume = URL(fileURLWithPath: "/Volumes/Fixture", isDirectory: true)

    @Test func localSearchKeepsTheCollectionAndEscapeRestoresTreeAndFocus() async throws {
        let (source, view, window) = await home()
        let root = try #require(view.sidebarView.titles.firstIndex(of: "Fixture"))
        view.sidebarView.clickDisclosure(line: root)
        await settle { view.sidebarView.titles.contains("Photographs") }
        view.sidebarView.clickDisclosure(line: root)
        let tree = view.sidebarView.titles
        let browserLocation = view.browser.location
        window.makeFirstResponder(view.browser)

        #expect(view.handleSidebarSearchKey(keyEvent(code: 44, chars: ".")))
        let field = try searchField(of: view)
        setQuery("photo", field: field, view: view)
        await settle { view.sidebarView.titles == ["Photographs"] }

        #expect(view.sidebarView.titles == ["Photographs"])
        #expect(view.browser.location == browserLocation)
        #expect(source.foldersAsked == [volume])
        #expect(view.handleSidebarSearchKey(keyEvent(code: 53, chars: "\u{1B}")))
        #expect(window.firstResponder === view.browser)
        #expect(view.sidebarView.titles == tree)
        #expect(view.browser.location == browserLocation)
    }

    @Test func searchContextMenuStartsWithNewTabAndDoesNotNavigateTheOrigin() async throws {
        let (_, view, window) = await home()
        var opened: URL?
        view.onOpenSidebarFolderInNewTab = { opened = $0 }
        window.makeFirstResponder(view.browser)
        let origin = view.browser.location
        #expect(view.handleSidebarSearchKey(keyEvent(code: 44, chars: "/")))
        setQuery("fixture", field: try searchField(of: view), view: view)
        await settle { view.sidebarView.titles == ["Fixture"] }

        let menu = try #require(view.sidebarView.menu(forLine: 0))
        let first = try #require(menu.items.first)
        #expect(menu.items.prefix(2).map(\.title) == ["Open in New Tab", "Open Here"])
        let action = try #require(first.action)
        _ = NSApp.sendAction(action, to: first.target, from: first)
        #expect(opened == volume)
        #expect(view.browser.location == origin)
        #expect(!view.sidebarView.isSearching)
        #expect(window.firstResponder === view.browser)
    }

    @Test func globalSearchDropsStaleRepliesAndCancelsOnHide() async throws {
        let (_, view, window) = await home()
        let staleURL = volume.appendingPathComponent("Stale", isDirectory: true)
        let freshURL = volume.appendingPathComponent("Fresh", isDirectory: true)
        var pending: [String: CheckedContinuation<[URL], Never>] = [:]
        var cancelled: Set<String> = []
        view.sidebarGlobalSearch = { query in
            if query == "fresh" { return [freshURL] }
            let urls = await withCheckedContinuation { pending[query] = $0 }
            if Task.isCancelled { cancelled.insert(query) }
            return urls
        }
        defer {
            view.sidebarView.endSearch(restoreFocus: false)
            for request in pending.values { request.resume(returning: []) }
        }
        window.makeFirstResponder(view.browser)
        #expect(view.handleSidebarSearchKey(keyEvent(code: 44, chars: ",", flags: .shift)))
        let field = try searchField(of: view)
        #expect(field.placeholderString == "Search Everything")
        setQuery("stale", field: field, view: view)
        await settle { pending["stale"] != nil }
        setQuery("fresh", field: field, view: view)
        await settle { view.sidebarView.titles == ["Fresh"] }
        let staleReply = pending.removeValue(forKey: "stale")
        let stale = try #require(staleReply)
        stale.resume(returning: [staleURL])
        await settle { cancelled.contains("stale") }
        #expect(view.sidebarView.titles == ["Fresh"])

        setQuery("park", field: field, view: view)
        await settle { pending["park"] != nil }
        view.isSidebarVisible = false
        let parkReply = pending.removeValue(forKey: "park")
        let park = try #require(parkReply)
        park.resume(returning: [staleURL])
        await settle { cancelled.contains("park") }
        #expect(cancelled == ["stale", "park"])
        #expect(!view.sidebarView.titles.contains("Stale"))
    }

    @Test func hidingAndShowingTheSidebarPreservesSearchAndFocus() async throws {
        let (_, view, window) = await home()
        window.makeFirstResponder(view.browser)
        #expect(view.handleSidebarSearchKey(keyEvent(code: 44, chars: "/")))
        let field = try searchField(of: view)
        setQuery("fixture", field: field, view: view)
        await settle { view.sidebarView.titles == ["Fixture"] }

        view.isSidebarVisible = false
        #expect(window.firstResponder === view.browser)
        #expect(view.sidebarView.isSearching)

        view.isSidebarVisible = true
        view.layoutSubtreeIfNeeded()
        await settle { view.sidebarView.hasSearchFocus }
        #expect(view.sidebarView.hasSearchFocus)
        #expect(field.stringValue == "fixture")
        #expect(view.sidebarView.titles == ["Fixture"])
        #expect(view.handleSidebarSearchKey(keyEvent(code: 53, chars: "\u{1B}")))
        #expect(window.firstResponder === view.browser)
    }

    private func home() async -> (FakeHomeSource, HomeView, NSWindow) {
        _ = NSApplication.shared
        let source = FakeHomeSource()
        source.sidebarSections = [
            .init(id: "places", title: "Places", rows: [
                .init(id: volume.path, title: "Fixture", symbol: "externaldrive", location: .folder(volume),
                      expandable: true),
            ]),
        ]
        let target = volume.appendingPathComponent("Photographs", isDirectory: true)
        source.folderReplies[volume.path] = [BrowserEntry(url: target, name: "Photographs", kind: .folder)]
        let view = HomeView(source: source)
        view.sidebarSearchEnabled = true
        let frame = CGRect(x: 0, y: 0, width: 900, height: 600)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: true)
        view.frame = frame
        window.contentView = view
        view.browser.show(.source("recent"), selecting: nil)
        await settle { view.sidebarView.titles.contains("Fixture") }
        view.layoutSubtreeIfNeeded()
        return (source, view, window)
    }

    private func searchField(of view: HomeView) throws -> NSSearchField {
        try #require(view.sidebarView.subviews.compactMap { $0 as? NSSearchField }.first)
    }

    private func setQuery(_ query: String, field: NSSearchField, view: HomeView) {
        field.stringValue = query
        view.sidebarView.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
    }
}
