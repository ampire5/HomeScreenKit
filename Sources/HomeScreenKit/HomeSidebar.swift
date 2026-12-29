import AppKit
import HomeChrome
import HomeScreenModel

/// Home's sidebar: a native sidebar material with the app's sources, the places and the folder tree
/// under them, from a `SidebarTree`. A click on a row opens it in the browser, on its
/// triangle opens or closes it; ↑ ↓ ← → move the lit row as in Finder and Return opens it; Tab gives the keys back.
/// A row whose folders take long to list shows a small spinner where its count goes.
public final class HomeSidebar: NSView {
    public static var openInNewTabItem: HomeMenuItem { HomeFileTab.openMenuItem }
    /// The column the sidebar takes by default.
    static let width: CGFloat = 240
    /// How narrow and how wide it can be kept; shown, it is at most a third of the window (`HomeView.widestSidebar`).
    public static let widthRange: ClosedRange<CGFloat> = 180...1600
    /// The widest it may show in any window, however narrow.
    static let widestAlways: CGFloat = 400
    static let inset: CGFloat = 12
    // 32 pt rows and headings, with a shared symbol column and a neutral selection plate.
    static let rowHeight: CGFloat = 32
    static let indent: CGFloat = 12
    /// Compact indent: the step past the first three levels.
    static let deepIndent: CGFloat = 8

    /// A row's indent at `depth`: compact, the levels past the third step less (and show guides), so deep trees fit.
    static func offset(depth: Int, compact: Bool) -> CGFloat {
        guard compact else { return CGFloat(depth) * indent }
        return CGFloat(min(depth, 3)) * indent + CGFloat(max(0, depth - 3)) * deepIndent
    }

    /// Compact indent with guides (`home-sidebar-indent=compact`), or the same step at every level.
    public var compactIndent = true {
        didSet { if compactIndent != oldValue { rebuild() } }
    }
    private static let top: CGFloat = 4

    var pilotActive = false {
        didSet {
            guard oldValue != pilotActive else { return }
            alphaValue = pilotActive ? 0 : 1
            if pilotActive {
                for task in slowTimers.values { task.cancel() }
                slowTimers.removeAll()
                slow.removeAll()
                searchTask?.cancel()
                searchTask = nil
            } else {
                if isSearching { refreshSearch() }
                rebuild()
            }
        }
    }

    var pilotCount: Int { sidebarPresentation.count }
    var pilotCurrent: Int { sidebarPresentation.currentLine ?? -1 }

    func pilotAncestors(of line: Int) -> [[String: Any]] {
        sidebarPresentation.ancestors(of: line).map { ["i": $0.index, "name": $0.name] }
    }

    func pilotRows(start: Int, count: Int) -> [[String: Any]] {
        sidebarPresentation.rows(start: start, count: count).map { row in
            var values: [String: Any] = [
                "i": row.index, "current": row.isCurrent, "name": row.name, "depth": row.depth,
                "expanded": row.isExpanded, "expandable": row.isExpandable, "subtitle": row.subtitle,
                "kind": row.kind.rawValue,
            ]
            if row.kind != .section {
                values["dimmed"] = row.isDimmed
                values["loading"] = row.isLoading
            }
            return values
        }
    }

    func pilotAction(_ action: String, index: Int) {
        switch action {
        case "reveal": locateFolder(nil); return
        case "openFolder": openFolder(nil); return
        case "fold": foldFolders(nil); return
        case "hide": hideSidebar(nil); return
        default: break
        }
        guard let line = sidebarPresentation.line(at: index) else { return }
        switch line {
        case .heading(let section, _, _):
            guard action == "open" || action == "toggle" else { return }
            followsCurrent = false
            onToggleSection?(section)
        case .row(let row, _, let expanded, _):
            let root = sidebarPresentation.root(at: index)
            switch action {
            case "toggle": toggle(row, expanded: expanded)
            case "open":
                guard !row.isDimmed || root?.sectionID != HomeSidebarSection.favoritesID else { return }
                open(row, under: root)
            case "newTab":
                guard canOpenInNewTab?(row) == true else { return }
                openInNewTab(row)
            default: break
            }
        }
    }

    func pilotSearchFolders(_ query: String, order: FolderSearchOrder = .rank, ascending: Bool = true) async -> [URL] {
        let snapshot = sidebarPresentation
        let search = Task.detached(priority: .userInitiated) {
            snapshot.searchFolders(query, order: order, ascending: ascending)
        }
        let urls = await withTaskCancellationHandler { await search.value } onCancel: { search.cancel() }
        return Task.isCancelled ? [] : urls
    }

    /// A host may supply its own source menu, including pages outside the folder tree.
    public var sourceTitle: ((BrowserLocation) -> String?)?
    public var onPresentSources: ((NSView, NSPoint) -> Void)?
    public var onOpen: ((BrowserLocation) -> Void)?
    public var canOpenInNewTab: ((HomeSidebarRow) -> Bool)?
    public var onChooseRoot: ((SidebarTree.Root?) -> Void)?
    public var onMoveFavorite: ((URL, URL?) -> Void)?
    public var onExpand: ((URL) -> Void)?
    public var onCollapse: ((URL) -> Void)?
    public var onToggleSection: ((String) -> Void)?
    public var onLocateFolder: (() -> Void)?
    public var onFoldFolders: (() -> Void)?
    public var onToggleVisibility: (() -> Void)?
    public var onOpenFolder: (() -> Void)? { didSet { openFolderButton.isHidden = !searchEnabled || onOpenFolder == nil } }

    public var currentLocation: BrowserLocation = .places {
        didSet { if searchEnabled { updateSourceButton() } }
    }
    /// Tab: the keys go back to the grid.
    public var onEndKeys: (() -> Void)?
    /// A click on a row: the keys stay with (or go to) the browser.
    public var onClickKeys: (() -> Void)?
    /// A row's context menu (`HomeSource.sidebarMenu(for:)`); none, or no items: no menu.
    public var menuItems: ((HomeSidebarRow) -> [HomeMenuItem])?
    /// An item of a row's menu was chosen.
    public var onMenu: ((String, HomeSidebarRow) -> Void)?
    /// How long a row lists before its spinner shows.
    var slowAfter: Duration = .milliseconds(300)
    public var contentTopInset = HomeBrowserView.defaultTopInset {
        didSet { if contentTopInset != oldValue { needsLayout = true } }
    }

    var tree: SidebarTree {
        get { sidebarPresentation.tree }
        set { install(SidebarPresentation(tree: newValue, searchEnabled: searchEnabled)) }
    }

    private func updateTreePresentation() {
        install(SidebarPresentation(tree: tree, searchEnabled: searchEnabled))
    }

    public func install(_ next: SidebarPresentation) {
        sidebarPresentation = next
        if isSearching, !searchesGlobally { refreshSearch() }
        if searchEnabled {
            updateBranchStrip()
            updateSourceButton()
        }
        let current = sidebarPresentation.currentLine
        let currentID = current.flatMap(rowID)
        if currentID != followedID {
            // The browser moved: the light follows it, into view after the layout.
            followedID = currentID
            selectedID = currentID
            followsCurrent = true
            if current != nil { revealsSelected = true }
        }
        // The row the arrows lit stays lit when rows come or go around it (a folder opened, a reply); the current
        // one is kept in view only while the replies of its path come, not when the user opens a folder above it.
        let line = selectedID.flatMap(line(of:)) ?? current
        if line != nil, line != selected, selectedID == currentID, followsCurrent { revealsSelected = true }
        selected = line
        rebuild()
    }

    /// The lit row by its id: lines move as folders open and replies fill in.
    private struct RowIdentity: Equatable {
        let id: String
        let root: SidebarTree.Root?
    }
    private var selectedID: RowIdentity?
    /// The current row's id as last followed.
    private var followedID: RowIdentity?
    /// The browser moved and the user has not opened or closed a folder since: the current row is kept in view as
    /// the rows above it fill in.
    private var followsCurrent = false

    private func rowID(at line: Int) -> RowIdentity? {
        guard sidebarPresentation.lines.indices.contains(line),
              case .row(let row, _, _, _) = sidebarPresentation.lines[line] else { return nil }
        return RowIdentity(id: row.id, root: sidebarPresentation.roots[line])
    }

    private func line(of id: RowIdentity) -> Int? {
        return sidebarPresentation.lines.indices.first { index in
            guard case .row(let row, _, _, _) = sidebarPresentation.lines[index], row.id == id.id else { return false }
            return sidebarPresentation.roots[index] == id.root
        }
    }
    private var revealsSelected = false

    private let scroll = NSScrollView()
    private let document = FlippedView()
    private typealias Presentation = (lines: [SidebarTree.Line], roots: [SidebarTree.Root?], currentLine: Int?)
    private(set) var sidebarPresentation = SidebarPresentation(tree: SidebarTree(sections: []))
    private var branchParent: Int?
    private var isPresentationSuspended = false
    private var suspendedScroll: NSPoint?
    private weak var suspendedFocus: NSView?
    private var suspendedTextSelection: NSRange?
    private var resumesSearch = false
    private var searchPresentation: Presentation?
    private var presentation: Presentation {
        searchPresentation ?? (sidebarPresentation.lines, sidebarPresentation.roots, sidebarPresentation.currentLine)
    }
    private var lines: [SidebarTree.Line] { presentation.lines }

