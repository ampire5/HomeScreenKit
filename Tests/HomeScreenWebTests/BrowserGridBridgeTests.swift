import AppKit
import HomeScreenModel
import HomeScreenWeb
import Testing
import WebKit

@MainActor @Suite(.serialized) struct BrowserGridBridgeTests {
    private func clips(_ count: Int) -> BrowserTab {
        let root = URL(fileURLWithPath: "/Media")
        let tab = BrowserTab(collection: BrowserCollection(start: .folder(root)))
        let entries = (0..<count).map { i in
            BrowserEntry(url: root.appendingPathComponent("clip-\(i).mov"), name: "Clip \(i)", kind: .file)
        }
        let listing = BrowserListing(entries: entries, complete: true)
        tab.collection.install(BrowserCollection.arrange(listing, sort: .standard, filter: BrowserFilter()))
        return tab
    }

    @Test func rejectsStaleAndUnboundedWindows() {
        let tab = clips(300)
        let grid = BrowserGridBridge(tab: tab, images: BrowserImageStore())
        grid.reset()
        var message: [String: Any] = ["gen": grid.generation, "seq": 1, "indices": [0,1],
                                     "visible": 1, "width": 144.0, "top": 42.0, "anchor": 0, "offset": 1.0]
        #expect(grid.range(message) != nil)
        #expect(tab.images.visibleIDs == [tab.collection.entries[0].id])
        #expect(tab.anchor?.index == 0 && tab.scrollOffset == 42)
        #expect(grid.range(message) == nil)
        var click: [String: Any] = ["op": "open", "gen": grid.generation, "i": 0, "place": 3]
        func target() -> String? { grid.action(click, place: 3, keyboardFocused: true, selectedID: nil)?.id }
        #expect(target() == tab.collection.entries[0].id)
        click["i"] = 20
        #expect(target() == nil)
        click["keyboard"] = true
        #expect(target() == nil)
        click["op"] = "select"
        #expect(target() == tab.collection.entries[20].id)
        #expect(grid.action(click, place: 3, keyboardFocused: false, selectedID: nil) == nil)
        #expect(grid.advanceIfUnchanged())
        #expect(target() == nil)
        #expect(grid.range(message) == nil)
        message["gen"] = grid.generation
        for indices in [[-1], [1,1], [300], Array(0...BrowserImageStore.maxItems)] {
            message["indices"] = indices
            #expect(grid.range(message) == nil)
        }
        #expect(grid.ids.count == 2 && grid.ranges == 1)
        tab.transition(to: .parked)
        message["indices"] = [2]
        #expect(grid.range(message) == nil)
        #expect(tab.images.request.ids.isEmpty)
        tab.collection.reset()
        #expect(!grid.advanceIfUnchanged())
    }

    @Test func onlyPlainPointerSelectionSurvivesOneUnchangedRefresh() {
        let tab = clips(40)
        let grid = BrowserGridBridge(tab: tab, images: BrowserImageStore())
        grid.reset()
        let request: [String: Any] = ["gen": grid.generation, "seq": 0, "indices": [0,1], "visible": 2, "width": 120.0]
        #expect(grid.range(request) != nil)
        var click: [String: Any] = ["op": "select", "i": 1, "place": 3, "gen": grid.generation]
        let id = tab.collection.entries[1].id
        #expect(grid.advanceIfUnchanged())
        #expect(grid.refreshedSelection(click, place: 3) == id)
        #expect(grid.refreshedSelection(click, place: 4) == nil)
        for flag in ["keyboard", "cmd", "shift"] {
            click[flag] = true
            #expect(grid.refreshedSelection(click, place: 3) == nil)
            click[flag] = false
        }
        click["op"] = "open"
        #expect(grid.refreshedSelection(click, place: 3) == nil)
        click["op"] = "select"
        let reversed = BrowserListing(entries: Array(tab.collection.entries.reversed()), complete: true)
        tab.collection.install(BrowserCollection.arrange(reversed, sort: .standard, filter: BrowserFilter(),
                                                         info: .init(preservesOrder: true)))
        #expect(grid.refreshedSelection(click, place: 3) == nil)
        grid.reset()
        #expect(grid.refreshedSelection(click, place: 3) == nil)
    }

