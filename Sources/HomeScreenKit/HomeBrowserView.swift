import AppKit
import HomeChrome
import HomeScreenModel

/// The file browser: a toolbar over a grid of folders and files from a `HomeSource`, as Photos draws it — the
/// folders and archives first as collection cards, then the photos, each run under its heading when both are there,
/// and a footer at the end. The app's own sources show here too: a list as collection cards (Recent, under date
/// headings), or the app's page under the toolbar (Stash). `HomeView` puts it beside the sidebar. A folder can hold tens of thousands of files, so only the rows on
/// screen and a screen's worth either side have cards, taken from a pool as the grid scrolls; a card that leaves drops
/// its picture, and one that comes back asks again (the app's own cache answers fast).
public final class HomeBrowserView: NSView {
    // MARK: Set by the app

    /// The wanted photo slot width in points; the columns are the nearest count to it. The Cards and List styles take
    /// their size step from it (`GridMetrics.SizeStep`).
    public var gridDensity = GridDensity.regular { didSet { if oldValue != gridDensity { reflow() } } }
    public var mediaPresentation = MediaPresentation.posters {
        didSet { if oldValue != mediaPresentation && (oldValue == .cinema || mediaPresentation == .cinema) { reflow() } }
    }
    private var cinemaRows: [Int: CGRect] = [:]
    public var onTabPresentation: ((MediaPresentation) -> Void)?
    var tabOrder: BrowserSort?
    public var selectedVideoFields = ["codec","bitrate","resolution","transfer","rate","dimensions","size"] {
        didSet { if oldValue != selectedVideoFields { tile() } }
    }
    public var minimalCards = false { didSet { if oldValue != minimalCards { tile() } } }

    private func reflow() {
        guard !usesPilotPresentation, let window, !live.isEmpty else { tile(); return }
        let point = document.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let target = live.first { $0.value.frame.contains(point) }
        let fallback = viewAnchor()
        let focus = target.map { GridFocus(frame: $0.value.frame, pointerY: point.y, scrollY: scrollOffset) }
        tile()
        if let focus, let i = target?.key, let frame = gridFrame(for: i) {
            scrollGrid(to: focus.offset(for: frame))
        } else if let fallback, let i = indexByID[fallback.id], let frame = gridFrame(for: i) {
            scrollGrid(to: frame.minY - fallback.offset)
        }
    }

    public var cardSize: CGFloat = 220 {
        didSet {
            if cardSize != oldValue { reflow(); publishPilotAppearance() }
            toolbar.show(cardSize: cardSize, range: cardSizeRange)
        }
    }
    /// The sizes the slider spans (the app's limits of `cardSize`).
    public var cardSizeRange: ClosedRange<CGFloat> = 60...960 {
        didSet {
            toolbar.show(cardSize: cardSize, range: cardSizeRange)
            refreshWorkspaceControls()
        }
    }
    /// Square or Aspect: a change re-tiles, the cards keep their pictures.
    public var style = GridStyle.aspect {
        didSet { if style != oldValue { toolbar.show(style: style); tile(); publishPilotAppearance() } }
    }
    /// Where the names go: a change re-tiles, the cards keep their pictures.
    public var names = GridNames.off { didSet { if names != oldValue { tile(); publishPilotAppearance() } } }
    /// In the original Square grid, names that would appear below sit on the picture.
    /// File View keeps the chosen caption position for either picture shape.
    /// Metadata display for File View cards. Toggling it leaves facts and viewing history in the listing.
    public var showsCardData = true {
        didSet { if showsCardData != oldValue, usesFileViewAppearance || files.mediaKind == .video { tile(); publishPilotAppearance() } }
    }
    public var videoMetadataOnHover = false { didSet { if oldValue != videoMetadataOnHover { tile() } } }
    public var showsVideoDuration = true { didSet { if oldValue != showsVideoDuration { tile() } } }
    private var showsInlineData: Bool { (!usesFileViewAppearance && files.mediaKind != .video) || showsCardData }
    private var shownNames: GridNames {
        files.mediaKind != .video && style == .square && !usesFileViewAppearance && (names == .below || names == .auto) ? .photo : names
    }
    /// What the files are (`FileStyle`: photos, or a video app's videos): their noun in the counts, their slot's shape
    /// and the length and progress on their pictures. Set before the first `show`; a change re-tiles.
    public var files = FileStyle.photos {
        didSet {
            guard files != oldValue else { return }
            toolbar.filesTitle = files.heading
            tile()
        }
    }
    /// The name filter, as the field shows it; setting it filters as typing does.
    public var filterText: String {
        get { filter.text }
        set {
            toolbar.filterText = newValue
            filterChanged { $0.text = newValue }
        }
    }
    /// The user asked for another style (⌥T, the style button) or names (⌥N): the app saves it and sets it back.
    public var onStyle: ((GridStyle) -> Void)?
    public var onNames: ((GridNames) -> Void)?
    /// The host's cached Favorites membership for the current folder.
    public var isFolderFavorite: ((URL) -> Bool)? { didSet { refreshFolderFavorite() } }
    public var onToggleFolderFavorite: ((URL) -> Void)? { didSet { refreshWorkspaceControls() } }
    /// Re-read cached membership after Favorites change in this or another window.
    public func refreshFolderFavorite() {
        workspaceFavoriteFolder = nil
        refreshWorkspaceControls()
        publishPilotAppearance()
    }
    public var onToggleFileViewInspector: (() -> Void)? { didSet { refreshWorkspaceControls() } }
    public var isFileViewInspectorVisible = false {
        didSet { if oldValue != isFileViewInspectorVisible { refreshWorkspaceControls(); publishPilotAppearance() } }
    }

    /// A card size step: ⌘= / ⌘− / ⌘0, ⌘ + wheel, a pinch, a mouse's side wheel.
    public var onResize: ((HomeResize) -> Void)?
    /// After every move: the app keeps the last folder.
    public var onLocation: ((BrowserLocation) -> Void)?
    /// Compatibility option for browsers that follow the pointer. False keeps click/keyboard selection stable;
    /// the card's own hover decorations are independent. Configure before the first listing.
    public var selectsOnHover = true
    /// Selection or its listing facts changed; nil when navigation/filtering removes it. No file access.
    public var onSelectionChange: ((BrowserEntry?) -> Void)?
    private var reportedSelection: BrowserEntry?
    private func reportSelection() {
        let entry = selectedEntry
        guard entry != reportedSelection else { return }
        reportedSelection = entry
        onSelectionChange?(entry)
    }
    /// The location on screen got its first complete listing, with its entries (`HomeView` gives them to the tree's
    /// node of the folder and lists the path's other folders only after it).
    var onListingComplete: ((BrowserLocation, [BrowserEntry]) -> Void)?
    /// After every move, for `HomeView` (the sidebar follows).
    var onMoved: ((BrowserLocation) -> Void)?
    var onLeaveFileTab: (() -> Void)?
    var onEnterFileTab: (() -> FileTabNavigation?)?
    var onBackToFileTab: (() -> Void)?
    var onOpenFileTab: ((URL) -> Void)?
    /// A mouse's other buttons (down: true) for the app to route (Loupe's button layout, a Logitech mouse's own
    /// events); true when taken. Nil: the back and forward buttons (3, 4) are Back and Forward here.
    public var onOtherMouse: ((NSEvent, Bool) -> Bool)?

    // MARK: External browser presentation

    /// Additional sources whose cards the host can render. Folder support is built in.
    public var pilotSourceIDs: Set<String> = [] {
        didSet {
            guard pilotActive, case .source(let id) = location,
                  oldValue.contains(id) != pilotSourceIDs.contains(id) else { return }
            updatePilotPresentation()
        }
    }

    public var pilotPlaces = false {
        didSet {
            if pilotActive && location == .places && pilotPlaces != oldValue { updatePilotPresentation() }
        }
    }

    public var pilotActive = false {
        didSet {
            guard oldValue != pilotActive, supportsPilotPresentation else { return }
            updatePilotPresentation()
        }
    }

    private func updatePilotPresentation() {
        let external = usesPilotPresentation
        if external {
            tab.rememberViewport(nativeAnchor.map { pilotViewportAnchor($0) }, offset: scroll.contentView.bounds.origin.y)
            pilotError = !((message?.isHidden) ?? true)
        }
        cancelPilotImages()
        updatePilotVisibility()
        updateLoading()
        if external {
            endRename()
            for card in live.values { putAside(card) }
            live.removeAll()
            gridEntryOffset = 0
            marginTask?.cancel()
            pendingMargin = nil
            publishPilotListing()
            if !pilotPaused { onPilotRestore?(pilotAnchor, pilotScroll) }
        } else {
            if pilotError {
                pilotError = false
                message?.isHidden = false
                updatePilotVisibility()
            }
            layoutSubtreeIfNeeded()
            tile()
            if let anchor = pilotAnchor, let index = indexByID[anchor.id], let frame = gridFrame(for: index) {
                scrollGrid(to: frame.minY - CGFloat(anchor.offset))
            } else {
                scrollGrid(to: pilotScroll)
            }
        }
        updateMotion()
    }

    /// The host parks the renderer while another view covers it.
    public var pilotPaused = false {
        didSet {
            guard oldValue != pilotPaused, usesPilotPresentation else { return }
            if pilotPaused { cancelPilotImages() }
            else { publishPilotListing() }
        }
    }

    public var pilotEntries: [BrowserEntry] { entries }
    public var pilotFolderCount: Int { containerCount }
    public var pilotListingStatus: BrowserListingStatus { tab.listingStatus }
    public var pilotPhase: String { pilotListingStatus.phase.rawValue }

    public var onPilotListing: (() -> Void)?
    public var onPilotPatch: ((String) -> Void)?
    public var onPilotImage: ((String, CGImage?) -> Void)?
    /// A position restored after the renderer receives the arranged listing.
    public var onPilotRestore: ((BrowserAnchor?, CGFloat) -> Void)?
    public var onPilotReveal: ((String) -> Void)?
    public var onPilotRename: ((BrowserEntry, Int, Int) -> Void)?
    public var onPilotAppearance: (() -> Void)?

    private var supportsPilotPresentation: Bool {
        switch location {
        case .folder: true
        case .source(let id): pilotSourceIDs.contains(id)
        case .places: pilotPlaces
        }
    }

    private var usesPilotPresentation: Bool { pilotActive && supportsPilotPresentation }
    private var pilotAnchor: BrowserAnchor? { tab.anchor }
    private var pilotScroll: CGFloat { tab.scrollOffset }
    public var imageDemand: BrowserImageDemand { tab.images }
    private var pilotSelectionImage: CGImage?
    private var publishingPilotListing = false
    private var revealPendingPilotSelection = false

    public func pilotWindow(_ ids: [String], visible: Int, width: CGFloat, coverWidth: CGFloat? = nil) {
        guard usesPilotPresentation, !pilotPaused, !isHiddenOrHasHiddenAncestor else { return }
        tab.requestImages(ids, visible: visible, width: width, coverWidth: coverWidth)
    }

    private func deliverPilotImageDemand(_ request: BrowserImageDemand.Request) {
        if let selectedID, !imageDemand.contains(selectedID), pilotSelectionImage != nil {
            pilotSelectionImage = nil
            onSelectedCardPicture?(nil)
        }
        source?.wantImages(request.ids, visible: request.visibleCount, width: request.width)
    }

    private func cancelPilotImages() {
        imageDemand.clear()
    }

    /// The first visible card and the top of the external renderer, in points.
    public func pilotReportScroll(_ anchor: BrowserAnchor?, offset: CGFloat) {
        guard usesPilotPresentation, !pilotPaused, offset.isFinite, offset >= 0 else { return }
        tab.rememberViewport(anchor, offset: offset)
    }

    private func pilotViewportAnchor(_ anchor: BrowserAnchor) -> BrowserAnchor {
        var anchor = anchor
        anchor.offset -= Double(savedAnchorInset)
        return anchor
    }

    public func pilotIndex(_ id: String) -> Int? { indexByID[id] }

    public var pilotSort: BrowserSort { sort }
    public var pilotSortKeys: [BrowserSort.Key] { sortKeys }
    public var pilotDateSections: [(title: String, count: Int)] { dateSections ?? [] }
    public func pilotChooseSort(_ key: BrowserSort.Key) { sortKeyChosen(key) }
    public func pilotContextMenu(_ id: String) -> NSMenu? {
        guard usesPilotPresentation, let index = visibleIndex(of: id), imageDemand.contains(id) else { return nil }
        let menu = NSMenu()
        let entry = entries[index]
        let origin = location
        dropRestore()
        if !selectedIDs.contains(id) { select(id: id, scrolls: false) }
        for item in cardMenuItems(for: entry) {
            HomeMenuAction.add(item.title, to: menu) { [weak self] in
                guard let self, usesPilotPresentation, !pilotPaused, location == origin,
                      let current = visibleIndex(of: id), entries[current].url == entry.url else { return }
                menuChosen(item.id, id)
            }
        }
        return menu.items.isEmpty ? nil : menu
    }

    public func pilotClick(_ id: String, action: String, command: Bool, shift: Bool) {
        guard usesPilotPresentation, !pilotPaused, visibleIndex(of: id) != nil else { return }
        guard ["open", "newTab", "select"].contains(action) else { return }
        applyPilotCommand(BrowserCardCommand(multiple: allowsMultipleSelection, middle: action == "newTab",
            command: command, shift: shift, double: action == "open"), id: id)
    }

    public func applyPilotCommand(_ action: BrowserCardCommand, id: String) {
        guard usesPilotPresentation, !pilotPaused, visibleIndex(of: id) != nil else { return }
        let previous = collection.selection
        if action.selection != nil { dropRestore() }
        tab.perform(action, id: id, selectionChanged: {
            self.reflectSelection(previous, scrolls: false)
        }, open: { entry, click in self.activate(entry.id, click) })
    }

    public func pilotMarks(_ id: String) -> (selected: Bool, unseen: Bool, paired: Bool) {
        let marks = tab.cards.marks(id, in: collection)
        return (marks.selected, marks.unseen, marks.paired)
    }

    public func pilotEntry(_ id: String) -> BrowserEntry? {
        tab.cards.entry(id, in: collection)
    }

    public func pilotItem(_ id: String) -> HomeCardItem? {
        pilotEntry(id).map(item(for:))
    }

    private func updatePilotVisibility() {
        scroll.isHidden = usesPilotPresentation || page != nil || isShowingMessage
        statusBar.isHidden = usesPilotPresentation || page != nil || statusRow.isHidden && pathRow.isHidden
        if usesPilotPresentation { workspaceControls?.isHidden = true }
        updateTopInset()
    }

    private func publishPilotAppearance() {
        guard usesPilotPresentation, !pilotPaused else { return }
        onPilotAppearance?()
    }

    private func patchPilot(_ id: String = "") {
        guard usesPilotPresentation, !pilotPaused, !publishingPilotListing, id.isEmpty || imageDemand.contains(id) else { return }
        onPilotPatch?(id)
    }

    // MARK: Read by the app

    public var location: BrowserLocation { history.current }
    // A host may opt specific sources into the same history as folders.
    var fileTabSources: [String: (title: String, symbol: String)] = [:]
    private func separateSource(_ target: BrowserLocation) -> Bool {
        if case .source(let id) = target { return fileTabSources[id] == nil }
        return false
    }
    var isAtAppSource: Bool { separateSource(location) }
    /// The last places or folder shown: where the app's "Folders" goes back to.
    public private(set) var lastBrowsed = BrowserLocation.places

    /// The selected entry's id (a session keeps it); while a restore waits for its entry, that one.
    public var lastOpenedID: String? {
        get { tab.cards.lastOpenedID }
        set {
            let previous = tab.cards.lastOpenedID
            guard newValue != previous else { return }
            tab.cards.lastOpenedID = newValue
            for card in live.values { card.isLastOpened = card.item.id == newValue }
            if let previous { patchPilot(previous) }
            if let newValue { patchPilot(newValue) }
        }
    }
    public var selection: String? { pendingSelection ?? selectedID }

    /// How far the grid is scrolled, for a session: the first card fully in view (else the first in view) and its
    /// offset below the view's top; nil at the top or with nothing on screen. While a session's anchor waits for its
    /// names, that one.
    public var anchor: BrowserAnchor? {
        if let pendingAnchor { return pendingAnchor }
        if usesPilotPresentation {
            guard var pilotAnchor else { return nil }
            pilotAnchor.offset += Double(savedAnchorInset)
            return pilotAnchor
        }
        return nativeAnchor
    }

    private var nativeAnchor: BrowserAnchor? {
        let top = scroll.contentView.bounds.origin.y
        guard top > 0, page == nil else { return nil }
        let visible = cardsVisibleRect
        let shown = live.keys.sorted().filter { gridFrame(for: $0)?.intersects(visible) == true }
        guard let i = shown.first(where: { (gridFrame(for: $0)?.minY ?? 0) >= visible.minY }) ?? shown.first,
              let frame = gridFrame(for: i) else { return nil }
        return BrowserAnchor(id: entries[i].id, offset: Double(frame.minY - top + savedAnchorInset), index: i)
    }

    /// The cards laid out now (in view and a screen either side), in order; a card's facts set while it is not among
    /// them show when it is laid out, and one laid out anew asks for its picture.
    public var liveIDs: [String] {
        usesPilotPresentation ? imageDemand.request.ids : live.keys.sorted().map { entries[$0].id }
    }

