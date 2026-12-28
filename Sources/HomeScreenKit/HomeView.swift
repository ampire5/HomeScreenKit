import AppKit
import HomeChrome
import HomeScreenModel

/// Home as one view, as in Photos: the sidebar of sources, places and the folder tree on the
/// left, the browser beside it. The sidebar follows the browser: the path to the folder on screen opens at once, and
/// the other folders along it are listed only after the folder's own listing, one at a time, so a slow share serves
/// what was asked first. ⌃⌘S (the app's menu) and the toolbar's button hide it; Tab moves the keys between the two.
public final class HomeView: NSView {
    public let browser: HomeBrowserView
    let sidebarView = HomeSidebar()
    /// Set before enabling File View tabs.
    public var usesPreviewTabs = false
    var previewTabs: FilePreviewTabs?
    var fileTabStrip: FileTabStrip?
    var fileTabs: [HomeFileTab] = []
    var fileTabIndex = 0
    var lastFileFolder: URL?
    var newTabSource: String?

    public func configureTabSources(_ sources: [String: (title: String, symbol: String)], start: String) {
        precondition(sources[start] != nil)
        browser.fileTabSources = sources
        newTabSource = start
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, newTabSource != nil, fileTabsEnabled, !isParked, !isHiddenOrHasHiddenAncestor,
           event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "t" {
            if !event.isARepeat { addFileTab() }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    /// Enable a host-rendered sidebar while retaining the split's geometry and logical tree.
    public var pilotSidebarActive: Bool {
        get { sidebarView.pilotActive }
        set { sidebarView.pilotActive = newValue }
    }
    public func showPilotSources(in view: NSView, at point: CGPoint) {
        sidebarView.presentSources(in: view, at: point)
    }
    public func pilotSidebarMenu(_ index: Int) -> NSMenu? {
        guard (0..<pilotSidebarCount).contains(index) else { return nil }
        return sidebarView.menu(forLine: index)
    }
    /// Root rows for the start page, including rows in collapsed sidebar sections.
    public func pilotStartRoots() -> (favorites: [HomeSidebarRow], places: [HomeSidebarRow]) {
        sidebarPresentation.startRoots
    }

    public let sidebarNavigation: SidebarNavigation
    public var sidebarPresentation: SidebarPresentation { sidebarNavigation.presentation }
    public var pilotSidebarCount: Int { sidebarPresentation.count }
    public var pilotSidebarCurrent: Int { sidebarPresentation.currentLine ?? -1 }
    public var onPilotSidebarChange: (() -> Void)?

    /// The logical sidebar's geometry in HomeView coordinates, including the native split inset.
    public var pilotSidebarFrame: CGRect { sidebarView.convert(sidebarView.bounds, to: self) }

    public func pilotSidebarAncestors(of line: Int) -> [[String: Any]] {
        sidebarView.pilotAncestors(of: line)
    }

    public func pilotSidebarRows(start: Int, count: Int) -> [[String: Any]] {
        sidebarView.pilotRows(start: start, count: count)
    }

    public func movePilotFavorite(_ folder: URL, before other: URL?) {
        source?.moveFavoriteFolder(folder, before: other)
    }

    public func pilotSidebarAction(_ action: String, index: Int) {
        let command: SidebarNavigation.Action
        switch action {
        case "open": command = .open
        case "toggle": command = .toggle
        case "newTab": command = .newTab
        case "fold": sidebarNavigation.foldAll(); return
        case "reveal":
            if case .folder = browser.location { onPilotSidebarChange?() }
            else { browser.show(browser.lastBrowsed, selecting: nil) }
            return
        default: sidebarView.pilotAction(action, index: index); return
        }
        routeSidebar(sidebarNavigation.perform(command, at: index))
    }

    /// The model resolves the row. This adapter owns only the host's opening policy.
    public func routeSidebar(_ destination: SidebarNavigation.Destination?) {
        switch destination {
        case .here(let location, let root):
            chosenSidebarRoot = root
            openSidebarLocation(location)
        case .newTab(let url):
            if fileTabsEnabled { openFileTab(at: .folder(url)) }
            else { onOpenSidebarFolderInNewTab?(url) }
        case nil: break
        }
    }

    public func pilotSearchFolders(_ query: String, order: FolderSearchOrder = .rank,
                                   ascending: Bool = true) async -> [URL] {
        await sidebarView.pilotSearchFolders(query, order: order, ascending: ascending)
    }

    /// The toolbar's sidebar button: the app flips `isSidebarVisible` and keeps it.
    public var onSidebarToggle: (() -> Void)?
    /// Hosts with native window tabs can open a sidebar folder there.
    public var onOpenSidebarFolderInNewTab: ((URL) -> Void)?
    /// Show a folder search above the sidebar tree. Searches never request a new listing.
    public var sidebarSearchEnabled: Bool {
        get { sidebarView.searchEnabled }
        set {
            guard newValue != sidebarView.searchEnabled else { return }
            sidebarView.searchEnabled = newValue
            sidebarNavigation.searchEnabled = newValue
        }
    }
    /// The indexed provider supplies folder sizes without probing each result.
    public var sidebarIndexedFolders: SidebarSearch.FolderLookup? {
        get { sidebarView.indexedFolders }
        set {
            sidebarView.indexedFolders = newValue
            sidebarView.searchSortEnabled = newValue != nil
        }
    }
    /// Optional host search for Shift-/. Returned URLs represent folders in relevance order.
    /// The host should cancel obsolete work when its task is cancelled.
    public var sidebarGlobalSearch: (@MainActor (String) async throws -> [URL])? {
        get { sidebarView.globalSearch }
        set { sidebarView.globalSearch = newValue }
    }
    /// The Open Folder button in the optional sidebar footer. A host supplies its trusted folder picker.
    public var onOpenFolderFromSidebar: (() -> Void)? {
        get { sidebarView.onOpenFolder }
        set { sidebarView.onOpenFolder = newValue }
    }
    /// The toolbar's house: the app shows its start page.
    public var onHome: (() -> Void)? { didSet { browser.toolbar.onHome = onHome } }
    /// A file dropped on Home. Nil leaves drops to what is under it (Home registers only while it has a handler).
    public var onDrop: ((URL) -> Void)? {
        didSet {
            if onDrop == nil { unregisterDraggedTypes() } else { registerForDraggedTypes([.fileURL]) }
        }
    }

    /// What Home is drawn on (the app's background).
    /// Unset, it is the window's background in the view's appearance and follows it; once the owner sets it, it stays.
    public var background: CGColor {
        get { customBackground ?? Chrome.resolve(Chrome.Palette.window.background, in: self) }
        set {
            customBackground = newValue
            paintBackground()
        }
    }
    /// Set by the owner (`isBackgroundCustom`): an appearance change does not replace it.
    private var customBackground: CGColor?
    var isBackgroundCustom: Bool { customBackground != nil }

    private func paintBackground() {
        layer?.backgroundColor = background
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paintBackground()
    }

    /// The sidebar shows or is collapsed: the split view item slides it, as the system's toggle does.
    public var isSidebarVisible = true {
        didSet {
            guard isSidebarVisible != oldValue else { return }
            if !isSidebarVisible {
                let hadFocus = window?.firstResponder === sidebarView || sidebarView.hasSearchFocus
                sidebarView.suspendPresentation()
                if hadFocus { window?.makeFirstResponder(browser) }
            }
            browser.toolbar.onNavigationChange?()
            if isSidebarVisible && !isParked { sidebarView.resumePresentation() }
            guard !isParked, sidebarItem.isCollapsed == isSidebarVisible else { return }
            if window?.isVisible == true, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                sidebarItem.animator().isCollapsed = !isSidebarVisible
            } else {
                sidebarItem.isCollapsed = !isSidebarVisible
            }
        }
    }

    /// Home hidden in its window while the app shows something else there (a viewer): it stays in the window as it was
    /// built, so showing it again moves no view between windows and lays nothing out from scratch (a view taken out
    /// and put back costs its whole tree: `_setWindow`, the layout engine, vibrancy, its images prepared again). Its
    /// sidebar item is collapsed meanwhile, without animation: an open one makes the system keep a sidebar's room in
    /// the window's other toolbar. Unparked, the sidebar comes back as `isSidebarVisible` says, at its width.
    public var isParked = false {
        didSet {
            guard isParked != oldValue else { return }
            if isParked {
                sidebarView.suspendPresentation()
                captureFileTab(whileParking: true)
                sidebarItem.isCollapsed = true
                inspectorItem?.isCollapsed = true
            } else {
                materializeInspectorIfNeeded()
                inspectorItem?.isCollapsed = !isInspectorVisible
                wantsInspectorWidth = true
                sidebarItem.isCollapsed = !isSidebarVisible
                if isSidebarVisible { sidebarView.resumePresentation() }
                wantsSidebarWidth = true
                needsLayout = true
            }
        }
    }

    /// The sidebar's kept width, within `HomeSidebar.widthRange`: the app sets it, the user drags the divider. Collapsed
    /// and shown again, the sidebar comes back at this width; shown, at most `widestSidebar`.
    public var sidebarWidth = HomeSidebar.width {
        didSet {
            sidebarWidth = min(max(sidebarWidth, HomeSidebar.widthRange.lowerBound), HomeSidebar.widthRange.upperBound)
            guard sidebarWidth != oldValue, !isAdoptingDrag else { return }
            wantsSidebarWidth = true
            needsLayout = true
        }
    }

    /// The widest the sidebar shows in this window: a third of it, never under `HomeSidebar.widestAlways`.
    var widestSidebar: CGFloat { max(HomeSidebar.widestAlways, (bounds.width / 3).rounded(.down)) }

    /// The width asked for is put on the divider at the next layout, when the split view has a size.
    private var wantsSidebarWidth = true {
        didSet { if wantsSidebarWidth { triedAtWidth = nil } }
    }
    /// The width follows a drag of the divider: it is not put back on it.
    private var isAdoptingDrag = false
    private var widthReport: Task<Void, Never>?
    /// Whether the divider is moving under the user's drag now: a left-button drag in this window (the split view's
    /// tracking loop makes each of its events the current one). The split view moves the divider itself too — the
    /// window not at its size yet, narrowed, the sidebar's minimum — and none of that is a width to keep.
    /// Only a drag at the divider itself counts: a release elsewhere in the window (the green button, a title-bar
    /// double click: the window narrows and the split moves the divider with it) once passed for one, and that
    /// passing width was kept and came back smaller at the next launch (the owner's report of 2026-10-27).
    lazy var isUserDrag: () -> Bool = { [weak self] in
        guard let self, let event = NSApp.currentEvent, event.window === self.window,
              event.type == .leftMouseDragged || event.type == .leftMouseUp else { return false }
        let split = self.splitController.splitView
        let x = split.convert(event.locationInWindow, from: nil).x
        return abs(x - self.sidebarPaneWidth) <= 12
    }
    /// The split view's width when the kept width was last put on the divider without holding (the split too narrow
    /// for it): it is put again once the split has another width, not at every layout.
    private var triedAtWidth: CGFloat?

    private func applySidebarWidth() {
        let split = splitController.splitView
        guard !sidebarItem.isCollapsed, split.bounds.width > 0 else { return }
        let maximum = widestSidebar
        if sidebarItem.maximumThickness != maximum { sidebarItem.maximumThickness = maximum }
        guard wantsSidebarWidth, triedAtWidth != split.bounds.width else { return }
        let target = min(sidebarWidth, maximum)
        if abs(sidebarPaneWidth - target) >= 1 { split.setPosition(target, ofDividerAt: 0) }
        // Put on a split not yet at its size (Home shown in a window still being laid out), the divider stops at the
        // sidebar's minimum: tried again when the split's width changes.
        wantsSidebarWidth = abs(sidebarPaneWidth - target) >= 1
        triedAtWidth = wantsSidebarWidth ? split.bounds.width : nil
    }

    /// The divider moved: when it is the user's drag (`isUserDrag`, the width differs from the kept one) the new width
    /// is kept, and told to the app once the pointer has been still for a moment.
    /// The sidebar's pane, up to the divider: the width the divider is set to and a drag leaves. Not the sidebar view's:
    /// on macOS 26 its glass floats 8 pt inside the pane (228 in a 236 pane, CI 2026-10-26), on macOS 27 it fills it.
    var sidebarPaneWidth: CGFloat {
        splitController.splitView.arrangedSubviews.first?.frame.width ?? sidebarView.frame.width
    }

    private func splitDidResize() {
        reportInspectorWidth()
        guard !sidebarItem.isCollapsed else { return }
        guard isUserDrag() else {
            // The split took its size (or another): a width that did not hold yet is put on the divider again.
            if wantsSidebarWidth { needsLayout = true }
            return
        }
        let width = sidebarPaneWidth.rounded()
        guard width > 0, abs(width - min(sidebarWidth, widestSidebar)) >= 1, window?.inLiveResize != true else { return }
        isAdoptingDrag = true
        sidebarWidth = width
        isAdoptingDrag = false
        widthReport?.cancel()
        widthReport = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self else { return }
            self.onSidebarWidthChange?(self.sidebarWidth)
        }
    }

