import AppKit
import Testing
@testable import HomeScreenKit
@testable import HomeScreenModel

@MainActor @Suite struct HomeToolbarControllerTests {
    private let a = URL(fileURLWithPath: "/Volumes/T/a")
    private let b = URL(fileURLWithPath: "/Volumes/T/b")

    /// A window the toolbar can be given to. NSToolbar makes its items when a window takes it; the window is never
    /// ordered in, which is enough for `items`.
    private func attach(_ controller: HomeToolbarController) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1200, height: 400),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.toolbarStyle = .unified
        window.toolbar = controller.nsToolbar
        return window
    }

    private func showAllItems(_ controller: HomeToolbarController) {
        controller.show(path: [("a", .folder(a))], canBack: false, canForward: true, canUp: true)
        controller.show(cardStyle: .list, visible: true)
        controller.showRecursive(available: true, active: true)
        controller.show(progress: .init(fraction: 0.5, text: "Preparing"))
        controller.detailsMenu = NSMenu()
        controller.configurePreviews([("photo", "Posters", "Posters"), ("film", "Strips", "Strips")],
                                     selected: 0, choose: { _ in })
        controller.onHome = {}
        controller.onInspector = {}
    }

    @Test func missionGridUsesTheSameControlsAndSizingAsHome() throws {
        let home = HomeToolbarController()
        let modes: [MediaPresentation] = [.posters, .cover, .sheets, .strips]
        home.detailsMenu = NSMenu()
        home.configurePreviews(modes.map { ($0.toolbarSymbol, $0.rawValue, $0.rawValue) }, selected: 1) { _ in }
        home.show(cardSize: 220, range: 60...960)
        home.gridChanged = {}
        let browserTools = HomeGridTools(browser: home)
        browserTools.refreshBrowser()
        let tools = HomeGridTools()
        tools.show(active: true, folders: true, kind: .all, order: .standard, keys: [.name, .date, .size],
                   style: .aspect, mode: .cover, size: 220, inspector: false)
        let nav = MissionNavigationBar()
        nav.gridTools = tools
        let bar = nav.makeWindowToolbar()
        for key in [HomeToolbarItem.filter, .sort, .aspect, .previews, .details, .zoom] {
            let id = key.identifier
            #expect(!nav.toolbarDefaultItemIdentifiers(bar).contains(id))
            #expect(!home.toolbarDefaultItemIdentifiers(home.nsToolbar).contains(id))
            let frameView = try #require(browserTools.groups.first { $0.identifier?.rawValue == id.rawValue })
            let loupeView = try #require(tools.groups.first { $0.identifier?.rawValue == id.rawValue })
            #expect(frameView.frame.size == loupeView.frame.size)
            if [.sort, .filter, .previews].contains(key) {
                for view in [frameView, loupeView] {
                    let plate = try #require(view as? NSGlassEffectView)
                    let choices = try #require(plate.contentView?.subviews.compactMap { $0 as? NSButton })
                    #expect(choices.count >= 3 && choices.allSatisfy { $0.bezelStyle == .glass })
                    #expect(plate.frame.height == 36)
                }
            }
            let original = try #require(home.toolbar(home.nsToolbar, itemForItemIdentifier: id, willBeInsertedIntoToolbar: false))
            let borrowed = try #require(nav.toolbar(bar, itemForItemIdentifier: id, willBeInsertedIntoToolbar: true))
            #expect(type(of: original) == type(of: borrowed))
            #expect(original.view?.intrinsicContentSize == borrowed.view?.intrinsicContentSize)
            #expect(original.isBordered == borrowed.isBordered)
            #expect(original.image?.size == borrowed.image?.size)
            if let a = original.view as? NSSegmentedControl, let b = borrowed.view as? NSSegmentedControl {
                #expect(a.segmentCount == b.segmentCount)
                for i in 0..<a.segmentCount { #expect(a.width(forSegment: i) == b.width(forSegment: i)) }
            }
        }
        let group = try #require(tools.item(HomeToolbarItem.previews.identifier) as? NSToolbarItemGroup)
        #expect(group.selectedIndex == 1 && group.controlRepresentation == .expanded)
        var selection: MediaPresentation?
        tools.choose = { selection = $0 }
        group.selectedIndex = 3
        let action = try #require(group.action)
        #expect(NSApp.sendAction(action, to: group.target, from: group))
        #expect(selection == .strips)
    }

    private func showRecent(_ controller: HomeToolbarController) {
        controller.show(title: "Recent")
        controller.show(sort: .standard, keys: [])
        controller.show(filter: .all, visible: false)
        controller.show(cardStyle: .posters, visible: false)
        controller.showRecursive(available: false, active: false)
    }

    @Test func recentDefersFolderItemsUntilNavigationAndReusesThem() throws {
        let controller = HomeToolbarController()
        showRecent(controller)
        let window = attach(controller)
        let initial = controller.nsToolbar.items.map(\.itemIdentifier)
        let omitted = [HomeToolbarItem.home, .history, .path, .sort, .filter, .cards, .recursive, .progress, .previews, .details, .inspector]
        #expect(initial == HomeToolbarItem.browserOrder.filter { !omitted.map(\.identifier).contains($0) })

        controller.show(sort: BrowserSort(key: .date, ascending: false), keys: [.name, .date])
        controller.show(filter: .folders, visible: true)
        showAllItems(controller)
        #expect(controller.nsToolbar.items.map(\.itemIdentifier) == HomeToolbarItem.browserOrder)
        func item(_ key: HomeToolbarItem) -> NSToolbarItem? {
            controller.nsToolbar.items.first { $0.itemIdentifier == key.identifier }
        }
        let cards = try #require(item(.cards) as? NSToolbarItemGroup)
        let history = try #require(item(.history) as? NSToolbarItemGroup)
        let sort = try #require(item(.sort)?.view as? NSSegmentedControl)
        let filter = try #require(item(.filter)?.view as? NSSegmentedControl)
        #expect(cards.selectedIndex == 2)
        #expect(history.subitems.map(\.isEnabled) == [false, true, true])
        #expect(sort.label(forSegment: 1) == "Date ↓" && sort.selectedSegment == 1)
        #expect(filter.selectedSegment == 1)
        #expect((item(.recursive) as? NSToolbarItemGroup)?.isSelected(at: 0) == true)

        showRecent(controller)
        #expect(cards.isHidden && history.isHidden)
        showAllItems(controller)
        #expect(item(.cards) === cards && !cards.isHidden)
        #expect(item(.history) === history && !history.isHidden)
        withExtendedLifetime(window) {}
    }

    @Test func previewSelectionSurvivesPageAndWindowChanges() throws {
        let controller = HomeToolbarController()
        let window = attach(controller)
        var clicks: [Int] = []
        controller.configurePreviews([("photo", "Posters", "Still"), ("film", "Strips", "Frames")],
                                     selected: 1) { clicks.append($0) }
        let item = try #require(controller.nsToolbar.items.first {
            $0.itemIdentifier == HomeToolbarItem.previews.identifier
        } as? NSToolbarItemGroup)
        #expect(item.selectedIndex == 1)
        #expect(item.subitems.map(\.toolTip) == ["Still", "Frames"])
        item.selectedIndex = 0
        let action = try #require(item.action)
        _ = NSApp.sendAction(action, to: item.target, from: item)
        #expect(clicks == [0])
        controller.show(controls: false)
        #expect(item.isHidden)
        controller.selectPreview(1)
        controller.show(controls: true)
        window.toolbar = nil
        window.toolbar = controller.nsToolbar
        #expect(!item.isHidden && item.selectedIndex == 1 && clicks == [0])
    }

    @Test func buildsTheBrowserLayout() {
        let controller = HomeToolbarController()
        showAllItems(controller)
        let window = attach(controller)
        #expect(controller.nsToolbar.items.map(\.itemIdentifier) == HomeToolbarItem.browserOrder)
        #expect(!controller.nsToolbar.allowsUserCustomization)
        withExtendedLifetime(window) {}
    }

    @Test func locationTextUpdatesInItsToolbarItem() {
        let controller = HomeToolbarController()
        showAllItems(controller)
        let window = attach(controller)
        controller.show(title: "Library")
        controller.show(subtitle: "16–19 Sep 2026")
        #expect(controller.windowTitle == "Library")
        #expect(controller.subtitleText == "16–19 Sep 2026")
        #expect(controller.nsToolbar.items[1].itemIdentifier == .toggleSidebar)
        #expect(controller.nsToolbar.items[6].itemIdentifier == HomeToolbarItem.title.identifier)   // after the buttons
        #expect(controller.nsToolbar.centeredItemIdentifiers == [HomeToolbarItem.filter.identifier])
        withExtendedLifetime(window) {}
    }

    /// The title takes the room up to its whole text and gives it back down to 150 pt before an item overflows.
    @available(macOS, deprecated: 12.0)
    @Test func titleItemIsFlexibleUpToItsText() {
        let controller = HomeToolbarController()
        let window = attach(controller)
        let item = controller.nsToolbar.items.first { $0.itemIdentifier == HomeToolbarItem.title.identifier }!
        controller.show(title: "a")
        #expect(item.minSize.width == 150 && item.maxSize.width == 150)
        controller.show(title: String(repeating: "A long folder name ", count: 8))
        #expect(item.minSize.width == 150)
        #expect(item.maxSize.width > 600)
        withExtendedLifetime(window) {}
    }

    @Test func everyItemHasALabelAndATip() {
        let controller = HomeToolbarController()
        showAllItems(controller)
        let window = attach(controller)
        let systemItems: Set<NSToolbarItem.Identifier> = [.toggleSidebar, .sidebarTrackingSeparator]
        let items = controller.nsToolbar.items.filter {
            $0.itemIdentifier != .flexibleSpace && !systemItems.contains($0.itemIdentifier)
        }
        #expect(items.count == HomeToolbarItem.allCases.count)
        for item in items {
            #expect(!item.label.isEmpty, "\(item.itemIdentifier.rawValue) has no label")
            #expect(item.toolTip?.isEmpty == false, "\(item.itemIdentifier.rawValue) has no tip")
        }
        withExtendedLifetime(window) {}
    }

    @Test func itemsCarryTheHidePriorities() {
        let controller = HomeToolbarController()
        showAllItems(controller)
        let window = attach(controller)
        for item in controller.nsToolbar.items where item.itemIdentifier != .flexibleSpace
            && item.itemIdentifier != .toggleSidebar && item.itemIdentifier != .sidebarTrackingSeparator {
            // `NSSearchToolbarItem` ignores a priority it is given and keeps 1001 (probed on macOS 26.7).
            if item.itemIdentifier == HomeToolbarItem.search.identifier { continue }
            let wanted = HomeToolbarItem.allCases.first { $0.identifier == item.itemIdentifier }!.priority
            #expect(item.visibilityPriority.rawValue == wanted, "\(item.itemIdentifier.rawValue)")
        }
        withExtendedLifetime(window) {}
    }

    @Test func filterGroupListsAndSelectsTheKinds() {
        let controller = HomeToolbarController()
        var kinds: [BrowserKindFilter] = []
        controller.onKind = { kinds.append($0) }
        #expect(controller.kindTitles == ["All", "Folders", "Photos"])
        controller.show(filter: .photos, visible: true)
        #expect(controller.kindSelection == 2)
        #expect(controller.isFilterControlVisible && controller.filterSelection == 2)
        controller.clickKind(1)
        #expect(controller.filterSelection == 1)
        #expect(kinds == [.folders])
    }

    @Test func pageFiltersReplaceTheKindFilter() {
        let controller = HomeToolbarController()
        var kinds: [BrowserKindFilter] = [], pages: [Int] = []
        controller.onKind = { kinds.append($0) }
        controller.onPageFilter = { pages.append($0) }
        controller.show(pageFilters: ["Scenes", "Images"], selected: 0)
        #expect(controller.kindTitles == ["Scenes", "Images"])
        #expect(controller.isFilterVisible)
        #expect(controller.kindSelection == 0)
        #expect(controller.isFilterControlVisible && controller.filterSelection == 0)
        controller.clickKind(1)
        #expect(pages == [1] && kinds.isEmpty)
        controller.show(pageFilters: ["Scenes", "Images", "Galleries"], selected: 2)
        #expect(controller.kindTitles == ["Scenes", "Images", "Galleries"])
        #expect(controller.kindSelection == 2)
        #expect(controller.filterSelection == 2)
        controller.show(pageFilters: [], selected: nil)
        #expect(controller.kindTitles == ["All", "Folders", "Photos"])
        controller.clickKind(0)
        #expect(kinds == [.all])
    }

    @Test func pageFiltersWorkOnceTheToolbarIsInAWindow() {
        let controller = HomeToolbarController()
        let window = attach(controller)
        let initial = controller.nsToolbar.items.map(\.itemIdentifier)
        controller.show(pageFilters: ["Scenes", "Images"], selected: 1)
        #expect(controller.kindTitles == ["Scenes", "Images"])
        #expect(controller.kindSelection == 1)
        #expect(controller.nsToolbar.items.map(\.itemIdentifier) == initial)
        withExtendedLifetime(window) {}
    }

    @Test func cardSwitchIsOnlyForFolders() {
        let controller = HomeToolbarController()
        controller.show(cardStyle: .list, visible: false)
        #expect(!controller.isCardSwitchVisible)
        controller.show(cardStyle: .list, visible: true)
        #expect(controller.isCardSwitchVisible)
        #expect(controller.cardSwitchSelection == 2)
        var styles: [CardStyle] = []
        controller.onCardStyle = { styles.append($0) }
        controller.clickCardStyle(1)
        #expect(styles == [.cards])
    }

    @Test func controlsOffOnAPage() {
        let controller = HomeToolbarController()
        controller.show(cardStyle: .posters, visible: true)
        controller.show(controls: false)
        #expect(!controller.isStyleVisible && !controller.isZoomVisible && !controller.isSearchVisible && !controller.isCardSwitchVisible)
        controller.show(controls: true)
        #expect(controller.isStyleVisible && controller.isZoomVisible && controller.isSearchVisible && controller.isCardSwitchVisible)
        controller.show(cardStyle: .posters, visible: false)
        controller.show(controls: false)
        controller.show(controls: true)
        #expect(!controller.isCardSwitchVisible)
    }

    @Test func historyAndZoomCallTheirCallbacks() {
        let controller = HomeToolbarController()
        var log: [String] = []
        controller.onBack = { log.append("back") }
        controller.onForward = { log.append("forward") }
        controller.onUp = { log.append("up") }
        controller.onZoom = { log.append($0 == .smallerSize ? "smaller" : $0 == .largerSize ? "larger" : "\($0)") }
        controller.onHome = { log.append("home") }
        controller.clickHistory(0)
        controller.clickHistory(1)
        controller.clickHistory(2)
        controller.clickZoom(0)
        controller.clickZoom(1)
        controller.clickHome()
        #expect(log == ["back", "forward", "up", "smaller", "larger", "home"])
    }

    /// The slider sends a size, and only a new one; showing a size moves it without sending.
    @Test func zoomSliderSendsItsSize() {
        let controller = HomeToolbarController()
        var sent: [HomeResize] = []
        controller.onZoom = { sent.append($0) }
        controller.show(cardSize: 160, range: 60...480)
        #expect(abs(controller.zoomSliderSize - 160) < 0.5)
        controller.dragZoomSlider(to: 200)
        controller.dragZoomSlider(to: 200.2)
        #expect(sent == [.to(200)])
    }

    @Test func upButtonFollowsTheLocation() throws {
        let controller = HomeToolbarController()
        let window = attach(controller)
        let history = try #require(controller.nsToolbar.items.first {
            $0.itemIdentifier == HomeToolbarItem.history.identifier
        } as? NSToolbarItemGroup)
        #expect(history.subitems.count == 3)
        let up = try #require(history.subitems.first { $0.label == "Up" })
        controller.show(path: [("Places", .places), ("a", .folder(a))], canBack: false, canForward: false, canUp: true)
        #expect(up.isEnabled)
        controller.show(path: [("Places", .places)], canBack: true, canForward: false, canUp: false)
        #expect(!up.isEnabled)
        withExtendedLifetime(window) {}
    }

    @Test func navigationFollowsThePath() {
        let controller = HomeToolbarController()
        controller.show(path: [("Places", .places), ("a", .folder(a))], canBack: true, canForward: false, canUp: true)
        #expect(controller.isNavVisible && controller.canBack && !controller.canForward)
        controller.show(title: "Recent")
        #expect(!controller.isNavVisible)
    }

    @Test func windowTextFollowsThePath() {
        let controller = HomeToolbarController()
        var texts: [(String, String)] = []
        controller.onWindowText = { texts.append(($0, $1)) }
        let zipped = "Trips \u{2215} 2025"
        controller.show(path: [("Photos", .folder(a)), (zipped, .folder(b))], canBack: false, canForward: false, canUp: true)
        controller.show(subtitle: "412 photos")
        #expect(texts.last?.0 == zipped && texts.last?.1 == "412 photos")
        #expect(controller.windowTitle.unicodeScalars.contains("\u{2215}"))
        controller.show(title: "Recent")
        #expect(texts.last?.0 == "Recent" && texts.last?.1 == "412 photos")
        controller.show(path: [("Emoji 🌅 مجلد", .folder(a))], canBack: false, canForward: false, canUp: false)
        #expect(texts.last?.0 == "Emoji 🌅 مجلد")
    }

    @Test func stateSurvivesDetach() {
        let controller = HomeToolbarController()
        showAllItems(controller)
        let window = attach(controller)
        controller.show(filter: .photos, visible: true)
        controller.show(cardStyle: .list, visible: true)
        controller.show(style: .square)
        controller.filterText = "sun"
        window.toolbar = nil
        window.toolbar = controller.nsToolbar
        #expect(controller.kindSelection == 2)
        #expect(controller.cardSwitchSelection == 2)
        #expect(controller.isCardSwitchVisible)
        #expect(controller.isStyleVisible)
        #expect(controller.filterText == "sun")
        #expect(controller.nsToolbar.items.map(\.itemIdentifier) == HomeToolbarItem.browserOrder)
    }

    @Test func twoControllersShareNothing() {
        let first = HomeToolbarController(), second = HomeToolbarController()
        showRecent(first)
        showRecent(second)
        let w1 = attach(first), w2 = attach(second)
        first.show(filter: .photos, visible: true)
        first.filterText = "x"
        showAllItems(first)
        #expect(first.nsToolbar.items.contains { $0.itemIdentifier == HomeToolbarItem.cards.identifier })
        #expect(!second.nsToolbar.items.contains { $0.itemIdentifier == HomeToolbarItem.cards.identifier })
        #expect(first.kindSelection == 2)
        #expect(second.kindSelection == 0 && second.filterText.isEmpty)
        withExtendedLifetime((w1, w2)) {}
    }

    /// The search field is as wide as Photos' (it would take all the room the window has left otherwise).
    @Test func searchFieldHasAFixedWidth() {
        let controller = HomeToolbarController()
        let window = attach(controller)
        let search = controller.nsToolbar.items.first { $0.itemIdentifier == HomeToolbarItem.search.identifier } as? NSSearchToolbarItem
        #expect(search?.preferredWidthForSearchField == 180)
        withExtendedLifetime(window) {}
    }

    @Test func searchTextAndEscape() {
        let controller = HomeToolbarController()
        var texts: [String] = [], ended = 0
        controller.onFilterText = { texts.append($0) }
        controller.onFilterEnd = { ended += 1 }
        let field = controller.searchField
        field.stringValue = "ab"
        controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        #expect(texts == ["ab"])
        let handled = controller.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        #expect(handled && field.stringValue.isEmpty)
        #expect(texts == ["ab", ""] && ended == 1)
        #expect(!controller.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
    }
}