    @Test func typeAheadRejectsReplacedListingsAndParkedTabs() async throws {
        let tab = clips(40)
        let grid = BrowserGridBridge(tab: tab, images: BrowserImageStore())
        var hits: [Int] = []
        func type() {
            grid.typeName("c", overviewKey: false, at: 1, overview: {}) { _, index in hits.append(index) }
        }
        type()
        grid.reset()
        type()
        tab.transition(to: .parked)
        tab.transition(to: .visible)
        grid.cancelTyping()
        type()
        let deadline = ContinuousClock.now + .seconds(2)
        while hits.isEmpty && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(hits == [1])
    }

    @Test func replayLargeClipCollectionWithoutFrameCallbacks() throws {
        let tab = clips(10_000)
        defer { tab.transition(to: .closed) }
        let grid = BrowserGridBridge(tab: tab, images: BrowserImageStore())
        grid.reset()
        let bytes = Data(repeating: 1, count: 512)
        for step in 0..<300 {
            let start = (step * 37 % 100) * 100
            let indices = Array(start..<(start + 32))
            let message: [String: Any] = ["gen": grid.generation, "seq": step, "indices": indices,
                "visible": 20, "width": 180.0, "top": Double(start), "anchor": start, "offset": 0.0]
            try #require(grid.range(message) != nil)
            for i in indices { grid.images.jpeg(bytes, at: i) }
            #expect(grid.images.count == indices.count)
            #expect(grid.images.bytes == indices.count * bytes.count)
            #expect(tab.images.visibleIDs.count == 20)
            #expect(tab.anchor?.index == start)
        }
        #expect(grid.ranges == 300 && grid.peakWindow == 32)
    }

    private final class ClipSource: BrowserListingSource {
        let listing: BrowserListing
        init(entries: [BrowserEntry]) { listing = BrowserListing(entries: entries, complete: true) }
        func list(_ location: BrowserLocation) -> AsyncThrowingStream<BrowserListing, Error> {
            AsyncThrowingStream { stream in
                stream.yield(listing)
                stream.finish()
            }
        }
        func folders(in folder: URL) async throws -> [BrowserEntry] { [] }
    }