    public var searchEnabled = false {
        didSet {
            guard searchEnabled != oldValue else { return }
            if !searchEnabled { endSearch(restoreFocus: true) }
            applyMissionSidebarAppearance()
            updateTreePresentation()
        }
    }
    public var globalSearch: (@MainActor (String) async throws -> [URL])? {
        didSet { updateSearchControls() }
    }
    public var indexedFolders: SidebarSearch.FolderLookup? {
        didSet { updateSearchControls() }
    }
    /// Optional indexed lookup with the user-selected field and direction.
    public var sortedGlobalSearch: SidebarSearch.IndexedLookup? {
        didSet { updateSearchControls() }
    }
    /// Show sort controls while a query is active. Existing hosts retain their default search order.
    public var searchSortEnabled = false {
        didSet { updateSearchControls() }
    }
    private var hasGlobalSearch: Bool { indexedFolders != nil || sortedGlobalSearch != nil || globalSearch != nil }
    private var localOrder: FolderSearchOrder = .rank
    private var localAscending = true
    private var indexedOrder: SidebarSearch.IndexedSortField = .name
    private var indexedAscending = true
    private var searchesGlobally = false
    private typealias SearchRow = (row: HomeSidebarRow, root: SidebarTree.Root?)
    private let sourceButton = SidebarChromeButton()
    private let locateButton = SidebarChromeButton()
    private let searchBackButton = SidebarChromeButton()
    private let branchMenuButton = SidebarChromeButton()
    private let branchParentButton = SidebarChromeButton()
    private let branchHint = NSTextField(labelWithString: "Folders and Drives")
    private let branchRule = NSBox()
    private let scopeControl = NSSegmentedControl()
    private let searchOrderControl = NSSegmentedControl()
    private let scopeHint = NSTextField(labelWithString: "")
    private let openFolderButton = SidebarChromeButton()
    private let foldButton = SidebarChromeButton()
    private let hideButton = SidebarChromeButton()
    private let footerRule = NSBox()
    private let searchField = SidebarSearchField()
    private var visibleRowHeight: CGFloat { searchEnabled ? (isSearching ? 36 : 34) : Self.rowHeight }
    private let searchStatus = NSTextField(wrappingLabelWithString: "")
    private var searchScroll: NSPoint?
    private weak var searchPreviousResponder: NSResponder?
    private var searchScope: [URL] = []
    private var searchSelection: Int?
    private var chosenMatch: BrowserLocation?
    private var searchTask: Task<Void, Never>?
    private var searchIsPending = false
    public var isSearching: Bool { searchScroll != nil }
    public var hasSearchFocus: Bool {
        guard let responder = window?.firstResponder else { return false }
        return responder === searchField || responder === searchField.currentEditor()
    }
    private var lineViews: [Int: SidebarLineView] = [:]
    private var laidOutRows: Range<Int> = 0..<0
    private static let favoriteDragType = NSPasteboard.PasteboardType("org.homescreenkit.favorite-folder")
    private var favoritePress: (event: NSEvent, folder: URL, line: Int)?
    private var draggedFavorite: URL?
    private let dropIndicator = NSBox()
    /// The lit row: the current one, or where the arrows moved.
    private var selected: Int?
    /// Folders listing for longer than `slowAfter`, by path.
    private var slow: Set<String> = []
    private var slowTimers: [String: Task<Void, Never>] = [:]

    public init() {
        super.init(frame: .zero)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = document
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        addSubview(scroll)   // on the material the split view's sidebar item gives
        searchField.placeholderString = "Find folders　/"
        searchField.toolTip = "Search known folders in visible branches (/)"
        searchField.setAccessibilityLabel("Find folders")
        searchField.setAccessibilityHelp("Search known folders in visible branches")
        searchField.delegate = self
        searchField.isHidden = true
        searchField.onClick = { [weak self] in self?.beginSearch() }
        addSubview(searchField)
        searchStatus.font = .systemFont(ofSize: 11)
        searchStatus.textColor = .secondaryLabelColor
        searchStatus.isHidden = true
        addSubview(searchStatus)
        setupMissionSidebar()
        registerForDraggedTypes([Self.favoriteDragType])
        dropIndicator.boxType = .custom
        dropIndicator.borderType = .noBorder
        dropIndicator.fillColor = .controlAccentColor
        dropIndicator.isHidden = true
        document.addSubview(dropIndicator)
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { !pilotActive }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        pilotActive ? nil : super.hitTest(point)
    }

    public override func accessibilityChildren() -> [Any]? {
        pilotActive ? [] : super.accessibilityChildren()
    }

    private func setupMissionSidebar() {
        sourceButton.target = self
        sourceButton.action = #selector(showSources)
        sourceButton.chevron = true
        sourceButton.capsule = true
        sourceButton.setAccessibilityHelp("Choose a sidebar source")
        locateButton.configure(icon: "scope", label: "Show Current Folder", showsTitle: false)
        locateButton.target = self
        locateButton.action = #selector(locateFolder)
        searchBackButton.configure(icon: "chevron.left", label: "Back to Folders", showsTitle: false)
        searchBackButton.target = self
        searchBackButton.action = #selector(closeSearch)
        branchMenuButton.configure(icon: "ellipsis", label: "Show Folder Path", showsTitle: false)
        branchMenuButton.target = self
        branchMenuButton.action = #selector(showBranchMenu)
        branchParentButton.target = self
        branchParentButton.action = #selector(scrollToBranchParent)
        scopeControl.segmentCount = 2
        scopeControl.setLabel("In Branch", forSegment: 0)
        scopeControl.setLabel("Everything", forSegment: 1)
        scopeControl.trackingMode = .selectOne
        scopeControl.segmentDistribution = .fillEqually
        scopeControl.target = self
        scopeControl.action = #selector(changeScope)
        scopeControl.setAccessibilityLabel("Folder Search Scope")
        searchOrderControl.segmentCount = 3
        searchOrderControl.trackingMode = .selectOne
        searchOrderControl.segmentDistribution = .fillEqually
        searchOrderControl.target = self
        searchOrderControl.action = #selector(changeSearchOrder)
        searchOrderControl.setAccessibilityLabel("Sort Folders")
        for label in [branchHint, scopeHint] {
            label.font = .systemFont(ofSize: 11)
            label.textColor = MissionSidebarPalette.muted
            label.lineBreakMode = .byTruncatingHead
        }
        openFolderButton.configure(icon: "folder.badge.plus", label: "Add Folder…")
        openFolderButton.target = self
        openFolderButton.action = #selector(openFolder)
        foldButton.configure(icon: "chevron.up.chevron.down", label: "Collapse Folder Branches", showsTitle: false)
        foldButton.target = self
        foldButton.action = #selector(foldFolders)
        hideButton.configure(icon: "sidebar.left", label: "Hide Sidebar", showsTitle: false)
        hideButton.target = self
        hideButton.action = #selector(hideSidebar)

        for rule in [footerRule, branchRule] {
            rule.boxType = .custom
            rule.borderType = .noBorder
            rule.fillColor = MissionSidebarPalette.rule
        }
        let controls: [NSView] = [sourceButton, locateButton, openFolderButton, foldButton, hideButton, footerRule,
                                  searchBackButton, branchMenuButton, branchParentButton, branchHint, branchRule,
                                  scopeControl, scopeHint, searchOrderControl]
        for subview in controls {
            subview.isHidden = true
            addSubview(subview)
        }
    }

    private func applyMissionSidebarAppearance() {
        if searchEnabled { Chrome.Palette.overMedia.apply(to: self) } else { appearance = nil }
        wantsLayer = searchEnabled
        layer?.backgroundColor = searchEnabled ? MissionSidebarPalette.background.cgColor : nil
        searchField.isHidden = !searchEnabled
        searchField.font = .systemFont(ofSize: 13)
        searchField.textColor = MissionSidebarPalette.text
        // Preserve NSSearchFieldCell's native search and clear button insets,
        // including the editable text area and the rounded focus ring.
        searchField.isBezeled = true
        searchField.bezelStyle = .roundedBezel
        searchField.drawsBackground = true
        searchField.backgroundColor = MissionSidebarPalette.field
        searchField.focusRingType = .default
        searchStatus.textColor = MissionSidebarPalette.muted
        dropIndicator.fillColor = searchEnabled ? MissionSidebarPalette.activeText : .controlAccentColor
        sourceButton.isHidden = !searchEnabled
        locateButton.isHidden = !searchEnabled
        openFolderButton.isHidden = !searchEnabled || onOpenFolder == nil
        foldButton.isHidden = !searchEnabled
        hideButton.isHidden = !searchEnabled
        footerRule.isHidden = !searchEnabled
        updateSearchControls()
        updateBranchStrip()
        needsLayout = true
    }

    private var showsBranchStrip: Bool {
        guard searchEnabled, !isSearching else { return false }
        if case .source = currentLocation { return false }
        return true
    }

    private func updateBranchStrip() {
        guard !pilotActive else { return }
        let showsStrip = showsBranchStrip
        let first = min(sidebarPresentation.lines.count, max(0,
            Int(floor((scroll.documentVisibleRect.minY + 8 - Self.top) / visibleRowHeight))))
        let parent = showsStrip ? sidebarPresentation.parentIndex(of: first) : nil
        branchParent = parent
        if branchRule.isHidden == showsStrip { branchRule.isHidden = !showsStrip }
        let hidesHint = !showsStrip || parent != nil
        if branchHint.isHidden != hidesHint { branchHint.isHidden = hidesHint }
        if branchMenuButton.isHidden != (parent == nil) { branchMenuButton.isHidden = parent == nil }
        if branchParentButton.isHidden != (parent == nil) { branchParentButton.isHidden = parent == nil }
        if let parent, case .row(let row, _, _, _) = sidebarPresentation.lines[parent] {
            branchParentButton.configure(icon: "chevron.left", label: row.title)
            let hint = row.locationHint ?? row.title
            if branchParentButton.toolTip != hint { branchParentButton.toolTip = hint }
        }
    }