    public override func layout() {
        super.layout()
        // The sidebar starts alongside the tabs. Only the file grid needs space below them.
        sidebarView.contentTopInset = max(browser.toolbarInset, sidebarView.safeAreaInsets.top)
        if tabStripHeight > 0, let inspector = inspectorItem?.viewController.view {
            let inset = max(0, tabStripHeight - safeAreaInsets.top)
            if inspector.additionalSafeAreaInsets.top != inset { inspector.additionalSafeAreaInsets.top = inset }
        }
        applySidebarWidth()
        applyInspectorWidth()
    }

    /// A folder holding one folder shows with it on one row (`home-sidebar-compact`).
    public var sidebarCompactChains: Bool {
        get { sidebarNavigation.options.compactChains }
        set { setTreeOptions { $0.compactChains = newValue } }
    }

    /// The current folder this deep under its place or deeper starts the tree again further down (0: never; else 3
    /// or more, `home-sidebar-reroot`).
    public var sidebarRerootDepth: Int {
        get { sidebarNavigation.options.rerootDepth }
        set { setTreeOptions { $0.rerootDepth = newValue } }
    }

    /// A folder's subfolders before its archives in the tree (`home-sidebar-folders-first`).
    public var sidebarFoldersFirst: Bool {
        get { sidebarNavigation.options.foldersFirst }
        set { setTreeOptions { $0.foldersFirst = newValue } }
    }