    @Test func standaloneClipGridAndSidebar() async throws {
        _ = NSApplication.shared
        let tab = BrowserTab()
        let source = ClipSource(entries: clips(400).collection.entries)
        let media = BrowserLocation.folder(URL(fileURLWithPath: "/Media"))
        tab.open(media, from: source, info: .init(fileNoun: "clip")) {}
        let deadline = ContinuousClock.now + .seconds(5)
        while tab.collection.entries.isEmpty && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(tab.collection.entries.count == 400)
        let second = tab.collection.entries[1].id
        tab.cards.setPhotoMarks(unseen: [second], paired: [])
        let page = BrowserDocument(itemName: "clip", itemsName: "clips")
        let grid = BrowserGridBridge(tab: tab, images: page.images)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = page.web
        window.orderFrontRegardless()
        defer { tab.transition(to: .closed); page.stop(); window.close() }
        let folder = HomeSidebarRow(id: "media", title: "Video library", symbol: "folder",
                                    location: tab.collection.location, expandable: true)
        let archiveURL = URL(fileURLWithPath: "/Archive", isDirectory: true)
        let archive = HomeSidebarRow(id: "archive", title: "Archive", symbol: "folder",
                                     location: .folder(archiveURL), expandable: true)
        tab.sidebar.setSections([HomeSidebarSection(id: "places", title: nil, rows: [folder, archive])],
                                at: tab.collection.location)
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8,
            bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let jpeg = try #require(bitmap.representation(using: .jpeg, properties: [:]))
        var delayed = false
        var sent = 0
        let patches = BrowserGridPatches(isReady: { true }, isResident: { [weak grid] in grid?.ids[$0] != nil },
            send: { [weak grid, weak page] slots, finish in
                guard let grid, let page else { finish(); return }
                let changes = slots.compactMap { grid.card(at: $0, isCollection: false, noun: "clip") }
                sent += 1
                page.send("patch", ["gen": grid.generation, "items": changes]) { _ in finish() }
            })
        page.images.changed = { if delayed { patches.mark($0) } }
        tab.images.deliver = { [weak grid] request in
            guard let grid else { return }
            let generation = grid.generation
            let deliver = { @MainActor in
                guard grid.generation == generation else { return }
                for id in request.ids {
                    if let i = grid.byID[id] { grid.images.jpeg(jpeg, at: i) }
                }
            }
            if delayed { Task { @MainActor in deliver() } } else { deliver() }
        }
        var focused = false
        var options: [BrowserGridAppearance.Change] = []
        var opened: [URL] = []
        var destinations: [SidebarNavigation.Destination] = []
        func sidebar(_ visible: Bool) -> [String: Any] {
            ["rev": 1, "visible": visible, "width": 240, "total": tab.sidebar.presentation.count,
             "current": 0, "query": "", "global": false]
        }
        page.receive = { message in
            switch message["op"] as? String {
            case "range": return grid.range(message, card: { grid.card(at: $0, isCollection: false, noun: "clip") })
            case "scroll":
                grid.scroll(message)
                return nil
            case "gridOption":
                if let change = BrowserGridAppearance.change(message, place: 1) { options.append(change) }
                return nil
            case "gridFocus":
                if message["gen"] as? Int == grid.generation, message["place"] as? Int == 1 {
                    focused = message["focused"] as? Bool == true
                }
                return nil
            case "select", "open":
                if let action = grid.action(message, place: 1, keyboardFocused: focused,
                                            selectedID: tab.collection.selection.primaryID) {
                    tab.perform(action.command(multiple: true), id: action.id, selectionChanged: {
                        patches.mark(contentsOf: grid.ids.keys)
                    }, open: { entry, _ in opened.append(entry.url) })
                }
                return nil
            case "side" where message["action"] as? String == "range":
                return grid.sidebarRange(message, revision: 1)
            case "side":
                if let destination = grid.sidebarAction(message, revision: 1) { destinations.append(destination) }
                return nil
            default: return nil
            }
        }
        var failed = false
        page.onFailure = { failed = true }
        page.onReady = { [weak page] in
            patches.reset()
            grid.reset()
            var listing = grid.snapshot(title: "Media", place: 1, moved: true, retaining: false, anchor: nil, phase: "complete")
            listing["options"] = BrowserGridAppearance(style: .square, names: .photo, metadata: false).message
            page?.send("reset", listing) { if !$0 { failed = true } }
            page?.send("sidebar", sidebar(true))
        }
        func waitForDOM(_ expression: String, afterServed count: Int = -1) async throws {
            let limit = ContinuousClock.now + .seconds(8)
            var found = false
            while !failed && ContinuousClock.now < limit {
                try await Task.sleep(for: .milliseconds(40))
                guard page.images.served > count else { continue }
                if try await page.web.evaluateJavaScript(expression) as? Bool == true {
                    found = true
                    break
                }
            }
            try #require(found, "Timed out waiting for \(expression)")
        }
        func key(_ name: String, modifiers: String = "") async throws {
            _ = try await page.web.evaluateJavaScript("""
            document.activeElement.dispatchEvent(new KeyboardEvent('keydown',
                {key:'\(name)', bubbles:true, cancelable:true, \(modifiers)}))
            """)
        }
        var previous = ""
        for pass in 0..<2 {
            delayed = pass == 1
            let before = page.images.served
            page.load()
            try await waitForDOM("""
                document.getElementById('counts').textContent.includes('400 clips') &&
                document.getElementById('sidebar').textContent.includes('Video library') &&
                !document.getElementById('fileView').hidden && !document.getElementById('startPage') &&
                [...document.querySelectorAll('.card img')].some(i => i.naturalWidth === 8)
                """, afterServed: before)
            try await waitForDOM("""
                document.getElementById('square').getAttribute('aria-pressed') === 'true' &&
                document.querySelector('.card.overlay-name .detail')?.hidden === true
                """)
            #expect((sent > 0) == delayed)
            let bridgeName = try await page.web.evaluateJavaScript("document.body.dataset.bridgeName") as? String
            #expect(bridgeName != nil && previous != bridgeName)
            previous = bridgeName ?? ""
            #expect(grid.peakWindow <= BrowserImageStore.maxItems)
        }
        _ = try await page.web.evaluateJavaScript("document.getElementById('fit').click()")
        try await waitForDOM("document.getElementById('fit').getAttribute('aria-pressed') === 'true'")
        #expect(options == [.style(.aspect)])
        #expect(grid.card(at: 1, isCollection: false, noun: "clip")?["unseen"] as? Bool == true)
        _ = try await page.web.evaluateJavaScript("document.querySelector('.card[data-i=\"1\"]').click()")
        try await waitForDOM("document.querySelector('.card[data-i=\"1\"]')?.getAttribute('aria-selected') === 'true'")
        #expect(tab.collection.selection.primaryID == second)
        try await key("ArrowRight", modifiers: "shiftKey:true")
        try await waitForDOM("document.querySelectorAll('.card[aria-selected=true]').length === 2")
        #expect(tab.collection.selection.ids == [second, tab.collection.entries[2].id])

        // Cross the resident window. The new clip must receive a decoded poster and open by stable ID.
        let last = tab.collection.entries[399]
        #expect(grid.ids[399] == nil)
        try await key("End")
        let lastPoster = "document.querySelector('.card[data-i=\"399\"][aria-selected=true] img')?.naturalWidth === 8"
        try await waitForDOM(lastPoster)
        #expect(tab.collection.selection.ids == [last.id])
        #expect(tab.images.visibleIDs.contains(last.id))
        #expect(grid.byID[second] == nil)
        try await key("Enter")

        // Hiding the sidebar temporarily hands focus to the grid. Return to the same tree row.
        _ = try await page.web.evaluateJavaScript("document.getElementById('sidePane').focus()")
        try await key("ArrowDown")
        let archiveSelected = "document.querySelector('#sidePane [aria-selected=true]')?.textContent.includes('Archive')"
        try await waitForDOM(archiveSelected)
        page.send("sidebar", sidebar(false))
        try await waitForDOM("document.activeElement.id === 'viewport'")
        page.send("sidebar", sidebar(true))
        try await waitForDOM("document.activeElement.id === 'sidePane' && (" + archiveSelected + ")")
        try await key("Enter", modifiers: "metaKey:true")
        let timeout = ContinuousClock.now + .seconds(3)
        while destinations.isEmpty && ContinuousClock.now < timeout { try await Task.sleep(for: .milliseconds(10)) }
        #expect(destinations == [.newTab(archiveURL)])
        #expect(opened == [last.url])
        #expect(tab.collection.selection.ids == [last.id])
        #expect(tab.collection.location == media)
    }

    @Test func nativeWindowUsesTheSameGenerationAndBounds() {
        let tab = clips(5)
        let grid = BrowserGridBridge(tab: tab, images: BrowserImageStore())
        grid.reset()
        let gen = grid.generation
        func submit(_ seq: Int, _ ids: [Int]) -> Bool {
            grid.demand(generation: gen, sequence: seq, indices: ids, visible: 1, width: 128, coverWidth: 160)
        }
        #expect(submit(1,[1,2]))
        #expect(tab.images.visibleIDs == [tab.collection.entries[1].id])
        #expect(!submit(1,[3]))
        #expect(!submit(2,[3,3]))
        #expect(!submit(2,[5]))
        grid.reset()
        #expect(!submit(3,[1]))
    }
}