    @objc private func showBranchMenu(_ sender: Any?) {
        guard let branchParent else { return }
        var indices: [Int] = []
        var ancestor: Int? = branchParent
        while let index = ancestor {
            indices.append(index)
            ancestor = sidebarPresentation.parentIndex(of: index)
        }
        let menu = NSMenu(title: "Folder Path")
        for index in indices.reversed() {
            guard let identity = rowID(at: index),
                  case .row(let row, let depth, _, _) = sidebarPresentation.lines[index] else { continue }
            HomeMenuAction.add(row.title, to: menu) { [weak self] in
                guard let self, let current = self.line(of: identity) else { return }
                self.scrollToBranch(current)
            }
            menu.items.last?.indentationLevel = min(depth, 8)
            menu.items.last?.image = Icons.symbol(row.symbol, pointSize: 12)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: branchMenuButton.frame.minX, y: branchRule.frame.maxY), in: self)
    }

    @objc private func scrollToBranchParent(_ sender: Any?) {
        if let branchParent { scrollToBranch(branchParent) }
    }

    private func scrollToBranch(_ index: Int) {
        guard sidebarPresentation.lines.indices.contains(index) else { return }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: frame(of: index).minY - Self.top))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func updateSearchControls() {
        searchBackButton.isHidden = !isSearching
        scopeControl.isHidden = !isSearching || !hasGlobalSearch
        updateSearchOrderControl()
        scopeControl.selectedSegment = searchesGlobally ? 1 : 0
        scopeHint.isHidden = !isSearching
        scopeHint.stringValue = if searchesGlobally { "Indexed folders" }
            else if searchScope.count == 1 { searchScope[0].path }
            else if searchScope.isEmpty { "Known folders" }
            else { "Visible branches (\(searchScope.count))" }
        updateBranchStrip()
        needsLayout = true
    }

    private func updateSearchOrderControl() {
        let hasQuery = !searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let showsOrder = searchSortEnabled && isSearching && hasQuery && (!searchesGlobally || sortedGlobalSearch != nil || indexedFolders != nil)
        searchOrderControl.isHidden = !showsOrder
        guard showsOrder else { return }
        let selected: Int
        let ascending: Bool
        let labels: [String]
        if searchesGlobally {
            selected = switch indexedOrder {
            case .name: 0
            case .path: 1
            case .dateModified: 2
            case .size: 3
            }
            ascending = indexedAscending
            labels = ["Name", "Path", "Date", "Size"]
        } else {
            selected = switch localOrder {
            case .rank: 0
            case .name: 1
            case .path: 2
            }
            ascending = localAscending
            labels = ["Best", "Name", "Path"]
        }
        if searchOrderControl.segmentCount != labels.count { searchOrderControl.segmentCount = labels.count }
        searchOrderControl.controlSize = searchesGlobally ? .small : .regular
        let compact = searchesGlobally && bounds.width < 234
        for (index, label) in labels.enumerated() {
            let directional = searchesGlobally || index != 0
            let suffix = index == selected && directional ? (ascending ? " ↑" : " ↓") : ""
            let help = searchesGlobally && index == 2 ? "Date Modified" : label
            let icon = compact ? NSImage(systemSymbolName: ["textformat", "folder", "calendar", "internaldrive"][index],
                                         accessibilityDescription: help) : nil
            searchOrderControl.setImage(icon, forSegment: index)
            searchOrderControl.setLabel((icon == nil ? label : "") + suffix, forSegment: index)
            searchOrderControl.setToolTip(help + suffix, forSegment: index)
        }
        searchOrderControl.selectedSegment = selected
    }

    @objc private func changeSearchOrder(_ sender: NSSegmentedControl) {
        let index = sender.selectedSegment
        guard (0..<(searchesGlobally ? 4 : 3)).contains(index) else { return }
        if searchesGlobally {
            let next: SidebarSearch.IndexedSortField = [.name, .path, .dateModified, .size][index]
            indexedAscending = next == indexedOrder ? !indexedAscending : next != .dateModified && next != .size
            indexedOrder = next
        } else {
            let next: FolderSearchOrder = [.rank, .name, .path][index]
            guard next != .rank || localOrder != .rank else { return }
            localAscending = next == localOrder ? !localAscending : true
            localOrder = next
        }
        refreshSearch(keepingChoice: true)
    }

    @objc private func changeScope(_ sender: NSSegmentedControl) {
        _ = focusSearch(global: sender.selectedSegment == 1)
    }

    @objc private func closeSearch(_ sender: Any?) {
        endSearch(restoreFocus: true)
    }

    private func updateSourceButton() {
        defer { updateBranchStrip(); needsLayout = true }
        if case .source(let id) = currentLocation {
            let source = sidebarPresentation.sourceRows.first { $0.location == .source(id) }
            sourceButton.configure(icon: source?.symbol ?? "rectangle.stack", label: source?.title ?? sourceTitle?(currentLocation) ?? "Library")
        } else {
            sourceButton.configure(icon: "folder", label: "Files")
        }
    }

    @objc private func showSources(_ sender: Any?) {
        presentSources(in: self, at: NSPoint(x: sourceButton.frame.minX, y: sourceButton.frame.maxY + 2))
    }

    public func presentSources(in view: NSView, at point: NSPoint) {
        if let onPresentSources {
            endSearch(restoreFocus: true)
            onPresentSources(view, point)
            return
        }
        let menu = NSMenu(title: "Sources")
        HomeMenuAction.add("Files", to: menu) { [weak self] in
            guard let self else { return }
            self.endSearch(restoreFocus: true)
            self.onClickKeys?()
            self.onChooseRoot?(nil)
            self.onOpen?(.places)
        }
        menu.items.first?.image = Icons.symbol("folder", pointSize: 12)
        switch currentLocation {
        case .folder, .places: menu.items.first?.state = .on
        case .source: break
        }
        if !sidebarPresentation.sourceRows.isEmpty { menu.addItem(.separator()) }
        for source in sidebarPresentation.sourceRows {
            HomeMenuAction.add(source.title, to: menu) { [weak self] in
                guard let self else { return }
                self.onClickKeys?()
                self.open(source, under: nil)
            }
            let fallback = source.symbol == "photo.badge.magnifyingglass" ? "globe" : "photo"
            menu.items.last?.image = Icons.symbol(source.symbol, pointSize: 12)
                ?? Icons.symbol(fallback, pointSize: 12)
                ?? NSImage(systemSymbolName: fallback, accessibilityDescription: source.title)
            if source.location == currentLocation { menu.items.last?.state = .on }
        }
        menu.popUp(positioning: nil, at: point, in: view)
    }

    @objc private func locateFolder(_ sender: Any?) {
        endSearch(restoreFocus: true)
        onLocateFolder?()
    }

    @objc private func openFolder(_ sender: Any?) {
        endSearch(restoreFocus: true)
        onOpenFolder?()
    }

    @objc private func foldFolders(_ sender: Any?) {
        endSearch(restoreFocus: true)
        onFoldFolders?()
    }

    @objc private func hideSidebar(_ sender: Any?) { onToggleVisibility?() }

    public func revealCurrentFolder() {
        guard let current = sidebarPresentation.currentLine else { return }
        light(current)
    }

    /// An arrow over the sidebar, as over the browser: its lines take no hits, so nothing under the pointer would put
    /// back the arrow, and the divider's ↔ stayed over the list after the pointer crossed it.
    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if !trackingAreas.contains(where: { $0.owner === self }) {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.cursorUpdate, .activeInKeyWindow, .inVisibleRect],
                                           owner: self))
        }
    }

    public override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }

    public override func becomeFirstResponder() -> Bool {
        lineViews.values.forEach { $0.hasKeys = true }
        return true
    }

    public override func resignFirstResponder() -> Bool {
        lineViews.values.forEach { $0.hasKeys = false }
        return true
    }

    // MARK: Lines

    private func rebuild() {
        guard !pilotActive else { return }
        watchLoading(sidebarPresentation.lines)
        updateVisibleRows()
        needsLayout = true
    }

    private func frame(of line: Int) -> CGRect {
        CGRect(x: 0, y: Self.top + CGFloat(line) * visibleRowHeight,
               width: document.bounds.width, height: visibleRowHeight)
    }

    private func row(at point: CGPoint) -> SidebarLineView? {
        guard point.y >= Self.top, document.bounds.contains(point) else { return nil }
        let line = Int((point.y - Self.top) / visibleRowHeight)
        return lineViews[line]
    }

    @objc private func scrolled() {
        updateVisibleRows()
        updateBranchStrip()
    }

    /// Keep one row outside each edge to cover partially visible rows during scrolling.
    private func updateVisibleRows() {
        guard !pilotActive else { return }
        let visible = scroll.documentVisibleRect
        let first = min(lines.count, max(0, Int(floor((visible.minY - Self.top) / visibleRowHeight)) - 1))
        let end = max(first, min(lines.count, Int(ceil((visible.maxY - Self.top) / visibleRowHeight)) + 1))
        let range = first..<end
        var reusable: [SidebarLineView] = []
        if laidOutRows != range {
            for line in laidOutRows where !range.contains(line) {
                if let view = lineViews.removeValue(forKey: line) {
                    view.prepareForReuse()
                    reusable.append(view)
                }
            }
            laidOutRows = range
        }
        let keys = window?.firstResponder === self || hasSearchFocus
        for line in range {
            let view = lineViews[line] ?? reusable.popLast() ?? SidebarLineView()
            if view.superview == nil { document.addSubview(view, positioned: .below, relativeTo: dropIndicator) }
            lineViews[line] = view
            view.tag = line
            view.sidebar = self
            view.compactIndent = compactIndent
            view.hasKeys = keys
            let item = lines[line]
            let spinning: Bool
            if case .row(_, _, _, true) = item, let path = path(of: item) {
                spinning = slow.contains(path)
            } else {
                spinning = false
            }
            view.showsFolderPath = isSearching
            view.missionStyle = searchEnabled
            view.pinned = searchEnabled && presentation.roots[line]?.sectionID == HomeSidebarSection.favoritesID
            view.show(item, current: line == presentation.currentLine,
                      lit: line == (isSearching ? searchSelection : selected), spinning: spinning)
            let frame = frame(of: line)
            if view.frame.size != frame.size { view.needsLayout = true }
            if view.frame != frame { view.frame = frame }
        }
        for view in reusable { view.removeFromSuperview() }
    }

    /// Spinners only for rows that keep listing past `slowAfter`.
    private func watchLoading(_ lines: [SidebarTree.Line]) {
        var loading = Set<String>()
        for line in lines {
            if case .row(_, _, _, true) = line, let path = path(of: line) { loading.insert(path) }
        }
        slow.formIntersection(loading)
        for (path, timer) in slowTimers where !loading.contains(path) {
            timer.cancel()
            slowTimers[path] = nil
        }
        for path in loading where slowTimers[path] == nil && !slow.contains(path) {
            slowTimers[path] = Task { @MainActor [weak self] in
                guard let after = self?.slowAfter else { return }
                try? await Task.sleep(for: after)
                guard let self, !Task.isCancelled else { return }
                self.slowTimers[path] = nil
                self.slow.insert(path)
                self.updateVisibleRows()
            }
        }
    }

    private func path(of line: SidebarTree.Line) -> String? {
        guard case .row(let row, _, _, _) = line, case .folder(let url) = row.location else { return nil }
        return url.quicklyStandardized.path
    }

    public override func layout() {
        super.layout()
        guard !pilotActive else { return }
        let gutter = Self.inset
        let searchWidth = max(0, bounds.width - 2 * gutter)
        if searchesGlobally, !searchOrderControl.isHidden, searchOrderControl.segmentCount == 4,
           (searchOrderControl.image(forSegment: 0) != nil) != (bounds.width < 234) {
            updateSearchOrderControl()
        }
        let headerHeight: CGFloat = if !searchEnabled { 0 }
            else if isSearching { (hasGlobalSearch ? 132 : 105) + (searchOrderControl.isHidden ? 0 : 30) }
            else { showsBranchStrip ? 112 : 80 }
        let rowsTop = contentTopInset + headerHeight
        let footerHeight: CGFloat = searchEnabled ? 41 : 0
        if searchEnabled {
            let top = contentTopInset + 12
            let backWidth: CGFloat = isSearching ? 29 : 0
            searchBackButton.frame = CGRect(x: gutter, y: top, width: 25, height: 26)
            sourceButton.frame = CGRect(x: gutter + backWidth, y: top, width: max(0, searchWidth - 31 - backWidth), height: 26)
            locateButton.frame = CGRect(x: max(gutter, bounds.width - gutter - 27), y: top, width: 27, height: 26)
            // The field owns its bezel, buttons and text editor geometry.
            searchField.frame = CGRect(x: gutter, y: top + 35, width: searchWidth, height: 28)
            branchMenuButton.frame = CGRect(x: gutter, y: top + 70, width: 23, height: 22)
            branchParentButton.frame = CGRect(x: gutter + 25, y: top + 70, width: max(0, searchWidth - 25), height: 22)
            branchHint.frame = CGRect(x: gutter + 6, y: top + 74, width: max(0, searchWidth - 12), height: 16)
            branchRule.frame = CGRect(x: gutter - 2, y: top + 94, width: searchWidth + 4, height: 1)
            scopeControl.frame = CGRect(x: gutter, y: top + 70, width: searchWidth, height: 23)
            let orderHeight: CGFloat = searchOrderControl.isHidden ? 0 : 30
            scopeHint.frame = CGRect(x: gutter + 5, y: rowsTop - 20 - orderHeight, width: max(0, searchWidth - 10), height: 17)
            searchOrderControl.frame = CGRect(x: gutter, y: rowsTop - 30, width: searchWidth, height: 24)
            searchStatus.frame = CGRect(x: gutter + 5, y: rowsTop + 9, width: max(0, searchWidth - 10), height: 35)

            let footerY = max(rowsTop, bounds.height - footerHeight)
            footerRule.frame = CGRect(x: 0, y: footerY, width: bounds.width, height: 1)
            openFolderButton.frame = CGRect(x: gutter - 2, y: footerY + 6, width: max(0, searchWidth - 61), height: 28)
            foldButton.frame = CGRect(x: max(gutter, bounds.width - gutter - 58), y: footerY + 6, width: 28, height: 28)
            hideButton.frame = CGRect(x: max(gutter, bounds.width - gutter - 28), y: footerY + 6, width: 28, height: 28)
        }
        scroll.frame = CGRect(x: 0, y: rowsTop, width: bounds.width,
                              height: max(0, bounds.height - rowsTop - footerHeight))
        // The height first: a legacy scroller shows or hides for it and takes its width before the rows are laid out.
        let height = max(2 * Self.top + CGFloat(lines.count) * visibleRowHeight, fillHeight)
        if document.frame.height != height { document.frame.size.height = height }
        scroll.tile()
        let width = max(0, scroll.contentSize.width)
        if document.frame.width != width { document.frame.size.width = width }
        if !isSearching, revealsSelected, let selected, lines.indices.contains(selected) {
            revealsSelected = false
            document.scrollToVisible(frame(of: selected).insetBy(dx: 0, dy: -visibleRowHeight))
        }
        updateVisibleRows()
        updateBranchStrip()
    }

    /// The height that fills the view and no more: the scroll view's less the inset AppKit gives it under the title
    /// bar. A list as tall as the whole view was taller than what shows by that inset, and a legacy scroller (a mouse
    /// plugged in) stayed with nothing to scroll.
    private var fillHeight: CGFloat {
        let insets = scroll.contentInsets
        return max(0, scroll.contentSize.height - insets.top - insets.bottom)
    }

    // MARK: Mouse

    public override func mouseDown(with event: NSEvent) {
        favoritePress = nil
        let point = document.convert(event.locationInWindow, from: nil)
        guard let view = row(at: point) else { return }
        let inNewTab = event.modifierFlags.contains(.command)
        // A folder row opens once on the first click. Favorite drags still commit on mouseUp.
        if searchEnabled && event.clickCount > 1 { return }
        if isSearching {
            if inNewTab { _ = openInNewTab(line: view.tag) }
            else { click(line: view.tag) }
            return
        }
        // As in Finder, a click leaves the keys with the browser (letters pick a name there); Tab brings them here.
        onClickKeys?()
        if view.hitsDisclosure(at: view.convert(point, from: document)) {
            clickDisclosure(line: view.tag)
        } else if inNewTab, openInNewTab(line: view.tag) {
            return
        } else if let folder = favorite(at: view.tag) {
            favoritePress = (event, folder, view.tag)
        } else {
            click(line: view.tag)
        }
    }

    private var favoriteFolders: [URL] {
        tree.sections.first { $0.id == HomeSidebarSection.favoritesID }?.rows.compactMap {
            if case .folder(let folder) = $0.location { return folder }
            return nil
        } ?? []
    }

    private func favorite(at line: Int) -> URL? {
        guard !isSearching, lines.indices.contains(line), case .row(let row, 0, _, _) = lines[line],
              presentation.roots[line]?.sectionID == HomeSidebarSection.favoritesID,
              case .folder(let folder) = row.location else { return nil }
        return folder
    }

    public override func mouseDragged(with event: NSEvent) {
        guard let press = favoritePress, favoriteFolders.count > 1 else { return }
        let from = press.event.locationInWindow, to = event.locationInWindow
        guard hypot(from.x - to.x, from.y - to.y) >= 4, let row = lineViews[press.line],
              favorite(at: press.line) == press.folder else { return }
        favoritePress = nil
        draggedFavorite = press.folder
        let data = NSPasteboardItem()
        data.setString("favorite", forType: Self.favoriteDragType)
        let item = NSDraggingItem(pasteboardWriter: data)
        let image = NSImage(size: row.bounds.size, flipped: true) { rect in
            NSColor.windowBackgroundColor.withAlphaComponent(0.9).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
            let title = press.folder.path == "/" ? "/" : press.folder.lastPathComponent
            (title as NSString).draw(at: CGPoint(x: 12, y: 8), withAttributes: [
                .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
                .foregroundColor: NSColor.labelColor,
            ])
            return true
        }
        item.setDraggingFrame(convert(row.frame, from: document), contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    private func favoriteDrop(at point: CGPoint) -> (before: URL?, y: CGFloat)? {
        guard let heading = lines.firstIndex(where: {
            if case .heading(let id, _, false) = $0 { return id == HomeSidebarSection.favoritesID }
            return false
        }), lines.indices.contains(heading) else { return nil }
        let end = lines[(heading + 1)...].firstIndex { if case .heading = $0 { return true }; return false } ?? lines.count
        guard end > heading + 1,
              point.y >= frame(of: heading).minY,
              point.y <= frame(of: end - 1).maxY else { return nil }
        for line in (heading + 1)..<end {
            guard case .row(let row, 0, _, _) = lines[line], case .folder(let folder) = row.location else { continue }
            let frame = frame(of: line)
            if point.y < frame.midY { return (folder, frame.minY) }
        }
        return (nil, frame(of: end - 1).maxY)
    }

    public override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    public override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSource as? HomeSidebar === self, draggedFavorite != nil,
              let target = favoriteDrop(at: document.convert(sender.draggingLocation, from: nil)) else {
            dropIndicator.isHidden = true
            return []
        }
        dropIndicator.frame = CGRect(x: Self.inset, y: target.y - 1,
                                     width: max(0, document.bounds.width - 2 * Self.inset), height: 2)
        if dropIndicator.isHidden {
            document.addSubview(dropIndicator, positioned: .above, relativeTo: nil)
            dropIndicator.isHidden = false
        }
        return .move
    }

    public override func draggingExited(_ sender: (any NSDraggingInfo)?) { dropIndicator.isHidden = true }

    public override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        defer { dropIndicator.isHidden = true }
        guard sender.draggingSource as? HomeSidebar === self, let folder = draggedFavorite,
              let target = favoriteDrop(at: document.convert(sender.draggingLocation, from: nil)) else { return false }
        if folder != target.before { onMoveFavorite?(folder, target.before) }
        return true
    }

    public override func mouseUp(with event: NSEvent) {
        guard let press = favoritePress else { return }
        favoritePress = nil
        let point = document.convert(event.locationInWindow, from: nil)
        guard row(at: point)?.tag == press.line,
              favorite(at: press.line) == press.folder else { return }
        click(line: press.line)
    }

    public override func menu(for event: NSEvent) -> NSMenu? {
        let point = document.convert(event.locationInWindow, from: nil)
        guard let view = row(at: point) else { return nil }
        return menu(forLine: view.tag)
    }

    /// The context menu of a row (the app's items for it); nil for a heading or a row without items.
    func menu(forLine line: Int) -> NSMenu? {
        guard lines.indices.contains(line), case .row(let row, _, _, _) = lines[line] else { return nil }
        let menu = NSMenu()
        let items = menuItems?(row) ?? []
        if let newTab = items.first(where: { $0.id == HomeFileTab.openMenuID }) {
            HomeMenuAction.add(newTab.title, to: menu) { [weak self] in self?.openInNewTab(row) }
        }
        if !row.isDimmed, row.expandable, case .folder = row.location, onOpen != nil {
            let root = presentation.roots[line]
            HomeMenuAction.add("Open Here", to: menu) { [weak self] in self?.open(row, under: root) }
        }
        for item in items where item.id != HomeFileTab.openMenuID {
            HomeMenuAction.add(item.title, to: menu) { [weak self] in self?.onMenu?(item.id, row) }
        }
        let folders = favoriteFolders
        if let folder = favorite(at: line), let index = folders.firstIndex(of: folder) {
            if index > 0 {
                HomeMenuAction.add("Move Up", to: menu) { [weak self] in self?.onMoveFavorite?(folder, folders[index - 1]) }
            }
            if index + 1 < folders.count {
                let next = folders.indices.contains(index + 2) ? folders[index + 2] : nil
                HomeMenuAction.add("Move Down", to: menu) { [weak self] in self?.onMoveFavorite?(folder, next) }
            }
        }
        return menu.items.isEmpty ? nil : menu
    }

    @discardableResult
    func openInNewTab(line: Int) -> Bool {
        guard lines.indices.contains(line), case .row(let row, _, _, _) = lines[line],
              canOpenInNewTab?(row) == true else { return false }
        openInNewTab(row)
        return true
    }

    private func openInNewTab(_ row: HomeSidebarRow) {
        endSearch(restoreFocus: true)
        onMenu?(HomeFileTab.openMenuID, row)
    }

    private func open(_ row: HomeSidebarRow, under root: SidebarTree.Root?) {
        if endSearch(restoreFocus: true) { onClickKeys?() }
        onChooseRoot?(root)
        onOpen?(row.location)
    }

    /// A click on a line: a heading folds its section, a row opens.
    func click(line: Int) {
        guard lines.indices.contains(line) else { return }
        switch lines[line] {
        case .heading(let section, _, _):
            followsCurrent = false
            onToggleSection?(section)
        case .row(let row, _, _, _):
            let root = presentation.roots[line]
            if isSearching {
                open(row, under: root)
                return
            }
            selected = line
            selectedID = rowID(at: line)
            rebuild()
            guard !row.isDimmed || root?.sectionID != HomeSidebarSection.favoritesID else { return }
            open(row, under: root)
        }
    }

    func clickDisclosure(line: Int) {
        guard !isSearching, lines.indices.contains(line),
              case .row(let row, _, let expanded, _) = lines[line] else { return }
        toggle(row, expanded: expanded)
    }

    private func toggle(_ row: HomeSidebarRow, expanded: Bool) {
        guard row.expandable, case .folder(let url) = row.location else { return }
        followsCurrent = false
        if expanded { onCollapse?(url) } else { onExpand?(url) }
    }

    // MARK: Visibility

    public func suspendPresentation() {
        guard !isPresentationSuspended else { return }
        isPresentationSuspended = true
        suspendedScroll = scroll.contentView.bounds.origin
        suspendedFocus = hasSearchFocus ? searchField : window?.firstResponder as? NSView
        if suspendedFocus !== self, suspendedFocus?.isDescendant(of: self) != true { suspendedFocus = nil }
        if suspendedFocus === searchField {
            suspendedTextSelection = (searchField.currentEditor() as? NSTextView)?.selectedRange()
        }
        resumesSearch = searchIsPending
        searchTask?.cancel()
        searchTask = nil
    }

    public func resumePresentation() {
        guard isPresentationSuspended else { return }
        isPresentationSuspended = false
        if let origin = suspendedScroll {
            layoutSubtreeIfNeeded()
            scroll.contentView.scroll(to: origin)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        suspendedScroll = nil
        if let suspendedFocus {
            window?.makeFirstResponder(suspendedFocus)
            if let range = suspendedTextSelection, let editor = searchField.currentEditor() as? NSTextView {
                editor.setSelectedRange(range)
            }
        }
        suspendedFocus = nil
        suspendedTextSelection = nil
        if resumesSearch && isSearching { refreshSearch() }
        resumesSearch = false
    }

    // MARK: Search

    @discardableResult
    public func focusSearch(global: Bool = false) -> Bool {
        guard searchEnabled, !pilotActive, !isPresentationSuspended, let window else { return false }
        let useGlobal = global && hasGlobalSearch
        if isSearching {
            if useGlobal != searchesGlobally {
                configureSearch(global: useGlobal)
                refreshSearch()
            }
        } else {
            beginSearch(global: useGlobal)
        }
        if hasSearchFocus { return true }
        guard window.makeFirstResponder(searchField) else {
            endSearch(restoreFocus: false)
            return false
        }
        return true
    }

    private func beginSearch(global: Bool = false) {
        guard searchEnabled, !isSearching else { return }
        let visible = scroll.documentVisibleRect
        searchScope = laidOutRows.compactMap { index in
            guard lines.indices.contains(index), frame(of: index).intersects(visible),
                  case .row(let row, _, _, _) = lines[index], row.expandable, !row.isDimmed,
                  case .folder(let url) = row.location else { return nil }
            return url
        }
        let responder = window?.firstResponder
        if let editor = responder as? NSTextView, editor.isFieldEditor {
            searchPreviousResponder = editor.delegate as? NSResponder
        } else {
            searchPreviousResponder = responder
        }
        if searchPreviousResponder === searchField { searchPreviousResponder = nil }
        searchScroll = scroll.contentView.bounds.origin
        configureSearch(global: global)
        refreshSearch()
    }

    private func configureSearch(global: Bool) {
        searchesGlobally = global
        searchField.placeholderString = global ? "Search Everything" : "Find folders　/"
        searchField.setAccessibilityLabel(global ? "Search Everything" : "Find folders")
        let hint = global ? "Search indexed folders" : "Search known folders in visible branches"
        searchField.setAccessibilityHelp(hint)
        searchField.toolTip = !hasGlobalSearch ? hint + " (/)" : hint + " (/ or Shift-/)"
        updateSearchControls()
    }

    @discardableResult
    public func endSearch(restoreFocus: Bool) -> Bool {
        guard let origin = searchScroll else { return false }
        searchTask?.cancel()
        searchTask = nil
        searchIsPending = false
        searchScroll = nil
        configureSearch(global: false)
        searchSelection = nil
        chosenMatch = nil
        searchPresentation = nil
        searchStatus.isHidden = true
        revealsSelected = false
        rebuild()
        layoutSubtreeIfNeeded()
        scroll.contentView.scroll(to: origin)
        scroll.reflectScrolledClipView(scroll.contentView)
        if restoreFocus {
            let restored = searchPreviousResponder.map { window?.makeFirstResponder($0) == true } ?? false
            if !restored { onEndKeys?() }
        }
        searchField.stringValue = ""
        searchPreviousResponder = nil
        return true
    }

    private func refreshSearch(keepingChoice: Bool = false) {
        if !keepingChoice { chosenMatch = nil }
        guard !pilotActive else { return }
        guard !isPresentationSuspended else {
            resumesSearch = true
            return
        }
        searchTask?.cancel()
        searchIsPending = false
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        updateSearchOrderControl()
        needsLayout = true
        guard !query.isEmpty else {
            showSearchResults([], status: "Type a folder name or path")
            return
        }
        showSearchResults([], status: "Searching…")
        searchIsPending = true
        if searchesGlobally, hasGlobalSearch {
            let folders = indexedFolders
            let sortedLookup = sortedGlobalSearch
            let lookup = globalSearch
            let order = indexedOrder
            let ascending = indexedAscending
            searchTask = Task { @MainActor [weak self] in
                do {
                    // A burst of typing submits only its last query to the host.
                    try await Task.sleep(for: .milliseconds(120))
                    let matches: [SidebarSearch.IndexedFolder]
                    if let folders {
                        matches = try await folders(query, order, ascending)
                    } else {
                        let urls: [URL]
                        if let sortedLookup { urls = try await sortedLookup(query, order, ascending) }
                        else { urls = try await lookup?(query) ?? [] }
                        matches = urls.prefix(200).map { SidebarSearch.IndexedFolder($0) }
                    }
                    guard !Task.isCancelled else { return }
                    let rows = Self.globalRows(matches, showUnknownSize: order == .size && folders != nil)
                    self?.showSearchResults(rows, status: rows.isEmpty ? "No matching folders" : nil)
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.showSearchResults([], status: "Everything is unavailable")
                }
            }
        } else {
            let snapshot = sidebarPresentation
            let scope = searchScope
            let order = localOrder
            let ascending = localAscending
            searchTask = Task { @MainActor [weak self] in
                guard !Task.isCancelled else { return }
                let lookup = Task.detached(priority: .userInitiated) {
                    snapshot.folderMatches(query, under: scope, order: order, ascending: ascending)
                }
                let results = await withTaskCancellationHandler { await lookup.value } onCancel: { lookup.cancel() }
                guard !Task.isCancelled else { return }
                self?.showSearchResults(results.map { ($0.row, $0.root) },
                                        status: results.isEmpty ? "No matching folders" : nil)
            }
        }
    }

    private static func globalRows(_ matches: [SidebarSearch.IndexedFolder], showUnknownSize: Bool) -> [SearchRow] {
        var seen = Set<String>()
        var rows: [SearchRow] = []
        for match in matches.prefix(200) where match.url.isFileURL {
            let url = match.url
            let path = url.path
            guard !path.isEmpty, seen.insert(path).inserted else { continue }
            let size = match.bytes.map { ByteCountFormatter.string(fromByteCount: Int64(clamping: $0), countStyle: .file) }
            let parent = (path as NSString).deletingLastPathComponent
            let detail = size ?? (showUnknownSize ? "—" : nil)
            let row = HomeSidebarRow(id: path, title: path == "/" ? path : url.lastPathComponent, symbol: "folder",
                                     location: .folder(url), expandable: true,
                                     locationHint: detail.map { parent + "  ·  " + $0 } ?? parent)
            rows.append((row, nil))
            if rows.count == 100 { break }
        }
        return rows
    }

    private func showSearchResults(_ rows: [SearchRow], status: String?) {
        searchIsPending = false
        let retained = chosenMatch.flatMap { choice in rows.firstIndex { $0.row.location == choice } }
        searchSelection = retained ?? rows.indices.first
        if searchesGlobally {
            scopeHint.stringValue = rows.isEmpty ? "Indexed folders" : "Indexed folders · " + String(rows.count) + " shown"
        }
        searchPresentation = (rows.map { .row($0.row, depth: 0, expanded: false, loading: false) },
                              rows.map(\.root), nil)
        searchStatus.stringValue = status ?? ""
        searchStatus.isHidden = status == nil
        rebuild()
        layoutSubtreeIfNeeded()
        scroll.contentView.scroll(to: .zero)
        if let retained { document.scrollToVisible(frame(of: retained)) }
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    // MARK: Keys

    public override func keyDown(with event: NSEvent) {
        if !handleKey(event) { super.keyDown(with: event) }
    }

    static func searchShortcut(_ event: NSEvent) -> Bool? {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if flags.isEmpty, event.keyCode == 44 || event.charactersIgnoringModifiers == "/" { return false }
        if flags == .shift, event.keyCode == 44 || event.charactersIgnoringModifiers == "?" { return true }
        return nil
    }

    public func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if let global = Self.searchShortcut(event), focusSearch(global: global) { return true }
        if isSearching {
            if flags == .control, event.keyCode == 36, let selection = searchSelection { return showMenu(at: selection) }
            if flags.isEmpty {
                switch event.keyCode {
                case 53: return endSearch(restoreFocus: true)
                case 48: onEndKeys?(); return true
                case 125: moveSearchSelection(by: 1); return true
                case 126: moveSearchSelection(by: -1); return true
                case 36, 76:
                    if let selection = searchSelection { click(line: selection) }
                    return true
                default: return false
                }
            }
            if flags == .command, event.keyCode == 36, let selection = searchSelection {
                return openInNewTab(line: selection)
            }
            return false
        }
        if flags == .control, event.keyCode == 36, let line = selected ?? presentation.currentLine {
            return showMenu(at: line)
        }
        guard flags.isEmpty else { return false }
        if event.keyCode == 48 {
            onEndKeys?()
            return true
        }
        let keys: [UInt16: SidebarTree.Key] = [126: .up, 125: .down, 123: .left, 124: .right, 36: .open, 76: .open]
        guard let key = keys[event.keyCode] else { return false }
        guard let from = selected ?? presentation.currentLine else {
            // Nothing lit yet: the first row.
            if let first = lines.firstIndex(where: { if case .row = $0 { true } else { false } }) { light(first) }
            return true
        }
        switch sidebarPresentation.move(key, from: from) {
        case .select(let i):
            light(i)
        case .expand(let url):
            followsCurrent = false
            onExpand?(url)
        case .collapse(let url):
            followsCurrent = false
            onCollapse?(url)
        case .open: click(line: from)
        case .none: break
        }
        return true
    }

    private func moveSearchSelection(by delta: Int) {
        guard let selection = searchSelection else { return }
        let line = min(lines.count - 1, max(0, selection + delta))
        searchSelection = line
        if lines.indices.contains(line), case .row(let row, _, _, _) = lines[line] { chosenMatch = row.location }
        document.scrollToVisible(frame(of: line))
        updateVisibleRows()
    }

    fileprivate func showMenu(at line: Int) -> Bool {
        guard let menu = menu(forLine: line) else { return false }
        document.scrollToVisible(frame(of: line))
        let frame = frame(of: line)
        menu.popUp(positioning: nil, at: CGPoint(x: Self.inset, y: frame.midY), in: document)
        return true
    }

    private func light(_ line: Int) {
        selected = line
        selectedID = rowID(at: line)
        rebuild()
        document.scrollToVisible(frame(of: line))
    }

    // MARK: For tests

    var titles: [String] {
        lines.map { line in
            switch line {
            case .heading(_, let title, _): title
            case .row(let row, _, _, _): row.title
            }
        }
    }
    private var visibleRows: [SidebarLineView] { laidOutRows.compactMap { lineViews[$0] } }
    var visibleLineRect: CGRect { scroll.documentVisibleRect }
    var lineFrames: [CGRect] { lines.indices.map(frame(of:)) }
    var titleFrames: [CGRect] { visibleRows.map(\.title.frame) }
    var guideCounts: [Int] { visibleRows.map(\.guideCount) }
    var scrollWidth: CGFloat { scroll.frame.width }
    var rowTitleWidths: [CGFloat] { visibleRows.filter { !$0.isHeading }.map(\.title.frame.width) }
    var countTexts: [String] { visibleRows.map(\.count.stringValue) }
    var lineRedraws: Int { visibleRows.reduce(0) { $0 + $1.redraws } }
    var titleBreakModes: [NSLineBreakMode] { visibleRows.map(\.title.lineBreakMode) }
    var highlightedLine: Int? { selected }
    func isSpinning(line: Int) -> Bool { lineViews[line]?.spinner.isHidden == false }
}

