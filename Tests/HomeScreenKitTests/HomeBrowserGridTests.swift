import AppKit
import Testing
@testable import HomeScreenKit
@testable import HomeScreenModel

/// The Photos-style grid in the browser: sections, cards, footer and column steps.
@MainActor @Suite struct HomeBrowserGridTests {
    let x = URL(fileURLWithPath: "/Volumes/T/x")

    func shown(_ source: FakeHomeSource, _ entries: [BrowserEntry], width: CGFloat = 1200,
               complete: Bool = true) async throws -> HomeBrowserView {
        let view = HomeBrowserView(source: source)
        view.frame = CGRect(x: 0, y: 0, width: width, height: 800)
        view.show(.folder(x), selecting: nil)
        view.layoutSubtreeIfNeeded()
        source.yield(x, entries, complete: complete)
        await settle(seconds: 5) { view.entries.count == entries.count }
        try #require(view.entries.count == entries.count, "Browser listing did not finish before the test deadline")
        view.layoutSubtreeIfNeeded()
        return view
    }

    private var mixed: [BrowserEntry] { (0..<3).map { BrowserFixtures.folder("f\($0)") } + BrowserFixtures.files(20) }

    @Test func subfolderToggleUsesTheFlatListingAndResetsOnNavigation() async throws {
        let source = FakeHomeSource()
        let child = x.appendingPathComponent("child")
        let folder = BrowserEntry(url: child, name: "child", kind: .folder)
        let file = BrowserEntry(url: child.appendingPathComponent("nested.jpg"), name: "nested.jpg", kind: .file)
        source.recursiveFiles[x] = [file]
        source.kept[.folder(x)] = BrowserListing(entries: [folder], complete: true)
        let view = try await shown(source, [folder])

        #expect(!view.includesSubfolders)
        view.toolbar.onRecursive?()
        await settle { view.entries == [file] }
        #expect(view.includesSubfolders)
        #expect(view.entries == [file])

        view.toolbar.onRecursive?()
        await settle { view.entries == [folder] }
        #expect(!view.includesSubfolders)
        #expect(view.entries == [folder])

        view.toolbar.onRecursive?()
        view.show(.folder(child), selecting: nil)
        #expect(!view.includesSubfolders)
        source.yield(child, [file])
        await settle { view.entries == [file] }
        #expect(view.entries == [file])
    }

    @Test func favoritesShowDiskDetailsInSavedOrder() async throws {
        let source = FakeHomeSource()
        let id = HomeFavorites.sourceID
        source.infos[id] = HomeSourceInfo(title: "Favorites", noun: "folder", preservesOrder: true)
        let rows = [
            HomeSidebarRow(id: "first", title: "Footage", symbol: "folder", location: .folder(x), locationHint: "Archive"),
            HomeSidebarRow(id: "second", title: "Footage", symbol: "folder",
                           location: .folder(URL(fileURLWithPath: "/Volumes/A/Footage")), locationHint: "Media"),
        ]
        let entries = HomeFavorites.entries(from: rows)
        let view = HomeBrowserView(source: source)
        view.files = .videos
        view.frame = CGRect(x: 0, y: 0, width: 960, height: 600)
        view.show(.source(id), selecting: nil)
        source.yieldSource(id, entries)
        await settle { view.entries == entries }
        view.layoutSubtreeIfNeeded()
        let card = try #require(view.card(for: entries[0].id) as? CollectionCard)
        #expect(view.entries == entries)
        #expect(card.subtitleLabel.stringValue == "Archive")
        #expect(card.pictureFrame.height < card.pictureFrame.width)
        #expect(card.subtitleLabel.frame.minY >= card.pictureFrame.maxY)
        #expect(!card.isShowingGlassTile)
        #expect(entries.allSatisfy { $0.kind == .folder })
        #expect(!card.isShowingSymbol)
        #expect(card.titleLabel.isHidden)
        #expect(!card.coverTitle.isHidden)
        #expect(card.coverTitle.stringValue == "Footage")
        #expect(abs(card.coverTitle.frame.midY - card.pictureFrame.midY) <= 1)

        let cover = CardSnapshots.picture(0x3E6E8E)
        view.setImage(cover, for: entries[0].id)
        view.layoutSubtreeIfNeeded()
        #expect(card.image === cover)
        #expect(!card.titleLabel.isHidden)
        #expect(card.coverTitle.isHidden)
        #expect(card.subtitleLabel.stringValue == "Archive")
    }

