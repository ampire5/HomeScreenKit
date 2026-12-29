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

    @Test func searchUsesNativeInsetForPlaceholderEditorAndClearButton() async throws {
        let (_, view, window) = await home()
        view.sidebarGlobalSearch = { _ in [] }
        let field = try searchField(of: view)
        let cell = try #require(field.cell as? NSSearchFieldCell)
        for global in [false, true] {
            window.makeFirstResponder(view.browser)
            #expect(view.sidebarView.focusSearch(global: global))
            view.layoutSubtreeIfNeeded()
            #expect(field.isBezeled)
            #expect(field.bezelStyle == .roundedBezel)
            #expect(field.focusRingType == .default)
            #expect(field.placeholderString == (global ? "Search Everything" : "Find folders　/"))
            let text = cell.searchTextRect(forBounds: field.bounds)
            let magnifier = cell.searchButtonRect(forBounds: field.bounds)
            // The native button hit rectangle includes two points of trailing padding.
            #expect(text.minX >= magnifier.maxX - 2)
            #expect(text.minX >= 20)
            let editor = try #require(field.currentEditor() as? NSTextView)
            let editorFrame = field.convert(editor.bounds, from: editor)
            #expect(editorFrame.minX >= text.minX - 1)
            let padding = editor.textContainerInset.width + (editor.textContainer?.lineFragmentPadding ?? 0)
            #expect(editorFrame.minX + padding >= magnifier.maxX)
            setQuery("sample", field: field, view: view)
            let clear = cell.cancelButtonRect(forBounds: field.bounds)
            #expect(cell.searchTextRect(forBounds: field.bounds).maxX <= clear.minX)
            #expect(!clear.isEmpty)
            view.sidebarView.endSearch(restoreFocus: true)
        }
    }

    @Test func standaloneSidebarRoutesSourcesAndIndexedSort() async throws {
        _ = NSApplication.shared
        let sidebar = HomeSidebar()
        sidebar.searchEnabled = true
        sidebar.searchSortEnabled = true
        let frame = CGRect(x: 0, y: 0, width: 240, height: 600)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = sidebar
        sidebar.frame = frame
        var presented = false
        sidebar.onPresentSources = { anchor, point in
            presented = anchor === sidebar && point == .zero
        }
        sidebar.presentSources(in: sidebar, at: .zero)
        #expect(presented)

        let first = volume.appendingPathComponent("First", isDirectory: true)
        var requests: [(String, SidebarSearch.IndexedSortField, Bool)] = []
        sidebar.sortedGlobalSearch = { query, field, ascending in
            requests.append((query, field, ascending))
            return [first]
        }
        #expect(sidebar.focusSearch(global: true))
        let field = try #require(sidebar.subviews.compactMap { $0 as? NSSearchField }.first)
        field.stringValue = "first"
        sidebar.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        await settle { requests.count == 1 && sidebar.titles == ["First"] }
        #expect(requests.first?.0 == "first")
        #expect(requests.first?.1 == .name)
        #expect(requests.first?.2 == true)
        let order = try #require(sidebar.subviews.compactMap { $0 as? NSSegmentedControl }
            .first(where: { $0.segmentCount == 4 }))
        #expect(!order.isHidden)
        order.selectedSegment = 2
        let action = try #require(order.action)
        _ = NSApp.sendAction(action, to: order.target, from: order)
        await settle { requests.count == 2 }
        #expect(requests.last?.1 == .dateModified)
        #expect(requests.last?.2 == false)
        _ = NSApp.sendAction(action, to: order.target, from: order)
        await settle { requests.count == 3 }
        #expect(requests.last?.1 == .dateModified)
        #expect(requests.last?.2 == true)
        #expect(sidebar.focusSearch(global: false))
        #expect(order.label(forSegment: 0) == "Best")
        order.selectedSegment = 1
        _ = NSApp.sendAction(action, to: order.target, from: order)
        #expect(order.label(forSegment: 1) == "Name ↑")
        #expect(sidebar.focusSearch(global: true))
        #expect(order.label(forSegment: 2) == "Date ↑")
        sidebar.indexedFolders = { query, field, ascending in
            requests.append((query, field, ascending))
            return [.init(first, bytes: 12_000_000)]
        }
        order.selectedSegment = 3
        _ = NSApp.sendAction(action, to: order.target, from: order)
        await settle { requests.last?.1 == .size }
        #expect(requests.last?.2 == false)
        #expect(order.label(forSegment: 3) == "Size ↓")
        #expect(sidebar.countTexts.first?.contains("12") == true)
        _ = NSApp.sendAction(action, to: order.target, from: order)
        await settle { requests.last?.2 == true }
        #expect(requests.last?.1 == .size)
        #expect(order.label(forSegment: 3) == "Size ↑")
        sidebar.frame.size.width = 180
        sidebar.layoutSubtreeIfNeeded()
        #expect(order.image(forSegment: 3) != nil)
        #expect(order.toolTip(forSegment: 3) == "Size ↑")
        sidebar.frame.size.width = 260
        sidebar.layoutSubtreeIfNeeded()
        #expect(order.image(forSegment: 3) == nil)
        #expect(order.label(forSegment: 3) == "Size ↑")
        sidebar.endSearch(restoreFocus: false)
        #expect(order.isHidden)
    }

    @Test func indexedOrderKeepsKeyboardChoiceAndShowsUnknownSizes() async throws {
        let (_, view, window) = await home()
        let a = volume.appendingPathComponent("Small")
        let b = volume.appendingPathComponent("Large")
        let c = volume.appendingPathComponent("Largest")
        view.sidebarIndexedFolders = { _, field, _ in
            field == .size ? [.init(c, bytes: 12_000_000), .init(a, bytes: 10_000_000), .init(b)]
                           : [.init(a), .init(b), .init(c)]
        }
        window.makeFirstResponder(view.browser)
        #expect(view.handleSidebarSearchKey(keyEvent(code: 44, chars: "?", flags: .shift)))
        let sidebar = view.sidebarView
        setQuery("folder", field: try searchField(of: view), view: view)
        await settle { sidebar.titles == ["Small", "Large", "Largest"] }
        #expect(sidebar.handleKey(keyEvent(code: 125, chars: "")))
        let order = try #require(sidebar.subviews.compactMap { $0 as? NSSegmentedControl }.first { $0.segmentCount == 4 })
        order.selectedSegment = 3
        let action = try #require(order.action)
        _ = NSApp.sendAction(action, to: order.target, from: order)
        await settle { sidebar.titles == ["Largest", "Small", "Large"] }
        #expect(sidebar.countTexts.contains { $0.hasSuffix("—") })
        #expect(sidebar.handleKey(keyEvent(code: 36, chars: "\r")))
        #expect(view.browser.location == .folder(b))
    }

    @Test func indexedWindowSortRounds() async throws {
        let (_, view, window) = await home()
        defer { window.orderOut(nil) }
        let sidebar = view.sidebarView
        let batch = (1...200).map { number in
            SidebarSearch.IndexedFolder(volume.appendingPathComponent("Folder \(number)"),
                                         bytes: UInt64(number) * 1_000_000)
        }
        var delivered: UInt64 = 0
        view.sidebarIndexedFolders = { _, _, ascending in
            delivered = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            return ascending ? batch : Array(batch.reversed())
        }
        window.makeFirstResponder(view.browser)
        let open = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        #expect(view.handleSidebarSearchKey(keyEvent(code: 44, chars: "?", flags: .shift)))
        view.layoutSubtreeIfNeeded()
        let openMS = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - open) / 1e6
        setQuery("folder", field: try searchField(of: view), view: view)
        await settle { sidebar.titles.count == 100 }
        let control = try #require(sidebar.subviews.compactMap { $0 as? NSSegmentedControl }.first { $0.segmentCount == 4 })
        let action = try #require(control.action)
        var cpu: [Double] = []
        for round in 0..<4 {
            let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            control.selectedSegment = 3
            _ = NSApp.sendAction(action, to: control.target, from: control)
            let command = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start
            let expected = round.isMultiple(of: 2) ? "Folder 200" : "Folder 1"
            await settle { sidebar.titles.first == expected }
            sidebar.layoutSubtreeIfNeeded()
            cpu.append(Double(command + (clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - delivered)) / 1e6)
            #expect(sidebar.titles.count == 100)
            #expect(sidebar.titles.first == expected)
        }
        print("sidebar window open CPU ms \(openMS), size sort command + delivery CPU ms \(cpu)")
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