extension HomeSidebar: NSSearchFieldDelegate {
    public func controlTextDidBeginEditing(_ note: Notification) { beginSearch() }

    public func controlTextDidChange(_ note: Notification) {
        if isSearching { refreshSearch() }
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)):
            return endSearch(restoreFocus: true)
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            moveSearchSelection(by: selector == #selector(NSResponder.moveDown(_:)) ? 1 : -1)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            if let selection = searchSelection {
                if NSApp.currentEvent?.modifierFlags.contains(.command) == true {
                    _ = openInNewTab(line: selection)
                } else {
                    click(line: selection)
                }
            }
            return true
        default:
            return false
        }
    }
}

/// Colors on the sidebar's fixed dark backdrop.
@MainActor private enum MissionSidebarPalette {
    static let background = rgb(0x252526)
    static let capsule = rgb(0x373738)
    static let field = rgb(0x303031)
    static let hover = NSColor(white: 1, alpha: 0.06)
    static let chromeText = rgb(0xd4d4d5)
    static let active = rgb(0x4a4a4c)
    static let activeHover = rgb(0x545456)
    static let activeText = rgb(0xffffff)
    static let text = rgb(0xf2f2f3)
    static let muted = rgb(0xb0b0b1)
    static let orange = rgb(0xffb779)
    static let rule = NSColor(white: 1, alpha: 0.075)