    /// The cards in view now, in order: their pictures are wanted first.
    public var visibleIDs: [String] {
        if usesPilotPresentation { return imageDemand.visibleIDs }
        let visible = cardsVisibleRect
        return live.keys.sorted().filter { gridFrame(for: $0)?.intersects(visible) == true }.map { entries[$0].id }
    }

    /// The widest picture in view, in points: the width the pictures are asked at. A row's picture is its small cover
    /// and a compact card's its square (`cardCover`), not the row or the card; a section with no cards counts not.
    public var slotWidth: CGFloat {
        if usesPilotPresentation { return imageDemand.request.width > 0 ? imageDemand.request.width : cardSize }
        let style = shownCardStyle(width: gridWidth)
        if style == .list { return metrics.listCover }
        let widths = sections.indices.filter { sections[$0].count > 0 }.map { s -> CGFloat in
            style == .cards && sections[s].kind == .collections ? metrics.cardCover : grid.slotWidth(inSection: s)
        }
        return widths.max() ?? cardSize
    }

    /// The width of a folder's or an archive's picture in the style shown, in points: a poster's slot, a compact
    /// card's square, a row's cover. In a folder with photos too, `slotWidth` is the photos' (the wider); the app
    /// makes its folder covers at this one.
    public var coverWidth: CGFloat {
        if usesPilotPresentation { return imageDemand.request.coverWidth > 0 ? imageDemand.request.coverWidth : slotWidth }
        switch shownCardStyle(width: gridWidth) {
        case .list: return metrics.listCover
        case .cards: return metrics.cardCover
        case .posters:
            let containers = sections.indices.first {
                sections[$0].kind == .collections && (sections[$0].count > 0 || gridEntryOffset > 0)
            }
            return containers.map { grid.slotWidth(inSection: $0) } ?? slotWidth
        }
    }

    /// How the folders are drawn now (the chosen style, or posters in a narrow column and outside folders): a list
    /// row's cover is four photos at 32 pt (`HomeMosaic.Layout.quad`).
    public var shownStyle: CardStyle { shownCardStyle(width: gridWidth) }

    /// The width-to-height ratio for the host's folder cover bitmap in the current presentation.
    public var folderCoverAspect: CGFloat {
        usesWideFolderPosters ? GridMetrics.wideFolderCoverAspect : 1
    }

    /// The wanted slot width for a step: for the wheel and a pinch one photo column fewer (at one column, the range's
    /// top) or one more, at the grid's width now; for ⌘= / ⌘− the next of `HomeResize.sizes`; the slider's own size;
    /// within `range`. Nil for `reset`: the app's default.
    public func cardSize(after step: HomeResize, range: ClosedRange<CGFloat>) -> CGFloat? {
        let m = metrics, columns = photoColumns
        let size: CGFloat
        switch step {
        case .larger:
            size = columns > 1 ? GridLayout.target(columns: columns - 1, width: gridWidth, gap: m.photoGap, edge: m.photoEdge)
                               : range.upperBound
        case .smaller: size = GridLayout.target(columns: columns + 1, width: gridWidth, gap: m.photoGap, edge: m.photoEdge)
        case .largerSize, .smallerSize: size = HomeResize.nextSize(after: cardSize, larger: step == .largerSize)
        case .to(let wanted): size = wanted
        case .reset: return nil
        }
        return min(range.upperBound, max(range.lowerBound, size))
    }

    /// The grid's metrics with the Cards and List styles at the card size's step.
    private var metrics: GridMetrics {
        var metrics = GridMetrics().sized(.init(cardSize: cardSize))
        if usesFileViewAppearance {
            let outerWidth = window?.contentView?.bounds.width ?? bounds.width
            let inset = min(40, max(16, (outerWidth * 0.025).rounded()))
            metrics.photoEdge = inset
            metrics.collectionEdge = inset
            metrics.fileViewCards = true
            metrics.photoGap = 12
            metrics.collectionGap = 12
            metrics.belowText = 24
            metrics.belowFacts = 16
            metrics.headerHeight = 43
            metrics.seam = 0
            metrics.wideFolderPosters = usesWideFolderPosters
            metrics.showsFolderPosterFacts = showsCardData
        }
        if files.mediaKind == .video {
            metrics.photoGap = filmstripCards ? 24 : 18
        }
        metrics.photoGap = gridDensity.gap(metrics.photoGap)
        metrics.collectionGap = gridDensity.gap(metrics.collectionGap)
        return metrics
    }

    private var usesFileViewAppearance: Bool {
        guard showsFolderSectionControls, case .folder = location else { return false }
        return true
    }

    private var usesWideFolderPosters: Bool { usesFileViewAppearance && shownStyle == .posters }

    /// Wide filmstrip slots affect files only. The host still supplies their pictures.
    public var filmstripCards = false {
        didSet {
            guard oldValue != filmstripCards else { return }
            reflow()
            if let id = selectedID, let i = visibleIndex(of: id), let frame = gridFrame(for: i) {
                document.scrollToVisible(frame)
            }
        }
    }

    private var gridPhotoAspect: CGFloat {
        if filmstripCards && shownStyle == .posters { return 5 }
        // Mixed portrait, square and landscape files need a taller common row than a video poster.
        if mediaPresentation == .cinema && shownStyle == .posters { return 1.2 }
        return usesFileViewAppearance && style == .aspect && files.mediaKind == .photo ? 1.5 : files.aspect
    }

    /// The photo columns at the grid's width now (also where there are no photos: the steps are the same).
    private var photoColumns: Int {
        let m = metrics
        return GridLayout.columns(width: gridWidth, target: cardSize, gap: m.photoGap, edge: m.photoEdge,
                                  minimumWidth: m.fileViewCards)
    }

    // MARK: State

    weak var source: HomeSource?
    public let collection: BrowserCollection
    public let tab: BrowserTab
    public var listingLoader: BrowserListingLoader { tab.listings }
    private(set) var history: BrowserHistory { get { collection.history } set { collection.history = newValue } }
    private var hasShown = false
    /// The entries on screen, in `sort` order, filtered: the containers first, then the files.
    var entries: [BrowserEntry] { collection.entries }
    /// How many of `entries` are containers (the first section).
    private var containerCount: Int { collection.containerCount }

    /// A mixed folder's heading can pin, hide its folder cards, and jump between the two runs.
    public var showsFolderSectionControls = false {
        didSet {
            guard showsFolderSectionControls != oldValue else { return }
            if !showsFolderSectionControls { folderSection = FolderSectionPosition() }
            tile()
        }
    }

    private struct GridPosition {
        var entryID: String?
        var offset: CGFloat
        var scroll: CGFloat
    }

    private struct FolderSectionPosition {
        var location: BrowserLocation?
        var beforeCollapse: GridPosition?
        var beforeJump: GridPosition?
        var jumpedToFiles = false
    }

    private var folderSection = FolderSectionPosition()
    /// Collapsing the leading run changes slot numbers, while entry indices and selection stay intact.
    private var nativeGridOffset = 0
    private var gridEntryOffset: Int {
        get { usesPilotPresentation ? (pilotFoldersFolded ? containerCount : 0) : nativeGridOffset }
        set { nativeGridOffset = newValue }
    }
    public var pilotFoldersFolded: Bool { usesPilotPresentation && collection.visibleStart > 0 }

    public func setPilotFoldersFolded(_ folded: Bool) {
        guard usesPilotPresentation else { return }
        if collection.setFoldersFolded(folded) { patchPilot() }
    }

    private var hasFolderSectionControls: Bool {
        guard showsFolderSectionControls, case .folder = location, isShowingEntries else { return false }
        return containerCount > 0 && containerCount < entries.count
    }

    // Only materialize rows touching the live pool. Caption baselines and scroll offsets
    // keep the ordinary grid height while neighbouring photos share width by aspect.
    private func composeCinemaRow(_ slot: Int) {
        let box = grid.frame(of: slot)
        var first = slot
        while first > 0 && grid.frame(of: first - 1).minY == box.minY { first -= 1 }
        var ratios: [CGFloat] = []
        var end = first
        while end < grid.count && grid.frame(of: end).minY == box.minY {
            let facts = item(for: entries[end + gridEntryOffset]).facts
            if let w = facts?.width, let h = facts?.height, w > 0, h > 0 {
                ratios.append(min(3, max(0.55, CGFloat(w) / CGFloat(h))))
            } else { ratios.append(gridPhotoAspect) }
            end += 1
        }
        let start = grid.frame(of: first).minX
        let gap = grid.metrics.photoGap
        let unit = (grid.frame(of: end - 1).maxX - start - CGFloat(ratios.count - 1) * gap) / ratios.reduce(0, +)
        var x = start
        for (offset, ratio) in ratios.enumerated() {
            let right = x + ratio * unit
            cinemaRows[first + offset] = CGRect(x: x.rounded(), y: box.minY,
                width: max(1, right.rounded() - x.rounded()), height: box.height)
            x = right + gap
        }
    }

    private func gridFrame(for index: Int) -> CGRect? {
        let slot = index - gridEntryOffset
        guard slot >= 0, slot < grid.count else { return nil }
        return cinemaRows[slot] ?? grid.frame(of: slot)
    }
    /// What the filter group and the name field leave of the listing.
    private(set) var filter: BrowserFilter { get { collection.filter } set { collection.filter = newValue } }
    private var footerText: (line: String, state: String?) { collection.footer }
    private var indexByID: [String: Int] { collection.indexByID }
    var sort: BrowserSort { collection.sortChoice.current }
    private var listing: BrowserListing? { collection.listing }
    private var hasComplete: Bool { collection.hasComplete }
    /// The complete listing changed the order on screen from the held one: its show keeps the selected card (or the
    /// first in view) where it was in the view.
    private var anchorsNextShow = false
    /// What the app says of the source on screen; nil in a folder or at the places.
    private var info: HomeSourceInfo?
    /// The date headings of a source's list (`DateGroups`), or nil for one untitled run.
    private var dateSections: [(title: String, count: Int)]? { collection.dateSections }
    /// Bumped on every move to discard presentation work for an older place.
    private var generation = 0
    static let orderInlineLimit = BrowserCollection.orderInlineLimit
    private var loadingTask: Task<Void, Never>?
    /// What to select and how far to scroll once the place's entries come (Back, Up, or the app's `show`).
    private var pendingSelection: String?
    private var pendingScroll: CGFloat?
    /// A session's scroll (`show(_:selecting:anchor:)`): taken once the names are all there or have its entry.
    private var pendingAnchor: BrowserAnchor?
    /// The scroll is a session's (its anchor waits or was taken): a selection that comes later selects without
    /// scrolling. Cleared by a move and by the user's own scroll or selection.
    private var restoredScroll = false
    var selectedID: String? { collection.selection.primaryID }
    private var selectedIDs: Set<String> { collection.selection.ids }
    /// Enables Shift ranges and Command-click toggling. Middle-click and the Return shortcuts still open tabs.
    public var allowsMultipleSelection = false {
        didSet {
            if !allowsMultipleSelection, oldValue, let selectedID { select(id: selectedID, scrolls: false) }
        }
    }
    /// The app's files the decoders could not read: their cards are faint and the arrow keys go past them, as
    /// `unavailable`'s; a change touches only the cards on screen of the files it names.
    public var unreadable: UnreadableFiles? {
        get { tab.cards.unreadable }
        set {
            tab.cards.unreadable = newValue
            unreadableObservation = newValue?.observe { [weak self] urls in self?.unreadableChanged(urls) }
            reloadUnavailableCards()
        }
    }
    private var unreadableObservation: UnreadableFiles.Observation?
    // MARK: Parts

    /// Below the window's toolbar the grid starts; without a window (tests) or a toolbar this far from its top.
    static let defaultTopInset: CGFloat = 52

    /// What the toolbar and the title bar take at the view's top: the safe area's, once the window has a toolbar.
    var toolbarInset: CGFloat {
        if showsFolderSectionControls, window?.toolbar?.isVisible != true { return 0 }
        return window?.toolbar != nil ? safeAreaInsets.top : Self.defaultTopInset
    }
    private var gridTools: HomeGridTools?
    private var gridToolsHeight: CGFloat = 0
    private var gridToolsDirty = false
    private var tabsBottom: CGFloat { toolbarInset + (fileTabHeight?.constant ?? 0) }
    var topInset: CGFloat { tabsBottom + gridToolsHeight }

    /// Called before attaching the window toolbar.
    public func useGridToolbar() {
        guard gridTools == nil else { return }
        gridTools = HomeGridTools(browser: toolbar)
        toolbar.gridChanged = { [weak self] in
            self?.gridToolsDirty = true
            self?.needsLayout = true
        }
        toolbar.gridChanged?()
    }

    public func setGridToolbarHidden(_ hidden: Bool) {
        guard gridToolsHidden != hidden else { return }
        gridToolsHidden = hidden
        gridToolsDirty = true
        needsLayout = true
    }
    private var gridToolsHidden = false
    private var fileTabStripTop: NSLayoutConstraint?
    private lazy var scrollTop = scroll.topAnchor.constraint(equalTo: topAnchor)
    private var showsFileTabStrip: Bool { fileTabStripTop != nil }
    /// With tabs, the scroll view starts below the strip. Without tabs, reserve space inside the document for the
    /// floating toolbar. These are document coordinates, independent of the browser content's top inset.
    var gridTop: CGFloat { gridTools != nil || showsFileTabStrip || usesFileViewAppearance ? 8 : topInset }
    var gridOverlayTop: CGFloat { gridTools != nil || showsFileTabStrip || usesFileViewAppearance ? 0 : topInset }
    /// Session offsets written by older builds include the chrome above the document.
    private var savedAnchorInset: CGFloat { showsFileTabStrip ? topInset - 8 : 0 }

    private var fileTabHeight: NSLayoutConstraint?

    func resizeFileTabs(_ height: CGFloat) {
        fileTabHeight?.constant = height
        updateTopInset()
    }

    func installFileTabStrip(_ strip: NSView?, height: CGFloat = FileTabStrip.height) {
        fileTabHeight = nil
        fileTabStripTop = nil
        if let strip {
            strip.translatesAutoresizingMaskIntoConstraints = false
            addSubview(strip, positioned: .below, relativeTo: loading)
            let top = strip.topAnchor.constraint(equalTo: topAnchor, constant: toolbarInset)
            fileTabStripTop = top
            let size = strip.heightAnchor.constraint(equalToConstant: height)
            fileTabHeight = size
            NSLayoutConstraint.activate([
                top, strip.leadingAnchor.constraint(equalTo: leadingAnchor),
                strip.trailingAnchor.constraint(equalTo: trailingAnchor),
                size,
            ])
        }
        updateTopInset()
    }

    /// The toolbar for the window of the app to show while Home is on screen (`window.toolbar = browser.nsToolbar`).
    public var nsToolbar: NSToolbar { toolbar.nsToolbar }

    /// Install once per browser. The host owns the current mode and its persistence.
    public func configureVideoCards(_ options: [(symbol: String, label: String, tip: String)],
                                    selected: Int, choose: @escaping (Int) -> Void) {
        toolbar.fitPreviews(width: bounds.width)
        toolbar.configurePreviews(options, selected: selected, choose: choose)
    }
    public func setVideoDetailsMenu(_ menu: NSMenu) { toolbar.detailsMenu = menu }
    public func showVideoCards(_ visible: Bool) { toolbar.showPreviews(visible) }
    public func selectVideoCards(_ index: Int) { toolbar.selectPreview(index) }

    /// The window's title and subtitle for the folder on screen (its name, and the count line under it), as the app
    /// shows them in the window: set whenever either changes.
    public var onWindowText: ((_ title: String, _ subtitle: String) -> Void)? {
        get { toolbar.onWindowText }
        set { toolbar.onWindowText = newValue }
    }

    /// The edges that follow `topInset`: the loading line's bottom and the skeleton's and a page's top.
    private lazy var loadingBottom = loading.bottomAnchor.constraint(equalTo: topAnchor, constant: Self.defaultTopInset)
    private lazy var skeletonTop = skeleton.topAnchor.constraint(equalTo: topAnchor, constant: Self.defaultTopInset)
    private var pageTop: NSLayoutConstraint?

    private func updateTopInset() {
        if let top = fileTabStripTop, top.constant != toolbarInset { top.constant = toolbarInset }
        if let gridTools {
            if gridToolsDirty && !gridToolsHidden {
                gridToolsDirty = false
                gridTools.refreshBrowser()
            }
            let visible = !gridToolsHidden && !gridTools.groups.isEmpty
            if visible {
                let end = gridTools.arrange(in: self, from: 16, to: bounds.width - 16, top: tabsBottom)
                gridToolsHeight = end.y + 44 - tabsBottom
            } else {
                gridToolsHeight = 0
                if gridToolsHidden {
                    for view in gridTools.groups { view.isHidden = true }
                }
            }
        }
        let inset = topInset
        let headerHeight = updateWorkspaceControls(inset: inset)
        let ownsViewportTop = gridTools != nil || showsFileTabStrip || usesFileViewAppearance
        if scroll.automaticallyAdjustsContentInsets == ownsViewportTop {
            scroll.automaticallyAdjustsContentInsets = !ownsViewportTop
        }
        let scrollInset = ownsViewportTop ? inset + headerHeight : 0
        if scrollTop.constant != scrollInset { scrollTop.constant = scrollInset }
        let gridInset = inset + headerHeight
        let pageInsetChanged = pageTop.map { $0.constant != inset } ?? false
        guard loadingBottom.constant != gridInset || skeletonTop.constant != gridInset || pageInsetChanged else { return }
        loadingBottom.constant = gridInset
        skeletonTop.constant = gridInset
        pageTop?.constant = inset
        needsLayout = true
    }