    /// Levels past the third step less, with guides (`home-sidebar-indent=compact`).
    public var sidebarCompactIndent: Bool {
        get { sidebarView.compactIndent }
        set { sidebarView.compactIndent = newValue }
    }

    private func setTreeOptions(_ change: (inout SidebarTree.Options) -> Void) {
        var options = sidebarNavigation.options
        change(&options)
        guard options != sidebarNavigation.options else { return }
        sidebarNavigation.options = options
    }

    /// The user moved the divider: the width to keep (the app writes it back and sets it next time).
    public var onSidebarWidthChange: ((CGFloat) -> Void)?

    private var inspectorItem: NSSplitViewItem?
    private var inspectorFactory: (() -> NSViewController)?
    private var inspectorCollapseObservation: NSKeyValueObservation?
    private var wantsInspectorWidth = false
    private var inspectorWidth: CGFloat = 320
    /// Docked inspector width changed by a divider drag, for the owner to persist.
    public var onInspectorWidthChange: ((CGFloat) -> Void)?
    /// The owner starts/stops its work when the inspector is shown or hidden.
    public var onInspectorVisibilityChange: ((Bool) -> Void)?
    public var isInspectorVisible = false {
        didSet {
            guard isInspectorVisible != oldValue else { return }
            materializeInspectorIfNeeded()
            browser.toolbar.showInspector(visible: isInspectorVisible)
            guard let item = inspectorItem else {
                onInspectorVisibilityChange?(isInspectorVisible)
                return
            }
            if !isInspectorVisible, let responder = window?.firstResponder as? NSView,
               responder.isDescendant(of: item.viewController.view) { window?.makeFirstResponder(browser) }
            // One layout transaction, without a repeating animation or hidden tree reconstruction.
            item.isCollapsed = isParked || !isInspectorVisible
            wantsInspectorWidth = isInspectorVisible
            browser.toolbar.showInspector(visible: isInspectorVisible)
            needsLayout = true
            onInspectorVisibilityChange?(isInspectorVisible)
        }
    }

