import AppKit
import HomeScreenModel

/// A retained title row for hosts that draw a tab strip and reserve their own chrome.
public final class MissionNavigationBar: NSView {
    private let backdrop = NSVisualEffectView()
    private var inToolbar = false
    public var gridTools: HomeGridTools?
    private weak var historyGroup: NSToolbarItemGroup?
    private weak var sidebarGroup: NSToolbarItemGroup?
    private weak var filterItem: NSToolbarItem?
    private weak var optionsItem: NSMenuToolbarItem?
    private weak var home: HomeView?
    private let brand = NSTextField(labelWithString: "Loupe")
    private let sidebar = button("sidebar.left", "Toggle Sidebar")
    private let back = button("chevron.left", "Back")
    private let up = button("arrow.up", "Enclosing Folder (⌘↑)")
    private let forward = button("chevron.right", "Forward")
    private let start = button("house", "Start")
    private let open = button("folder.badge.plus", "Open Folder…")
    private let options = button("slider.horizontal.3", "View Options")
    private let settings = button("gearshape", "Settings…")
    private let find = button("magnifyingglass", "Filter by Name (⌘F)")
    private let field = NSSearchField()
    private var trail: [NSButton] = []
    private var separators: [NSButton] = []
    private var siblings: MissionSiblingMenu?
    /// Configure before the first path update. The argument is the crumb's parent.
    public var siblingFolders: (@MainActor (BrowserLocation) async throws -> [BrowserEntry])?
    private var path: [(String, BrowserLocation)] = []
    private var filtering = false
    private var toolbarStyle = "A"
    private var showsButtonCaptions = false
    private var compactButtonImages: [NSImage?] = []

    /// The host can adopt this height for its retained title row.
    public var preferredHeight: CGFloat { toolbarStyle == "B" ? 64 : 48 }

    public func setToolbarStyle(_ style: String) {
        guard (style == "A" || style == "B"), style != toolbarStyle else { return }
        toolbarStyle = style
        needsLayout = true
    }

    private func updateButtonCaptions(_ show: Bool) {
        guard show != showsButtonCaptions else { return }
        showsButtonCaptions = show
        let configuration = NSImage.SymbolConfiguration(pointSize: 18, weight: .regular)
        let buttons = [(sidebar, "Sidebar"), (back, "Back"), (forward, "Forward"), (up, "Up"),
                       (start, "Start"), (open, "Open"), (find, "Filter"), (options, "Options"), (settings, "Settings")]
        if compactButtonImages.isEmpty { compactButtonImages = buttons.map { $0.0.image } }
        for (index, entry) in buttons.enumerated() {
            let (button, caption) = entry
            button.title = show ? caption : ""
            button.imagePosition = show ? .imageAbove : .imageOnly
            button.font = .systemFont(ofSize: 11)
            let image = compactButtonImages[index]
            button.image = show ? (image?.withSymbolConfiguration(configuration) ?? image) : image
        }
    }
    public var showsGridControls = true {
        didSet {
            guard oldValue != showsGridControls else { return }
            if !showsGridControls { filtering = false }
            needsLayout = true
        }
    }
    public var onNewTab: ((URL) -> Void)?
    public var onSettings: (() -> Void)?
    public var onStart: (() -> Void)?
    public var onProgress: (() -> Void)?
    public var supportsThumbnailProgress = false
    private(set) var progressPopover: NSPopover?
    public var progressDetail: ThumbsProgressState? {
        didSet {
            guard let popover = progressPopover, popover.isShown,
                  let panel = popover.contentViewController?.view as? ThumbsProgressPanel else { return }
            panel.show(progressDetail ?? .idle)
            popover.contentSize = panel.fittingSize
        }
    }
    public var filterReturnView: (() -> NSView?)?
    public override var mouseDownCanMoveWindow: Bool { true }
    private var browser: HomeBrowserView? { home?.browser }