    private static func rgb(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

/// A native button with room for an icon, a truncated label, and the source picker chevron.
private final class SidebarChromeButton: NSButton {
    private let icon = NSImageView()
    private let caption = NSTextField(labelWithString: "")
    private let accessory = NSImageView()
    private var showsTitle = true
    private var isHovered = false
    private var configured: (icon: String, label: String)?
    var chevron = false { didSet { accessory.isHidden = !chevron; needsLayout = true } }
    var capsule = false { didSet { paint() } }

    init() {
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setButtonType(.momentaryPushIn)
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        caption.font = .systemFont(ofSize: 12, weight: .medium)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
        caption.lineBreakMode = .byTruncatingTail
        icon.imageScaling = .scaleProportionallyDown
        accessory.image = Icons.symbol("chevron.down", pointSize: 10, weight: .semibold)
        accessory.contentTintColor = MissionSidebarPalette.activeText
        accessory.isHidden = true
        for ornament in [icon, caption, accessory] {
            ornament.setAccessibilityElement(false)
            addSubview(ornament)
        }
        paint()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(icon name: String, label: String, showsTitle: Bool = true) {
        if configured?.icon == name, configured?.label == label, self.showsTitle == showsTitle { return }
        configured = (name, label)
        self.showsTitle = showsTitle
        icon.image = Icons.symbol(name, pointSize: 13)
        caption.stringValue = label
        caption.isHidden = !showsTitle
        toolTip = label
        setAccessibilityLabel(label)
        paint()
        needsLayout = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        paint()
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        paint()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        paint()
    }

    private func paint() {
        let color: NSColor = if isHighlighted { MissionSidebarPalette.active }
            else if isHovered { MissionSidebarPalette.hover }
            else if capsule { MissionSidebarPalette.capsule }
            else { .clear }
        layer?.backgroundColor = color.cgColor
        icon.contentTintColor = capsule ? MissionSidebarPalette.activeText : MissionSidebarPalette.chromeText
        caption.textColor = capsule ? MissionSidebarPalette.activeText : MissionSidebarPalette.chromeText
        caption.font = .systemFont(ofSize: capsule ? 13 : 12, weight: capsule ? .semibold : .regular)
    }

    override func layout() {
        super.layout()
        let x = showsTitle ? 9 : (bounds.width - 16) / 2
        icon.frame = CGRect(x: x, y: (bounds.height - 16) / 2, width: 16, height: 16)
        caption.frame = CGRect(x: 33, y: (bounds.height - 16) / 2, width: max(0, bounds.width - (chevron ? 58 : 40)),
                               height: 16)
        accessory.frame = CGRect(x: max(0, bounds.width - 24), y: (bounds.height - 13) / 2, width: 13, height: 13)
    }
}

private final class SidebarSearchField: NSSearchField {
    var onClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onClick?()
        super.mouseDown(with: event)
    }
}

extension HomeSidebar: NSDraggingSource {
    public func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    public func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        draggedFavorite = nil
        dropIndicator.isHidden = true
    }
}

/// Keep a menu's action alive and tied to the item chosen when the menu was opened.
@MainActor final class HomeMenuAction: NSObject {
    private let action: () -> Void
    private init(_ action: @escaping () -> Void) { self.action = action }
    @objc func chose(_ sender: NSMenuItem) { action() }