    @Test func lastOpenedSurvivesHoverSelection() async throws {
        let view = try await shown(FakeHomeSource(), BrowserFixtures.files(5))
        let first = view.entries[0].id, next = view.entries[1].id
        view.lastOpenedID = first
        view.select(id: next, scrolls: false)
        #expect(view.card(for: first)?.isLastOpened == true)
        #expect(view.card(for: next)?.isLastOpened == false)
        let marked = view.card(for: first) as? PhotoCard
        #expect(marked?.ring.isHidden == true)
        #expect(marked?.lastOpenedHighlight?.isHidden == false)
        if let marked {
            marked.style = .square
            marked.names = .below
            marked.layoutSubtreeIfNeeded()
            #expect(marked.lastOpenedHighlight?.frame.contains(marked.bounds) == true)
            #expect(marked.lastOpenedHighlight?.backgroundColor == nil)
            for side: CGFloat in [40, 120] {
                marked.setFrameSize(CGSize(width: side, height: side + 20))
                marked.layoutSubtreeIfNeeded()
                #expect(marked.lastOpenedHighlight?.frame == marked.bounds.insetBy(dx: -4, dy: -4))
                #expect(marked.lastOpenedHighlight?.borderWidth == 1.5)
            }
        }
        #expect((view.card(for: next) as? PhotoCard)?.ring.isHidden == false)
        view.select(id: first, scrolls: false)
        #expect(marked?.ring.isHidden == false)
        #expect(marked?.lastOpenedHighlight?.isHidden == false)
        view.lastOpenedID = next
        #expect(marked?.ring.isHidden == false)
        #expect(marked?.lastOpenedHighlight?.isHidden == true)
        #expect(view.card(for: first)?.isLastOpened == false)
        #expect(view.card(for: next)?.isLastOpened == true)
    }
    @Test func gridFillsWidth() async throws {
        let view = try await shown(FakeHomeSource(), BrowserFixtures.files(50), width: 1203)
        let lastOfRow = view.card(for: view.entries[view.columns - 1].id)!
        // The clip view's width: 1203 with overlay scrollers, less a legacy scroller's width otherwise.
        #expect(view.gridContentWidth > 1180)
        // the photos on the headings' line: 20 pt in from either side
        #expect(abs(lastOfRow.frame.maxX - (view.gridContentWidth - 20)) <= 0.5)
    }

    @Test func mixedFolderHasTwoSections() async throws {
        let view = try await shown(FakeHomeSource(), mixed)
        #expect(view.headerTitles == ["Folders", "Photos · 20"])
        #expect(view.card(for: view.entries[0].id) is PosterCard)
        #expect(view.card(for: view.entries[3].id) is PhotoCard)
    }

    @Test func folderHeadingStaysVisibleAndCollapseRestoresPositionAndSelection() async throws {
        let source = FakeHomeSource()
        let folders = (0..<100).map { BrowserFixtures.folder("Folder \($0)") }
        let photos = BrowserFixtures.files(80)
        let view = try await shown(source, folders + photos)
        view.showsFolderSectionControls = true
        view.scrollGrid(to: 1_190)
        let header = try #require(view.shownHeaders.first)
        let pinned = view.scroll.contentView.documentVisibleRect.minY + view.gridOverlayTop
        #expect(abs(header.frame.minY - pinned) < 1)
        let folderSet = Set(folders.map(\.id))
        let first = try #require(view.visibleIDs.first)
        #expect(folderSet.contains(first))
        view.select(id: first, scrolls: false)
        let offset = view.scrollOffset
        let liveCount = view.liveCardCount
        let shownFrame = try #require(view.card(for: first)).frame

        header.toggle.performClick(nil)
        #expect(header.folderControls?.collapsed == true)
        #expect(view.entries.count == 180)
        #expect(view.selection == first)
        #expect(view.selectedEntry == nil)
        #expect(view.selectedEntries.isEmpty)
        #expect(view.liveIDs.allSatisfy { !folderSet.contains($0) })
        #expect(view.visibleIDs.contains(photos[0].id))
        view.sendMarginNow()
        #expect(source.wanted.last?.allSatisfy { !folderSet.contains($0) } == true)

        header.toggle.performClick(nil)
        #expect(header.folderControls?.collapsed == false)
        #expect(view.selection == first)
        #expect(abs(view.scrollOffset - offset) < 1)
        #expect(view.card(for: first)?.frame == shownFrame)
        #expect(view.liveCardCount == liveCount)
        #expect(view.liveCardCount < view.entries.count)
        #expect(source.listed == [x])
    }