    let toolbar = HomeToolbarController()
    /// Runs along the bottom of the toolbar's inset while a folder loads.
    let loading = LoadingLine()
    private let skeleton = BrowserSkeleton()
    /// After this long without all the names, the skeleton says why it waits.
    var slowAfter: Duration = .seconds(3)
    private var slowTask: Task<Void, Never>?
    let scroll = GridScrollView()
    /// Under the grid: the path bar over the status line, on one material; hidden when both rows are.
    private lazy var statusBar = NSVisualEffectView()
    private lazy var statusRow = NSView()
    private lazy var statusLabel = NSTextField(labelWithString: "")
    /// Finder's path bar: the crumbs from the places down, a click goes to one. In the window's body, not its toolbar,
    /// as the HIG has path controls.
    private lazy var pathRow = NSView()
    private lazy var pathControl: NSPathControl = {
        let pathControl = NSPathControl()
        pathControl.pathStyle = .standard
        pathControl.controlSize = .small
        pathControl.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        pathControl.backgroundColor = .clear
        pathControl.focusRingType = .none
        pathControl.refusesFirstResponder = true
        pathControl.target = self
        pathControl.action = #selector(pathItemClicked(_:))
        pathControl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pathControl.translatesAutoresizingMaskIntoConstraints = false
        pathRow.addSubview(pathControl)
        NSLayoutConstraint.activate([
            pathControl.leadingAnchor.constraint(equalTo: pathRow.leadingAnchor, constant: 16),
            pathControl.trailingAnchor.constraint(lessThanOrEqualTo: pathRow.trailingAnchor, constant: -20),
            pathControl.centerYAnchor.constraint(equalTo: pathRow.centerYAnchor),
        ])
        return pathControl
    }()
    private var pathLocations: [BrowserLocation] = []
    /// The path bar shown under a folder (the app's setting); a source's page has none.
    public var showsPathBar = true {
        didSet { if showsPathBar != oldValue { updatePathBar() } }
    }
    private var message: HomeMessageView?
    /// A source's empty hint, in the middle.
    private var hint: NSTextField?
    /// The page on screen (a source's `info.page`), kept as a subview while hidden.
    var page: NSView?
    private var toast: ChromeToastView?
    private var toastLine: String?
    private(set) var renameField: BrowserRenameField?
    let document = FlippedView()
    private(set) var grid = GridLayout(sections: [], width: 0, target: 220, names: .off)
    private var sections: [GridSection] = []
    var gridWidth: CGFloat = 0
    /// The cards on screen by entry index, and the ones put aside (a pool for each kind).
    private var live: [Int: GridCard] = [:]
    public var usesMetalPosters = false {
        didSet { if oldValue != usesMetalPosters { updatePosters() } }
    }
    /// Opt-in preview gestures. Return false to keep normal folder and file activation.
    public var onPreview: ((BrowserEntry) -> Bool)?
    public var onPreviewViewport: (([BrowserEntry]) -> Void)?
    public var onPreviewPointer: ((String, CGFloat?) -> Void)? {
        didSet {
            for case let card as PhotoCard in live.values { card.onPreviewPointer = onPreviewPointer }
            for card in photoPool { card.onPreviewPointer = onPreviewPointer }
        }
    }

    /// The resident poster, without requesting an image or changing selection.
    public func previewPicture(_ id: String) -> CGImage? { card(for: id)?.image }

    public func previewRect(_ id: String) -> CGRect? {
        guard let i = visibleIndex(of: id), let card = live[i] as? PhotoCard else { return nil }
        return card.convert(card.pictureRect, to: nil)
    }

    /// The host owns this overlay. Recycling a card always detaches it.
    public func attachPreview(_ layer: CALayer?, to id: String) {
        guard let i = visibleIndex(of: id), let card = live[i] as? PhotoCard else { return }
        card.previewOverlay = layer
    }

    private func preview(at point: NSPoint) -> Bool {
        guard onPreview != nil else { return false }
        let local = document.convert(point, from: nil)
        guard let i = live.first(where: { $0.value.frame.contains(local) && $0.value is PhotoCard })?.key,
              entries.indices.contains(i) else { return false }
        return preview(entries[i])
    }

    private func preview(_ entry: BrowserEntry) -> Bool {
        guard entry.isFile, !entry.isDimmed, let onPreview else { return false }
        select(id: entry.id, scrolls: false)
        return onPreview(entry)
    }

    private var posterPlane: PosterPlane?
    private var posterUpdateQueued = false

