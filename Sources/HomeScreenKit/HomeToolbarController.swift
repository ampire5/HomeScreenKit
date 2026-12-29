import AppKit
import HomeChrome
import HomeScreenModel

/// The browser's toolbar as the window's `NSToolbar`.
/// Items are made on first use and kept: the app gives the toolbar to its window while Home shows and takes it
/// away while the viewer does, and what was chosen is still there when it comes back. A narrow window hides the items
/// by `HomeToolbarItem.priority`; the toolbar knows nothing of the window but `nsToolbar`.
@MainActor final class HomeToolbarController: NSObject, NSToolbarDelegate, NSMenuDelegate, NSSearchFieldDelegate {
    let nsToolbar: NSToolbar

    /// The house: back to the start page (the app decides which).
    var onHome: (() -> Void)? { didSet { setVisible(.home, onHome != nil) } }
    var onInspector: (() -> Void)? { didSet { setVisible(.inspector, onInspector != nil) } }
    @objc private func inspectorClicked() { onInspector?() }
    func showInspector(visible: Bool) {
        defer { gridChanged?() }
        inspectorVisible = visible
        items[.inspector]?.toolTip = visible ? "Hide Info (⌘I)" : "Show Info (⌘I)"
        items[.inspector]?.label = visible ? "Hide Info" : "Show Info"
    }
    var onBack: (() -> Void)?
    var onForward: (() -> Void)?
    var onUp: (() -> Void)?
    var onCrumb: ((BrowserLocation) -> Void)?
    /// A sort field chosen: the view decides the direction (`BrowserSortChoice`).
    var onSortKey: ((BrowserSort.Key) -> Void)?
    var onKind: ((BrowserKindFilter) -> Void)?
    /// An item of a page's filter (`show(pageFilters:)`).
    var onPageFilter: ((Int) -> Void)?
    var onZoom: ((HomeResize) -> Void)?
    var onStyle: ((GridStyle) -> Void)?
    /// A segment of the posters / cards / list switch: the view saves the choice and re-tiles.
    var onCardStyle: ((CardStyle) -> Void)?
    var onRecursive: (() -> Void)?
    @objc private func recursiveClicked(_ sender: NSToolbarItemGroup) { onRecursive?() }

    func showRecursive(available: Bool, active: Bool) {
        defer { gridChanged?() }
        recursiveActive = active
        setVisible(.recursive, available)
        guard let group = items[.recursive] as? NSToolbarItemGroup else { return }
        group.setSelected(active, at: 0)
        group.toolTip = active ? "Show this folder only" : "Include subfolders"
        group.subitems.first?.toolTip = group.toolTip
    }

    var onFilterText: ((String) -> Void)?
    /// Esc in the name field: it is cleared and the keys go back to the grid.
    var onFilterEnd: (() -> Void)?
    /// The path menu is opening: the view may start on the folders its submenus will list.
    var onPathMenu: (() -> Void)?
    /// The sibling menu of path item `i` is opening: the view fills it with the folders beside that crumb.
    var onSiblings: ((Int) -> Void)?
    /// The sibling menu closed: a reply still on its way is not wanted.
    var onSiblingsClosed: (() -> Void)?
    /// The window's title and subtitle: the folder's name (or a page's) and the line under it.
    var onWindowText: ((_ title: String, _ subtitle: String) -> Void)?

    private var items: [HomeToolbarItem: NSToolbarItem] = [:]
    private var visible: Set<HomeToolbarItem> = [.title, .history, .aspect, .filter, .sort, .zoom, .search]
    var gridChanged: (() -> Void)? {
        didSet { nsToolbar.centeredItemIdentifiers = [] }
    }
    func showsInGrid(_ item: HomeToolbarItem) -> Bool { visible.contains(item) }
    private var order: [NSToolbarItem.Identifier] {
        guard gridChanged != nil else { return HomeToolbarItem.browserOrder }
        return [.toggleSidebar, .sidebarTrackingSeparator, HomeToolbarItem.home.identifier,
                HomeToolbarItem.path.identifier, HomeToolbarItem.title.identifier, .flexibleSpace,
                HomeToolbarItem.progress.identifier, HomeToolbarItem.search.identifier]
    }
    private var hasInstalledItems = false
    private var inspectorVisible = false
    private var recursiveActive = false
    private(set) var canBack = true
    private(set) var canForward = true
    private var canUp = true
    private var cardStyle = CardStyle.posters
    private var searchText = ""
    private lazy var titleView = HomeToolbarTitleView()
    private lazy var filterControl: NSSegmentedControl = {
        let control = NSSegmentedControl()
        control.segmentStyle = .automatic
        control.trackingMode = .selectOne
        control.target = self
        control.action = #selector(filterSegmentClicked(_:))
        return control
    }()
    private lazy var sortControl: NSSegmentedControl = {
        let control = NSSegmentedControl()
        control.segmentStyle = .automatic
        control.trackingMode = .selectOne
        control.target = self
        control.action = #selector(sortSegmentClicked(_:))
        control.setAccessibilityLabel("Sort by")
        return control
    }()
    private(set) var crumbs: [(title: String, location: BrowserLocation)] = []
    private var pageFilterTitles: [String] = []
    private var selectedPageFilter: Int?
    private var selectedKindFilter = BrowserKindFilter.all
    /// The kind filter is wanted (a folder, not a page or the places); a page's filter takes its place while it has one.
    private var kindWanted = true
    private var controlsOn = true
    private var cardsWanted = false
    private var previewOptions: [(symbol: String, label: String, tip: String)] = []
    private var previewIndex = 0
    private var compactPreviews = false
    func fitPreviews(width: CGFloat) {
        // 512 pt with the sidebar open leaves 272 pt, too little for the expanded
        // segments alongside search and overflow. 720 pt fits the expanded group.
        let compact = width > 0 && width < 300
        guard compact != compactPreviews else { return }
        compactPreviews = compact
        (items[.previews] as? NSToolbarItemGroup)?.controlRepresentation = compact ? .collapsed : .expanded
    }