    @Test func sectionJumpKeepsFoldersOpenAndSelectionAndSurvivesFiltering() async throws {
        let source = FakeHomeSource()
        let folders = (0..<50).map { BrowserFixtures.folder("Folder \($0)") }
        let photos = BrowserFixtures.files(8)
        let view = try await shown(source, folders + photos)
        view.showsFolderSectionControls = true
        view.scrollGrid(to: 900)
        view.select(id: photos[3].id, scrolls: false)
        let offset = view.scrollOffset
        let header = try #require(view.shownHeaders.first)

        header.jump.performClick(nil)
        #expect(view.scrollOffset > offset)
        #expect(view.visibleIDs.contains(photos[0].id))
        #expect(view.selection == photos[3].id)
        #expect(header.folderControls?.returnsToFolders == true)
        #expect(header.folderControls?.collapsed == false)
        header.jump.performClick(nil)
        #expect(abs(view.scrollOffset - offset) < 1)
        #expect(header.folderControls?.returnsToFolders == false)

        header.toggle.performClick(nil)
        view.toolbar.onFilterText?(".jpg")
        #expect(view.entries.count == photos.count)
        #expect(view.headerTitles.isEmpty)
        #expect(view.selection == photos[3].id)
        view.toolbar.onFilterText?("")
        #expect(view.entries.count == folders.count + photos.count)
        #expect(header.folderControls?.collapsed == true)
        #expect(view.selection == photos[3].id)
        #expect(source.listed == [x])
    }