    /// One visible-set pass for a batch of cached deliveries.
    private func schedulePosters() {
        guard usesMetalPosters, !posterUpdateQueued else { return }
        posterUpdateQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self, posterUpdateQueued else { return }
            posterUpdateQueued = false
            updatePosters()
        }
    }

    public var isShowingMetalPosters: Bool { posterPlane?.isHidden == false }
    private func updatePosters() {
        if let notify = onPreviewViewport {
            let visible = cardsVisibleRect
            let active = isWindowVisible && !scroll.isHiddenOrHasHiddenAncestor && tab.phase != .closed
            notify(active ? live.keys.sorted().compactMap { i in
                guard entries.indices.contains(i), let card = live[i] as? PhotoCard,
                      card.frame.intersects(visible), !card.isHidden else { return nil }
                return entries[i]
            } : [])
        }
        guard usesMetalPosters, tab.phase != .closed, !usesPilotPresentation, isWindowVisible, !scroll.isHiddenOrHasHiddenAncestor,
              let window else { posterPlane?.pause(); return }
        if posterPlane == nil {
            guard live.values.contains(where: { $0 is PhotoCard && $0.image != nil }) else { return }
            posterPlane = PosterPlane(document: document)
            posterPlane?.request = { [weak self] in self?.updatePosters() }
        }
        posterPlane?.update(live, visible: cardsVisibleRect, scale: window.backingScaleFactor)
    }
    private var photoPool: [PhotoCard] = []
    private var collectionPool: [CollectionCard] = []
    private var posterPool: [PosterCard] = []
    private var compactPool: [CompactCard] = []
    private var filePool: [FileCard] = []
    var rowPool: [ListRow] = []
    /// The column heads over the list's rows; made with the first list.
    var listHeader: ListHeader?
    var tableColumns: Set<TableColumn> = {
        guard let saved = UserDefaults.standard.stringArray(forKey: "HomeScreenKit.tableColumns") else { return TableColumn.standard }
        return Set(saved.compactMap(TableColumn.init(rawValue:))).union([.name])
    }()
    var availableTableColumns: Set<TableColumn> {
        tableColumns.filter { $0.isAvailable(for: files.mediaKind) }.union([.name])
    }
    /// The list's container under its rows.
    var listPlate: ListPlate?
    /// How the folders and archives of this location are drawn, from the source; a narrow column shows posters anyway.
    /// The style of this folder's cards (the View menu's checkmark).
    public internal(set) var cardStyle = CardStyle.posters {
        didSet { if oldValue != cardStyle { publishPilotAppearance() } }
    }
    /// The cards the source gave up on (`stopWaiting`): nothing more will come for them in this location.
    private var givenUp: Set<String> = []
    private var headers: [GridHeader] = []
    private(set) var workspaceControls: FileViewControls?
    private var workspaceControlsTop: NSLayoutConstraint?
    private var workspaceControlsHeight: NSLayoutConstraint?
    private var workspaceFavoriteFolder: URL?
    private var workspaceFavorite = false
    private var workspaceSelectionCount = 0
    private let footer = GridFooter()
    private var lastWanted: [String] = []
    /// The visible ids last sent, and the send of the margin that waits for scrolling to stop.
    private var lastVisibleSent: [String] = []
    private var marginTask: Task<Void, Never>?
    /// Scrolling must pause this long before the margin around the view is asked for.
    var marginDelay: Duration = .milliseconds(150)
    /// The margin ask waiting for `marginDelay`, for tests to send at once (`sendMarginNow`).
    private var pendingMargin: (all: [String], visible: Int)?

    public convenience init(source: HomeSource, collection: BrowserCollection = BrowserCollection()) {
        self.init(source: source, tab: BrowserTab(collection: collection))
    }

    public init(source: HomeSource, tab: BrowserTab) {
        self.tab = tab
        self.collection = tab.collection
        self.source = source
        super.init(frame: .zero)
        imageDemand.deliver = { [weak self] request in self?.deliverPilotImageDemand(request) }
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = document
        scroll.onPreview = { [weak self] point in self?.preview(at: point) ?? false }
        scroll.onResize = { [weak self] step in self?.onResize?(step) }
        scroll.onUserScroll = { [weak self] in self?.dropRestore() }
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification,
                                               object: scroll.contentView)
        skeleton.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(footer)
        // Without a tab strip, the grid runs under the toolbar, as in Photos.
        loading.translatesAutoresizingMaskIntoConstraints = false
        for view in [scroll, skeleton, loading] { addSubview(view) }
        NSLayoutConstraint.activate([
            loading.leadingAnchor.constraint(equalTo: leadingAnchor), loading.trailingAnchor.constraint(equalTo: trailingAnchor),
            loading.heightAnchor.constraint(equalToConstant: 2), loadingBottom, skeletonTop,
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor), scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollTop, scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            skeleton.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            skeleton.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            skeleton.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
        ])
        toolbar.show(style: style)
        toolbar.show(cardSize: cardSize, range: cardSizeRange)
        toolbar.onCrumb = { [weak self] location in self?.show(location, selecting: nil) }
        toolbar.onBack = { [weak self] in self?.goBack() }
        toolbar.onForward = { [weak self] in self?.goForward() }
        toolbar.onUp = { [weak self] in self?.goUp() }
        toolbar.onSortKey = { [weak self] key in self?.sortKeyChosen(key) }
        toolbar.onRecursive = { [weak self] in self?.toggleSubfolders() }
        toolbar.onCardStyle = { [weak self] style in self?.chooseCardStyle(style) }
        toolbar.onZoom = { [weak self] step in self?.onResize?(step) }
        toolbar.onStyle = { [weak self] style in self?.onStyle?(style) }
        toolbar.onKind = { [weak self] kind in self?.filterChanged { $0.kind = kind } }
        toolbar.onPageFilter = { [weak self] i in
            guard let self, case .source(let id) = self.location else { return }
            self.source?.pageFilterChosen(i, in: id)
        }
        toolbar.onFilterText = { [weak self] text in self?.filterChanged { $0.text = text } }
        toolbar.onPathMenu = { [weak self] in self?.listSiblings() }
        toolbar.onSiblings = { [weak self] i in self?.siblingsAsked(i) }
        toolbar.onSiblingsClosed = { [weak self] in self?.siblingTask?.cancel() }
        toolbar.configureProgress = { [weak self] progress in
            progress.onPause = { [weak self] on in
                guard let self else { return }
                self.source?.pauseThumbs(on, in: self.location)
            }
            progress.onPrepare = { [weak self] in
                guard let self else { return }
                self.source?.prepareSubtree(of: self.location)
            }
            progress.onStopSubtree = { [weak self] in
                guard let self else { return }
                self.source?.stopSubtree(in: self.location)
            }
        }
        if let id = source.initialToolbarSource(for: self) {
            let info = source.info(for: id)
            if info.page == nil {
                toolbar.show(title: info.title)
                toolbar.show(sort: source.sort(for: .source(id)), keys: info.sortKeys)
                toolbar.show(filter: .all, visible: false)
                toolbar.show(pageFilters: info.pageFilters, selected: info.pageFilters.isEmpty ? nil : 0)
                toolbar.show(cardStyle: .posters, visible: false)
            }
        }
        toolbar.onFilterEnd = { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// An arrow over the browser, whatever the view under it would show (a photo's hand cursor).
    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if !trackingAreas.contains(where: { $0.owner === self }) {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.cursorUpdate, .activeInKeyWindow, .inVisibleRect],
                                           owner: self))
        }
    }

    public override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }

    // MARK: Moving

    public private(set) var includesSubfolders = false

    var canIncludeSubfolders: Bool {
        guard case .folder(let folder) = location else { return false }
        return source?.supportsRecursiveListing(in: folder) == true
    }

    private func toggleSubfolders() {
        guard canIncludeSubfolders else { return }
        includesSubfolders.toggle()
        pendingSelection = selectedID
        pendingAnchor = nil
        pendingScroll = nil
        load()
    }

    var fileTabNavigation: FileTabNavigation {
        var state = FileTabNavigation(at: location)
        state.history = history
        state.selection = selection
        state.anchor = anchor
        state.includesSubfolders = includesSubfolders
        state.history.remember(selection: selection, scroll: pendingScroll ?? scrollOffset)
        return state
    }

    /// Resume a live folder after its presentation host changes. Install its filter before
    /// subscribing so even a synchronous cached listing restores the correct viewport.
    public func resumeFolder(history: BrowserHistory, selection: String?, anchor: BrowserAnchor?,
                             filter: BrowserFilter, includesSubfolders: Bool,
                             selectionBookmark: BrowserSelection.Bookmark? = nil) {
        guard case .folder = history.current else { return }
        var state = FileTabNavigation(at: history.current)
        state.history = history
        state.selection = selection
        state.anchor = anchor
        state.includesSubfolders = includesSubfolders
        activateFileTab(state, initialFilter: filter, selectionBookmark: selectionBookmark)
    }

    /// A tab switch replaces the navigation state even when both tabs point at the same path.
    func activateFileTab(_ state: FileTabNavigation, selecting: String? = nil, initialFilter: BrowserFilter? = nil,
                         selectionBookmark: BrowserSelection.Bookmark? = nil) {
        history = state.history
        collection.setFoldersFolded(false)
        folderSection = FolderSectionPosition(location: location)
        includesSubfolders = state.includesSubfolders && canIncludeSubfolders
        hasShown = true
        tab.cards.resetPlace()
        let keepAnchor = selecting == nil || selecting == state.selection
        pendingSelection = selecting ?? state.selection
        pendingAnchor = keepAnchor ? state.anchor : nil
        pendingScroll = keepAnchor && state.anchor == nil ? state.history.scroll(for: location) ?? 0 : nil
        restoredScroll = pendingAnchor != nil
        if lastLoaded == location { lastLoaded = nil }
        load(initialFilter: initialFilter, selectionBookmark: selectionBookmark)
    }

    /// Opens `location` and selects `selecting` there (nil: what was selected there last time). The folder already on
    /// screen with its complete listing (the viewer going back to it) keeps its cards and pictures: `selecting` is
    /// selected at once and the folder is listed again behind them (`refresh`). `anchor`: a session's scroll, in place
    /// of the one remembered for the place.
    public func show(_ location: BrowserLocation, selecting: String?, anchor: BrowserAnchor? = nil) {
        if hasShown, location == self.location, hasComplete, page == nil, !isShowingMessage {
            return refresh(selecting: selecting)
        }
        if isAtAppSource, separateSource(location) {
            rememberPlace()
            history.go(to: location)
        } else if isAtAppSource, var navigation = onEnterFileTab?() {
            if navigation.history.current != location {
                navigation.history.go(to: location)
                navigation.selection = navigation.history.selection(for: location)
                navigation.anchor = nil
                navigation.includesSubfolders = false
            }
            if let anchor { navigation.anchor = anchor }
            activateFileTab(navigation, selecting: selecting)
            return
        } else if separateSource(location), let onLeaveFileTab {
            onLeaveFileTab()
            history = BrowserHistory(start: location)
            hasShown = true
        } else if hasShown {
            rememberPlace()
            history.go(to: location)
        } else {
            history = BrowserHistory(start: location)
            hasShown = true
        }
        includesSubfolders = false
        tab.cards.resetPlace()
        pendingSelection = selecting ?? history.selection(for: location)
        pendingScroll = selecting == nil && anchor == nil ? history.scroll(for: location) : nil
        pendingAnchor = anchor
        restoredScroll = anchor != nil
        load()
    }

    /// The place on screen shown again without wiping it: the cards, their pictures, facts, the filter, the scroll and
    /// the progress stay; `selecting` (nil: the selection as it is) is selected now, or once a listing has it. The
    /// listing already open goes on (the app relists into it: its watcher's re-read when the viewer goes), so nothing
    /// is listed twice at once; only a stream that has ended is opened again. A names-only part changes nothing
    /// (`apply`); a complete one replaces the entries by id.
    private func refresh(selecting: String?) {
        siblingTask?.cancel()
        if let selecting {
            if indexByID[selecting] != nil {
                pendingSelection = nil
                select(id: selecting)
            } else {
                pendingSelection = selecting
            }
            pendingScroll = nil
        }
        if !listingLoader.isListing { subscribe() }
        onLocation?(location)
        onMoved?(location)
        // Its listing is complete as it is: the sidebar may list the path now.
        onListingComplete?(location, listing?.entries ?? [])
    }

    /// The source's listings of the place on screen, as they come, until the next move.
    private func subscribe() {
        guard tab.phase != .closed, let source else { return }
        tab.subscribe(from: source, recursive: includesSubfolders) { [weak self] change in
            self?.present(change)
        } onFailure: { [weak self] error in
            self?.listFailed(error)
        }
    }

    /// The listing on screen was kept by the app and is not checked yet (`BrowserListing.isProvisional`).
    var isChecking: Bool { listing?.isProvisional == true }

    /// The share's complete listing replaced a kept one: the pictures are asked again (with the stamps now known) and
    /// the sidebar has the folder's checked entries.
    private func endChecking(_ new: BrowserListing) {
        lastWanted = []
        lastVisibleSent = []
        onListingComplete?(location, new.entries)
        updateLoading()
        updateSubtitle()
    }

    /// The window closes: no more listing, timers or toasts.
    public func stop() {
        generation += 1
        posterPlane?.pause()
        tab.transition(to: .closed)
        loadingTask?.cancel()
        toast?.hide()
        cancelPilotImages()
        marginTask?.cancel()
        pendingMargin = nil
        slowTask?.cancel()
        loading.run(false)
        skeleton.stop()
        endRename()
        resetProgress()
    }

    /// The places again (a volume came or went), if they are on screen.
    public func reloadPlaces() {
        if location == .places { load() }
    }

    /// The location on screen listed again, its selection, scroll and name filter kept (the app's list changed).
    public func reload() {
        freeSpaceAsked.remove(location)
        let scroll = scrollOffset
        let anchor = usesPilotPresentation ? self.anchor : nil
        rememberPlace()
        pendingSelection = selectedID
        pendingAnchor = anchor
        pendingScroll = anchor == nil ? scroll : nil
        restoredScroll = anchor != nil
        load(keepingFilter: true)
    }

    /// The page filter's lit segment, as the page now shows (nil: none).
    public func showPageFilter(_ index: Int?) {
        guard let info, !info.pageFilters.isEmpty else { return }
        toolbar.show(pageFilters: info.pageFilters, selected: index)
    }

    /// Back, Forward and Up (⌘[ / ⌘] / ⌘↑, the bar's buttons; the app routes a mouse's side buttons here).
    public func goBack() {
        if isAtAppSource, !history.canGoBack, let onBackToFileTab {
            onBackToFileTab()
            return
        }
        navigate(.back)
    }

    public func goForward() {
        navigate(.forward)
    }

    public var pilotSelectionRevision: Int { collection.selection.revision }
    public var pilotSelectionCount: Int { collection.visibleSelectionCount }

    public func openSelectedEntry() {
        if let index = actionableSelectedIndex { activate(entries[index].id, .open) }
    }

    public func goUp() {
        guard case .folder(let url) = location else { return }
        navigate(.up(parent: source?.parent(of: url) ?? .places))
    }

    private func navigate(_ move: BrowserTab.Move) {
        pendingAnchor = nil
        restoredScroll = false
        guard let arrival = tab.navigate(move, offset: scrollOffset) else { return }
        includesSubfolders = false
        pendingSelection = arrival.selection
        pendingScroll = arrival.scroll
        load()
    }

    private func rememberPlace() {
        pendingAnchor = nil
        restoredScroll = false
        history.remember(selection: selectedID, scroll: scrollOffset)
    }

    private func load(keepingFilter: Bool = false, initialFilter: BrowserFilter? = nil,
                      selectionBookmark: BrowserSelection.Bookmark? = nil) {
        guard tab.phase != .closed else { return }
        if folderSection.location != location { folderSection = FolderSectionPosition(location: location) }
        generation += 1
        let generation = generation
        tab.resetListing(keepingFilter: keepingFilter)
        collection.resumeSelection(selectionBookmark)
        siblingTask?.cancel()
        dropSiblingLists()
        loadingTask?.cancel()
        cancelPilotImages()
        revealPendingPilotSelection = false
        anchorsNextShow = false
        askFreeSpace()
        // A filter is for the place it was set in: a move starts with everything shown. The progress pill was the old
        // folder's: it goes out at once (a reload of the same place keeps both).
        if !keepingFilter {
            if let initialFilter { filter = initialFilter }
            toolbar.filterText = filter.text
            resetProgress()
        }
        endRename()
        hideMessage()
        reportSelection()
        tile()
        scroll.contentView.scroll(to: .zero)
        toolbar.show(subtitle: "")
        loadingTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, self.generation == generation, self.listing == nil || !self.isShowingEntries else { return }
            self.toolbar.show(subtitle: "Loading…")
        }
        if case .source(let id) = location { info = source?.info(for: id) } else { info = nil; lastBrowsed = location }
        let savedOrder: BrowserSort?
        if case .folder = location { savedOrder = tabOrder } else { savedOrder = nil }
        collection.beginOrder(savedOrder ?? source?.sort(for: location) ?? .standard)
        cardStyle = source?.cardStyle(for: location) ?? .posters
        tab.cards.resetSummaries()
        givenUp = []
        tab.listingEmptyHint = info?.emptyHint
        showPage(info?.page)
        if page != nil {
            // A page lists nothing: it is complete as it is.
            loadingTask?.cancel()
            collection.accept(BrowserListing(entries: [], complete: true))
            slowTask?.cancel()
            updateLoading()
        } else {
            startSlowWatch(generation)
            updateLoading()
            subscribe()
        }
        updateBar()
        if !keepingFilter { takeKeysBack() }
        if location != lastLoaded {
            source?.moved(from: lastLoaded, to: location)
            lastLoaded = location
        }
        onLocation?(location)
        onMoved?(location)
        // A place visited earlier: its kept listing now, in this turn, after the move was told (its completeness is
        // told to the sidebar after it), not after the stream's hops.
        if page == nil, self.generation == generation, let source,
           let kept = listingLoader.cachedListing(from: source, at: location, recursive: includesSubfolders) {
            tab.usingCachedListing = true
            apply(kept)
        } else {
            publishPilotListing()
        }
    }

    /// A move gives the keys back to the grid when they were left with something of the browser's that no longer
    /// has a use for them: the filter field (its text just went), a page now hidden, or nothing at all. The sidebar,
    /// reached by Tab, keeps them; so does a page shown now (`showPage`).
    private func takeKeysBack() {
        guard let window, page == nil, renameField == nil else { return }
        switch window.firstResponder {
        case nil, is NSWindow: break
        case let text as NSText:   // a field's editor: the filter's, which is ours
            guard let field = text.delegate as? NSView, field.isDescendant(of: self) else { return }
        case let view as NSView:
            guard view !== self, view.isDescendant(of: self) else { return }
        default: return
        }
        window.makeFirstResponder(self)
    }

    /// The keys to the browser's content: the page when one is shown, else the grid (a click in the sidebar, Tab).
    public func takeFocus() {
        window?.makeFirstResponder(page ?? self)
    }

    /// A name is being typed in the grid (`BrowserTypeSelect.isTyping`): a key the app would take for itself while
    /// the browser has the keys (F for full screen) goes to the name instead.
    public func isTypingName(at time: TimeInterval) -> Bool { typeSelect.isTyping(at: time) }

    /// A click on the grid's empty space takes the keys from the filter or the sidebar, as in Finder.
    public override func mouseDown(with event: NSEvent) {
        if page == nil { window?.makeFirstResponder(self) }
    }

    /// The location the last load was for: a reload is no move.
    private var lastLoaded: BrowserLocation?

    /// The source's page under the toolbar in place of the grid, or the grid again (nil).
    private func showPage(_ new: NSView?) {
        if let page, page !== new { page.isHidden = true }
        page = new
        pageTop = nil
        if let new {
            if new.superview !== self {
                new.removeFromSuperview()
                new.translatesAutoresizingMaskIntoConstraints = false
                addSubview(new, positioned: .below, relativeTo: loading)
                NSLayoutConstraint.activate([
                    new.leadingAnchor.constraint(equalTo: leadingAnchor), new.trailingAnchor.constraint(equalTo: trailingAnchor),
                    new.bottomAnchor.constraint(equalTo: bottomAnchor),
                ])
            }
            if let existing = constraints.first(where: { $0.firstItem === new && $0.firstAttribute == .top }) {
                pageTop = existing
                if existing.constant != topInset { existing.constant = topInset }
            } else {
                pageTop = new.topAnchor.constraint(equalTo: topAnchor, constant: topInset)
                pageTop?.isActive = true
            }
            new.isHidden = false
            window?.makeFirstResponder(new)
        }
        scroll.isHidden = usesPilotPresentation || new != nil || isShowingMessage
    }

    var isGridHidden: Bool { scroll.isHidden }
    var hintText: String? { hint?.isHidden == false ? hint?.stringValue : nil }

    /// The order entries go on screen in: `sort`, or until the complete listing that a sort by date or size needs, the
    /// held one (`heldSort`); nil shows none.
    private var shownSort: BrowserSort? { collection.shownSort }

    /// Whether entries are on screen: a sort by date or size shows none until the complete listing, unless it was
    /// chosen over a grid that stays.
    private var isShowingEntries: Bool { shownSort != nil }

    private func apply(_ new: BrowserListing) {
        if let change = tab.receive(new, fromStream: false) { present(change) }
    }

    private func present(_ change: BrowserTab.ListingChange) {
        let new = change.input
        if change.verified { endChecking(new) }
        guard change.requiresLayout else { publishPilotListing(); return }
        if change.firstComplete {
            lastWanted = []
            lastVisibleSent = []
            onListingComplete?(location, new.entries)
            if change.orderChanged { anchorsNextShow = true }
        }
        defer { updateLoading() }
        guard let shownSort else {
            publishPilotListing()
            return
        }
        collection.submit(new, sort: shownSort, info: arrangeInfo) { [weak self] arranged in
            self?.show(arranged, of: new)
        }
    }

    typealias ArrangeInfo = BrowserCollection.Options
    typealias Arranged = BrowserCollection.Snapshot
    private var arrangeInfo: ArrangeInfo {
        ArrangeInfo(noun: info?.noun, groupsByDate: info?.groupsByDate == true && shownSort?.key == .date,
                    fileNoun: files.noun, preservesOrder: info?.preservesOrder == true)
    }

    /// Off the main actor for a big listing: nothing here touches the view.
    nonisolated static func arrange(_ listing: BrowserListing, sort: BrowserSort, filter: BrowserFilter,
                                    info: ArrangeInfo = ArrangeInfo(noun: nil, groupsByDate: false)) -> Arranged {
        BrowserCollection.arrange(listing, sort: sort, filter: filter, info: info)
    }

    /// `listing`'s entries in order on screen, the selection and scroll kept or restored.
    private func show(_ arranged: Arranged, of new: BrowserListing) {
        loadingTask?.cancel()
        let externalAnchor = anchorsNextShow && usesPilotPresentation ? pilotAnchor : nil
        let anchor = anchorsNextShow && !usesPilotPresentation ? viewAnchor() : nil
        anchorsNextShow = false
        publishingPilotListing = usesPilotPresentation
        let previous = collection.selection
        collection.install(arranged, selecting: pendingSelection)
        if entries.isEmpty { reportSelection() }
        tile()
        if let field = renameField, indexByID[field.entryID] == nil { endRename() }
        let restored = pendingSelection != nil && selectedID == pendingSelection
        if restored { pendingSelection = nil }
        reflectSelection(previous, scrolls: restored && pendingScroll == nil && !restoredScroll)
        publishingPilotListing = false
        // A scroll remembered for the place is for its own order, not the held one.
        if usesPilotPresentation {
            publishPilotListing(keeping: externalAnchor, presentedSort: arranged.sort, more: new.more)
        } else if let y = pendingScroll, !entries.isEmpty, arranged.sort == sort {
            pendingScroll = nil
            scrollGrid(to: y)
        } else if let anchor, let i = indexByID[anchor.id], let frame = gridFrame(for: i) {
            scrollGrid(to: frame.minY - anchor.offset)
        } else if let saved = pendingAnchor, arranged.sort == sort, indexByID[saved.id] != nil || !new.more {
            // The entry, or once the names are all there, the one at its index; none, the top.
            pendingAnchor = nil
            if let i = saved.target(count: entries.count, index: { indexByID[$0] }), let frame = gridFrame(for: i) {
                scrollGrid(to: frame.minY + savedAnchorInset - CGFloat(saved.offset))
            }
        }
        updateSubtitle()
    }

    private func publishPilotListing(keeping anchor: BrowserAnchor? = nil,
                                     presentedSort: BrowserSort? = nil, more: Bool? = nil) {
        guard usesPilotPresentation, !pilotPaused, !isHiddenOrHasHiddenAncestor else { return }
        imageDemand.invalidate()
        onPilotListing?()
        let inPlaceOrder = (presentedSort ?? shownSort) == sort
        if let y = pendingScroll, !entries.isEmpty, inPlaceOrder {
            pendingScroll = nil
            onPilotRestore?(nil, y)
        } else if let anchor, indexByID[anchor.id] != nil {
            onPilotRestore?(anchor, pilotScroll)
        } else if let saved = pendingAnchor, inPlaceOrder,
                  indexByID[saved.id] != nil || !(more ?? namesPending) {
            pendingAnchor = nil
            onPilotRestore?(pilotViewportAnchor(saved), pilotScroll)
        } else if revealPendingPilotSelection, let selectedID {
            onPilotReveal?(selectedID)
        }
        revealPendingPilotSelection = false
    }

    /// The selected card when it is in view, else the first card in view, and how far below the view's top it is; none
    /// while the grid is at its top (it stays there, on the new order's first cards).
    private func viewAnchor() -> (id: String, offset: CGFloat)? {
        guard scroll.contentView.bounds.origin.y > 0 else { return nil }
        let visible = visibleIDs
        guard let id = selectedID.flatMap({ visible.contains($0) ? $0 : nil }) ?? visible.first,
              let i = indexByID[id], let frame = gridFrame(for: i) else { return nil }
        return (id, frame.minY - scrollOffset)
    }

    private var hasStatusBar = false

    private func installStatusBar() {
        guard !hasStatusBar else { return }
        hasStatusBar = true
        statusRow.isHidden = true
        pathRow.isHidden = true
        addSubview(statusBar)
        statusBar.material = .underWindowBackground
        statusBar.blendingMode = .withinWindow
        statusBar.state = .followsWindowActiveState
        statusBar.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingMiddle
        statusLabel.maximumNumberOfLines = 1
        // A long selected name must truncate before the split view grows the window.
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusRow.addSubview(statusLabel)
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        statusBar.addSubview(line)
        let rows = NSStackView(views: [pathRow, statusRow])
        rows.orientation = .vertical
        rows.spacing = 0
        rows.translatesAutoresizingMaskIntoConstraints = false
        statusBar.addSubview(rows)
        NSLayoutConstraint.activate([
            statusBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: bottomAnchor),
            rows.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor),
            line.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor),
            line.topAnchor.constraint(equalTo: statusBar.topAnchor),
            rows.topAnchor.constraint(equalTo: statusBar.topAnchor),
            rows.bottomAnchor.constraint(equalTo: statusBar.bottomAnchor),
            pathRow.widthAnchor.constraint(equalTo: rows.widthAnchor),
            pathRow.heightAnchor.constraint(equalToConstant: 24),
            statusRow.widthAnchor.constraint(equalTo: rows.widthAnchor),
            statusRow.heightAnchor.constraint(equalToConstant: 24),
            statusLabel.leadingAnchor.constraint(equalTo: statusRow.leadingAnchor, constant: 20),
            statusLabel.trailingAnchor.constraint(equalTo: statusRow.trailingAnchor, constant: -20),
            statusLabel.centerYAnchor.constraint(equalTo: statusRow.centerYAnchor),
        ])
    }

    /// Under the path: while names come, how many; else the selected card; else the footer line.
    private func updateSubtitle() {
        refreshWorkspaceControls(selectionChanged: true)
        reportSelection()
        let loading = listing?.more == true ? listing?.entries.count : nil
        var line = loading.map { "Loading… \(BrowserSummary.number($0))" } ?? footerText.line
        if loading == nil, let state = footerText.state, !state.isEmpty {
            line = [line, state].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        // The room the volume has goes at the end of every line but the count of names still coming.
        if loading == nil, !line.isEmpty, let room = VolumeSpace.line(free: freeSpace[location]) { line += " · " + room }
        if isChecking { line = line.isEmpty ? "Checking…" : "Checking… · " + line }
        toolbar.show(subtitle: line)
        let selected = loading == nil ? BrowserSummary.selection(selectedEntry, fileNoun: files.noun) : ""
        let status = selected.isEmpty ? line : selected
        guard hasStatusBar || !status.isEmpty else { return }
        installStatusBar()
        statusLabel.stringValue = status
        statusLabel.toolTip = status.isEmpty ? nil : status
        statusRow.isHidden = statusLabel.stringValue.isEmpty
        statusBar.isHidden = usesPilotPresentation || page != nil || statusRow.isHidden && pathRow.isHidden
    }

    /// The path bar from the crumbs: under a folder and the places, not on a source's page.
    private func updatePathBar() {
        let crumbs = gridTools == nil && info == nil && showsPathBar ? path() : []
        pathLocations = crumbs.map(\.location)
        guard hasStatusBar || !crumbs.isEmpty else { return }
        installStatusBar()
        pathRow.isHidden = crumbs.isEmpty || toolbar.embeddedSearch != nil
        statusBar.isHidden = usesPilotPresentation || page != nil || statusRow.isHidden && pathRow.isHidden
        guard !crumbs.isEmpty else { return }
        pathControl.pathItems = crumbs.indices.map { i in
            let item = NSPathControlItem()
            item.title = crumbs[i].title
            item.image = Self.pathIcon(crumbs[i].location == .places ? .places : i == 1 ? .volume : .folder)
            return item
        }
    }

    private enum PathIcon { case places, volume, folder }

    /// Finder's icons by kind, not each folder's own: nothing is read from a share to draw the bar.
    private static func pathIcon(_ kind: PathIcon) -> NSImage {
        switch kind {
        case .places: placesIcon
        case .volume: volumeIcon
        case .folder: folderIcon
        }
    }

    private static let placesIcon = smallIcon(NSImage(named: NSImage.computerName) ?? NSWorkspace.shared.icon(for: .volume))
    private static let volumeIcon = smallIcon(NSWorkspace.shared.icon(for: .volume))
    private static let folderIcon = smallIcon(NSWorkspace.shared.icon(for: .folder))

    private static func smallIcon(_ icon: NSImage) -> NSImage {
        let image = icon.copy() as! NSImage
        image.size = NSSize(width: 16, height: 16)
        return image
    }

    @objc private func pathItemClicked(_ sender: NSPathControl) {
        guard let item = sender.clickedPathItem, let i = sender.pathItems.firstIndex(of: item) else { return }
        goToPathItem(i)
    }

    /// Path bar item `i`: its folder, unless it is the one shown.
    func goToPathItem(_ i: Int) {
        guard pathLocations.indices.contains(i), pathLocations[i] != location else { return }
        show(pathLocations[i], selecting: nil)
    }

    var selectionInfoText: String { hasStatusBar ? statusLabel.stringValue : "" }

    /// The bytes free on the volume of each folder shown, from the source's answer; the folders asked already (an answer
    /// that did not come is not asked for again until `reload`).
    private var freeSpace: [BrowserLocation: Int64] = [:]
    private var freeSpaceAsked: Set<BrowserLocation> = []

    /// Asks the source how much room the volume of the folder on screen has, once for each folder.
    private func askFreeSpace() {
        guard case .folder = location, let source, freeSpaceAsked.insert(location).inserted else { return }
        let asked = location
        Task(priority: .utility) { @MainActor [weak self] in
            guard let room = await source.freeSpace(for: asked), let self else { return }
            self.freeSpace[asked] = room
            if self.location == asked { self.updateSubtitle() }
        }
    }

    // MARK: Loading

    /// Names still to come (none yet, or more of them follow).
    private var namesPending: Bool { listing == nil || listing?.more == true }

    /// The line under the bar until the complete listing; the skeleton while nothing is on screen.
    private func updateLoading() {
        let failed = isShowingMessage
        if usesPilotPresentation {
            message?.isHidden = true
            hint?.isHidden = true
            loading.run(false)
            skeleton.isHidden = true
            skeleton.stop()
            slowTask?.cancel()
            return
        }
        let empty = hasComplete && entries.isEmpty && !failed && page == nil && !(info?.emptyHint.isEmpty ?? true)
            && !filter.isActive
        if empty, let text = info?.emptyHint {
            let hint = self.hint ?? makeHint()
            hint.stringValue = text
            hint.isHidden = false
        } else {
            hint?.isHidden = true
        }
        loading.run((!hasComplete || isChecking) && !failed)
        let showSkeleton = entries.isEmpty && !hasComplete && !failed
        skeleton.isHidden = !showSkeleton
        // Started on the first load too: the skeleton is not hidden before it.
        if showSkeleton != skeleton.isActive {
            if showSkeleton { skeleton.start() } else { skeleton.stop() }
        }
        skeleton.cardSize = cardSize
        if !namesPending || failed { slowCaption = nil }
    }

    private func makeHint() -> NSTextField {
        let hint = NSTextField(wrappingLabelWithString: "")
        hint.font = Chrome.Text.font(.body)
        hint.alignment = .center
        hint.textColor = .secondaryLabelColor
        hint.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hint, positioned: .above, relativeTo: skeleton)
        NSLayoutConstraint.activate([
            hint.centerXAnchor.constraint(equalTo: centerXAnchor),
            hint.centerYAnchor.constraint(equalTo: centerYAnchor),
            hint.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -32),
        ])
        self.hint = hint
        return hint
    }

    /// Past `slowAfter` without all the names: what it waits for, and how long it has, every half second.
    private func startSlowWatch(_ generation: Int) {
        slowTask?.cancel()
        slowCaption = nil
        let started = ContinuousClock.now
        slowTask = Task { @MainActor [weak self] in
            guard let after = self?.slowAfter else { return }
            try? await Task.sleep(for: after)
            while let self, self.generation == generation, !Task.isCancelled, self.namesPending, !self.isShowingMessage {
                let seconds = Int((ContinuousClock.now - started) / .seconds(1))
                let count = self.listing?.entries.count ?? 0
                self.slowCaption = count == 0
                    ? ("Waiting for the share…", "\(seconds) s · ⌘[ Back")
                    : ("Slow folder", "\(count) items so far · \(seconds) s")
                try? await Task.sleep(for: .milliseconds(500))
            }
            if let self, self.generation == generation { self.slowCaption = nil }
        }
    }

    /// The skeleton's middle line while names are slow to come; with entries on screen it shows over them, in the bar's
    /// count only.
    private var slowCaption: (String, String)? {
        didSet {
            skeleton.show(title: slowCaption?.0, detail: slowCaption?.1)
        }
    }

    /// The location on screen has had its complete listing.
    var hasCompleteListing: Bool { hasComplete }
    /// The entries of that complete listing (none before it), unfiltered.
    var completeEntries: [BrowserEntry] { hasComplete ? listing?.entries ?? [] : [] }
    var isShowingLoadingLine: Bool { loading.isRunning }
    var isSkeletonMoving: Bool { skeleton.isMoving }
    var isShowingSkeleton: Bool { !skeleton.isHidden }
    var skeletonPictureFrames: [CGRect] { skeleton.pictureFrames }
    var slowText: String? { slowCaption.map { "\($0.0)\n\($0.1)" } }

    /// The folder could not be listed: why, in place of the grid; Up and Back still work. After its complete listing
    /// (a relist behind the grid failed: the share dropped) the grid stays and the failure is a toast.
    private func listFailed(_ error: Error) {
        loadingTask?.cancel()
        guard case .folder(let url) = location else {
            publishPilotListing()
            updateLoading()
            return
        }
        if hasComplete {
            // A kept listing stays, unchecked: the toast says why, the checking line goes.
            showToast("Could not list \(url.lastPathComponent): \(error.localizedDescription)")
            updateSubtitle()
            publishPilotListing()
            return updateLoading()
        }
        toolbar.show(subtitle: "")
        let message = self.message ?? makeMessage()
        message.show(title: url.lastPathComponent, reason: error.localizedDescription, detail: url.path,
                     hints: ["⌘↑ Up", "⌘[ Back"])
        pilotError = usesPilotPresentation
        message.isHidden = pilotError
        scroll.isHidden = true
        publishPilotListing()
        updateLoading()
    }

    private func makeMessage() -> HomeMessageView {
        let message = HomeMessageView()
        addSubview(message, positioned: .above, relativeTo: loading)
        NSLayoutConstraint.activate([
            message.centerXAnchor.constraint(equalTo: centerXAnchor),
            message.centerYAnchor.constraint(equalTo: centerYAnchor),
            message.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -32),
        ])
        self.message = message
        return message
    }

    private func hideMessage() {
        tab.listingFailureReason = nil
        pilotError = false
        message?.isHidden = true
        scroll.isHidden = usesPilotPresentation || page != nil
    }

    var isShowingMessage: Bool { tab.listingFailureReason != nil }
    private var pilotError = false
    var messageTexts: [String] { message?.texts ?? [] }

    // MARK: Progress

    /// The pill goes out this long after the work is done (the spec's 1 s).
    var progressHideAfter: Duration = .seconds(1)
    /// How long a state with nothing being prepared must hold before it counts: it then drops a show still waiting for
    /// its delay, or starts the pill's going out. Basis: the source sends at most four states a second
    /// (`FolderBrowserSource.progressInterval`, 250 ms) and a scroll's new ask can leave one of them with the work
    /// ahead briefly all done (the ask replaces it); 0.5 s is two updates, so one such blip never counts, while the
    /// pill still goes out 1.5 s after the work really ended.
    var progressGrace: Duration = .milliseconds(500)
    /// The latest state while the pill waits for its delay.
    private var pendingProgress: ThumbsProgressState?
    /// The wait before the pill shows, or, once it shows, before it goes out; one cancellable task, no timer.
    private var progressTask: Task<Void, Never>?
    /// Running while a non-working state is within its grace (`progressGrace`).
    private var progressGraceTask: Task<Void, Never>?
    /// The delay ran out while the work was within its grace: the pill lights as soon as work comes back in it.
    private var progressDelayOver = false

    /// Whether the pill is lit (a narrow toolbar may still leave it out).
    var isShowingProgress: Bool { toolbar.progressState != nil }

    /// How far the thumbnails of the folder on screen are; nil or not `working`: all done. The pill shows only after
    /// `delay` of continuous work (a folder served from the catalog finishes sooner and never lights it), follows every
    /// state while lit, and goes out `progressHideAfter` (1 s) after the work is done. A non-working state counts only
    /// once it has held for `progressGrace`: work back within it keeps the pill, and a pending show's clock. The popover
    /// (the pill's, or View › Thumbnails…'s with the pill out) shows the latest state given, done or not. A move to
    /// another folder puts the pill out at once and leaves the popover at zeros until that folder's state comes.
    public func setProgress(_ state: ThumbsProgressState?, delay: Duration) {
        toolbar.show(progressDetail: state)
        guard let state, state.working else { return progressMayHaveStopped() }
        progressGraceTask?.cancel()
        progressGraceTask = nil
        if isShowingProgress {
            // Lit (perhaps counting down to going out): new work keeps it.
            progressTask?.cancel()
            progressTask = nil
            toolbar.show(progress: state)
            return
        }
        if progressDelayOver {
            progressDelayOver = false
            pendingProgress = nil
            toolbar.show(progress: state)
            return
        }
        pendingProgress = state
        guard progressTask == nil else { return }   // the delay runs from the first state, not the latest
        guard delay > .zero else {
            pendingProgress = nil
            toolbar.show(progress: state)
            return
        }
        progressTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled, let state = self.pendingProgress else { return }
            self.progressTask = nil
            // Within the grace the work may come back: it then lights the pill at once.
            if self.progressGraceTask != nil { return self.progressDelayOver = true }
            self.pendingProgress = nil
            self.toolbar.show(progress: state)
        }
    }

    /// A state with nothing being prepared: counted once it has held for `progressGrace` (from the first such state).
    private func progressMayHaveStopped() {
        guard progressGraceTask == nil else { return }
        let lit = isShowingProgress
        // Nothing waiting to show, or the pill already going out.
        guard lit ? progressTask == nil : pendingProgress != nil || progressDelayOver else { return }
        let grace = progressGrace
        progressGraceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: grace)
            guard let self, !Task.isCancelled else { return }
            self.progressGraceTask = nil
            self.progressStopped()
        }
    }

    /// The work stayed done through the grace: a show still waiting is dropped, a lit pill goes out after
    /// `progressHideAfter`.
    private func progressStopped() {
        pendingProgress = nil
        progressDelayOver = false
        progressTask?.cancel()
        progressTask = nil
        guard isShowingProgress else { return }
        let after = progressHideAfter
        progressTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: after)
            guard let self, !Task.isCancelled else { return }
            self.progressTask = nil
            self.toolbar.show(progress: nil)
        }
    }

    /// View › Thumbnails… can open the popover: whenever a folder is shown (its counts, zeros included, the pill lit or
    /// not); elsewhere while the pill is lit.
    public var canShowProgressPopover: Bool {
        if case .folder = location { return true }
        return isShowingProgress
    }

    /// View › Thumbnails…: the popover with the current counts, from the ring when it shows, else from the window's top.
    public func showProgressPopover() { toolbar.showProgressPopover(in: window) }

    private func resetProgress() {
        progressTask?.cancel()
        progressTask = nil
        pendingProgress = nil
        progressGraceTask?.cancel()
        progressGraceTask = nil
        progressDelayOver = false
        if isShowingProgress { toolbar.show(progress: nil) }
        toolbar.show(progressDetail: nil)
    }

    // MARK: Motion

    /// Waiting cards that shimmer at once at most, the first in view in the grid's order; the others in view keep
    /// still (the Reduce Motion look) until a slot frees or they scroll first. Basis: every shimmering card is a layer
    /// the window server redraws 60 times a second; a window of 220 pt posters shows about 20-30 cards, so 24 lets a
    /// usual screen of waiting folders all move, while small cards (60 pt: 130+ in view) never animate more than that.
    static let shimmerCap = 24
    /// Tests have no window: whether to count it as on screen.
    var windowVisibleForTests: Bool?

    /// The window is on screen (not minimized, not hidden with the app, not covered whole): only then does anything
    /// move (the cards' shimmer, the loading line, the skeleton's shine).
    private var isWindowVisible: Bool {
        windowVisibleForTests ?? (window?.occlusionState.contains(.visible) == true)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        if let window {
            center.addObserver(self, selector: #selector(windowVisibilityChanged),
                               name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        updateMotion()
    }

    @objc func windowVisibilityChanged() { updateMotion() }

    /// Home's other tab shows in a visible window: the browser hidden keeps still.
    public override func viewDidHide() {
        super.viewDidHide()
        if usesPilotPresentation { cancelPilotImages() }
        updateMotion()
    }

    public override func viewDidUnhide() {
        super.viewDidUnhide()
        publishPilotListing()
        if tilesWhenShown {
            tilesWhenShown = false
            needsLayout = true
        }
        updateMotion()
    }

    /// A layout came while the browser was hidden (the window resized under a parked Home): the cards are laid out
    /// when it shows again, not for a size nobody sees.
    private var tilesWhenShown = false

    /// What may move: nothing while the window is off screen or the browser hidden; else the loading line, the
    /// skeleton, and the waiting cards in view, the first `shimmerCap` of them in the grid's order (the margin's and
    /// the pool's keep still).
    private func updateMotion() {
        updatePosters()
        let onScreen = !usesPilotPresentation && isWindowVisible && !isHiddenOrHasHiddenAncestor
        loading.mayMove = onScreen
        skeleton.mayMove = onScreen
        var slots = onScreen ? Self.shimmerCap : 0
        let visible = cardsVisibleRect
        for i in live.keys.sorted() {
            guard let card = live[i] as? FolderCard else { continue }
            let may = slots > 0 && card.isWaiting && gridFrame(for: i)?.intersects(visible) == true
            if may { slots -= 1 }
            card.mayShimmer = may
        }
    }

    // MARK: Toast

    /// A short line at the bottom for 3 s: an action that failed.
    /// A message over the grid, above the status line: one line, or several separated by "\n".
    public func showToast(_ text: String, for seconds: TimeInterval = 3) {
        toastLine = text
        let toast = self.toast ?? makeToast()
        toast.show(text, for: seconds)
    }

    private func makeToast() -> ChromeToastView {
        let toast = ChromeToastView(style: .window)
        toast.translatesAutoresizingMaskIntoConstraints = false
        installStatusBar()
        addSubview(toast, positioned: .below, relativeTo: statusBar)
        NSLayoutConstraint.activate([
            toast.centerXAnchor.constraint(equalTo: centerXAnchor),
            toast.bottomAnchor.constraint(equalTo: statusBar.topAnchor, constant: -24),
            toast.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -64),
        ])
        self.toast = toast
        return toast
    }

    var toastText: String? { toast?.isShowing == true ? toastLine : nil }

    // MARK: Rename and trash

    public var selectedEntry: BrowserEntry? {
        guard let index = actionableSelectedIndex else { return nil }
        return tab.cards.withLatestFacts(entries[index])
    }

    /// Selected entries in display order. A folded folder is only remembered for reopening the section.
    public var selectedEntries: [BrowserEntry] {
        collection.selection.orderedActionableIndices(indexByID: indexByID, visibleFrom: gridEntryOffset).map { entries[$0] }
    }

    /// The name field over the selected card's title (F2, or the app's Rename… item).
    public func beginRename() {
        if usesPilotPresentation {
            guard !pilotPaused, let target = tab.pilotRenameTarget() else { return }
            onPilotRename?(target.entry, target.index, target.selectionLength)
            return
        }
        guard let entry = selectedEntry, entry.canRename, let i = indexByID[entry.id],
              let frame = gridFrame(for: i) else { return }
        endRename()
        document.scrollToVisible(frame)
        tile()
        let field = BrowserRenameField(entryID: entry.id, name: entry.name, isFile: entry.kind == .file)
        field.onCommit = { [weak self] in self?.commitRename() }
        field.onCancel = { [weak self] in self?.endRename() }
        document.addSubview(field)
        renameField = field
        placeRenameField()
        field.beginEditing()
    }

    /// The page can submit a new name but never supplies a filesystem path.
    public func commitPilotRename(id: String, revision: Int, name: String) async throws {
        guard usesPilotPresentation, !pilotPaused, let source else { throw CancellationError() }
        guard let result = try await tab.commitPilotRename(id: id, revision: revision, name: name,
                                                           rename: { try await source.rename($0, to: $1) }) else { return }
        if let selecting = result.selecting { pendingSelection = selecting }
        apply(result.listing)
    }

    private func placeRenameField() {
        guard let field = renameField, let i = indexByID[field.entryID], let slot = gridFrame(for: i) else { return }
        let y: CGFloat
        if let card = live[indexByID[field.entryID] ?? -1], card.nameFrame != .zero {
            let name = card.nameFrame
            field.place(over: CGRect(x: slot.minX + name.minX, y: slot.minY + name.minY, width: name.width,
                                     height: name.height))
            return
        }
        if shownNames == .below {
            y = slot.minY + slot.width + 1   // on the name line
        } else if isCollection(i) {
            y = slot.minY + slot.width - 42   // over the title on the picture
        } else {
            let bottom = (live[i] as? PhotoCard)?.pictureRect.maxY ?? slot.width
            y = slot.minY + bottom - 26   // the bottom of the picture, where a name on it goes
        }
        field.place(over: CGRect(x: slot.minX, y: y, width: slot.width, height: 22))
    }

    private func endRename() {
        guard let field = renameField else { return }
        renameField = nil
        field.isCommitting = true   // leaving the field now is not a cancel
        field.remove()
        if field.window != nil || window?.firstResponder == nil { window?.makeFirstResponder(self) }
    }

    private func commitRename() {
        guard let field = renameField, let entry = indexByID[field.entryID].map({ entries[$0] }) else { return }
        let name = field.stringValue
        guard name != entry.name else { endRename(); return }
        field.isCommitting = true
        let generation = generation
        Task { @MainActor [weak self] in
            guard let source = self?.source else { return }
            do {
                let renamed = try await source.rename(entry, to: name)
                guard let self, self.generation == generation else { return }
                self.endRename()
                self.replace(entry.id, with: renamed)
            } catch {
                guard let self, self.renameField === field else { return }
                field.isCommitting = false
                field.show(reason: error.localizedDescription)
            }
        }
    }

    /// The listing with `id` replaced (nil: removed), `select` selected.
    private func replace(_ id: String, with new: BrowserEntry?, select next: String? = nil) {
        guard var current = listing else { return }
        if let new, let i = current.entries.firstIndex(where: { $0.id == id }) {
            current.entries[i] = new
        } else {
            current.entries.removeAll { $0.id == id }
        }
        pendingSelection = new?.id ?? next
        apply(current)
    }

    /// The selected card to the Trash (⌘⌫, or the app's Move to Trash item); the next one is selected after.
    public func trashSelected() {
        guard let entry = selectedEntry, entry.canTrash, let i = indexByID[entry.id] else { return }
        let next = entries.indices.contains(i + 1) ? entries[i + 1].id
            : i > gridEntryOffset ? entries[i - 1].id : nil
        let generation = generation
        Task { @MainActor [weak self] in
            guard let source = self?.source else { return }
            do {
                try await source.trash(entry)
                guard let self, self.generation == generation else { return }
                self.replace(entry.id, with: nil, select: next)
            } catch is CancellationError {
                // The app asked and the user said no.
            } catch {
                self?.showToast(error.localizedDescription)
            }
        }
    }

    /// The kind filter or a keystroke in the name field: the listing again through the filter, off the main actor when
    /// it is big; a change while one is ordered drops that one's result.
    private func filterChanged(_ change: (inout BrowserFilter) -> Void) {
        var new = filter
        change(&new)
        guard new != filter else { return }
        filter = new
        if let listing { apply(listing) }
    }

    /// A sort choice or ⌥1–3: the field, or the other direction of the active one. More shows it at
    /// once; a sort by date or size before the complete listing leaves the grid as it is until that listing comes.
    func sortKeyChosen(_ key: BrowserSort.Key) {
        guard sortKeys.contains(key) else { return }
        let before = shownSort
        let choice = collection.chooseSort(key)
        if onTabPresentation != nil, case .folder = location { tabOrder = choice }
        source?.setSort(choice, for: location)
        toolbar.show(sort: sort, keys: sortKeys)
        listHeader?.sort = sort
        refreshWorkspaceControls()
        if shownSort != before {
            if let listing { apply(listing) }
        }
        if shownSort != sort { toolbar.show(subtitle: "Loading…") } else { updateSubtitle() }   // back to the order shown
    }

    /// Sort menu fields here: a folder's three, a source's own, none at the places or on a page.
    var sortKeys: [BrowserSort.Key] {
        switch location {
        case .places: []
        case .folder: [.name, .date, .size]
        case .source: info?.page == nil ? info?.sortKeys ?? [] : []
        }
    }

    private func updateBar() {
        if let info {
            if !isAtAppSource && (history.canGoBack || history.canGoForward) {
                toolbar.show(path: [(info.title, location)], canBack: history.canGoBack,
                             canForward: history.canGoForward, canUp: false)
            } else { toolbar.show(title: info.title) }
        } else {
            toolbar.show(path: path(), canBack: history.canGoBack, canForward: history.canGoForward,
                         canUp: location != .places)
        }
        updatePathBar()
        toolbar.show(sort: sort, keys: sortKeys)
        toolbar.show(pageFilters: info?.pageFilters ?? [], selected: info?.pageFilters.isEmpty == false ? 0 : nil)
        toolbar.show(filter: filter.kind, visible: info == nil && location != .places && !includesSubfolders)
        toolbar.showRecursive(available: canIncludeSubfolders, active: includesSubfolders)
        toolbar.show(controls: page == nil)
        showCardSwitch()
        if gridTools != nil { updateTopInset() }
    }


    private var siblingTask: Task<Void, Never>?
    /// The folders beside each crumb, asked for one crumb after another (nearest first) as the path menu opens, and the
    /// ones that are in. A submenu shows its folders at once when they are in: an open menu does not widen for items
    /// added late, so a reply filled in after `Loading…` came out with every name cut in the middle.
    private var siblingLists: [Int: Task<[BrowserEntry], Never>] = [:]
    private var siblingsIn: [Int: [BrowserEntry]] = [:]
    private var siblingListsGeneration = -1

    /// The path menu opens: the folders beside its crumbs are asked for again while the pointer travels to one.
    private func listSiblings() {
        dropSiblingLists()
        for i in path().indices.reversed() { _ = siblingList(i) }
    }

    private func dropSiblingLists() {
        siblingLists.values.forEach { $0.cancel() }
        siblingLists = [:]
        siblingsIn = [:]
    }

    /// The folders beside crumb `i` (in their parent's sort), asked for after the crumb below it; nil for the first.
    private func siblingList(_ i: Int) -> Task<[BrowserEntry], Never>? {
        if siblingListsGeneration != generation {
            dropSiblingLists()
            siblingListsGeneration = generation
        }
        if let list = siblingLists[i] { return list }
        let crumbs = path()
        guard crumbs.indices.contains(i), i > 0 else { return nil }
        let parent = crumbs[i - 1].location
        let before = siblingLists[i + 1]   // one listing at a time
        let list = Task { @MainActor [weak self] () -> [BrowserEntry] in
            _ = await before?.value
            guard !Task.isCancelled, let source = self?.source else { return [] }
            let entries: [BrowserEntry]
            switch parent {
            case .places, .source: entries = await source.places()
            case .folder(let url): entries = source.sort(for: parent).order((try? await source.folders(in: url)) ?? [])   // an error: none
            }
            if !Task.isCancelled, self?.siblingLists[i] != nil { self?.siblingsIn[i] = entries }
            return entries
        }
        siblingLists[i] = list
        return list
    }

    /// The › before crumb `i`: its menu opens at once, with the folders beside that crumb when they are in, else with
    /// `Loading…` until the source answers; a reply after a move or after the menu closed is dropped.
    private func siblingsAsked(_ i: Int) {
        let crumbs = path()
        guard crumbs.indices.contains(i), let list = siblingList(i) else { return }
        let current = crumbs[i].location
        let shown = { (entries: [BrowserEntry]) in
            entries.map { (title: $0.name, location: BrowserLocation.folder($0.url), current: BrowserLocation.folder($0.url) == current) }
        }
        siblingTask?.cancel()
        if let entries = siblingsIn[i] {
            toolbar.showSiblings(shown(entries), at: i)
            return
        }
        let generation = generation
        siblingTask = Task { @MainActor [weak self] in
            let entries = await list.value
            guard let self, !Task.isCancelled, self.generation == generation else { return }
            self.toolbar.updateSiblings(shown(entries))
        }
        toolbar.showSiblings(nil, at: i)
    }

    /// The crumbs from the places down to here, by the source's parents.
    private func path() -> [(title: String, location: BrowserLocation)] {
        var crumbs: [(title: String, location: BrowserLocation)] = []
        var at = location
        for _ in 0..<64 {
            guard case .folder(let url) = at else { break }
            crumbs.append((url.path == "/" ? FileManager.default.displayName(atPath: "/") : url.lastPathComponent, at))
            at = source?.parent(of: url) ?? .places
        }
        crumbs.append(("Places", .places))
        return crumbs.reversed()
    }

    // MARK: Selection

    public func select(id: String, scrolls: Bool = true) {
        changeSelection(.single, id: id, scrolls: scrolls)
    }

    private func selectRange(to id: String, extending: Bool = false, scrolls: Bool = true) {
        changeSelection(extending ? .extendingRange : .range, id: id, scrolls: scrolls)
    }

    private func changeSelection(_ action: BrowserCollection.SelectionAction, id: String? = nil, scrolls: Bool) {
        let previous = collection.selection
        guard collection.select(action, id: id, visibleFrom: action == .single ? 0 : gridEntryOffset) else { return }
        reflectSelection(previous, scrolls: scrolls)
    }

    private func reflectSelection(_ previous: BrowserSelection, scrolls: Bool) {
        let selection = collection.selection
        let previousID = previous.primaryID, previousRevision = previous.revision
        let id = selection.primaryID
        let ids = selection.ids
        if usesPilotPresentation, previousID != id { pilotSelectionImage = nil }
        if previousRevision != selection.revision { patchPilot() }
        if usesPilotPresentation, scrolls, let id {
            if publishingPilotListing { revealPendingPilotSelection = true }
            else if !pilotPaused { onPilotReveal?(id) }
        }
        for card in live.values { card.isSelected = ids.contains(card.item.id) }
        if !usesPilotPresentation, scrolls, let id, let i = indexByID[id], let frame = gridFrame(for: i) {
            let clearance = gridOverlayTop + (listHeader?.isHidden == false ? ListHeader.height : 0)
                + (hasFolderSectionControls ? grid.metrics.headerHeight : 0)
            document.scrollToVisible(CGRect(x: frame.minX, y: frame.minY - clearance - 8, width: frame.width,
                                            height: frame.height + clearance + 16))
        }
        updateSubtitle()
    }

    private func select(index: Int) {
        guard entries.indices.contains(index) else { return }
        dropRestore()
        select(id: entries[index].id)
    }

    /// The user scrolled or selected: a scroll and selection still waiting for their names (a session's, or one
    /// restored without an anchor) are dropped, so the grid does not jump away from what the user is doing.
    private func dropRestore() {
        pendingAnchor = nil
        pendingSelection = nil
        restoredScroll = false
    }

    private func visibleIndex(of id: String) -> Int? {
        guard let index = indexByID[id], index >= gridEntryOffset else { return nil }
        return index
    }

    private func actionableSelection() -> Set<String> {
        collection.selection.actionableIDs(indexByID: indexByID, visibleFrom: gridEntryOffset)
    }

    private var actionableSelectedIndex: Int? {
        collection.selection.actionableIndex(indexByID: indexByID, visibleFrom: gridEntryOffset)
    }

    public override func selectAll(_ sender: Any?) {
        guard selectAllVisibleEntries() else { return super.selectAll(sender) }
    }

    private func selectAllVisibleEntries() -> Bool {
        guard allowsMultipleSelection, page == nil else { return false }
        dropRestore()
        changeSelection(.all, scrolls: false)
        return true
    }

    // MARK: Opening

    /// A folder or an archive is entered here; a file, or anything in a new tab or window, goes to the app.
    private func activate(_ id: String, _ click: HomeClick) {
        guard let entry = visibleIndex(of: id).map({ entries[$0] }) else { return }
        if entry.isContainer, click == .open {
            show(.folder(entry.url), selecting: nil)
        } else {
            source?.open(entry, in: location, sort: sort, how: click)
        }
    }

    private func clicked(_ id: String, middle: Bool, flags: NSEvent.ModifierFlags, clickCount: Int) {
        let modifiers = flags.intersection([.command, .shift, .control, .option])
        if (modifiers.isEmpty && middle || modifiers == .option),
           let i = visibleIndex(of: id), preview(entries[i]) { return }
        let action = BrowserCardCommand(multiple: allowsMultipleSelection, middle: middle,
            command: flags.contains(.command), shift: flags.contains(.shift), double: clickCount > 1,
            otherModifiers: !flags.intersection([.option, .control]).isEmpty)
        applyCardCommand(action, id: id)
    }

    private func applyCardCommand(_ action: BrowserCardCommand, id: String) {
        if let selection = action.selection {
            dropRestore()
            changeSelection(selection, id: id, scrolls: false)
        }
        if let open = action.open { activate(id, open) }
    }

    // MARK: Keys

    public override func keyDown(with event: NSEvent) {
        if !handleKey(event) { super.keyDown(with: event) }
    }

    /// ⌘ keys reach the browser before the menu (⌘[ is File › Back, ⌘= Larger Cards), while it has the keys.
    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command), !isHiddenOrHasHiddenAncestor,
              window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        return handleKey(event) || super.performKeyEquivalent(with: event)
    }

    // MARK: Mouse

    public override func otherMouseDown(with event: NSEvent) {
        if onOtherMouse?(event, true) == true { return }
        super.otherMouseDown(with: event)
    }

    public override func otherMouseUp(with event: NSEvent) {
        if let onOtherMouse {
            if !onOtherMouse(event, false) { super.otherMouseUp(with: event) }
            return
        }
        switch event.buttonNumber {
        case 3: goBack()
        case 4: goForward()
        default: super.otherMouseUp(with: event)
        }
    }

    private var typeSelect = BrowserTypeSelect()
    /// The digit keys 1 / 2 / 3: with ⌥ the first, second and third sort fields, with ⌥⌘ the card style (⌘
    /// alone is the app's: a window's tabs by number).
    private static let sortKeyIndex: [UInt16: Int] = [18: 0, 19: 1, 20: 2]

    /// Arrows, Return (⌘ a new tab, ⇧ a new window), ⌘↓ open, ⌘↑ up, ⌘[ / ⌘] back and forward, the size keys and
    /// typing a name; false for any other key.
    public func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let command = flags.contains(.command)
        // ⌘ alone: ⇧⌘[ / ⇧⌘] are the window's tab steps, ⌥⌘↑ and the like belong to others.
        if command, flags != .command, [33, 30, 125, 126, 51].contains(event.keyCode) { return false }
        if flags == .command, event.keyCode == 0, selectAllVisibleEntries() { return true }  // ⌘A
        if flags == .command, event.keyCode == 3 {   // ⌘F
            toolbar.focusFilter()
            return true
        }
        if command, let resize = HomeScreenView.resizeKeys[event.keyCode] {
            onResize?(resize)
            return true
        }
        // ⌥⌘1 / ⌥⌘2 / ⌥⌘3: Posters, Cards, List (the View menu's items have the same keys); ⌘1–⌘3 go on to the app.
        if flags == [.option, .command], let i = Self.sortKeyIndex[event.keyCode] {
            guard canChooseCardStyle else { return false }   // no folder cards here: the key is someone else's
            chooseCardStyle(CardStyle.allCases[i])
            return true
        }
        switch (event.keyCode, command) {
        case (126, true): goUp(); return true
        case (125, true):
            openSelectedEntry()
            return true
        case (33, true): goBack(); return true
        case (30, true): goForward(); return true
        case (51, true): trashSelected(); return true
        case (120, false): beginRename(); return true
        case (36, _), (76, _):
            if let index = actionableSelectedIndex {
                activate(entries[index].id, HomeClick.from(shift: flags.contains(.shift), command: command, middle: false,
                                            supportsTabs: true))
            }
            return true
        default: break
        }
        guard !command, !flags.contains(.control) else { return false }
        // ⌥1 / ⌥2 / ⌥3 pick the sort, ⌥T the style, ⌥N the names (by key code, any layout); any other key with ⌥ is
        // someone else's, never a name.
        if flags.contains(.option) {
            guard flags == .option else { return false }
            switch event.keyCode {
            case 17: toggleStyle()                        // ⌥T
            case 45: onNames?(names.next)                 // ⌥N
            default:
                guard let i = Self.sortKeyIndex[event.keyCode] else { return false }
                if sortKeys.indices.contains(i) { sortKeyChosen(sortKeys[i]) }
            }
            return true
        }
        let current = actionableSelectedIndex.map { $0 - gridEntryOffset } ?? (gridEntryOffset > 0 ? -1 : 0)
        let directions: [UInt16: GridLayout.Direction] = [123: .left, 124: .right, 125: .down, 126: .up]
        if let d = directions[event.keyCode] {
            // A photo whose picture cannot be made is gone past: its card stays, faint, for a click or Return.
            var next = current < 0 && grid.count > 0 ? 0 : grid.neighbour(of: current, d)
            while let slot = next, isUnavailable(entries[slot + gridEntryOffset]) {
                next = grid.neighbour(of: slot, current < 0 ? .right : d)
            }
            if let next {
                let index = next + gridEntryOffset
                if allowsMultipleSelection, flags == [.shift] {
                    dropRestore()
                    selectRange(to: entries[index].id)
                } else { select(index: index) }
            }
            return true
        }
        guard let text = event.charactersIgnoringModifiers, let scalar = text.unicodeScalars.first,
              !CharacterSet.controlCharacters.contains(scalar), !(0xF700...0xF8FF).contains(scalar.value) else { return false }
        let prefix = typeSelect.type(text, at: event.timestamp)
        // A longer prefix may still match the card selected now; a new one starts after it.
        let start = prefix.count > 1 ? current : current + 1
        if let i = BrowserTypeSelect.match(prefix, in: entries.dropFirst(gridEntryOffset).map(\.name), from: max(0, start)) {
            select(index: i + gridEntryOffset)
        }
        return true
    }

    // MARK: Cards

    public override func setFrameSize(_ newSize: NSSize) {
        let changedWidth = newSize.width != frame.width
        super.setFrameSize(newSize)
        if changedWidth { toolbar.fitPreviews(width: newSize.width) }
        if changedWidth, workspaceControls?.isHidden == false { updateTopInset() }
    }

    public override func layout() {
        super.layout()
        guard !isHiddenOrHasHiddenAncestor else {
            tilesWhenShown = true
            return
        }
        updateTopInset()   // AppKit lays the view out when the window's toolbar changes its safe area
        tile()
    }

    @objc private func scrolled() { tile() }

    /// The sections of what is on screen: at the top level one run of places; in a folder the containers, then the
    /// files, titled only when both are there.
    private func makeSections() -> [GridSection] {
        if let dateSections {
            // A source of files (a video app's Recent) is laid out as files; of collections, as collections.
            let kind: GridSection.Kind = !entries.isEmpty && entries.allSatisfy(\.isFile) ? .photos : .collections
            return dateSections.map { GridSection(kind: kind, count: $0.count, title: $0.title) }
        }
        guard case .folder = location else { return [GridSection(kind: .collections, count: entries.count)] }
        let files = entries.count - containerCount
        // In the list the headings go inside its container, between the folders' rows and the files' (owner,
        // 2026-10-23).
        let both = containerCount > 0 && files > 0
        return [GridSection(kind: .collections, count: containerCount - gridEntryOffset, title: both ? "Folders" : nil),
                GridSection(kind: .photos, count: files,
                            title: both ? "\(self.files.heading) · \(BrowserSummary.number(files))" : nil)]
    }

    /// Cards for the rows in view and a screen either side; the others go back to their pool. `atLeast`: the second
    /// pass after a legacy scroller came keeps the first pass's height, so the scroller stays (below).
    func tile(atLeast: CGFloat = 0) {
        if usesPilotPresentation { return }
        if atLeast == 0, (workspaceControls?.isHidden == false) != usesFileViewAppearance { updateTopInset() }
        let viewportWidth = scroll.contentSize.width > 0 ? scroll.contentSize.width : bounds.width
        let expandedTable = shownCardStyle(width: viewportWidth) == .list && availableTableColumns != TableColumn.standard
        if scroll.hasHorizontalScroller != expandedTable { scroll.hasHorizontalScroller = expandedTable }
        let width = expandedTable
            ? max(viewportWidth, ListColumns.minimumWidth(for: availableTableColumns, metrics: self.metrics) + 2 * GridMetrics().collectionEdge)
            : viewportWidth
        gridWidth = width
        if scroll.drawsBackground != usesFileViewAppearance {
            scroll.backgroundColor = usesFileViewAppearance ? FileViewPalette.background : .clear
            scroll.drawsBackground = usesFileViewAppearance
        }
        let previousGridEntryOffset = gridEntryOffset
        gridEntryOffset = hasFolderSectionControls && folderSection.beforeCollapse != nil ? containerCount : 0
        sections = makeSections()
        var metrics = self.metrics
        metrics.top = gridTop
        // The list has its column heads under the toolbar, above the first row.
        let shownStyle = shownCardStyle(width: width)
        let showsListHeader = shownStyle == .list && !entries.isEmpty && isShowingEntries
        if showsListHeader { metrics.top += ListHeader.height }
        // The header remains when its rows are absent from GridLayout.
        if gridEntryOffset > 0 { metrics.top += metrics.headerHeight }
        let strips = filmstripCards && shownStyle == .posters
        let target = strips ? max(cardSize * 2.8, 420) : cardSize
        grid = GridLayout(sections: sections, width: width, target: target, names: minimalCards ? .off : shownNames, style: shownStyle,
                          fileAspect: gridPhotoAspect, video: files.mediaKind == .video, filmstrip: strips,
                          factsLine: files.factsLine && showsInlineData, metrics: metrics)
        cinemaRows.removeAll(keepingCapacity: true)
        // At least the view's height less the inset AppKit gives the scroll view under the toolbar: as tall as the
        // whole view, a grid that fits scrolled by that inset and kept a legacy scroller (a mouse plugged in).
        let insets = scroll.contentInsets
        let height = max(grid.contentHeight, scroll.contentSize.height - insets.top - insets.bottom, atLeast)
        if document.frame.size != CGSize(width: width, height: height) {
            document.frame = CGRect(x: 0, y: 0, width: width, height: height)
            // A legacy scroller shows or hides for the new height and takes its width now, not at the next layout:
            // laid out at the old width, the cards would move under a scroll just set from their frames (a session's
            // anchor). The second pass keeps at least this height: a narrower grid is usually taller, but not always
            // (`auto` names leave the slots under 160 pt: shorter), and without it the scroller would go, the grid
            // widen and the passes never end.
            scroll.tile()
            if atLeast == 0, scroll.contentSize.width != viewportWidth { return tile(atLeast: height) }
        }
        let visible = scroll.contentView.documentVisibleRect
        let slots = grid.indices(in: visible, margin: max(visible.height, 1))
        let range = (slots.lowerBound + gridEntryOffset)..<(slots.upperBound + gridEntryOffset)
        // A card goes with its entry to the entry's slot now (a new order, a filter, names before it), its picture and
        // closures kept; one whose entry left the range, or whose slot is of the other kind now, goes back to its pool.
        let wantedIDs = Set(lastWanted)
        var newlyConfigured = false
        var kept: [Int: GridCard] = [:]
        for card in live.values {
            if let i = indexByID[card.item.id], range.contains(i), kept[i] == nil,
               kind(of: i) == kind(of: card) {
                kept[i] = card
            } else {
                putAside(card)
            }
        }
        live = kept
        for i in range {
            let entry = entries[i]
            if let card = live[i] {
                let item = item(for: entry)   // a count, a date or dimming changed: the picture stays
                if card.item != item { card.show(item) }
            } else {
                let card: GridCard
                switch kind(of: i) {
                case .poster: card = posterPool.popLast() ?? makePoster()
                case .compact: card = compactPool.popLast() ?? makeCompact()
                case .row: card = rowPool.popLast() ?? makeRow()
                case .collection: card = collectionPool.popLast() ?? makeCollection()
                case .photo: card = photoPool.popLast() ?? makePhoto()
                case .file: card = filePool.popLast() ?? makeFile()
                }
                configure(card, entry)
                card.isHidden = false
                live[i] = card
                // The card the ask was sent for is gone (a density switch remakes it, picture and all): ask again.
                if wantedIDs.contains(entry.id) { newlyConfigured = true }
            }
            let card = live[i]!
            (card as? FolderCard)?.showsSortDate = (shownSort ?? sort).key == .date
            card.fileNoun = files.noun
            card.usesFileViewAppearance = usesFileViewAppearance
            card.showsFileViewData = showsInlineData
            let slot = i - gridEntryOffset
            let section = grid.section(of: slot)
            if let photo = card as? PhotoCard {
                photo.style = filmstripCards && shownStyle == .posters ? .square : style
                // `auto`: under the picture where the slots are wide enough, else the band on hover.
                photo.names = minimalCards ? .auto : shownNames == .auto && grid.namesBelow(inSection: section) ? .below : shownNames
                if mediaPresentation == .cinema && shownStyle == .posters {
                    if cinemaRows[slot] == nil { composeCinemaRow(slot) }
                    photo.cinemaHeight = grid.pictureFrame(of: slot).height
                } else { photo.cinemaHeight = nil }
                photo.aspect = gridPhotoAspect
                photo.metadataFields = selectedVideoFields
                photo.minimal = minimalCards
                photo.metadataOnHover = videoMetadataOnHover || (minimalCards && showsCardData)
                photo.showsDuration = showsVideoDuration
                photo.caption = grid.videoCaption(inSection: section)
                photo.videoCard = files.mediaKind == .video
                photo.showsFacts = files.facts && showsInlineData
                photo.showsFactsLine = files.factsLine && showsInlineData
                photo.showsNames = grid.showsNames(inSection: section)
            } else if let collection = card as? CollectionCard {
                let isFavorite = location == .source(HomeFavorites.sourceID)
                collection.names = isFavorite ? .below : names
                collection.showsNameAsCover = isFavorite
                collection.coverHeight = grid.pictureFrame(of: slot).height
            } else if let file = card as? FileCard {
                file.aspect = files.aspect
                if file.metrics != grid.metrics { file.metrics = grid.metrics }
            }
            if let folder = card as? FolderCard, folder.metrics != grid.metrics { folder.metrics = grid.metrics }
            if let row = card as? ListRow {
                row.showsSeparator = i < entries.count - 1
                row.selectedColumns = availableTableColumns
            }
            // Straight to the slot: a view's frame animates only in an animation group that allows it (the sidebar's).
            card.frame = cinemaRows[slot] ?? grid.frame(of: slot)
        }
        if newlyConfigured {
            lastWanted = []
            lastVisibleSent = []
        }
        refreshWorkspaceControls(selectionChanged: previousGridEntryOffset != gridEntryOffset)
        placeHeaders()
        placeListHeader(showsListHeader, width: width)   // over the rows just made: it stays at the top
        let summary = footerText.state.map { [footerText.line, $0] } ?? [footerText.line]
        footer.show(lines: isShowingEntries ? summary.filter { !$0.isEmpty } : [])
        footer.frame = grid.footerFrame
        placeRenameField()
        askImages()
        updateMotion()
    }

    private func isCollection(_ i: Int) -> Bool { !entries[i].isFile }

    private enum CardKind { case poster, compact, row, collection, photo, file }

    /// A folder or archive in a folder is a poster, a compact card or a row; in the list the files are rows too. The
    /// rest of the containers (places, the app's collections) keep the collection card; files are photos.
    private func kind(of i: Int) -> CardKind {
        let entry = entries[i]
        let style = shownCardStyle(width: gridWidth)
        guard !entry.isFile else { return style == .list ? .row : style == .cards && !usesFileViewAppearance ? .file : .photo }
        if location == .source(HomeFavorites.sourceID) { return .collection }
        guard entry.kind == .folder || entry.kind == .archive else { return .collection }
        switch style {
        case .posters: return .poster
        case .cards: return .compact
        case .list: return .row
        }
    }

    private func kind(of card: GridCard) -> CardKind {
        switch card {
        case is PosterCard: .poster
        case is CompactCard: .compact
        case is ListRow: .row
        case is CollectionCard: .collection
        case is FileCard: .file
        default: .photo
        }
    }

    private func putAside(_ card: GridCard) {
        card.isHidden = true
        (card as? FolderCard)?.mayShimmer = false
        card.image = nil
        if let photo = card as? PhotoCard { photo.previewOverlay = nil; photoPool.append(photo) }
        if let collection = card as? CollectionCard { collectionPool.append(collection) }
        if let poster = card as? PosterCard { posterPool.append(poster) }
        if let compact = card as? CompactCard { compactPool.append(compact) }
        if let file = card as? FileCard { filePool.append(file) }
        if let row = card as? ListRow { rowPool.append(row) }
    }

    private func updateWorkspaceControls(inset topInset: CGFloat) -> CGFloat {
        guard usesFileViewAppearance, !usesPilotPresentation else {
            if workspaceControls?.isHidden == false { workspaceControls?.isHidden = true }
            return 0
        }
        let controls: FileViewControls
        if let workspaceControls {
            controls = workspaceControls
        } else {
            controls = FileViewControls()
            controls.translatesAutoresizingMaskIntoConstraints = false
            controls.onShape = { [weak self] value in
                guard let self else { return }
                if let onStyle { onStyle(value) } else { style = value }
            }
            controls.onPresentation = { [weak self] value in self?.chooseCardStyle(value) }
            controls.onNames = { [weak self] value in
                guard let self else { return }
                if let onNames { onNames(value) } else { names = value }
            }
            controls.onData = { [weak self] value in self?.showsCardData = value }
            controls.onFavorite = { [weak self] in
                guard let self, case .folder(let folder) = location else { return }
                onToggleFolderFavorite?(folder)
            }
            controls.onInspector = { [weak self] in self?.onToggleFileViewInspector?() }
            controls.onSort = { [weak self] key in self?.sortKeyChosen(key) }
            controls.onZoom = { [weak self] value in
                guard let self else { return }
                if let onResize { onResize(.to(value)) }
                else { cardSize = value }
            }
            addSubview(controls, positioned: .below, relativeTo: loading)
            let top = controls.topAnchor.constraint(equalTo: topAnchor)
            let height = controls.heightAnchor.constraint(equalToConstant: 0)
            controls.isHidden = true
            workspaceControls = controls
            workspaceControlsTop = top
            workspaceControlsHeight = height
            NSLayoutConstraint.activate([top, height,
                                         controls.leadingAnchor.constraint(equalTo: leadingAnchor),
                                         controls.trailingAnchor.constraint(equalTo: trailingAnchor)])
        }
        if controls.isHidden {
            controls.isHidden = false
            refreshWorkspaceControls(selectionChanged: true)
        }
        let outerWidth = window?.contentView?.bounds.width ?? bounds.width
        controls.inset = min(40, max(16, (outerWidth * 0.025).rounded()))
        let height = controls.height(at: bounds.width)
        if workspaceControlsHeight?.constant != height { workspaceControlsHeight?.constant = height }
        if workspaceControlsTop?.constant != topInset { workspaceControlsTop?.constant = topInset }
        return height
    }

    private func refreshWorkspaceControls(selectionChanged: Bool = false) {
        guard let workspaceControls, usesFileViewAppearance, case .folder(let url) = location else { return }
        let name = url.lastPathComponent
        if workspaceFavoriteFolder != url {
            workspaceFavoriteFolder = url
            workspaceFavorite = isFolderFavorite?(url) ?? false
        }
        if selectionChanged {
            workspaceSelectionCount = gridEntryOffset == 0 ? selectedIDs.count : actionableSelection().count
        }
        workspaceControls.show(.init(name: name.isEmpty ? url.path : name, folders: containerCount,
                                     files: entries.count - containerCount, noun: files.noun, shape: style,
                                     presentation: cardStyle, names: names, showsData: showsCardData,
                                     selected: workspaceSelectionCount, favorite: workspaceFavorite,
                                     favoriteEnabled: onToggleFolderFavorite != nil, inspector: isFileViewInspectorVisible,
                                     inspectorEnabled: onToggleFileViewInspector != nil, sort: sort, sortKeys: sortKeys,
                                     zoom: cardSize, zoomRange: cardSizeRange))
    }

    private var naturalFolderHeader: CGRect? {
        guard hasFolderSectionControls else { return nil }
        let metrics = grid.metrics
        return grid.headerFrame(ofSection: 0)
            ?? CGRect(x: 0, y: metrics.top - metrics.headerHeight, width: gridWidth, height: metrics.headerHeight)
    }

    private func pinnedFolderHeader(_ frame: CGRect, in visible: CGRect) -> CGRect {
        let metrics = grid.metrics
        let listInset = shownStyle == .list ? ListHeader.height : 0
        return CGRect(x: visible.minX, y: max(frame.minY, visible.minY + gridOverlayTop + listInset),
                      width: min(frame.width, visible.width), height: metrics.headerHeight)
    }

    private var cardsVisibleRect: CGRect {
        let visible = scroll.contentView.documentVisibleRect
        guard let frame = naturalFolderHeader else { return visible }
        let top = min(visible.maxY, pinnedFolderHeader(frame, in: visible).maxY)
        return CGRect(x: visible.minX, y: top, width: visible.width, height: visible.maxY - top)
    }

    private func captureGridPosition() -> GridPosition {
        let anchor = viewAnchor()
        return GridPosition(entryID: anchor?.id, offset: anchor?.offset ?? 0, scroll: scrollOffset)
    }

    private func restoreGridPosition(_ position: GridPosition) {
        let frame = position.entryID.flatMap { indexByID[$0] }.flatMap { gridFrame(for: $0) }
        scrollGrid(to: frame.map { $0.minY - position.offset } ?? position.scroll)
    }

    private var filesJumpOffset: CGFloat? {
        guard let folder = naturalFolderHeader, let files = grid.headerFrame(ofSection: 1) else { return nil }
        let listInset = shownStyle == .list ? ListHeader.height : 0
        return files.minY - folder.height - gridOverlayTop - listInset
    }

    private var showsJumpBack: Bool {
        guard let target = filesJumpOffset else { return false }
        let top = scrollOffset
        return top > 0 && top >= target - 1
            || folderSection.jumpedToFiles && top >= clampedGridOffset(target) - 1
    }

    private func toggleFolderSection() {
        guard hasFolderSectionControls else { return }
        dropRestore()
        if let position = folderSection.beforeCollapse {
            folderSection.beforeCollapse = nil
            tile()
            restoreGridPosition(position)
        } else {
            if let field = renameField, let index = indexByID[field.entryID], index < containerCount { endRename() }
            folderSection.beforeCollapse = captureGridPosition()
            // Earlier cover requests still belong to the now-hidden rows.
            if !lastWanted.isEmpty {
                lastWanted.removeAll()
                lastVisibleSent.removeAll()
                source?.wantImages([], visible: 0, width: slotWidth)
            }
            scrollGrid(to: 0)
        }
        updateSubtitle()
    }

    private func jumpBetweenSections() {
        guard gridEntryOffset == 0, let target = filesJumpOffset else { return }
        dropRestore()
        if showsJumpBack {
            let position = folderSection.beforeJump
            folderSection.jumpedToFiles = false
            folderSection.beforeJump = nil
            if let position { restoreGridPosition(position) } else { scrollGrid(to: 0) }
        } else {
            folderSection.beforeJump = captureGridPosition()
            folderSection.jumpedToFiles = true
            scrollGrid(to: target)
        }
    }

    private func placeHeaders() {
        var titled: [(title: String, frame: CGRect)] = sections.indices.compactMap { s in
            grid.headerFrame(ofSection: s).map { (sections[s].title ?? "", $0) }
        }
        let folder = naturalFolderHeader
        if let folder, gridEntryOffset > 0 { titled.insert(("Folders", folder), at: 0) }
        while headers.count < titled.count {
            let header = GridHeader()
            document.addSubview(header)
            headers.append(header)
        }
        // In the list the headings sit inside the container: their text in line with the rows' covers.
        let m = grid.metrics
        let inset = shownStyle == .list ? m.collectionEdge + m.listPadding : m.collectionEdge
        for (i, header) in headers.enumerated() {
            header.isHidden = i >= titled.count
            guard i < titled.count else {
                header.showFolderControls(nil)
                continue
            }
            if header.title != titled[i].title { header.title = titled[i].title }
            header.inset = inset
            header.usesFileViewAppearance = usesFileViewAppearance
            if let folder, i == 0 {
                header.showFolderControls(.init(count: containerCount, collapsed: gridEntryOffset > 0,
                                                fileHeading: files.heading, returnsToFolders: showsJumpBack))
                if header.onToggle == nil {
                    header.onToggle = { [weak self] in self?.toggleFolderSection() }
                    header.onJump = { [weak self] in self?.jumpBetweenSections() }
                }
                let frame = pinnedFolderHeader(folder, in: scroll.contentView.documentVisibleRect)
                if header.frame != frame { header.frame = frame }
                // New live cards enter above their older siblings. Keep the heading over those cards.
                let front = document.subviews
                let beforeListHeader = front.last === listHeader && front.dropLast().last === header
                if front.last !== header && !beforeListHeader {
                    document.addSubview(header, positioned: .above, relativeTo: nil)
                }
            } else {
                header.showFolderControls(nil)
                if header.frame != titled[i].frame { header.frame = titled[i].frame }
            }
        }
    }

    private func makePhoto() -> PhotoCard {
        let card = PhotoCard(item: HomeCardItem(id: "", title: "", tooltip: "", symbol: "photo"))
        card.onPreviewPointer = onPreviewPointer
        document.addSubview(card)
        return card
    }

    private func makeCollection() -> CollectionCard {
        let card = CollectionCard(item: HomeCardItem(id: "", title: "", tooltip: "", symbol: "folder"))
        document.addSubview(card)
        return card
    }

    private func makePoster() -> PosterCard {
        let card = PosterCard(item: HomeCardItem(id: "", title: "", tooltip: "", symbol: "folder"))
        document.addSubview(card)
        return card
    }

    private func makeFile() -> FileCard {
        let card = FileCard(item: HomeCardItem(id: "", title: "", tooltip: "", symbol: "doc"))
        document.addSubview(card)
        return card
    }

    private func makeCompact() -> CompactCard {
        let card = CompactCard(item: HomeCardItem(id: "", title: "", tooltip: "", symbol: "folder"))
        document.addSubview(card)
        return card
    }

    private func configure(_ card: GridCard, _ entry: BrowserEntry) {
        card.show(item(for: entry))
        card.image = nil
        card.isSelected = selectedIDs.contains(entry.id)
        card.isLastOpened = entry.id == lastOpenedID
        if let photo = card as? PhotoCard {
            let marks = tab.cards.photoMarks(entry.id)
            photo.isUnseen = marks.unseen
            photo.isPaired = marks.paired
        }
        let id = entry.id
        card.onClick = { [weak self] middle, flags, clickCount in
            self?.clicked(id, middle: middle, flags: flags, clickCount: clickCount)
        }
        card.onHover = { [weak self] in
            guard let self, self.selectsOnHover else { return }
            self.select(id: id, scrolls: false)
        }
        card.onContextMenu = { [weak self] in
            guard let self else { return }
            dropRestore()
            if !selectedIDs.contains(id) { select(id: id, scrolls: false) }
        }
        card.menuItems = { [weak self] in
            guard let self, let index = self.indexByID[id] else { return [] }
            return self.cardMenuItems(for: self.entries[index])
        }
        card.onMenu = { [weak self] item in self?.menuChosen(item, id) }
    }

    private func cardMenuItems(for entry: BrowserEntry) -> [HomeMenuItem] {
        var items = source?.menu(for: entry, in: location) ?? []
        if onOpenFileTab != nil, entry.kind == .folder || entry.kind == .place {
            items.append(HomeFileTab.openMenuItem)
        }
        return items
    }

    /// The style button and ⌥T: the other style, through the app.
    private func toggleStyle() { onStyle?(style == .square ? .aspect : .square) }

    private func menuChosen(_ item: String, _ id: String) {
        guard let entry = indexByID[id].map({ entries[$0] }) else { return }
        if item == HomeFileTab.openMenuID, let onOpenFileTab {
            onOpenFileTab(entry.url)
            return
        }
        source?.perform(item, on: entry, in: location)
    }

    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    private func item(for entry: BrowserEntry) -> HomeCardItem {
        var subtitle: String?
        switch entry.kind {
        case .folder, .archive:
            subtitle = entry.count.map { CardSummaryText.count($0, files.noun) }
        case .file:
            switch (shownSort ?? sort).key {
            case .name: subtitle = nil
            case .date: subtitle = entry.date.map(Self.dateFormat.string)
            case .size: subtitle = entry.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
            }
        case .place, .collection:
            subtitle = nil
        }
        let summary = tab.cards.summary(for: entry)
        // With the files' facts on their pictures, a file's line is only its own (a video's length), never the sort's.
        let line = files.facts && entry.isFile ? entry.subtitle : entry.subtitle ?? subtitle
        return HomeCardItem(id: entry.id, title: entry.name, subtitle: line,
                            tooltip: entry.kind == .collection ? entry.name : entry.url.path,
                            symbol: source?.symbol(for: entry) ?? "doc", progress: entry.progress,
                            badge: entry.badge ?? (entry.kind == .archive ? "ZIP" : nil),
                            isDimmed: tab.cards.isDimmed(entry, summary: summary),
                            glassSymbol: entry.kind == .place,
                            summary: summary, count: entry.count,
                            format: entry.isFile && !entry.url.pathExtension.isEmpty ? entry.url.pathExtension.uppercased() : nil,
                            date: entry.date, bytes: entry.size, facts: tab.cards.listedFacts(for: entry),
                            waiting: waits(entry, summary: summary), lastViewedAt: entry.lastViewedAt)
    }

    /// Whether the source may still send the card's facts or cover (`HomeCardItem.waiting`): a folder or an archive in
    /// reach, of a source that sends facts, not given up on, without facts or with facts that expect a cover (no
    /// problem, photos here or inside).
    private func waits(_ entry: BrowserEntry, summary: CardSummary?) -> Bool {
        guard source?.sendsCardFacts == true, entry.kind == .folder || entry.kind == .archive, !entry.isDimmed,
              !givenUp.contains(entry.id) else { return false }
        guard let summary else { return true }
        return summary.problem == nil && ((summary.photos ?? 0) > 0 || (summary.insidePhotos ?? 0) > 0)
    }

    /// The source will send nothing more for these cards (its cover queue gave up, or a folder has no cover to give):
    /// they stop waiting and show what they have. Ids not in the listing are ignored; a new location forgets them.
    public func stopWaiting(for ids: [String]) {
        for id in ids {
            guard let i = indexByID[id] else { continue }
            givenUp.insert(id)
            patchPilot(id)
            guard let card = live[i], card.item.id == id else { continue }
            let item = item(for: entries[i])
            if card.item != item { card.show(item) }
        }
        updateMotion()
    }

    /// The source works on these cards again (a refreshed cover): those it gave up on wait again, shimmering, until
    /// their facts and cover come or it gives up once more.
    public func resumeWaiting(for ids: [String]) {
        for id in ids where givenUp.remove(id) != nil {
            patchPilot(id)
            guard let i = indexByID[id], let card = live[i], card.item.id == id else { continue }
            let item = item(for: entries[i])
            if card.item != item { card.show(item) }
        }
        updateMotion()
    }

    /// The live cards without a picture, those in view first. The visible ones go to the source at once; the margin
    /// around them only after 150 ms without a bounds change, so a fast scroll does not queue what it passes.
    private func askImages() {
        let visible = visibleIDs
        let shown = Set(visible)
        let rest = live.keys.sorted().map { entries[$0].id }.filter { !shown.contains($0) }
        func lacksImage(_ id: String) -> Bool { indexByID[id].flatMap { live[$0] }?.image == nil }
        let visibleWanted = visible.filter(lacksImage)
        let marginWanted = rest.filter(lacksImage)
        marginTask?.cancel()
        marginTask = nil
        pendingMargin = nil
        if visibleWanted != lastVisibleSent {
            lastVisibleSent = visibleWanted
            if !visibleWanted.isEmpty, visibleWanted + marginWanted != lastWanted {
                lastWanted = visibleWanted
                source?.wantImages(visibleWanted, visible: visibleWanted.count, width: slotWidth)
            }
        }
        guard !marginWanted.isEmpty, visibleWanted + marginWanted != lastWanted else { return }
        let all = visibleWanted + marginWanted
        pendingMargin = (all, visibleWanted.count)
        marginTask = Task { @MainActor [weak self] in
            guard let delay = self?.marginDelay else { return }
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.sendMarginNow()
        }
    }

    /// Sends the margin ask waiting for scrolling to stop now (the delay's end, or a test).
    func sendMarginNow() {
        marginTask?.cancel()
        marginTask = nil
        guard let (all, visible) = pendingMargin else { return }
        pendingMargin = nil
        guard all != lastWanted else { return }
        lastWanted = all
        source?.wantImages(all, visible: visible, width: slotWidth)
    }

    /// Size steps from a wheel the app hears itself (a mouse's thumb wheel): positive larger; a step a whole notch.
    public func resize(notches: Double) { scroll.resize(notches: notches) }

    /// A folder's or archive's facts, which come after the listing like the pictures: the card on screen shows them at
    /// once, the grid keeps its order, its pictures and its listing; nil takes them back. One not in the listing is
    /// ignored.
    public func setSummary(_ summary: CardSummary?, for id: String) {
        guard let i = indexByID[id] else { return }
        tab.cards.setSummary(summary, for: id, in: collection)
        patchPilot(id)
        guard let card = live[i], card.item.id == id else { return }
        let item = item(for: entries[i])
        if card.item != item {
            card.show(item)
            updateMotion()   // a card done waiting frees its slot
        }
    }

    /// The source cannot make the picture of `id` (a file that is not an image, or broken): its card is faint and the
    /// arrow keys skip it; `false` when the picture came after all. Forgotten when the place changes.
    public func setUnavailable(_ on: Bool, for id: String) {
        guard tab.cards.setUnavailable(on, for: id) else { return }
        patchPilot(id)
        guard let i = indexByID[id], let card = live[i], card.item.id == id else { return }
        card.show(item(for: entries[i]))
    }

    private func isUnavailable(_ entry: BrowserEntry) -> Bool {
        tab.cards.isUnavailable(entry)
    }

    private func unreadableChanged(_ urls: Set<URL>) {
        for id in imageDemand.request.ids {
            if let i = indexByID[id], urls.contains(entries[i].url.quicklyStandardized) { patchPilot(id) }
        }
        for (i, card) in live where entries.indices.contains(i) && card.item.id == entries[i].id
            && urls.contains(entries[i].url.quicklyStandardized) {
            card.show(item(for: entries[i]))
        }
    }

    private func reloadUnavailableCards() {
        for (i, card) in live where entries.indices.contains(i) && card.item.id == entries[i].id && entries[i].isFile {
            card.show(item(for: entries[i]))
        }
    }

    /// The photos of the place on screen not viewed yet (a dot) and in a two-page pair (a ⧉ chip), by id; forgotten
    /// when the place changes. Only the cards on screen whose marks changed are touched; a card laid out later takes
    /// its marks then.
    public func setPhotoMarks(unseen: Set<String>, paired: Set<String>) {
        tab.cards.setPhotoMarks(unseen: unseen, paired: paired)
        patchPilot()
        for card in live.values {
            guard let photo = card as? PhotoCard else { continue }
            let id = photo.item.id
            photo.isUnseen = unseen.contains(id)
            photo.isPaired = paired.contains(id)
        }
    }

    /// Files' facts learned after their listing (a poster made, a photo's EXIF read), for the place on screen: kept
    /// until the place changes, and drawn at once on the cards in view (file-cards spec §2). O(live).
    /// Updates only addressed cards; history remains owned by the application, independently of cached facts.
    public func setLastViewed(_ dates: [URL: Date]) {
        var selectedChanged = false
        for (url, date) in dates {
            for id in collection.updateLastViewed(date, for: url) {
                patchPilot(id)
                if let i = indexByID[id], let card = live[i] { card.show(item(for: entries[i])) }
                if id == selectedID { selectedChanged = true }
            }
        }
        if selectedChanged { reportSelection() }
    }

    public func setFacts(_ new: [String: FileFacts]) {
        guard !new.isEmpty else { return }
        tab.cards.setFacts(new)
        if mediaPresentation == .cinema && !usesPilotPresentation { tile() }
        for id in imageDemand.request.ids where new[id] != nil { patchPilot(id) }
        if let selectedID, new[selectedID] != nil { reportSelection() }
        for (i, card) in live where new[card.item.id] != nil && entries.indices.contains(i) {
            let item = item(for: entries[i])
            if card.item != item { card.show(item) }
        }
    }

    /// The displayed selection only. Reading this value never requests a picture.
    public var selectedCardPicture: CGImage? {
        usesPilotPresentation ? pilotSelectionImage : selectedID.flatMap { card(for: $0)?.image }
    }
    var onTabPicture: ((String, CGImage) -> Void)?
    public var onSelectedCardPicture: ((CGImage?) -> Void)?

    /// A card's picture; one not on screen now is ignored.
    public func setImage(_ image: CGImage?, for id: String) {
        if usesPilotPresentation {
            guard !pilotPaused, imageDemand.contains(id) else { return }
            if id == selectedID { pilotSelectionImage = image }
            onPilotImage?(id, image)
            if id == selectedID { onSelectedCardPicture?(image) }
            return
        }
        guard let card = card(for: id) else { return }
        let waited = (card as? FolderCard)?.isWaiting == true
        card.image = image
        if card is PhotoCard { schedulePosters() }
        if let image { onTabPicture?(id, image) }
        if id == selectedID { onSelectedCardPicture?(image) }
        if waited, (card as? FolderCard)?.isWaiting == false { updateMotion() }
    }

    func card(for id: String) -> GridCard? {
        indexByID[id].flatMap { live[$0] }.flatMap { $0.item.id == id ? $0 : nil }
    }

    // MARK: For tests

    var liveCardCount: Int { live.count }
    /// The columns of the last section (the photos in a folder, the places at the top).
    var columns: Int { sections.isEmpty ? 0 : grid.columns(inSection: sections.count - 1) }
    var headerTitles: [String] { shownHeaders.map(\.title) }
    var shownHeaders: [GridHeader] { headers.filter { !$0.isHidden } }
    var footerLines: [String] { footer.lines }
    /// The path bar's items, empty while it is hidden.
    var pathBarTitles: [String] { pathRow.isHidden ? [] : pathControl.pathItems.map(\.title) }
    var scrollOffset: CGFloat { usesPilotPresentation ? pilotScroll : scroll.contentView.bounds.origin.y }
    var gridContentHeight: CGFloat { document.frame.height }
    var gridContentWidth: CGFloat { document.frame.width }

    private func clampedGridOffset(_ y: CGFloat) -> CGFloat {
        max(0, min(y, document.frame.height - scroll.contentSize.height))
    }

    func scrollGrid(to y: CGFloat) {
        let top = clampedGridOffset(y)
        scroll.contentView.scroll(to: CGPoint(x: scroll.contentView.bounds.origin.x, y: top))
        scroll.reflectScrolledClipView(scroll.contentView)
        tile()
    }

    public override var acceptsFirstResponder: Bool { true }
}