    var detailsMenu: NSMenu? {
        didSet {
            (items[.details] as? NSMenuToolbarItem)?.menu = detailsMenu ?? NSMenu()
            if items[.filter] != nil { updateFilterGroup() }
            showPreviews(previewsWanted)
        }
    }
    private var previewsWanted = false
    private var onPreviewMode: ((Int) -> Void)?

    func configurePreviews(_ options: [(symbol: String, label: String, tip: String)],
                           selected: Int, choose: @escaping (Int) -> Void) {
        guard options.indices.contains(selected), previewOptions.isEmpty else { return }
        previewOptions = options
        previewIndex = selected
        onPreviewMode = choose
        showPreviews(true)
    }

    func showPreviews(_ wanted: Bool) {
        previewsWanted = wanted
        setVisible(.details, controlsOn && wanted && detailsMenu != nil)
        setVisible(.previews, controlsOn && wanted && !previewOptions.isEmpty)
    }

    func selectPreview(_ index: Int) {
        defer { gridChanged?() }
        guard previewOptions.indices.contains(index) else { return }
        previewIndex = index
        (items[.previews] as? NSToolbarItemGroup)?.selectedIndex = index
    }

    @objc private func previewClicked(_ sender: NSToolbarItemGroup) {
        guard previewOptions.indices.contains(sender.selectedIndex) else { return }
        onPreviewMode?(sender.selectedIndex)
    }
    private var sort = BrowserSort.standard
    /// The sort fields of this location, in order; none: the source cannot be sorted.
    private var sortKeys: [BrowserSort.Key] = [.name, .date, .size]
    private var gridStyle = GridStyle.aspect
    /// The thumbnails' ring: the progress item's view, the ring alone (its text is the item's tip).
    var configureProgress: ((ThumbsProgressPill) -> Void)?
    private var progressView: ThumbsProgressPill?
    private var progressDetail: ThumbsProgressState?
    var progress: ThumbsProgressPill {
        if let progressView { return progressView }
        let view = ThumbsProgressPill()
        view.drawsBackdrop = false
        configureProgress?(view)
        view.show(progressState)
        view.showDetail(progressDetail)
        progressView = view
        return view
    }
    /// The state the ring shows while there is work.
    private(set) var progressState: ThumbsProgressState?
    /// The sibling menu that is open (or was last), and the folders it lists.
    private var siblingMenu: SiblingMenu?
    private var siblingLocations: [BrowserLocation] = []

    private static let ringTip = "Thumbnails"
    private static let keyTitles: [(BrowserSort.Key, String)] = [(.name, "Name"), (.date, "Date"), (.size, "Size")]

    /// The submenu of a crumb of the path pill: first the entry that goes to the crumb itself (a menu item with a submenu
    /// does nothing when it is chosen), then, after a divider, the folders beside it.
    private final class SiblingMenu: NSMenu {
        let crumb: Int
        /// The entries before the folders: open, divider.
        static let heading = 2
        init(crumb: Int, delegate: NSMenuDelegate) {
            self.crumb = crumb
            super.init(title: "")
            self.delegate = delegate
            autoenablesItems = false
        }
        required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    }

    private(set) var windowTitle = "" {
        didSet {
            guard items[.title] != nil, windowTitle != oldValue else { return }
            titleView.title = windowTitle
            fitTitleItem()
        }
    }
    private(set) var subtitleText = "" {
        didSet {
            guard items[.title] != nil, subtitleText != oldValue else { return }
            titleView.subtitle = subtitleText
            fitTitleItem()
        }
    }

    override init() {
        // AppKit broadcasts insertions to other toolbars with the same identifier. Each window
        // navigates independently and can have a different set of installed items.
        nsToolbar = NSToolbar(identifier: "home.browser.\(UUID().uuidString)")
        super.init()
        nsToolbar.delegate = self
        nsToolbar.displayMode = .iconOnly
        nsToolbar.allowsUserCustomization = false
        nsToolbar.autosavesConfiguration = false
        nsToolbar.centeredItemIdentifiers = [HomeToolbarItem.filter.identifier]   // the title's length does not move it
    }

    // MARK: Items

    /// AppKit requests the initial identifiers when the window takes the toolbar. Afterwards insert a
    /// newly needed item in the same order, and retain installed items across navigation and reattachment.
    private func setVisible(_ item: HomeToolbarItem, _ wanted: Bool) {
        guard visible.contains(item) != wanted else { return }
        if wanted { visible.insert(item) } else { visible.remove(item) }
        if gridChanged != nil && HomeGridTools.rowItems.contains(item) { gridChanged?(); return }
        guard hasInstalledItems else { return }
        let installed = nsToolbar.items.map(\.itemIdentifier)
        if installed.contains(item.identifier) {
            items[item]?.isHidden = !wanted
        } else if wanted {
            let index = order.prefix { $0 != item.identifier }.filter { installed.contains($0) }.count
            nsToolbar.insertItem(withItemIdentifier: item.identifier, at: index)
        }
    }

    private func retainedItem(_ item: HomeToolbarItem) -> NSToolbarItem {
        if let existing = items[item] { return existing }
        let result = make(item)
        items[item] = result
        if item != .search { result.visibilityPriority = .init(item.priority) }
        if item == .title { fitTitleItem() }
        return result
    }