    public enum Command {
        case back, forward, up, sidebar, chooseFolder, recursive, progress
        case navigate(BrowserLocation), filter(String), kind(BrowserKindFilter)
    }
    public var onCommand: ((Command) -> Void)?
    public var allowsNameFilter = true {
        didSet {
            guard oldValue != allowsNameFilter else { return }
            if !allowsNameFilter { filtering = false }
            needsLayout = true
        }
    }
    public var supportsRecursion = false
    public var sidebarVisibility: (() -> Bool?)?
    private var folder = false
    public var recursive = false
    public var kind: BrowserKindFilter = .all

    public init(home: HomeView? = nil) {
        self.home = home
        super.init(frame: .zero)
        backdrop.material = .titlebar
        backdrop.blendingMode = .withinWindow
        backdrop.state = .followsWindowActiveState
        backdrop.frame = bounds
        backdrop.autoresizingMask = [.width, .height]
        addSubview(backdrop)
        brand.font = .systemFont(ofSize: 16, weight: .semibold)
        brand.textColor = .labelColor
        addSubview(brand)
        for (i, b) in [sidebar, back, forward, start, open, options, find, up, settings].enumerated() {
            b.tag = i
            b.target = self
            b.action = #selector(performCommand(_:))
            addSubview(b)
        }
        field.placeholderString = "Filter by name"
        field.sendsSearchStringImmediately = true
        field.isHidden = true
        addSubview(field)
        field.delegate = self
        guard let toolbar = home?.browser.toolbar else { return }
        field.stringValue = toolbar.filterText
        toolbar.embeddedSearch = field
        toolbar.onFocusEmbeddedSearch = { [weak self] in self?.showFilter() }
        toolbar.onNavigationChange = { [weak self] in self?.refresh() }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    public func refresh() {
        guard let home, let browser else { return }
        let toolbar = browser.toolbar
        var next = toolbar.crumbs.map { ($0.title, $0.location) }
        if next.isEmpty { next = [(toolbar.windowTitle, browser.location)] }
        update(history: browser.history, sidebarVisible: sidebarVisibility?() ?? home.isSidebarVisible, crumbs: next, filter: field.currentEditor() == nil ? toolbar.filterText : nil)
    }

    public func update(history: BrowserHistory, sidebarVisible: Bool,
                       crumbs next: [(String, BrowserLocation)], filter: String?) {
        if let filter, field.stringValue != filter { field.stringValue = filter }
        if case .folder = history.current { up.isEnabled = true } else { up.isEnabled = false }
        back.isEnabled = history.canGoBack
        forward.isEnabled = history.canGoForward
        folder = up.isEnabled
        updateSidebar(sidebarVisible)
        if !path.elementsEqual(next, by: { $0.0 == $1.0 && $0.1 == $1.1 }) {
            cancelSiblingMenu()
            path = next
            while trail.count < path.count {
                let b = NSButton(title: "", target: self, action: #selector(visit(_:)))
                b.isBordered = false
                b.font = .systemFont(ofSize: 14, weight: .medium)
                b.lineBreakMode = .byTruncatingMiddle
                b.tag = trail.count
                let separator = NSButton(title: "›", target: self, action: #selector(showSiblings(_:)))
                separator.isBordered = false
                separator.font = b.font
                separator.tag = b.tag
                separators.append(separator)
                addSubview(separator)
                trail.append(b)
                addSubview(b)
            }
            for (i, b) in trail.enumerated() {
                b.isHidden = !path.indices.contains(i)
                let separator = separators[i]
                separator.isHidden = true
                separator.isEnabled = false
                guard !b.isHidden else { continue }
                b.title = path[i].0 + (i == path.count - 1 || siblingFolders != nil ? "" : "   ›")
                b.toolTip = path[i].0
                b.menu = nil
                if case .folder(let url) = path[i].1 {
                    if i > 0 && siblingFolders != nil {
                        separator.isEnabled = true
                        separator.toolTip = "Folders in \(path[i - 1].0)"
                        separator.setAccessibilityLabel(separator.toolTip)
                    }
                    let menu = NSMenu()
                    let item = menu.addItem(withTitle: "Open in New Tab", action: #selector(newTab(_:)), keyEquivalent: "")
                    item.target = self
                    item.representedObject = url
                    b.menu = menu
                }
            }
        }
        if field.stringValue.isEmpty && field.currentEditor() == nil { filtering = false }
        needsLayout = true
    }

    public func updateSidebar(_ sidebarVisible: Bool) {
        sidebar.setAccessibilityValue(sidebarVisible ? 1 : 0)
        sidebar.state = sidebarVisible ? .on : .off
        sidebarGroup?.setSelected(sidebarVisible, at: 0)
        syncToolbarItems()
    }

    private static func button(_ symbol: String, _ label: String) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular)) ?? NSImage()
        let b = NSButton(frame: .zero)
        b.image = image
        b.imagePosition = .imageOnly
        b.imageScaling = .scaleNone
        b.setButtonType(symbol == "sidebar.left" ? .pushOnPushOff : .momentaryPushIn)
        b.bezelStyle = .glass
        b.isBordered = true
        b.controlSize = .regular
        b.toolTip = label
        b.setAccessibilityLabel(label)
        return b
    }

    public override var intrinsicContentSize: NSSize {
        inToolbar ? NSSize(width: NSView.noIntrinsicMetric, height: 32) : super.intrinsicContentSize
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard !inToolbar else { return }
        super.draw(dirtyRect)
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }

    public override func layout() {
        super.layout()
        let w = bounds.width
        if inToolbar {
            field.isHidden = !allowsNameFilter || !showsGridControls || (!filtering && field.stringValue.isEmpty)
            let width = field.isHidden ? 0 : min(210, w)
            field.frame = NSRect(x: w - width, y: (bounds.height - 28) / 2, width: width, height: 28)
            layoutPath(left: 0, right: w - width, centerOffset: (bounds.height - 48) / 2)
            return
        }
        let narrow = w < 600
        let captions = toolbarStyle == "B" && w > 800
        updateButtonCaptions(captions)
        let size: CGFloat = captions ? 56 : (w < 420 ? 26 : 34)
        let controlHeight: CGFloat = captions ? min(50, max(0, bounds.height - 4)) : 32
        let controlY = floor((bounds.height - controlHeight) / 2)
        let centerOffset = floor((bounds.height - 48) / 2)
        var left: CGFloat = window?.styleMask.contains(.fullScreen) == true ? 14 : 86
        brand.isHidden = narrow
        if !narrow {
            brand.frame = NSRect(x: left, y: 14 + centerOffset, width: 54, height: 20)
            left += 65
        }
        for b in [sidebar, back, forward, up] {
            b.isHidden = !showsGridControls && (b === sidebar || b === up)
            if b.isHidden { continue }
            b.frame = NSRect(x: left, y: controlY, width: size, height: controlHeight)
            left += size + 4
        }
        var right = w - (narrow ? 6 : 16)
        for b in [settings, options, open, start, find] {
            b.isHidden = (b === find && !allowsNameFilter) || (!showsGridControls && b === find) || (b === options && (!showsGridControls || !hasViewOptions)) || (b === open && w < 450) || (b === start && w < 365)
            if b.isHidden { continue }
            right -= size
            b.frame = NSRect(x: right, y: controlY, width: size, height: controlHeight)
            right -= 4
        }
        field.isHidden = !allowsNameFilter || !showsGridControls || (!filtering && field.stringValue.isEmpty)
        back.isHidden = false; forward.isHidden = false
        if !field.isHidden {
            if right - left < 118 { back.isHidden = true; forward.isHidden = true; left -= 2 * (size + 4); up.frame.origin.x = left - size - 4 }
            let width = min(210, max(0, right - left))
            field.frame = NSRect(x: right - width, y: 10 + centerOffset, width: width, height: 28)
            right -= width + 6
        } else { back.isHidden = false; forward.isHidden = false }
        layoutPath(left: left, right: right, centerOffset: centerOffset)
    }

    private func layoutPath(left start: CGFloat, right: CGFloat, centerOffset: CGFloat) {
        var left = start
        var available = max(0, right - left - 6)
        let separatorWidth: CGFloat = 18
        var widths = [CGFloat](repeating: 0, count: path.count)
        for i in path.indices.reversed() {
            let titleWidth = (trail[i].title as NSString).size(withAttributes: [.font: trail[i].font ?? NSFont.systemFont(ofSize: 14)]).width
            let ideal = max(ceil(titleWidth) + 10, trail[i].intrinsicContentSize.width)
            let separator = separators[i].isEnabled ? separatorWidth : 0
            // Keep the current location first, then fit its ancestors using their natural widths.
            guard available >= min(54, ideal + separator) || i == path.count - 1 else { break }
            widths[i] = min(ideal + separator, available)
            available -= widths[i]
        }
        left += 6
        for i in path.indices {
            let separator = separators[i]
            separator.isHidden = !separator.isEnabled || widths[i] <= separatorWidth
            if !separator.isHidden {
                separator.frame = NSRect(x: left, y: 8 + centerOffset, width: separatorWidth, height: 32)
                left += separatorWidth
                widths[i] -= separatorWidth
            }
            trail[i].isHidden = widths[i] == 0
            trail[i].frame = NSRect(x: left, y: 8 + centerOffset, width: widths[i], height: 32)
            left += widths[i]
        }
    }

    public var filterSelection: NSRange? { field.currentEditor()?.selectedRange }

    public func resumeFilter(_ selection: NSRange) {
        guard allowsNameFilter, showsGridControls, selection.location != NSNotFound else { return }
        showFilter()
        let count = field.stringValue.utf16.count
        let start = min(selection.location, count)
        field.currentEditor()?.selectedRange = NSRange(location: start, length: min(selection.length, count - start))
    }

    public func showFilter() {
        guard showsGridControls, allowsNameFilter else { return }
        filtering = true
        needsLayout = true
        layoutSubtreeIfNeeded()
        window?.makeFirstResponder(field)
        field.selectText(nil)
    }

    public func cancelSiblingMenu() {
        siblings?.invalidate()
        siblings = nil
    }

    public func showCurrentSiblings(from sender: NSButton) {
        showSiblings(at: path.count - 1, from: sender)
    }

    @objc private func showSiblings(_ sender: NSButton) {
        showSiblings(at: sender.tag, from: sender)
    }

    private func showSiblings(at i: Int, from sender: NSButton) {
        guard i > 0, path.indices.contains(i), let siblingFolders else { return }
        cancelSiblingMenu()
        let parent = path[i - 1].1
        let popup = MissionSiblingMenu(current: path[i].1, load: { try await siblingFolders(parent) }) { [weak self] in
            self?.onCommand?(.navigate($0))
        }
        siblings = popup
        popup.menu.popUp(positioning: nil, at: .zero, in: sender)
        if siblings === popup { cancelSiblingMenu() }
    }

    @objc private func newTab(_ item: NSMenuItem) {
        if let url = item.representedObject as? URL { onNewTab?(url) }
    }
    @objc private func visit(_ sender: NSButton) {
        guard path.indices.contains(sender.tag) else { return }
        if let onCommand { onCommand(.navigate(path[sender.tag].1)) } else { browser?.toolbar.onCrumb?(path[sender.tag].1) }
    }
    @objc private func performCommand(_ sender: NSButton) {
        switch sender.tag {
        case 0: if let onCommand { onCommand(.sidebar) } else { home?.onSidebarToggle?() }
        case 1: if let onCommand { onCommand(.back) } else { browser?.goBack() }
        case 2: if let onCommand { onCommand(.forward) } else { browser?.goForward() }
        case 3: onStart?()
        case 4: if let onCommand { onCommand(.chooseFolder) } else { home?.onOpenFolderFromSidebar?() }
        case 5: showOptions(sender)
        case 8: onSettings?()
        case 7: if let onCommand { onCommand(.up) } else { browser?.goUp() }
        default:
            if filtering && field.stringValue.isEmpty {
                dismissFilter()
            } else {
                showFilter()
            }
        }
    }
    private func showOptions(_ button: NSButton) {
        optionsMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: button)
    }