    static func add(_ title: String, to menu: NSMenu, action: @escaping () -> Void) {
        let item = menu.addItem(withTitle: title, action: #selector(chose(_:)), keyEquivalent: "")
        let target = Self(action)
        item.target = target
        item.representedObject = target  // NSMenuItem holds its target weakly.
    }
}

/// A section heading or a folder/source row. The current location and the keyboard cursor can occupy different rows.
private final class SidebarLineView: NSView {
    let title = NSTextField(labelWithString: "")
    let count = NSTextField(labelWithString: "")
    let spinner = NSProgressIndicator()
    private let symbol = NSImageView()
    private let triangle = NSImageView()
    private let light = NSView()
    private(set) var isHeading = false
    /// How many times `show` changed what the line draws (for tests).
    private(set) var redraws = 0
    /// What the line draws now: the tree set again leaves an unchanged line as it is (a new symbol image is drawn
    /// again at the next commit, a title set again is laid out again).
    private var shown: (line: SidebarTree.Line, current: Bool, lit: Bool, spinning: Bool)?
    weak var sidebar: HomeSidebar?
    private var depth = 0
    private var locationHint: String?
    var missionStyle = false { didSet { if missionStyle != oldValue { shown = nil } } }
    var pinned = false { didSet { if pinned != oldValue { shown = nil } } }
    var showsFolderPath = false {
        didSet {
            if showsFolderPath != oldValue { shown = nil }
        }
    }
    var compactIndent = true {
        didSet { if compactIndent != oldValue { needsLayout = true } }
    }
    /// Thin lines down the levels above the row (compact indent).
    private let guides = CAShapeLayer()
    private var hovering = false
    var hasKeys = false { didSet { if hasKeys != oldValue, shown?.lit == true { paint() } } }
    private var tagValue = 0
    override var tag: Int {
        get { tagValue }
        set { tagValue = newValue }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        guides.lineWidth = 1
        guides.fillColor = nil
        layer?.addSublayer(guides)
        light.wantsLayer = true
        light.layer?.cornerRadius = Chrome.Radius.control
        light.layer?.cornerCurve = .continuous
        title.lineBreakMode = .byTruncatingTail
        count.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        count.textColor = .secondaryLabelColor
        count.alignment = .right
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.isHidden = true
        triangle.contentTintColor = .secondaryLabelColor
        symbol.contentTintColor = .secondaryLabelColor
        for view in [light, triangle, symbol, title, count, spinner] { addSubview(view) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    /// Clicks go to the sidebar, which knows the lines.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        paint()
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        paint()
    }

    override func isAccessibilityElement() -> Bool { shown != nil }
    override func accessibilityRole() -> NSAccessibility.Role? { isHeading ? .disclosureTriangle : .button }
    override func accessibilityLabel() -> String? {
        if case .heading(_, let text, _) = shown?.line { return text }
        return title.stringValue
    }
    override func accessibilityChildren() -> [Any]? { [] }
    override func accessibilityHelp() -> String? { locationHint }
    override func isAccessibilitySelected() -> Bool { shown?.current == true }
    override func accessibilityDisclosureLevel() -> Int { depth }

    override func isAccessibilityExpanded() -> Bool {
        switch shown?.line {
        case .heading(_, _, let folded): !folded
        case .row(_, _, let expanded, _): expanded
        case nil: false
        }
    }

    override func setAccessibilityExpanded(_ expanded: Bool) {
        guard expanded != isAccessibilityExpanded(), let sidebar else { return }
        if isHeading { sidebar.click(line: tag) }
        else { sidebar.clickDisclosure(line: tag) }
    }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(isAccessibilityExpanded) || selector == #selector(setAccessibilityExpanded(_:)) {
            return isHeading || isExpandableFolder
        }
        return super.isAccessibilitySelectorAllowed(selector)
    }