    @Test func hiddenFoldersCannotBeOpenedTrashedOrAddedToARange() async throws {
        let source = FakeHomeSource()
        let photos = BrowserFixtures.files(8)
        let view = try await shown(source, Array(mixed.prefix(3)) + photos)
        view.allowsMultipleSelection = true
        view.showsFolderSectionControls = true
        let header = try #require(view.shownHeaders.first)
        let folder = view.entries[0]

        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                            windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                            isARepeat: false, keyCode: code)!
        }

        view.select(id: folder.id)
        header.toggle.performClick(nil)
        #expect(view.selectedEntry == nil)
        #expect(view.handleKey(key(36)))
        #expect(view.handleKey(key(51, .command)))
        await Task.yield()
        #expect(view.location == .folder(x))
        #expect(source.trashed.isEmpty)
        #expect(source.opened.isEmpty)
        header.toggle.performClick(nil)
        #expect(view.selectedEntries == [folder])

        header.toggle.performClick(nil)
        #expect(view.handleKey(key(124, .shift)))
        #expect(view.selectedEntries == [photos[0]])
        #expect(view.handleKey(key(124, .shift)))
        #expect(view.selectedEntries == Array(photos.prefix(2)))
        #expect(view.handleKey(key(0, .command)))
        #expect(view.selectedEntries == photos)
        header.toggle.performClick(nil)
        #expect(view.selectedEntries == photos)
    }

    @Test func fileViewUsesWideFoldersAndFourPhotoColumnsAt1100Points() async throws {
        let source = FakeHomeSource()
        let root = NSView(frame: CGRect(x: 0, y: 0, width: 1100, height: 720))
        let view = HomeBrowserView(source: source)
        // The sidebar and its divider use the same 295 points as the File View design.
        view.frame = CGRect(x: 295, y: 0, width: 805, height: 720)
        // The four-column reference assumes all 805 pt are available. The
        // system default changes when a mouse is connected.
        view.scroll.hasVerticalScroller = false
        view.cardSize = 177
        view.style = .aspect
        view.showsFolderSectionControls = true
        root.addSubview(view)
        let window = NSWindow(contentRect: root.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = root
        defer { window.contentView = nil }
        view.show(.folder(x), selecting: nil)
        view.layoutSubtreeIfNeeded()
        let entries = mixed
        source.yield(x, entries)
        await settle { view.entries.count == entries.count }
        try #require(view.entries.count == entries.count)
        view.layoutSubtreeIfNeeded()

        #expect(view.grid.columns(inSection: 0) == 3)
        #expect(view.gridContentWidth == 805)
        #expect(view.grid.columns(inSection: 1) == 4)
        #expect(view.folderCoverAspect == GridMetrics.wideFolderCoverAspect)
        let folder = view.grid.pictureFrame(of: 0)
        let photo = view.grid.pictureFrame(of: 3)
        #expect(abs(folder.width / folder.height - 2.35) < 0.02)
        #expect(abs(photo.width / photo.height - 1.5) < 0.02)
        let mosaic = HomeMosaic.cells(count: 4, layout: .hero, in: folder)
        #expect(mosaic.count == 3)
        #expect(mosaic.first?.height == folder.height)
        #expect(mosaic.last?.minX ?? 0 > folder.midX)
        view.style = .square
        let square = view.grid.pictureFrame(of: 3)
        #expect(square.width == square.height)
        view.frame.size.width = 788
        view.layoutSubtreeIfNeeded()
        // A classic scroll bar leaves less than 800 pt, the minimum for
        // four 177 pt pictures, three 12 pt gaps and two 28 pt margins.
        #expect(view.gridContentWidth == 788)
        #expect(view.grid.columns(inSection: 1) == 3)
        view.frame.size.width = 805
        view.layoutSubtreeIfNeeded()
        view.cardSize = 270
        // At 749 pt, three 270 pt minimum-width tiles would overflow.
        #expect(view.grid.columns(inSection: 1) == 2)
        #expect(view.grid.columns(inSection: 0) == 3)
    }

    @Test func singleKindHasNoHeader() async throws {
        let view = try await shown(FakeHomeSource(), BrowserFixtures.files(10))
        #expect(view.headerTitles.isEmpty)
    }

    @Test func placesAreCollections() async {
        let source = FakeHomeSource()
        source.placesList = [BrowserEntry(url: URL(fileURLWithPath: "/Volumes/T"), name: "T", kind: .place)]
        let view = HomeBrowserView(source: source)
        view.frame = CGRect(x: 0, y: 0, width: 1200, height: 800)
        view.show(.places, selecting: nil)
        await settle { !view.entries.isEmpty }
        view.layoutSubtreeIfNeeded()
        #expect(view.card(for: view.entries[0].id) is CollectionCard)
        #expect(view.headerTitles.isEmpty)
    }

    /// A saved sort by date shows the names' sections in Finder's order while the dates are listed, then the same
    /// sections in date order.
    @Test func sectionsShowWhileADateSortWaits() async {
        let source = FakeHomeSource()
        source.sorts[x.path] = BrowserSort(text: "date-desc")
        let view = HomeBrowserView(source: source)
        view.frame = CGRect(x: 0, y: 0, width: 1200, height: 800)
        view.show(.folder(x), selecting: nil)
        source.yieldPartial(x, mixed.map { BrowserEntry(url: $0.url, name: $0.name, kind: $0.kind) })
        await settle { !view.entries.isEmpty }
        view.layoutSubtreeIfNeeded()
        #expect(view.entries.count == mixed.count)
        #expect(view.headerTitles == ["Folders", "Photos · 20"])
        source.yield(x, mixed)
        await settle { !view.footerLines.isEmpty && view.footerLines.count == 1 }
        view.layoutSubtreeIfNeeded()
        #expect(view.headerTitles == ["Folders", "Photos · 20"])
        #expect(view.footerLines.first?.hasPrefix("20 photos · 3 folders") == true)
    }

    @Test func styleAndNamesReachCards() async throws {
        let view = try await shown(FakeHomeSource(), BrowserFixtures.files(5))
        let id = view.entries[0].id
        let picture = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        view.setImage(picture, for: id)
        view.style = .square
        view.names = .below
        view.layoutSubtreeIfNeeded()
        let card = view.card(for: id) as? PhotoCard
        #expect(card?.style == .square)
        // Square fills the tile: the name goes on the picture's bottom line, not under it, and no slot room is kept.
        #expect(card?.names == .photo)
        #expect(card?.image != nil)
        #expect(!view.grid.namesBelow(inSection: 0))
        view.style = .aspect
        view.layoutSubtreeIfNeeded()
        #expect((view.card(for: id) as? PhotoCard)?.names == .below)
    }

    @Test func theCardSizePicksTheCardsAndRowsStep() async throws {
        let view = try await shown(FakeHomeSource(), BrowserFixtures.files(5))
        view.cardSize = 360
        view.layoutSubtreeIfNeeded()
        #expect(view.grid.metrics.listRow == 56 && view.grid.metrics.cardHeight == 110)   // its top is the view's inset
        view.cardSize = 120
        view.layoutSubtreeIfNeeded()
        #expect(view.grid.metrics.listRow == 34 && view.grid.metrics.cardHeight == 80)
    }

    // MARK: Photo marks (photo-cards spec §2)

    private func photo(_ view: HomeBrowserView, _ i: Int) -> PhotoCard? { view.card(for: view.entries[i].id) as? PhotoCard }

    @Test func photoMarksReachLiveCards() async throws {
        let view = try await shown(FakeHomeSource(), BrowserFixtures.files(20))
        view.setPhotoMarks(unseen: [view.entries[1].id, view.entries[2].id], paired: [view.entries[2].id])
        #expect(photo(view, 0)?.isUnseen == false && photo(view, 0)?.isPaired == false)
        #expect(photo(view, 1)?.isUnseen == true && photo(view, 1)?.isPaired == false)
        #expect(photo(view, 2)?.isUnseen == true && photo(view, 2)?.isPaired == true)
        view.setPhotoMarks(unseen: [], paired: [])
        #expect(photo(view, 1)?.isUnseen == false && photo(view, 2)?.isPaired == false)
    }

    @Test func photoMarksBindOnScroll() async throws {
        let view = try await shown(FakeHomeSource(), BrowserFixtures.files(5_000))
        let last = view.entries.count - 1
        #expect(photo(view, last) == nil)
        view.setPhotoMarks(unseen: [view.entries[last].id], paired: [view.entries[last].id])
        view.scrollGrid(to: view.gridContentHeight)
        #expect(photo(view, last)?.isUnseen == true)
        #expect(photo(view, last)?.isPaired == true)
        #expect(photo(view, last - 1)?.isUnseen == false)
    }

    @Test func photoMarksForgottenOnPlaceChange() async throws {
        let source = FakeHomeSource()
        let view = try await shown(source, BrowserFixtures.files(20))
        let id = view.entries[0].id
        view.setPhotoMarks(unseen: [id], paired: [id])
        // Away and back: the same ids, the marks of the earlier visit gone.
        let y = URL(fileURLWithPath: "/Volumes/T/y")
        view.show(.folder(y), selecting: nil)
        source.yield(y, BrowserFixtures.files(20, in: y.path), complete: true)
        await settle(seconds: 5) { view.location == .folder(y) && view.entries.first?.id != id }
        view.show(.folder(x), selecting: nil)
        source.yield(x, BrowserFixtures.files(20), complete: true)
        await settle(seconds: 5) { view.entries.first?.id == id }
        view.layoutSubtreeIfNeeded()
        #expect(photo(view, 0)?.isUnseen == false)
        #expect(photo(view, 0)?.isPaired == false)
    }

    @Test func columnStepTargets() async throws {
        let view = try await shown(FakeHomeSource(), BrowserFixtures.files(100))
        let m = GridMetrics()
        view.cardSize = GridLayout.target(columns: 6, width: 1200, gap: m.photoGap, edge: m.photoEdge)
        view.layoutSubtreeIfNeeded()
        #expect(view.columns == 6)
        let larger = view.cardSize(after: .larger, range: 60...480)!
        let smaller = view.cardSize(after: .smaller, range: 60...480)!
        #expect(GridLayout.columns(width: 1200, target: larger, gap: m.photoGap, edge: m.photoEdge) == 5)
        #expect(GridLayout.columns(width: 1200, target: smaller, gap: m.photoGap, edge: m.photoEdge) == 7)
        #expect(view.cardSize(after: .reset, range: 60...480) == nil)
    }

    @Test func footerSummary() async throws {
        let view = try await shown(FakeHomeSource(), mixed, complete: false)
        #expect(view.footerLines == ["20 photos · 3 folders"])
        let complete = try await shown(FakeHomeSource(), mixed)
        #expect(complete.footerLines.first?.hasPrefix("20 photos · 3 folders · ") == true)
    }

    @Test func poolBoundedAtSmallestSize() async {
        let source = FakeHomeSource()
        let view = HomeBrowserView(source: source)
        view.frame = CGRect(x: 0, y: 0, width: 3000, height: 800)
        view.cardSize = 60
        view.show(.folder(x), selecting: nil)
        source.yield(x, BrowserFixtures.files(10_000))
        await settle(seconds: 5) { view.entries.count == 10_000 }
        view.layoutSubtreeIfNeeded()
        let perRow = view.columns, rows = Int((800 / (3000 / CGFloat(perRow))).rounded(.up)) + 1
        #expect(view.liveCardCount <= perRow * rows * 3)
        #expect(view.liveCardCount > 0)
    }
}