    /// Register a one-shot factory and expose the toolbar toggle without creating a controller, view or split item.
    /// A parked Home keeps only the visibility intent; first unpark materializes it if still wanted.
    public func configureInspector(width: CGFloat = 320, make: @escaping () -> NSViewController) {
        guard inspectorItem == nil, inspectorFactory == nil else { return }
        inspectorWidth = min(400, max(280, width))
        inspectorFactory = make
        browser.toolbar.onInspector = { [weak self] in self?.isInspectorVisible.toggle() }
        browser.toolbar.showInspector(visible: isInspectorVisible)
        materializeInspectorIfNeeded()
    }

    private func materializeInspectorIfNeeded() {
        guard isInspectorVisible, !isParked, inspectorItem == nil, let factory = inspectorFactory else { return }
        inspectorFactory = nil
        installInspector(factory(), width: inspectorWidth)
    }

    /// Immediate installation for clients that already own a controller; closing it keeps its view and state alive.
    public func installInspector(_ controller: NSViewController, width: CGFloat = 320) {
        guard inspectorItem == nil else { return }
        inspectorWidth = min(400, max(280, width))
        if tabStripHeight > 0 { controller.view.additionalSafeAreaInsets.top = max(0, tabStripHeight - safeAreaInsets.top) }
        let item = NSSplitViewItem(inspectorWithViewController: controller)
        item.minimumThickness = 280
        item.maximumThickness = 400
        item.canCollapse = true
        item.isCollapsed = true
        inspectorItem = item
        splitController.addSplitViewItem(item)
        inspectorCollapseObservation = item.observe(\.isCollapsed, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, !self.isParked, let item = self.inspectorItem else { return }
                self.isInspectorVisible = !item.isCollapsed
            }
        }
        browser.toolbar.onInspector = { [weak self] in self?.isInspectorVisible.toggle() }
        if isInspectorVisible, !isParked {
            item.isCollapsed = false
            wantsInspectorWidth = true
            needsLayout = true
        }
    }

    private func applyInspectorWidth() {
        guard wantsInspectorWidth, let item = inspectorItem, !item.isCollapsed else { return }
        let split = splitController.splitView
        guard split.bounds.width > 0 else { return }
        wantsInspectorWidth = false
        split.setPosition(max(0, split.bounds.width - inspectorWidth - split.dividerThickness),
                          ofDividerAt: split.arrangedSubviews.count - 2)
    }

    private func reportInspectorWidth() {
        guard let item = inspectorItem, !item.isCollapsed, !wantsInspectorWidth,
              let event = NSApp.currentEvent, event.window === window,
              event.type == .leftMouseUp || event.type == .leftMouseDragged else { return }
        let split = splitController.splitView
        let width = item.viewController.view.frame.width.rounded()
        let edge = split.bounds.width - width
        guard abs(split.convert(event.locationInWindow, from: nil).x - edge) <= 12,
              abs(width - inspectorWidth) >= 1 else { return }
        inspectorWidth = width
        onInspectorWidthChange?(width)
    }

    /// The system's split: the sidebar item (with its material, divider, collapsing and the toolbar's tracking
    /// separator) and the browser's.
    private var tabStripHeight: CGFloat
    private var paneInsets: [NSLayoutConstraint] = []

    public func setTabStripHeight(_ height: CGFloat) {
        guard !paneInsets.isEmpty, height >= 0, height != tabStripHeight else { return }
        tabStripHeight = height
        for inset in paneInsets { inset.constant = height }
        needsLayout = true
    }
    let splitController = HomeSplitViewController()
    private let sidebarItem: NSSplitViewItem
    private var splitObservers: [any NSObjectProtocol] = []
    private var collapseObservation: NSKeyValueObservation?

    private weak var source: HomeSource?
    private var startsSidebarOnAttachment = false
    private var sidebarReload: Task<Void, Never>?
    private var chosenSidebarRoot: SidebarTree.Root?
    /// Extends the browser's edge under native window chrome without covering
    /// the interactive content. Older systems retain the ordinary browser view.
    public convenience init(source: HomeSource, extendsBrowserBackground: Bool = false, tabStripHeight: CGFloat = 0,
                            collection: BrowserCollection? = nil, sidebarNavigation: SidebarNavigation? = nil) {
        let prepared = collection == nil && sidebarNavigation == nil ? source.takePreparedBrowser() : nil
        let tab = prepared?.tab ?? BrowserTab(collection: collection ?? BrowserCollection(), sidebar: sidebarNavigation ?? SidebarNavigation())
        self.init(source: source, extendsBrowserBackground: extendsBrowserBackground, tabStripHeight: tabStripHeight,
                  tab: tab, preparedBrowser: prepared)
    }

    public convenience init(source: HomeSource, extendsBrowserBackground: Bool = false, tabStripHeight: CGFloat = 0, tab: BrowserTab) {
        self.init(source: source, extendsBrowserBackground: extendsBrowserBackground, tabStripHeight: tabStripHeight,
                  tab: tab, preparedBrowser: nil)
    }

    private init(source: HomeSource, extendsBrowserBackground: Bool, tabStripHeight: CGFloat, tab: BrowserTab, preparedBrowser: HomeBrowserView?) {
        let sidebarNavigation = tab.sidebar
        self.sidebarNavigation = sidebarNavigation
        self.tabStripHeight = tabStripHeight
        self.source = source
        let prepared = preparedBrowser
        if let prepared, prepared.source === source, prepared.superview == nil, prepared.tab === tab {
            browser = prepared
            startsSidebarOnAttachment = true
        } else {
            browser = HomeBrowserView(source: source, tab: tab)
        }
        let sidebarController = NSViewController()
        // The native split must extend beneath the titlebar, even when the host inserts
        // a tab strip. Inset the panes themselves so the system backdrop stays at the window edge.
        var insets: [NSLayoutConstraint] = []
        func pane(_ content: NSView) -> NSView {
            guard tabStripHeight > 0 else { return content }
            let wrapper = NSView()
            content.translatesAutoresizingMaskIntoConstraints = false
            wrapper.addSubview(content)
            let top = content.topAnchor.constraint(equalTo: wrapper.topAnchor, constant: tabStripHeight)
            insets.append(top)
            NSLayoutConstraint.activate([
                top,
                content.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
                content.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),
                content.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor)
            ])
            return wrapper
        }
        sidebarController.view = pane(sidebarView)
        let browserController = NSViewController()
        if extendsBrowserBackground, #available(macOS 26.0, *) {
            let background = NSBackgroundExtensionView()
            background.contentView = browser
            browserController.view = pane(background)
        } else {
            browserController.view = pane(browser)
        }
        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarController)
        super.init(frame: .zero)
        paneInsets = insets
        wantsLayer = true
        paintBackground()
        sidebarItem.minimumThickness = HomeSidebar.widthRange.lowerBound
        sidebarItem.maximumThickness = HomeSidebar.widthRange.upperBound
        splitController.addSplitViewItem(sidebarItem)
        splitController.addSplitViewItem(NSSplitViewItem(viewController: browserController))
        let split = splitController.view
        split.translatesAutoresizingMaskIntoConstraints = false
        addSubview(split)
        NSLayoutConstraint.activate([
            split.leadingAnchor.constraint(equalTo: leadingAnchor), split.trailingAnchor.constraint(equalTo: trailingAnchor),
            split.topAnchor.constraint(equalTo: topAnchor), split.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        splitController.onToggleSidebar = { [weak self] in self?.onSidebarToggle?() }
        splitObservers.append(NotificationCenter.default.addObserver(
            forName: NSSplitView.didResizeSubviewsNotification, object: splitController.splitView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.splitDidResize() }
        })
        // The divider dragged past its minimum collapses the sidebar: the app is told as for the toggle's click.
        collapseObservation = sidebarItem.observe(\.isCollapsed, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, !self.isParked, self.sidebarItem.isCollapsed == self.isSidebarVisible else { return }
                self.onSidebarToggle?()
            }
        }
        browser.onMoved = { [weak self] location in self?.moved(to: location) }
        browser.onListingComplete = { [weak self] location, entries in self?.listingComplete(location, entries: entries) }
        sidebarView.onChooseRoot = { [weak self] root in self?.chosenSidebarRoot = root }
        sidebarNavigation.folders = { [weak source] folder in
            guard let source else { throw CancellationError() }
            return try await source.folders(in: folder)
        }
        sidebarView.searchEnabled = sidebarNavigation.searchEnabled
        sidebarView.install(sidebarNavigation.presentation)
        sidebarNavigation.onChange = { [weak self] in
            guard let self else { return }
            sidebarView.currentLocation = browser.location
            sidebarView.install(sidebarPresentation)
            onPilotSidebarChange?()
        }
        sidebarView.onOpen = { [weak self] location in self?.openSidebarLocation(location) }
        sidebarView.onExpand = { [weak self] folder in self?.sidebarNavigation.expand(folder) }
        sidebarView.onCollapse = { [weak self] folder in self?.sidebarNavigation.collapse(folder) }
        sidebarView.onLocateFolder = { [weak self] in
            guard let self else { return }
            if case .folder = self.browser.location { self.sidebarView.revealCurrentFolder() }
            else { self.browser.show(self.browser.lastBrowsed, selecting: nil) }
        }
        sidebarView.onFoldFolders = { [weak self] in self?.sidebarNavigation.foldAll() }
        sidebarView.onToggleVisibility = { [weak self] in
            guard let self else { return }
            if let onSidebarToggle = self.onSidebarToggle { onSidebarToggle() }
            else { self.isSidebarVisible = false }
        }
        sidebarView.onToggleSection = { [weak self] id in self?.sidebarNavigation.toggleSection(id) }
        sidebarView.canOpenInNewTab = { [weak self] row in
            guard let self, self.fileTabsEnabled || self.onOpenSidebarFolderInNewTab != nil,
                  row.expandable, !row.isDimmed, case .folder = row.location else { return false }
            return true
        }
        sidebarView.menuItems = { [weak self] row in
            guard let self else { return [] }
            var items = self.source?.sidebarMenu(for: row) ?? []
            if self.sidebarView.canOpenInNewTab?(row) == true { items.insert(HomeFileTab.openMenuItem, at: 0) }
            return items
        }
        sidebarView.onMenu = { [weak self] id, row in
            guard let self else { return }
            if id == HomeFileTab.openMenuID, case .folder(let folder) = row.location {
                if self.fileTabsEnabled { self.openFileTab(at: row.location) }
                else { self.onOpenSidebarFolderInNewTab?(folder) }
            } else {
                self.source?.performSidebar(id, on: row)
            }
        }
        sidebarView.onMoveFavorite = { [weak self] folder, other in self?.movePilotFavorite(folder, before: other) }
        sidebarView.onEndKeys = { [weak self] in self?.browser.takeFocus() }
        sidebarView.onClickKeys = { [weak self] in self?.browser.takeFocus() }
        if !startsSidebarOnAttachment { reloadSidebar() }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if startsSidebarOnAttachment, window != nil { reloadSidebar() }
    }

    @objc func toggleSidebar(_ sender: Any?) {
        onSidebarToggle?()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// The sidebar's sections again (a volume came or went, a pin): what was opened stays.
    public func reloadSidebar() {
        startsSidebarOnAttachment = false
        sidebarReload?.cancel()
        sidebarReload = Task { @MainActor [weak self] in
            guard let sections = await self?.source?.sidebar(), !Task.isCancelled, let self else { return }
            let oldFavorites = self.sidebarNavigation.sections.first { $0.id == HomeSidebarSection.favoritesID }
            let location = self.browser.location
            self.sidebarNavigation.setSections(sections, at: location)
            let favorites = sections.first { $0.id == HomeSidebarSection.favoritesID }
            if location == .source(HomeFavorites.sourceID), oldFavorites != favorites {
                self.browser.reload()
            }
            if self.browser.hasCompleteListing, self.sidebarNavigation.hasPendingFollow {
                self.listingComplete(location, entries: self.browser.completeEntries)
            }
        }
    }

    private func openSidebarLocation(_ location: BrowserLocation) {
        browser.show(location, selecting: nil)
        if chosenSidebarRoot != nil { moved(to: location) }
    }

    var loadingFolders: Set<String> { sidebarNavigation.loadingFolders }

    private func moved(to location: BrowserLocation) {
        fileTabLocationChanged()
        sidebarNavigation.follow(location, root: chosenSidebarRoot)
        chosenSidebarRoot = nil
    }

    private func listingComplete(_ location: BrowserLocation, entries: [BrowserEntry]) {
        sidebarNavigation.listingComplete(location, entries: entries, recursive: browser.includesSubfolders)
    }

    public func sidebarFoldersChanged(_ entries: [BrowserEntry], in folder: URL) {
        sidebarNavigation.refresh(entries, in: folder)
    }

    // MARK: Keys

    public override func keyDown(with event: NSEvent) {
        if !handleSidebarSearchKey(event), !handleTab(event) { super.keyDown(with: event) }
    }

    /// Call before dispatching text to the browser's type-to-select. Text editors keep their own shortcuts.
    public func handleSidebarSearchKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, isSidebarVisible, sidebarSearchEnabled, !isParked,
              !isHiddenOrHasHiddenAncestor else { return false }
        let isTextEditor = window?.firstResponder is NSTextInputClient
        if event.keyCode == 53, sidebarView.isSearching, !isTextEditor || sidebarView.hasSearchFocus,
           event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty {
            return sidebarView.endSearch(restoreFocus: true)
        }
        guard !isTextEditor, let global = HomeSidebar.searchShortcut(event) else { return false }
        return sidebarView.focusSearch(global: global)
    }

    /// Tab from the grid to the sidebar (when it shows); a field with the keys keeps its own Tab.
    private func handleTab(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard event.keyCode == 48, flags.isEmpty, isSidebarVisible, window?.firstResponder === browser else { return false }
        window?.makeFirstResponder(sidebarView)
        return true
    }

    // MARK: Drop

    public override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        onDrop != nil && fileURL(sender) != nil ? .copy : []
    }

    public override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let onDrop, let url = fileURL(sender) else { return false }
        onDrop(url)
        return true
    }

    private func fileURL(_ info: any NSDraggingInfo) -> URL? {
        info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])?
            .first as? URL
    }
}

/// The system's split view controller with its toggle given to the app: the toolbar's Sidebar button (and the menu's
/// item) reaches `toggleSidebar(_:)` along the responder chain, and the app decides (it keeps `home-sidebar`).
final class HomeSplitViewController: NSSplitViewController {
    var onToggleSidebar: (() -> Void)?

    override func toggleSidebar(_ sender: Any?) {
        if let onToggleSidebar { onToggleSidebar() } else { super.toggleSidebar(sender) }
    }
}