    private func make(_ item: HomeToolbarItem) -> NSToolbarItem {
        let id = item.identifier
        switch item {
        case .title:
            let toolbarItem = NSToolbarItem(itemIdentifier: id)
            toolbarItem.label = "Location"
            toolbarItem.toolTip = "Current location"
            titleView.title = windowTitle
            titleView.subtitle = subtitleText
            toolbarItem.view = titleView
            toolbarItem.isBordered = false
            return toolbarItem
        case .home:
            return button(id, "house", label: "Start Page", tip: "Start Page (⇧⌘H)", action: #selector(homeClicked))
        case .history:
            let item = group(id, [("chevron.left", "Back", "Back"), ("chevron.right", "Forward", "Forward"),
                              ("arrow.up", "Up", "Enclosing Folder (⌘↑)")], mode: .momentary,
                         label: "Navigation", tip: "Back, Forward and Enclosing Folder", action: #selector(historyClicked(_:)))
            for (subitem, enabled) in zip(item.subitems, [canBack, canForward, canUp]) { subitem.isEnabled = enabled }
            return item
        case .path:
            let menu = NSMenuToolbarItem(itemIdentifier: id)
            menu.image = symbol("folder", "Path")
            menu.label = "Path"
            menu.toolTip = "The folder and the folders around it"
            menu.showsIndicator = true
            menu.menu = NSMenu()
            menu.menu.delegate = self
            menu.menu.autoenablesItems = false
            resetPathMenu(menu.menu)
            return menu
        case .aspect:
            return button(id, aspectSymbol, label: "Thumbnail shape", tip: aspectTip,
                          action: #selector(aspectClicked))
        case .recursive:
            let item = group(id, [("list.bullet.indent", "Include subfolders", "Include subfolders")],
                         mode: .selectAny, label: "Include subfolders", tip: "Include subfolders",
                         action: #selector(recursiveClicked(_:)))
            item.setSelected(recursiveActive, at: 0)
            item.toolTip = recursiveActive ? "Show this folder only" : "Include subfolders"
            item.subitems.first?.toolTip = item.toolTip
            return item
        case .filter:
            updateFilterGroup()
            let toolbarItem = NSToolbarItem(itemIdentifier: id)
            toolbarItem.label = "Filter"
            toolbarItem.toolTip = "Show all, folders or \(filesTitle.lowercased())"
            toolbarItem.view = filterControl
            return toolbarItem
        case .sort:
            updateSortControl()
            let toolbarItem = NSToolbarItem(itemIdentifier: id)
            toolbarItem.label = "Sort"
            toolbarItem.toolTip = "Sort by name, date or size; click the active one to reverse"
            toolbarItem.view = sortControl
            return toolbarItem
        case .zoom:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Card Size"
            item.toolTip = "Card size: − and + (⌘− ⌘=) go a size at a time, the slider a column"
            item.view = zoomView
            item.isBordered = true   // a capsule, as the items beside it
            return item
        case .progress:
            let ring = NSToolbarItem(itemIdentifier: id)
            ring.label = "Thumbnails"
            ring.toolTip = progressState?.text ?? Self.ringTip
            ring.isBordered = true
            progress.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([progress.widthAnchor.constraint(equalToConstant: ThumbsProgressPill.height),
                                         progress.heightAnchor.constraint(equalToConstant: ThumbsProgressPill.height)])
            ring.view = progress
            return ring
        case .details:
            let item = NSMenuToolbarItem(itemIdentifier: id)
            item.label = "Card Details"
            item.toolTip = "Names, metadata and duration"
            item.image = NSImage(systemSymbolName: "text.below.photo", accessibilityDescription: item.label)
            item.menu = detailsMenu ?? NSMenu()
            item.showsIndicator = true
            return item
        case .previews:
            let item = group(id, previewOptions, mode: .selectOne, label: "Video Cards",
                             tip: "Video Cards", action: #selector(previewClicked(_:)))
            item.controlRepresentation = compactPreviews ? .collapsed : .expanded
            item.selectedIndex = previewIndex
            return item
        case .cards:
            let item = group(id, [("square.grid.2x2", "Posters", "Folder posters (⌥⌘1)"), ("rectangle.grid.1x2", "Cards", "Folder cards (⌥⌘2)"),
                              ("list.bullet", "List", "Folder list (⌥⌘3)")], mode: .selectOne,
                         label: "Folders", tip: "Show folders as Posters, Cards or List", action: #selector(cardsClicked(_:)))
            item.selectedIndex = cardSwitchSelection ?? -1
            return item
        case .inspector:
            return button(id, "sidebar.right", label: inspectorVisible ? "Hide Info" : "Show Info", tip: inspectorVisible ? "Hide Info (⌘I)" : "Show Info (⌘I)", action: #selector(inspectorClicked))
        case .search:
            let search = NSSearchToolbarItem(itemIdentifier: id)
            search.label = "Filter"
            search.toolTip = "Filter by name (⌘F)"
            search.searchField.stringValue = searchText
            search.searchField.placeholderString = "Filter"
            search.preferredWidthForSearchField = 180
            search.searchField.sendsSearchStringImmediately = true
            search.searchField.delegate = self
            search.resignsFirstResponderWithCancel = true
            return search
        }
    }

    /// The location's name over its summary, as the title and subtitle of a Finder window: plain text on the toolbar, in
    /// the system's label colours, as wide as its text where the toolbar has the room; it gives way down to `minWidth`
    /// (cut at the tail) before any item goes to the overflow.
    @MainActor private final class HomeToolbarTitleView: NSView {
        private let titleLabel = NSTextField(labelWithString: "")
        private let subtitleLabel = NSTextField(labelWithString: "")
        static let minWidth: CGFloat = 150

        var title = "" {
            didSet {
                titleLabel.stringValue = title
                needsLayout = true
                invalidateIntrinsicContentSize()
            }
        }
        var subtitle = "" {
            didSet {
                subtitleLabel.stringValue = subtitle
                subtitleLabel.isHidden = subtitle.isEmpty
                needsLayout = true
                invalidateIntrinsicContentSize()
            }
        }

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.cornerRadius = 8
            layer?.cornerCurve = .continuous
            updatePlate()
            titleLabel.textColor = .labelColor
            titleLabel.font = .systemFont(ofSize: 14, weight: .medium)
            subtitleLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            subtitleLabel.textColor = .secondaryLabelColor
            for label in [titleLabel, subtitleLabel] {
                label.lineBreakMode = .byTruncatingTail
                label.maximumNumberOfLines = 1
                label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            }
            subtitleLabel.isHidden = true
            addSubview(titleLabel)
            addSubview(subtitleLabel)
        }

        override func layout() {
            super.layout()
            let width = max(0, bounds.width - 16)
            let titleHeight = titleLabel.intrinsicContentSize.height
            let subtitleHeight = subtitleLabel.isHidden ? 0 : subtitleLabel.intrinsicContentSize.height
            let y = ((bounds.height - titleHeight - subtitleHeight) / 2).rounded(.down)
            subtitleLabel.frame = NSRect(x: 8, y: y, width: width, height: subtitleHeight)
            titleLabel.frame = NSRect(x: 8, y: y + subtitleHeight, width: width, height: titleHeight)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updatePlate()
        }

        private func updatePlate() {
            // The native toolbar lets covers scroll beneath the location text.
            layer?.backgroundColor = Chrome.resolve(.windowBackgroundColor, in: self)
        }

        /// The whole text's width, with the stack's margins.
        var textWidth: CGFloat {
            let subtitleWidth = subtitleLabel.isHidden ? 0 : subtitleLabel.intrinsicContentSize.width
            return ceil(max(titleLabel.intrinsicContentSize.width, subtitleWidth)) + 16
        }

        override var intrinsicContentSize: NSSize {
            let titleSize = titleLabel.intrinsicContentSize
            let subtitleSize = subtitleLabel.isHidden ? .zero : subtitleLabel.intrinsicContentSize
            return NSSize(width: NSView.noIntrinsicMetric, height: titleSize.height + subtitleSize.height + 4)
        }
    }

    /// The title item is flexible, from `minWidth` up to its whole text: the toolbar gives it the room beside it and
    /// takes it back before an item goes to the overflow. A view's constraints do not do this (the toolbar sizes a view
    /// to its fitting size, measured 2026-10-26 on macOS 27), the item's own range does.
    private lazy var breadcrumb: NSPathControl = {
        let control = NSPathControl()
        control.pathStyle = .standard
        control.backgroundColor = .clear
        control.target = self
        control.action = #selector(openCrumb(_:))
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return control
    }()

    @objc private func openCrumb(_ sender: NSPathControl) {
        guard let clicked = sender.clickedPathItem, let i = sender.pathItems.firstIndex(of: clicked),
              crumbs.indices.contains(i) else { return }
        onCrumb?(crumbs[i].location)
    }

    private func fitTitleItem() {
        guard let item = items[.title] else { return }
        if gridChanged != nil && !crumbs.isEmpty {
            if breadcrumb.pathItems.map(\.title) != crumbs.map(\.title) {
                breadcrumb.pathItems = crumbs.map { crumb in
                    let part = NSPathControlItem()
                    part.title = crumb.title
                    return part
                }
            }
            if item.view !== breadcrumb { item.view = breadcrumb }
            item.minSize = NSSize(width: 96, height: 28)
            item.maxSize = NSSize(width: 16384, height: 28)
            return
        }
        if item.view !== titleView { item.view = titleView }
        let height = titleView.intrinsicContentSize.height
        item.minSize = NSSize(width: HomeToolbarTitleView.minWidth, height: height)
        item.maxSize = NSSize(width: max(HomeToolbarTitleView.minWidth, titleView.textWidth), height: height)
    }

    /// A toolbar icon: Lucide at the size of the toolbar's symbols, smaller for the zoom slider's ends.
    private func symbol(_ name: String, _ description: String, pointSize: CGFloat = 14) -> NSImage {
        Icons.symbol(name, pointSize: pointSize, description: description) ?? NSImage()
    }

    private func button(_ id: NSToolbarItem.Identifier, _ symbolName: String, label: String, tip: String,
                        action: Selector) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: id)
        item.image = symbol(symbolName, label)
        item.label = label
        item.toolTip = tip
        item.isBordered = true
        item.target = self
        item.action = action
        return item
    }

    /// Icon segments: `parts` are the symbol, the label and the tip of each.
    private func group(_ id: NSToolbarItem.Identifier, _ parts: [(symbol: String, label: String, tip: String)],
                       mode: NSToolbarItemGroup.SelectionMode, label: String, tip: String, action: Selector) -> NSToolbarItemGroup {
        let group = NSToolbarItemGroup(itemIdentifier: id, images: parts.map { symbol($0.symbol, $0.label) }, selectionMode: mode,
                                       labels: parts.map(\.label), target: self, action: action)
        group.controlRepresentation = .expanded
        group.label = label
        group.toolTip = tip
        for (subitem, part) in zip(group.subitems, parts) { subitem.toolTip = part.tip }
        if mode == .selectOne { group.selectedIndex = 0 }
        return group
    }

    private var pathMenu: NSMenu { (retainedItem(.path) as! NSMenuToolbarItem).menu }
    weak var embeddedSearch: NSSearchField?
    var onFocusEmbeddedSearch: (() -> Void)?
    var onNavigationChange: (() -> Void)?
    var searchField: NSSearchField { embeddedSearch ?? (retainedItem(.search) as! NSSearchToolbarItem).searchField }

    // MARK: NSToolbarDelegate

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        let omitted = Set(HomeToolbarItem.allCases.filter { !visible.contains($0) }.map(\.identifier))
        return order.filter { !omitted.contains($0) }
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { order }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let item = HomeToolbarItem.allCases.first(where: { $0.identifier == identifier }) else { return nil }
        if flag { hasInstalledItems = true }
        return retainedItem(item)
    }

    // MARK: Shown

    /// The files' segment (`FileStyle.heading`: Photos, Videos).
    var filesTitle = BrowserKindFilter.photos.title {
        didSet { if filesTitle != oldValue, items[.filter] != nil { updateFilterGroup() } }
    }

    var kindTitles: [String] {
        pageFilterTitles.isEmpty ? BrowserKindFilter.allCases.map { $0 == .photos ? filesTitle : $0.title } : pageFilterTitles
    }
    var kindSelection: Int? {
        if !pageFilterTitles.isEmpty { return selectedPageFilter }
        return BrowserKindFilter.allCases.firstIndex(of: selectedKindFilter)
    }
    var isFilterVisible: Bool { !pageFilterTitles.isEmpty || kindWanted }
    var isNavVisible: Bool { visible.contains(.history) }
    var isCardSwitchVisible: Bool { visible.contains(.cards) }
    var isAspectVisible: Bool { visible.contains(.aspect) }
    var isFilterControlVisible: Bool { visible.contains(.filter) }
    var filterSelection: Int? { kindSelection }
    var cardSwitchSelection: Int? { CardStyle.allCases.firstIndex(of: cardStyle) }
    var isZoomVisible: Bool { visible.contains(.zoom) }
    var isSearchVisible: Bool { visible.contains(.search) }
    var filterText: String {
        get { embeddedSearch?.stringValue ?? (items[.search] as? NSSearchToolbarItem)?.searchField.stringValue ?? searchText }
        set {
            searchText = newValue
            embeddedSearch?.stringValue = newValue
            (items[.search] as? NSSearchToolbarItem)?.searchField.stringValue = newValue
        }
    }

    func show(path: [(title: String, location: BrowserLocation)], canBack: Bool, canForward: Bool, canUp: Bool) {
        defer { gridChanged?() }
        self.canBack = canBack
        self.canForward = canForward
        self.canUp = canUp
        setVisible(.history, true)
        if let history = items[.history] as? NSToolbarItemGroup {
            for (subitem, enabled) in zip(history.subitems, [canBack, canForward, canUp]) { subitem.isEnabled = enabled }
        }
        crumbs = path
        windowTitle = path.last?.title ?? ""
        if gridChanged != nil { fitTitleItem() }
        setVisible(.path, !crumbs.isEmpty)
        if let item = items[.path] as? NSMenuToolbarItem { resetPathMenu(item.menu) }
        onNavigationChange?()
        reportWindowText()
    }

    /// A source's title in place of the path; ‹ › go until the next path.
    func show(title: String) {
        defer { gridChanged?() }
        setVisible(.history, false)
        crumbs = []
        windowTitle = title
        if gridChanged != nil { fitTitleItem() }
        setVisible(.path, false)
        if let item = items[.path] as? NSMenuToolbarItem { resetPathMenu(item.menu) }
        onNavigationChange?()
        reportWindowText()
    }

    func show(subtitle text: String) {
        subtitleText = text
        reportWindowText()
    }

    private func reportWindowText() { onWindowText?(windowTitle, subtitleText) }

    /// A page's filter (Stash: Scenes · Images · Galleries) in place of the kind filter; empty gives the kind filter back.
    func show(pageFilters titles: [String], selected: Int?) {
        guard pageFilterTitles != titles || selectedPageFilter != selected else { return }
        pageFilterTitles = titles
        selectedPageFilter = titles.isEmpty ? nil : selected
        updateFilterVisibility()
    }

    func show(filter: BrowserKindFilter, visible: Bool) {
        guard kindWanted != visible || selectedKindFilter != filter else { return }
        kindWanted = visible
        selectedKindFilter = filter
        updateFilterVisibility()
    }

    /// The card switch lit for `style`; shown only where there are folder cards (`visible`).
    func show(cardStyle style: CardStyle, visible: Bool) {
        defer { gridChanged?() }
        cardStyle = style
        (items[.cards] as? NSToolbarItemGroup)?.selectedIndex = cardSwitchSelection ?? -1
        cardsWanted = visible
        setVisible(.cards, controlsOn && visible)
    }

    /// The thumbnail-only controls are off on a page; the page's filter remains available.
    func show(controls: Bool) {
        controlsOn = controls
        for item in [HomeToolbarItem.zoom, .search, .aspect] { setVisible(item, controls) }
        setVisible(.cards, controls && cardsWanted)
        showPreviews(previewsWanted)
    }

    private func updateFilterVisibility() {
        defer { gridChanged?() }
        if items[.filter] != nil { updateFilterGroup() }
        setVisible(.filter, isFilterVisible)
    }

    /// The sort fields of the location; the active one is shown with its direction in its segment. None: not sortable.
    func show(sort: BrowserSort, keys: [BrowserSort.Key]) {
        defer { gridChanged?() }
        guard self.sort != sort || sortKeys != keys else { return }
        self.sort = sort
        sortKeys = keys
        if items[.sort] != nil { updateSortControl() }
        setVisible(.sort, !keys.isEmpty)
    }

    /// The thumbnails' shape, represented by the aspect-ratio button.
    func show(style: GridStyle) {
        defer { gridChanged?() }
        guard style != gridStyle else { return }
        gridStyle = style
        updateAspectItem()
    }

    var isProgressVisible: Bool { visible.contains(.progress) }

    /// The thumbnails' ring with `state`; nil hides it. The text is in the ring's tip.
    func show(progress state: ThumbsProgressState?) {
        progressState = state
        progressView?.show(state)
        setVisible(.progress, state != nil)
        items[.progress]?.toolTip = state?.text ?? Self.ringTip
    }

    /// The popover's counts, whether the ring is lit or not (nothing being prepared); nil: none for this folder yet.
    func show(progressDetail state: ThumbsProgressState?) {
        progressDetail = state
        progressView?.showDetail(state)
    }

    /// View › Thumbnails…: the progress popover with the current counts (zeros before any), from the ring when it shows,
    /// else from the top of the window (the ring is out, or a narrow window put it behind »). False without a window:
    /// `window` is the one that holds the toolbar, the ring's own when it is in one.
    @discardableResult func showProgressPopover(in window: NSWindow? = nil) -> Bool {
        if isProgressVisible, progress.window != nil {
            progress.openPopover(from: progress)
            return true
        }
        guard let content = (window ?? progress.window)?.contentView else { return false }
        let top = content.isFlipped ? content.bounds.minY : content.bounds.maxY
        progress.openPopover(from: content, rect: NSRect(x: content.bounds.midX - 1, y: top - 1, width: 2, height: 2),
                             edge: content.isFlipped ? .maxY : .minY)
        return true
    }

    func focusFilter() {
        if let onFocusEmbeddedSearch { onFocusEmbeddedSearch() }
        else { (items[.search] as? NSSearchToolbarItem)?.beginSearchInteraction() }
    }

    // MARK: Clicks

    func clickHome() { onHome?() }

    func clickHistory(_ i: Int) {
        if i == 0 { onBack?() } else if i == 1 { onForward?() } else if i == 2 { onUp?() }
    }

    func clickZoom(_ i: Int) {
        if i == 0 { onZoom?(.smallerSize) } else if i == 1 { onZoom?(.largerSize) }
    }

    func clickCardStyle(_ i: Int) {
        guard CardStyle.allCases.indices.contains(i) else { return }
        onCardStyle?(CardStyle.allCases[i])
    }

    /// Segment `i` of the sort control: another field takes its last direction, the active one reverses
    /// (`BrowserSortChoice`, the view's).
    func clickSort(_ i: Int) {
        guard sortKeys.indices.contains(i) else { return }
        onSortKey?(sortKeys[i])
    }

    func clickAction(_ i: Int) {
        guard i == 0, controlsOn else { return }
        onStyle?(gridStyle == .square ? .aspect : .square)
    }

    func clickKind(_ i: Int) {
        if !pageFilterTitles.isEmpty {
            guard pageFilterTitles.indices.contains(i) else { return }
            selectedPageFilter = i
            if items[.filter] != nil { filterControl.selectedSegment = i }
            onPageFilter?(i)
            return
        }
        guard BrowserKindFilter.allCases.indices.contains(i) else { return }
        selectedKindFilter = BrowserKindFilter.allCases[i]
        if items[.filter] != nil { filterControl.selectedSegment = i }
        onKind?(selectedKindFilter)
    }

    @objc private func homeClicked() { clickHome() }
    @objc private func aspectClicked() { clickAction(0) }
    @objc private func filterSegmentClicked(_ sender: NSSegmentedControl) { clickKind(sender.selectedSegment) }
    @objc private func sortSegmentClicked(_ sender: NSSegmentedControl) { clickSort(sender.selectedSegment) }
    @objc private func historyClicked(_ sender: NSToolbarItemGroup) { clickHistory(sender.selectedIndex) }
    @objc private func zoomButtonClicked(_ sender: NSButton) { clickZoom(sender.tag) }

    /// A drag re-tiles the grid at every whole point: 4.9 ms median, 12.8 ms at worst of main-thread CPU per step for
    /// 5000 photos in a 2400 pt window (debug build, Apple Silicon, 2026-10-26), within the 50 ms of a setting.
    @objc private func zoomSliderMoved(_ sender: NSSlider) {
        let size = exp(sender.doubleValue).rounded()
        guard size != shownCardSize else { return }
        shownCardSize = size
        onZoom?(.to(size))
    }

    /// − and + about a slider of the card size; the slider runs on a log scale, so each column is about as far as the
    /// next.
    private lazy var zoomView: NSView = {
        let minus = zoomButton("minus", "Smaller (⌘−)", tag: 0)
        let plus = zoomButton("plus", "Larger (⌘=)", tag: 1)
        if let cardSize { updateZoomSlider(size: cardSize.size, range: cardSize.range) }
        zoomSlider.controlSize = .small
        zoomSlider.isContinuous = true
        zoomSlider.target = self
        zoomSlider.action = #selector(zoomSliderMoved(_:))
        zoomSlider.setAccessibilityLabel("Card size")
        return ZoomControls(minus: minus, slider: zoomSlider, plus: plus)
    }()

    @MainActor private final class ZoomControls: NSView {
        private let preferredSize: NSSize
        init(minus: NSButton, slider: NSSlider, plus: NSButton) {
            let left = minus.intrinsicContentSize
            let right = plus.intrinsicContentSize
            let sliderHeight = slider.intrinsicContentSize.height
            let height = max(left.height, right.height, sliderHeight)
            preferredSize = NSSize(width: 16 + left.width + 4 + 96 + 4 + right.width, height: height)
            super.init(frame: NSRect(origin: .zero, size: preferredSize))
            let sliderX = 8 + left.width + 4
            minus.frame = NSRect(x: 8, y: (height - left.height) / 2, width: left.width, height: left.height)
            slider.frame = NSRect(x: sliderX, y: (height - sliderHeight) / 2, width: 96, height: sliderHeight)
            plus.frame = NSRect(x: sliderX + 100, y: (height - right.height) / 2, width: right.width, height: right.height)
            for control in [minus, slider, plus] { addSubview(control) }
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override var intrinsicContentSize: NSSize { preferredSize }
    }

    private lazy var zoomSlider = NSSlider()
    private var cardSize: (size: CGFloat, range: ClosedRange<CGFloat>)?
    /// The size the slider last showed or sent: a drag sends a size only when it changes.
    private var shownCardSize: CGFloat = 0

    private func zoomButton(_ symbolName: String, _ tip: String, tag: Int) -> NSButton {
        let button = NSButton(image: symbol(symbolName, tip, pointSize: 11), target: self, action: #selector(zoomButtonClicked(_:)))
        button.isBordered = false
        button.contentTintColor = .secondaryLabelColor
        button.tag = tag
        button.toolTip = tip
        return button
    }

    /// The slider at `size` within `range`.
    func show(cardSize size: CGFloat, range: ClosedRange<CGFloat>) {
        cardSize = (size, range)
        shownCardSize = size.rounded()
        if items[.zoom] != nil { updateZoomSlider(size: size, range: range) }
    }

    private func updateZoomSlider(size: CGFloat, range: ClosedRange<CGFloat>) {
        zoomSlider.minValue = log(range.lowerBound)
        zoomSlider.maxValue = log(range.upperBound)
        zoomSlider.doubleValue = log(size)
    }

    var zoomSliderSize: CGFloat {
        _ = retainedItem(.zoom)
        return exp(zoomSlider.doubleValue)
    }

    func dragZoomSlider(to size: CGFloat) {
        _ = retainedItem(.zoom)
        zoomSlider.doubleValue = log(size)
        zoomSliderMoved(zoomSlider)
    }
    @objc private func cardsClicked(_ sender: NSToolbarItemGroup) { clickCardStyle(sender.selectedIndex) }
    // MARK: Menus

    var isPathVisible: Bool { visible.contains(.path) }
    var isStyleVisible: Bool { controlsOn }
    var isSortVisible: Bool { visible.contains(.sort) }
    /// The sort segments' texts, the active one with its arrow; the segment lit.
    var sortSegmentTitles: [String] { sortKeys.map(sortLabel) }
    var sortSelection: Int? { sortKeys.firstIndex(of: sort.key) }
    /// The path menu keeps a placeholder until opened.
    var pathMenuTitles: [String] { pathMenu.items.dropFirst().map(\.title) }
    var pathMenuChecked: [Bool] { pathMenu.items.dropFirst().map { $0.state == .on } }
    var siblingTitles: [String] { siblingMenu?.items.dropFirst(SiblingMenu.heading).map(\.title) ?? [] }
    var siblingChecked: [Bool] { siblingMenu?.items.dropFirst(SiblingMenu.heading).map { $0.state == .on } ?? [] }

    /// What opening a menu does: AppKit asks the delegate to fill it first.
    func openPathMenu() { menuNeedsUpdate(pathMenu) }
    func clickPathItem(_ i: Int) { pathMenu.performActionForItem(at: i + 1) }
    /// The entry of path item `i`'s submenu that goes to the crumb itself.
    func clickPathOpen(_ i: Int) { pathMenu.items.dropFirst().dropFirst(i).first?.submenu?.performActionForItem(at: 0) }
    /// Whether choosing path item `i` itself goes to its folder (it has no submenu).
    func pathItemOpensItself(_ i: Int) -> Bool { pathMenu.items.dropFirst().dropFirst(i).first.map { $0.submenu == nil && $0.action != nil } ?? false }
    func hasSiblingMenu(atPathItem i: Int) -> Bool { pathMenu.items.dropFirst().dropFirst(i).first?.submenu is SiblingMenu }
    func closeSiblingMenu(atPathItem i: Int) {
        if let menu = pathMenu.items.dropFirst().dropFirst(i).first?.submenu { menuDidClose(menu) }
    }
    func openSiblingMenu(atPathItem i: Int) {
        if let menu = pathMenu.items.dropFirst().dropFirst(i).first?.submenu { menuNeedsUpdate(menu) }
    }

    /// Until the menu is first opened it holds one item: filling every menu of the window costs more than the window can
    /// spare (`NSPopUpButton` measures each item at about a millisecond), and most are never opened.
    private func resetPathMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(withTitle: "Path", action: nil, keyEquivalent: "")   // the button's own (`pathMenuTitles`)
    }

    private static let kindSymbols: [BrowserKindFilter: String] = [
        .all: "square.grid.2x2", .folders: "folder", .photos: "photo",
    ]

    private func updateFilterGroup() {
        let titles = kindTitles
        filterControl.segmentCount = titles.count
        for (index, title) in titles.enumerated() {
            filterControl.setLabel(title, forSegment: index)
            let width = ceil((title as NSString).size(withAttributes: [.font: filterControl.font ?? NSFont.systemFont(ofSize: 13)]).width + 32)
            // Leave room for the four video modes, details and card-size slider.
            let compact = detailsMenu != nil && selectedPageFilter == nil
            filterControl.setWidth(compact ? max(46, width - 10) : max(84, width), forSegment: index)
        }
        filterControl.selectedSegment = kindSelection ?? -1
    }

    /// One text segment per sort field of the location, each of one width so the arrow's coming and going does not move
    /// the others; the active one is lit and shows its direction.
    private func updateSortControl() {
        sortControl.segmentCount = sortKeys.count
        for (index, key) in sortKeys.enumerated() {
            sortControl.setLabel(sortLabel(key), forSegment: index)
            sortControl.setWidth(Self.sortSegmentWidth, forSegment: index)
        }
        sortControl.selectedSegment = sortKeys.firstIndex(of: sort.key) ?? -1
    }

    private static let sortSegmentWidth: CGFloat = 70

    private func sortLabel(_ key: BrowserSort.Key) -> String {
        let name = Self.keyTitles.first { $0.0 == key }?.1 ?? key.rawValue
        return key == sort.key ? name + (sort.ascending ? " ↑" : " ↓") : name
    }

    private var aspectTip: String { gridStyle == .square ? "Show original proportions" : "Show square thumbnails" }
    private var aspectSymbol: String {
        gridStyle == .square ? "rectangle.arrowtriangle.2.inward" : "rectangle.arrowtriangle.2.outward"
    }

    private func updateAspectItem() {
        guard let item = items[.aspect] else { return }
        item.toolTip = aspectTip
        item.image = symbol(aspectSymbol, aspectTip)
    }

    /// The folder and the folders above it, nearest first, the current one checked; each but the first place has the
    /// folders beside it in a submenu.
    private func fillPathMenu() {
        resetPathMenu(pathMenu)
        for index in crumbs.indices.reversed() {
            let crumb = crumbs[index]
            let item = pathMenu.addItem(withTitle: crumb.title, action: nil, keyEquivalent: "")
            item.tag = index
            item.state = index == crumbs.count - 1 ? .on : .off
            item.image = symbol(crumb.location == .places ? "externaldrive" : "folder", crumb.title)
            if index > 0 {
                item.submenu = makeSiblingMenu(for: index, title: crumb.title)
            } else {
                item.action = #selector(pathItemChosen(_:))
                item.target = self
            }
        }
    }

    private func makeSiblingMenu(for crumb: Int, title: String) -> SiblingMenu {
        let menu = SiblingMenu(crumb: crumb, delegate: self)
        let open = menu.addItem(withTitle: "Open “\(title)”", action: #selector(pathItemChosen(_:)), keyEquivalent: "")
        open.target = self
        open.tag = crumb
        menu.addItem(.separator())
        menu.addItem(withTitle: "Loading…", action: nil, keyEquivalent: "").isEnabled = false
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === pathMenu {
            fillPathMenu()
            onPathMenu?()
        } else if let sibling = menu as? SiblingMenu {
            siblingMenu = sibling
            onSiblings?(sibling.crumb)
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        // The chosen item's action comes after the close: the menu's items stay readable until the next one opens.
        if menu === siblingMenu { onSiblingsClosed?() }
    }

    @objc private func pathItemChosen(_ sender: NSMenuItem) {
        if crumbs.indices.contains(sender.tag) { onCrumb?(crumbs[sender.tag].location) }
    }

    // MARK: Sibling menus

    /// The submenu of crumb `i` at once: the folders when known, else one `Loading…` line.
    func showSiblings(_ entries: [(title: String, location: BrowserLocation, current: Bool)]?, at i: Int) {
        guard let menu = pathMenu.items.compactMap({ $0.submenu as? SiblingMenu }).first(where: { $0.crumb == i }) else { return }
        siblingMenu = menu
        fill(menu, entries)
    }

    /// The reply for the open menu.
    func updateSiblings(_ entries: [(title: String, location: BrowserLocation, current: Bool)]) {
        guard let menu = siblingMenu else { return }
        fill(menu, entries)
    }

    func chooseSibling(_ i: Int) {
        guard siblingLocations.indices.contains(i) else { return }
        let location = siblingLocations[i]
        pathMenu.cancelTracking()
        onCrumb?(location)
    }

    func closeSiblings() {
        guard siblingMenu != nil else { return }
        siblingMenu = nil
        onSiblingsClosed?()
    }

    private func fill(_ menu: NSMenu, _ entries: [(title: String, location: BrowserLocation, current: Bool)]?) {
        while menu.items.count > SiblingMenu.heading { menu.removeItem(at: menu.items.count - 1) }
        siblingLocations = entries?.map(\.location) ?? []
        guard let entries else {
            menu.addItem(withTitle: "Loading…", action: nil, keyEquivalent: "").isEnabled = false
            return
        }
        for (i, entry) in entries.enumerated() {
            let item = menu.addItem(withTitle: entry.title, action: #selector(siblingChosen(_:)), keyEquivalent: "")
            item.target = self
            item.tag = i
            item.state = entry.current ? .on : .off
        }
    }

    @objc private func siblingChosen(_ sender: NSMenuItem) { chooseSibling(sender.tag) }

    // MARK: Name field

    func controlTextDidChange(_ note: Notification) {
        onFilterText?(searchField.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        searchField.stringValue = ""
        onFilterText?("")
        onFilterEnd?()
        onNavigationChange?()
        return true
    }
}