    private var hasViewOptions: Bool {
        let toolbar = browser?.toolbar
        let nested = browser?.includesSubfolders ?? recursive
        return (toolbar?.isFilterVisible ?? (folder && !nested))
            || (folder && (browser?.canIncludeSubfolders ?? supportsRecursion))
            || canShowProgressPopover
            || (browser.map { !$0.pilotActive } ?? false)
    }

    func optionsMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ name: String, _ tag: Int, checked: Bool = false) {
            let item = menu.addItem(withTitle: name, action: #selector(option(_:)), keyEquivalent: "")
            item.tag = tag
            item.target = self
            item.state = checked ? .on : .off
        }
        let toolbar = browser?.toolbar
        let nested = browser?.includesSubfolders ?? recursive
        if toolbar?.isFilterVisible ?? (folder && !nested) {
            let titles = toolbar?.kindTitles ?? BrowserKindFilter.allCases.map(\.title)
            let selected = toolbar?.kindSelection ?? BrowserKindFilter.allCases.firstIndex(of: kind)
            for (index, title) in titles.enumerated() { add(title, index, checked: selected == index) }
        }
        if folder && (browser?.canIncludeSubfolders ?? supportsRecursion) {
            add("Include Subfolders", -1, checked: nested)
        }
        if canShowProgressPopover { add("Thumbnail Progress", -2) }
        if let browser, !browser.pilotActive {
            if !folder {
                for (index, title) in browser.toolbar.sortSegmentTitles.enumerated() where !title.isEmpty {
                    add(title, 100 + index, checked: browser.toolbar.sortSelection == index)
                }
            }
            add("Inspector", -3, checked: home?.isInspectorVisible == true)
        }
        return menu
    }
    @objc private func option(_ item: NSMenuItem) {
        if item.tag == -2 {
            guard canShowProgressPopover else { return }
            if let onProgress { onProgress() } else { onCommand?(.progress) }
            return
        }
        if let onCommand {
            if item.tag == -1 { onCommand(.recursive) }
            else if BrowserKindFilter.allCases.indices.contains(item.tag) {
                onCommand(.kind(BrowserKindFilter.allCases[item.tag]))
            }
            return
        }
        switch item.tag {
        case -1: browser?.toolbar.onRecursive?()
        case -3: home?.isInspectorVisible.toggle()
        case 100...: browser?.toolbar.clickSort(item.tag - 100)
        default: browser?.toolbar.clickKind(item.tag)
        }
    }

    public var canShowProgressPopover: Bool {
        showsGridControls && folder && (onProgress != nil || (supportsThumbnailProgress && onCommand != nil))
    }

    /// Direct hosts use the same native panel as the toolbar, anchored to View Options.
    public func showProgressPopover(onPause: @escaping (Bool) -> Void, onPrepare: @escaping () -> Void,
                                    onStopSubtree: @escaping () -> Void) {
        guard canShowProgressPopover, window != nil, !isHiddenOrHasHiddenAncestor,
              progressPopover?.isShown != true else { return }
        layoutSubtreeIfNeeded()
        let panel = ThumbsProgressPanel()
        panel.onPause = onPause
        panel.onPrepare = onPrepare
        panel.onStopSubtree = onStopSubtree
        panel.show(progressDetail ?? .idle)
        panel.frame.size = panel.fittingSize
        let controller = NSViewController()
        controller.view = panel
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = controller
        progressPopover = popover
        let anchor: NSView = inToolbar ? self : options
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    public func closeProgressPopover() {
        progressPopover?.close()
        progressPopover = nil
    }
}