    override func accessibilityPerformPress() -> Bool {
        guard let sidebar, shown != nil else { return false }
        sidebar.click(line: tag)
        return true
    }

    override func accessibilityPerformShowMenu() -> Bool {
        sidebar?.showMenu(at: tag) ?? false
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        shown = nil
        hovering = false
        showSpinner(false)
    }

    func show(_ line: SidebarTree.Line, current: Bool, lit: Bool, spinning: Bool) {
        let previous = shown
        shown = (line, current, lit, spinning)
        if let previous, previous.line == line, previous.spinning == spinning {
            if previous.current != current || previous.lit != lit { paint() }
            return
        }
        redraws += 1
        switch line {
        case .heading(_, let text, let folded):
            isHeading = true
            title.maximumNumberOfLines = 1
            title.lineBreakMode = .byTruncatingTail
            depth = 0
            title.stringValue = missionStyle ? text.uppercased() : text
            locationHint = nil
            toolTip = nil
            count.stringValue = ""
            symbol.image = nil
            triangle.image = Self.triangle(folded ? "chevron.right" : "chevron.down")
            showSpinner(false)
        case .row(let row, let d, let expanded, _):
            isHeading = false
            let wraps = missionStyle && !showsFolderPath
            title.maximumNumberOfLines = wraps ? 2 : 1
            title.lineBreakMode = .byTruncatingTail
            title.cell?.wraps = wraps
            depth = d
            title.stringValue = row.title
            locationHint = row.locationHint
            count.font = row.locationHint == nil
                ? .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
                : .systemFont(ofSize: 11)
            count.lineBreakMode = showsFolderPath ? .byTruncatingHead : .byTruncatingTail
            count.alignment = showsFolderPath ? .left : .right
            count.stringValue = missionStyle && row.isDimmed ? "Offline"
                : row.locationHint ?? row.count.map(BrowserSummary.number) ?? ""
            symbol.image = Self.symbol(missionStyle && pinned && d == 0 ? "star" : row.symbol,
                                       size: missionStyle ? 13 : 16)
            triangle.image = row.expandable && !showsFolderPath ? Self.triangle(expanded ? "chevron.down" : "chevron.right") : nil
            showSpinner(spinning)
        }
        paint()
        needsLayout = true
    }

    /// A row's symbol (Lucide keeps one image per name and size for every line).
    private static func symbol(_ name: String, size: CGFloat) -> NSImage? { Icons.symbol(name, pointSize: size) }

    /// The disclosure triangle's chevron.
    private static func triangle(_ name: String) -> NSImage? { Icons.symbol(name, pointSize: 10, weight: .semibold) }