extension MissionNavigationBar: NSSearchFieldDelegate {
    private func updateFilterText() {
        if let onCommand {
            onCommand(.filter(field.stringValue))
        } else {
            browser?.toolbar.filterText = field.stringValue
            browser?.toolbar.onFilterText?(field.stringValue)
        }
    }

    private func dismissFilter() {
        filtering = false
        window?.makeFirstResponder(filterReturnView?() ?? browser)
        needsLayout = true
    }

    public func controlTextDidChange(_ notification: Notification) {
        guard notification.object as? NSSearchField === field else { return }
        updateFilterText()
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard control === field, selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        field.stringValue = ""
        updateFilterText()
        dismissFilter()
        return true
    }
}

// The window owns the installed toolbar. Its delegate borrows these items when
// switching to File View, preserving the path, search editor and menu actions.
extension MissionNavigationBar: NSToolbarDelegate, NSMenuDelegate {
    public func makeWindowToolbar() -> NSToolbar {
        precondition(!inToolbar && superview == nil)
        inToolbar = true
        backdrop.removeFromSuperview()
        for view in [brand, sidebar, back, forward, up, start, open, options, find, settings] {
            view.removeFromSuperview()
        }
        gridTools?.installHistory([back, forward, up])
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.init(1), for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(greaterThanOrEqualToConstant: 96),
            widthAnchor.constraint(lessThanOrEqualToConstant: 16384)
        ])
        invalidateIntrinsicContentSize()
        let bar = NSToolbar(identifier: "file.navigation")
        bar.delegate = self
        return bar
    }

    private static var identifiers: [NSToolbarItem.Identifier] {
        ["sidebar", "history", "path", "filter", "start", "open", "options", "settings"]
            .map { NSToolbarItem.Identifier("file.navigation." + $0) }
    }

    private var installedIDs: [NSToolbarItem.Identifier] {
        var ids = Self.identifiers
        if gridTools != nil { ids.remove(at: 1) }
        return ids
    }
    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { installedIDs }
    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { installedIDs }

    public func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                        willBeInsertedIntoToolbar insert: Bool) -> NSToolbarItem? {
        guard let index = Self.identifiers.firstIndex(of: id) else { return gridTools?.item(id) }
        let labels = ["Sidebar", "Navigation", "Location", "Filter", "Start", "Open", "Options", "Settings"]
        let item: NSToolbarItem
        switch index {
        case 0, 1:
            let controls = index == 0 ? [sidebar] : [back, forward, up]
            let group = NSToolbarItemGroup(itemIdentifier: id, images: controls.map { $0.image ?? NSImage() },
                selectionMode: index == 0 ? .selectAny : .momentary,
                labels: index == 0 ? ["Sidebar"] : ["Back", "Forward", "Up"],
                target: self, action: #selector(groupClicked(_:)))
            group.controlRepresentation = .expanded
            for (part, control) in zip(group.subitems, controls) {
                part.toolTip = control.toolTip
                part.autovalidates = false
            }
            if index == 0 {
                sidebarGroup = group
                group.setSelected(sidebar.state == .on, at: 0)
            } else { historyGroup = group }
            item = group
        case 2:
            item = NSToolbarItem(itemIdentifier: id)
            item.isBordered = false
            item.visibilityPriority = .user
            item.view = self
        case 6:
            let menu = NSMenuToolbarItem(itemIdentifier: id)
            menu.image = options.image
            menu.menu = NSMenu()
            menu.menu.delegate = self
            menu.showsIndicator = true
            optionsItem = menu
            item = menu
        default:
            let control = [3:find, 4:start, 5:open, 7:settings][index]!
            item = NSToolbarItem(itemIdentifier: id)
            item.image = control.image
            item.toolTip = control.toolTip
            item.isBordered = true
            item.target = self
            item.action = #selector(commandClicked(_:))
            item.tag = control.tag
            if index == 3 { filterItem = item }
        }
        item.label = labels[index]
        item.autovalidates = false
        syncToolbarItems()
        return item
    }

    private func syncToolbarItems() {
        guard inToolbar else { return }
        if let historyGroup {
            for (part, enabled) in zip(historyGroup.subitems, [back.isEnabled, forward.isEnabled, showsGridControls && up.isEnabled]) {
                if part.isEnabled != enabled { part.isEnabled = enabled }
            }
        }
        filterItem?.isEnabled = showsGridControls && allowsNameFilter
        optionsItem?.isEnabled = showsGridControls && hasViewOptions
        sidebarGroup?.isEnabled = showsGridControls
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        let fresh = optionsMenu()
        menu.removeAllItems()
        for item in fresh.items { fresh.removeItem(item); menu.addItem(item) }
    }

    @objc private func groupClicked(_ group: NSToolbarItemGroup) {
        if group === sidebarGroup { performCommand(sidebar); return }
        let buttons = [back, forward, up]
        if buttons.indices.contains(group.selectedIndex) { performCommand(buttons[group.selectedIndex]) }
    }

    @objc private func commandClicked(_ item: NSToolbarItem) {
        guard let control = [find, start, open, settings].first(where: { $0.tag == item.tag }) else { return }
        performCommand(control)
    }
}