    private func showSpinner(_ on: Bool) {
        spinner.isHidden = !on
        count.isHidden = on
        if on { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }

    private func paint() {
        let current = shown?.current == true
        let pinnedRoot = missionStyle && pinned && depth == 0
        let keys = shown?.lit == true && hasKeys
        let accent = Chrome.Palette.window.accent
        let fill: NSColor = if missionStyle, current, !pinnedRoot { hovering ? MissionSidebarPalette.activeHover : MissionSidebarPalette.active }
                            else if missionStyle { hovering ? MissionSidebarPalette.hover : .clear }
                            else if current { accent.withAlphaComponent(hovering ? 0.18 : 0.13) }
                            else if keys || hovering { NSColor.labelColor.withAlphaComponent(0.06) }
                            else { .clear }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        light.isHidden = !current && !keys && !hovering
        light.layer?.backgroundColor = Chrome.resolve(fill, in: self)
        light.layer?.borderWidth = keys ? 1.5 : 0
        let focus = missionStyle ? MissionSidebarPalette.activeText
            : NSColor.keyboardFocusIndicatorColor
        light.layer?.borderColor = keys ? Chrome.resolve(focus, in: self) : nil
        CATransaction.commit()

        if isHeading {
            title.font = .systemFont(ofSize: missionStyle ? 10 : 11, weight: .semibold)
            title.textColor = missionStyle ? MissionSidebarPalette.muted : hovering ? .labelColor : .secondaryLabelColor
            triangle.contentTintColor = missionStyle ? MissionSidebarPalette.muted : hovering ? .secondaryLabelColor : .tertiaryLabelColor
            return
        }
        guard case .row(let row, _, _, _) = shown?.line else { return }
        let dimmed = row.isDimmed
        let weight: NSFont.Weight = if current && !pinnedRoot { missionStyle ? .medium : .semibold }
            else { .regular }
        let font = NSFont.systemFont(ofSize: 13, weight: weight)
        let titleColor: NSColor = if missionStyle {
            dimmed ? MissionSidebarPalette.muted : current ? MissionSidebarPalette.activeText : MissionSidebarPalette.text
        } else {
            dimmed ? .secondaryLabelColor : .labelColor
        }
        title.font = font
        title.textColor = titleColor
        if row.title.contains("/") || row.title.contains("⁄") {
            // Keep the original name, with space around a slash so the glyph clears its neighbors.
            let text = NSMutableAttributedString(string: row.title, attributes: [.font: font, .foregroundColor: titleColor])
            let name = row.title as NSString
            for (index, unit) in row.title.utf16.enumerated() where unit == 0x2F || unit == 0x2044 {
                let spacing = unit == 0x2044 ? 3 : 1
                if index > 0 {
                    text.addAttribute(.kern, value: spacing, range: name.rangeOfComposedCharacterSequence(at: index - 1))
                }
                text.addAttribute(.kern, value: spacing, range: NSRange(location: index, length: 1))
            }
            title.attributedStringValue = text
        }
        if missionStyle {
            triangle.contentTintColor = current ? MissionSidebarPalette.activeText : MissionSidebarPalette.muted
            symbol.contentTintColor = missionTint(for: row, current: current)
            count.textColor = row.isDimmed ? MissionSidebarPalette.orange : current ? MissionSidebarPalette.activeText
                : MissionSidebarPalette.muted
        } else {
            triangle.contentTintColor = current || hovering ? .secondaryLabelColor : .tertiaryLabelColor
            symbol.contentTintColor = dimmed ? .tertiaryLabelColor : current ? accent : .secondaryLabelColor
            count.textColor = .secondaryLabelColor
        }
    }

    private func missionTint(for row: HomeSidebarRow, current: Bool) -> NSColor {
        if row.isDimmed { return MissionSidebarPalette.muted }
        return current ? MissionSidebarPalette.activeText : MissionSidebarPalette.chromeText
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paint()
        needsLayout = true   // the guides' stroke is resolved in `layout`
    }

    private var isExpandableFolder: Bool {
        guard case .row(let row, _, _, _) = shown?.line, case .folder = row.location else { return false }
        return row.expandable && !showsFolderPath
    }

    func hitsDisclosure(at point: CGPoint) -> Bool {
        isExpandableFolder && triangle.frame.insetBy(dx: -4, dy: -8).contains(point)
    }

    private static let lead: CGFloat = 12
    private static let fieldInset: CGFloat = 2
    private static let titleOffset: CGFloat = 38
    private static let minimumTitleWidth: CGFloat = 64
    // Reserve the spinner even when idle, so a deep row never moves sideways when it starts loading.
    private static let spinnerWidth: CGFloat = 16
    private static let accessoryGap: CGFloat = 6

    private var trailing: CGFloat { bounds.width - HomeSidebar.inset - 6 }

    private var displayedDepth: Int {
        let room = max(0, trailing - Self.lead - Self.titleOffset - Self.minimumTitleWidth
                          - Self.spinnerWidth - Self.accessoryGap)
        if missionStyle && compactIndent { return min(depth, 8, Int(room / 7)) }
        let compactStart = 3 * HomeSidebar.indent
        if compactIndent, room >= compactStart {
            return min(depth, 3 + Int((room - compactStart) / HomeSidebar.deepIndent))
        }
        return min(depth, Int(room / HomeSidebar.indent))
    }

    override func layout() {
        super.layout()
        let h = bounds.height, w = bounds.width
        let inset = HomeSidebar.inset - 2
        let lift: CGFloat = missionStyle ? 1 : 3
        light.frame = CGRect(x: inset, y: lift, width: max(0, w - 2 * inset), height: max(0, h - 2 * lift))
        if isHeading {
            guides.path = nil
            // Photos sets a heading low in its line, nearer the rows it heads.
            title.frame = CGRect(x: 16 - Self.fieldInset, y: h - 16 - 4, width: max(0, w - 48), height: 16)
            triangle.frame = CGRect(x: w - 30, y: h - 12 - 5, width: 12, height: 12)
            return
        }
        if showsFolderPath {
            guides.path = nil
            symbol.frame = CGRect(x: 15, y: (h - 17) / 2, width: 17, height: 17)
            let textX: CGFloat = 38
            let width = max(0, trailing - textX)
            title.frame = CGRect(x: textX, y: 1, width: width, height: 16)
            count.frame = CGRect(x: textX, y: 18, width: width, height: 14)
            toolTip = locationHint.map { "\(title.stringValue) — \($0)" }
            return
        }
        let level = displayedDepth
        let x = Self.lead + indentation(at: level)
        layoutGuides(upTo: level)
        let pinnedRoot = missionStyle && depth == 0 && pinned
        let rightDisclosure = pinnedRoot && isExpandableFolder
        let flushIcon = missionStyle && pinnedRoot
        let disclosureX = rightDisclosure ? trailing - 12 : x
        triangle.frame = CGRect(x: disclosureX, y: (h - 12) / 2, width: 12, height: 12)
        let iconSize: CGFloat = missionStyle ? 16 : 20
        let iconX = x + (flushIcon ? 4 : 16)
        symbol.frame = CGRect(x: iconX, y: (h - iconSize) / 2, width: iconSize, height: iconSize)
        let textX = missionStyle ? iconX + 19 : x + Self.titleOffset
        let accessoryEdge = rightDisclosure ? disclosureX - 4 : trailing
        let available = max(0, accessoryEdge - textX)
        let countRoom = max(0, min(available * 0.36, available - Self.minimumTitleWidth - Self.accessoryGap))
        let countWidth: CGFloat
        if count.stringValue.isEmpty || countRoom < Self.spinnerWidth {
            countWidth = 0
        } else {
            let ideal = ceil(count.intrinsicContentSize.width) + 2 * Self.fieldInset
            countWidth = locationHint == nil && ideal > countRoom ? 0 : min(ideal, countRoom)
        }
        count.frame = CGRect(x: accessoryEdge - countWidth, y: (h - 15) / 2, width: countWidth, height: 15)
        spinner.frame = CGRect(x: accessoryEdge - Self.spinnerWidth, y: (h - Self.spinnerWidth) / 2,
                               width: Self.spinnerWidth, height: Self.spinnerWidth)
        let accessory = missionStyle ? (spinner.isHidden ? countWidth : Self.spinnerWidth)
            : max(countWidth, Self.spinnerWidth)
        let titleWidth = max(0, available - accessory - Self.accessoryGap)
        let titleHeight = missionStyle ? min(32, max(17, ceil(title.cell?.cellSize(forBounds:
            CGRect(x: 0, y: 0, width: titleWidth, height: 32)).height ?? 17))) : 17
        title.frame = CGRect(x: textX, y: (h - titleHeight) / 2, width: titleWidth, height: titleHeight)
        let tip = locationHint.map { "\(title.stringValue) — \($0)" }
            ?? (title.intrinsicContentSize.width > title.frame.width ? title.stringValue : nil)
        if toolTip != tip { toolTip = tip }
    }

    private func indentation(at depth: Int) -> CGFloat {
        missionStyle && compactIndent ? CGFloat(depth * 7) : HomeSidebar.offset(depth: depth, compact: compactIndent)
    }

    /// A line under each level's triangle, from the first level down to the row's own.
    private func layoutGuides(upTo depth: Int) {
        let path = CGMutablePath()
        if compactIndent, !isHeading {
            for level in 0..<depth {
                let x = (Self.lead + indentation(at: level) + 6).rounded() + 0.5
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: bounds.height))
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        guides.frame = bounds
        guides.path = path
        let guide = missionStyle ? MissionSidebarPalette.rule : Chrome.Palette.window.separator
        guides.strokeColor = Chrome.resolve(guide, in: self)
        CATransaction.commit()
    }

    var guideCount: Int { guides.path.map { p in var n = 0; p.applyWithBlock { if $0.pointee.type == .moveToPoint { n += 1 } }; return n } ?? 0 }
}
