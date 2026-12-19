import AppKit
import HomeScreenModel

/// Retained by the window coordinator. Hosts own tab identity and validate
/// every action against the live native group before mutating a window.
@MainActor public protocol MissionTabHost: AnyObject {
    var window: NSWindow? { get }
    /// Only hosts sharing the same non-nil identity can exchange tabs.
    var dragDomain: AnyObject? { get }
    var tabs: [MissionTabStrip.Tab] { get }
    func scheduleTabRefresh()
    func newTab()
    func showTabOverview()
    func selectTab(_ id: Int)
    func toggleTabPin(_ id: Int)
    func closeTab(_ id: Int)
    func moveTab(_ id: Int, from source: any MissionTabHost, gap: Int) -> Bool
    func detachTab(_ id: Int, at point: NSPoint)
    func acceptsTabWindow(_ window: NSWindow) -> Bool
}

/// The strip reflects the tab order supplied by the window coordinator.
@MainActor public final class MissionTabStrip: NSView {
    private static let key = "mission-tab-preview-height"
    public static let cardHeightRange: ClosedRange<CGFloat> = 64...168
    private static func clamped(_ proposed: CGFloat) -> CGFloat {
        min(cardHeightRange.upperBound + 18, max(cardHeightRange.lowerBound + 18, proposed.rounded()))
    }
    public static func cardSize(stripHeight: CGFloat) -> CGSize {
        let h = clamped(stripHeight) - 18
        return CGSize(width: (2.42 * h).rounded(), height: h)
    }
    public static var height: CGFloat {
        let saved = UserDefaults.standard.integer(forKey: key)
        return clamped(saved == 0 ? 118 : CGFloat(saved))
    }
    public var onHeight: ((CGFloat) -> Void)?
    private lazy var resizeEdge = ResizeEdge(strip: self)
    private var displayedHeight = MissionTabStrip.height

    @discardableResult
    private func resizeTabs(to proposedHeight: CGFloat) -> Bool {
        let height = Self.clamped(proposedHeight)
        guard height != displayedHeight else { return false }
        UserDefaults.standard.set(Int(height), forKey: Self.key)
        updateHeight()
        host?.scheduleTabRefresh()
        return true
    }

    private func updateHeight() {
        let height = Self.height
        guard displayedHeight != height else { return }
        displayedHeight = height
        invalidateIntrinsicContentSize()
        tabToReveal = selected
        onHeight?(height)
        needsLayout = true
    }

    public struct Tab {
        public let id: Int
        public let title: String
        public let subtitle: String
        public let symbol: String
        public let picture: CGImage?
        public let isSelected: Bool
        public let isPinned: Bool

        public init(id: Int, title: String, subtitle: String, symbol: String, picture: CGImage?,
                    isSelected: Bool, isPinned: Bool) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.symbol = symbol
            self.picture = picture
            self.isSelected = isSelected
            self.isPinned = isPinned
        }
    }

    private let scroller = NSScrollView()
    private let row = NSView()
    private let previous = MissionTabStrip.tool("chevron.left", "Scroll Tabs Left")
    private let next = MissionTabStrip.tool("chevron.right", "Scroll Tabs Right")
    private let add = MissionTabStrip.tool("plus", "New Tab")
    private let overview = OverviewButton(frame: .zero)
    private var chips: [Int: TabChip] = [:]
    private var order: [Int] = []
    private var selected: Int?
    private var tabToReveal: Int?
    private var pinToReveal: Int?
    private var openedOverviewDuringPinch = false
    fileprivate weak var host: (any MissionTabHost)?
    private weak var observedGroup: NSWindowTabGroup?
    private var groupObservers: [NSKeyValueObservation] = []

    public init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        scroller.drawsBackground = false
        scroller.borderType = .noBorder
        scroller.automaticallyAdjustsContentInsets = false
        scroller.documentView = row
        scroller.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrollChanged),
                                               name: NSView.boundsDidChangeNotification, object: scroller.contentView)
        addSubview(scroller)
        for (button, action) in [(previous, #selector(scrollLeft)), (next, #selector(scrollRight)),
                                 (add, #selector(addTab)), (overview, #selector(showOverview))] {
            button.target = self
            button.action = action
            if button === add {
                row.addSubview(button)
            } else {
                addSubview(button)
            }
        }
        for button in [add, overview] {
            button.wantsLayer = true
            button.layer?.cornerRadius = 9
            button.layer?.borderWidth = 1
            button.layer?.backgroundColor = Self.ink(37, 39, 46).cgColor
            button.layer?.borderColor = Self.ink(55, 60, 72).cgColor
        }
        registerForDraggedTypes([MissionTabButton.type])
        marker.wantsLayer = true
        marker.layer?.backgroundColor = Self.ink(137, 222, 196).cgColor
        marker.isHidden = true
        addSubview(marker)
        addSubview(resizeEdge)
        overview.isBordered = false
        addGestureRecognizer(NSMagnificationGestureRecognizer(target: self, action: #selector(pinchOverview(_:))))
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: Self.height) }

    public func refresh(host: any MissionTabHost) {
        updateHeight()
        if self.host !== host { pinToReveal = nil }
        self.host = host
        observeNativeGroup(host.window?.tabGroup)
        apply(host.tabs)
    }

    /// Cards retain their controls and focus across a title, selection or thumbnail update.
    public func apply(_ tabs: [Tab]) {
        let newOrder = tabs.map(\.id)
        let newSelected = tabs.first(where: \.isSelected)?.id
        if newOrder != order {
            order = newOrder
            needsLayout = true
        }
        if newSelected != selected {
            selected = newSelected
            tabToReveal = newSelected
            needsLayout = true
        }
        if let pinToReveal, !newOrder.contains(pinToReveal) { self.pinToReveal = nil }
        for id in Set(chips.keys).subtracting(newOrder) {
            chips.removeValue(forKey: id)?.removeFromSuperview()
        }
        for tab in tabs {
            let chip: TabChip
            if let existing = chips[tab.id] {
                chip = existing
            } else {
                chip = TabChip(id: tab.id, target: self)
                chips[tab.id] = chip
                row.addSubview(chip)
            }
            if chip.pinned != tab.isPinned {
                needsLayout = true
                if pinToReveal == tab.id {
                    pinToReveal = nil
                    tabToReveal = tab.id
                }
            }
            chip.apply(tab, canClose: tabs.count > 1 && !tab.isPinned)
        }
        let title = "Tab Overview (\(tabs.count) Tabs)"
        overview.title = "\(tabs.count)"
        overview.setAccessibilityLabel(title)
        overview.toolTip = "\(title)\nPress T or pinch in"
    }

    public override func layout() {
        super.layout()
        let gap: CGFloat = bounds.width < 835 ? 4 : 8
        let outer: CGFloat = gap == 4 ? 5 : 13
        let cardHeight = max(40, bounds.height - 18)
        let y = (bounds.height - 45) / 2
        previous.frame = NSRect(x: outer, y: y, width: 25, height: 45)
        let overviewWidth: CGFloat = bounds.width < 365 ? 36 : 54
        overview.frame = NSRect(x: bounds.width - outer - overviewWidth, y: y + 3.5, width: overviewWidth, height: 38)

        next.frame = NSRect(x: overview.frame.minX - gap - 25, y: y, width: 25, height: 45)
        // Keep the hit target close to the visible 36 pt grip, including on wide windows.
        let gripWidth = min(bounds.width, 56)
        resizeEdge.frame = NSRect(x: floor(bounds.midX - gripWidth / 2), y: bounds.minY, width: gripWidth, height: 6)
        scroller.frame = NSRect(x: previous.frame.maxX + gap, y: floor((bounds.height - cardHeight) / 2),
                                width: max(0, next.frame.minX - previous.frame.maxX - gap * 2), height: cardHeight)
        let desired = Self.cardSize(stripHeight: bounds.height).width
        let width = min(max(145, scroller.contentView.bounds.width - 52), desired.rounded())
        var x: CGFloat = 0
        var pinned = false
        for id in order {
            guard let chip = chips[id] else { continue }
            if pinned && !chip.pinned { x += 9 }
            chip.frame = NSRect(x: x, y: 0, width: width, height: cardHeight)
            pinned = chip.pinned
            x = chip.frame.maxX + 8
        }
        add.frame = NSRect(x: x, y: 0, width: 44, height: cardHeight)
        row.frame = NSRect(x: 0, y: 0, width: add.frame.maxX, height: cardHeight)
        if let tabToReveal, scroller.frame.width > 0 {
            self.tabToReveal = nil
            if let chip = chips[tabToReveal] {
                let lastTabAndAdd = chip.frame.union(add.frame)
                let target = tabToReveal == order.last && lastTabAndAdd.width <= scroller.contentView.bounds.width
                    ? lastTabAndAdd : chip.frame
                _ = row.scrollToVisible(target)
            }
        }
        scroll(to: scroller.contentView.bounds.minX)
        scrollChanged()
    }

    /// The area after the last tab belongs to the scroll view. Keep card
    /// descendants, arrows and the draggable resize edge out of the title area.
    public func isTitleBackground(_ hit: NSView) -> Bool {
        hit === self || hit === row || hit === scroller || hit === scroller.contentView
    }

    private let marker = NSView()
    private func insertionGap(_ sender: NSDraggingInfo) -> Int {
        let x = row.convert(sender.draggingLocation, from: nil).x
        return order.firstIndex { x < (chips[$0]?.frame.midX ?? 0) } ?? order.count
    }
    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    public override func wantsPeriodicDraggingUpdates() -> Bool { true }

    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let source = draggingTab(sender) else {
            marker.isHidden = true
            return []
        }
        autoscrollTabs(under: convert(sender.draggingLocation, from: nil).x)
        guard let gap = dropGap(insertionGap(sender), for: source) else {
            marker.isHidden = true
            return []
        }
        let x = gap == order.count ? add.frame.minX : (chips[order[gap]]?.frame.minX ?? 0)
        let here = convert(NSPoint(x: x, y: 0), from: row).x
        marker.frame = NSRect(x: min(scroller.frame.maxX - 3, max(scroller.frame.minX, here - 2)),
                              y: scroller.frame.minY, width: 3, height: scroller.frame.height)
        marker.isHidden = false
        return .move
    }

    public override func draggingExited(_ sender: NSDraggingInfo?) { marker.isHidden = true }
    public override func draggingEnded(_ sender: NSDraggingInfo) { marker.isHidden = true }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        marker.isHidden = true
        guard let source = draggingTab(sender), let host, let from = source.draggedHost else { return false }
        guard let gap = dropGap(insertionGap(sender), for: source) else { return false }
        let sourceTabs = from.tabs
        let destinationTabs = host === from ? sourceTabs : host.tabs
        guard destinationTabs.map(\.id) == order,
              let original = source.draggedTab,
              sourceTabs.first(where: { $0.id == original.id })?.isPinned == original.pinned,
              destinationTabs.allSatisfy({ chips[$0.id]?.pinned == $0.isPinned }) else { return false }
        return host.moveTab(original.id, from: from, gap: gap)
    }

    private func draggingTab(_ sender: NSDraggingInfo) -> MissionTabButton? {
        guard let source = sender.draggingSource as? MissionTabButton, let domain = host?.dragDomain,
              source.draggedHost?.dragDomain === domain, source.draggedTab != nil else { return nil }
        return source
    }

    private func dropGap(_ gap: Int, for source: MissionTabButton) -> Int? {
        guard let tab = source.draggedTab, let host, let from = source.draggedHost else { return nil }
        if host !== from {
            let boundary = order.firstIndex { chips[$0]?.pinned != true } ?? order.count
            return tab.pinned ? min(gap, boundary) : max(gap, boundary)
        }
        guard chips[tab.id]?.pinned == tab.pinned,
              TabOverviewNavigation.canMove(tab.id, toGap: gap, in: order,
                                            pinned: Set(order.filter { chips[$0]?.pinned == true })) else { return nil }
        return gap
    }

    private func autoscrollTabs(under x: CGFloat) {
        // AppKit sends periodic updates only while the drag is over this destination.
        let leftEdge = scroller.frame.minX + 16
        let rightEdge = scroller.frame.maxX - 16
        guard leftEdge < rightEdge, x >= previous.frame.minX, x <= next.frame.maxX else { return }
        let step: CGFloat = 12
        if x < leftEdge { scroll(to: scroller.contentView.bounds.minX - step) }
        if x > rightEdge { scroll(to: scroller.contentView.bounds.minX + step) }
    }

    private func observeNativeGroup(_ group: NSWindowTabGroup?) {
        guard observedGroup !== group else { return }
        groupObservers.removeAll()
        observedGroup = group
        guard let group else { return }
        groupObservers = [
            group.observe(\.windows) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.host?.scheduleTabRefresh() }
            },
            group.observe(\.selectedWindow) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.host?.scheduleTabRefresh() }
            },
        ]
    }

    @objc private func scrollChanged() {
        let visible = scroller.contentView.bounds
        previous.isEnabled = visible.minX > 1
        next.isEnabled = visible.maxX < row.bounds.width - 1
    }

    @objc private func scrollLeft() { scroll(by: -1) }
    @objc private func scrollRight() { scroll(by: 1) }

    private func scroll(by direction: CGFloat) {
        let visible = scroller.contentView.bounds
        scroll(to: visible.minX + direction * visible.width * 0.8)
    }

    private func scroll(to x: CGFloat) {
        let clip = scroller.contentView
        let proposed = NSRect(origin: NSPoint(x: x, y: 0), size: clip.bounds.size)
        let origin = clip.constrainBoundsRect(proposed).origin
        guard origin != clip.bounds.origin else { return }
        clip.scroll(to: origin)
        scroller.reflectScrolledClipView(clip)
    }

    @objc private func addTab() {
        host?.newTab()
    }

    @objc private func pinchOverview(_ recognizer: NSMagnificationGestureRecognizer) {
        if recognizer.state == .began { openedOverviewDuringPinch = false }
        guard recognizer.state == .began || recognizer.state == .changed,
              recognizer.magnification < 0, !openedOverviewDuringPinch else { return }
        openedOverviewDuringPinch = true
        showOverview()
    }

    @objc private func showOverview() {
        host?.showTabOverview()
    }

    @objc fileprivate func choose(_ button: NSButton) {
        host?.selectTab(button.tag)
    }

    @objc fileprivate func togglePin(_ button: NSButton) {
        pinToReveal = button.tag
        host?.toggleTabPin(button.tag)
    }

    @objc fileprivate func close(_ button: NSButton) {
        host?.closeTab(button.tag)
    }

    private final class ResizeEdge: NSView {
        private weak var strip: MissionTabStrip?
        private var pointer: MissionResizeCursor?
        private var dragStart: (y: CGFloat, height: CGFloat)?

        init(strip: MissionTabStrip) {
            self.strip = strip
            super.init(frame: .zero)
            pointer = MissionResizeCursor(grip: self, cursor: .resizeUpDown)
            toolTip = "Drag to Resize Tabs"
            setAccessibilityElement(true)
            setAccessibilityRole(.slider)
            setAccessibilityLabel("Tab Preview Size")
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func draw(_ dirtyRect: NSRect) {
            let grip = NSRect(x: floor(bounds.midX - 18), y: bounds.minY + 2, width: 36, height: 2)
            MissionTabStrip.ink(85, 94, 111).setFill()
            NSBezierPath(roundedRect: grip, xRadius: 1, yRadius: 1).fill()
        }

        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let strip else { return }
            pointer?.begin(event)
            dragStart = (event.locationInWindow.y, strip.displayedHeight)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let dragStart else { return }
            // The edge moves during layout. Window coordinates keep the pointer delta stable.
            strip?.resizeTabs(to: dragStart.height + dragStart.y - event.locationInWindow.y)
        }

        override func mouseUp(with event: NSEvent) {
            guard let dragStart else { return }
            self.dragStart = nil
            pointer?.end(event)
            if strip?.displayedHeight != dragStart.height {
                NSAccessibility.post(element: self, notification: .valueChanged)
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            pointer?.cancel()
            dragStart = nil
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidHide() {
            pointer?.cancel()
            dragStart = nil
            super.viewDidHide()
        }

        override func keyDown(with event: NSEvent) { interpretKeyEvents([event]) }
        override func moveUp(_ sender: Any?) { _ = adjust(by: 1) }
        override func moveDown(_ sender: Any?) { _ = adjust(by: -1) }
        override func accessibilityValue() -> Any? { strip.map { Int($0.displayedHeight) } }
        override func accessibilityPerformIncrement() -> Bool { adjust(by: 1) }
        override func accessibilityPerformDecrement() -> Bool { adjust(by: -1) }

        private func adjust(by delta: CGFloat) -> Bool {
            guard let strip, strip.resizeTabs(to: strip.displayedHeight + delta) else { return false }
            NSAccessibility.post(element: self, notification: .valueChanged)
            return true
        }
    }

    fileprivate static func tool(_ symbol: String, _ label: String) -> NSButton {
        let button = NSButton(frame: .zero)
        button.isBordered = false
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        button.imagePosition = .imageOnly
        button.contentTintColor = ink(162, 193, 230)
        button.setAccessibilityLabel(label)
        button.toolTip = label
        return button
    }

    fileprivate static func ink(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor {
        NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    }
}

@MainActor private final class MissionTabButton: NSButton, NSDraggingSource {
    weak var strip: MissionTabStrip?
    private var down: NSPoint?
    private(set) var draggedHost: (any MissionTabHost)?
    private(set) var draggedTab: (id: Int, pinned: Bool)?
    // The host can reference its window controller weakly. Keep it alive for this session only.
    private var draggedOwner: NSWindowController?
    private var cancelled = false
    private var monitor: Any?
    static let type = NSPasteboard.PasteboardType("local.homescreenkit.mission.tab")

    private final class TabMenu: NSMenu {
        weak var owner: (any MissionTabHost)?
        var pinned = false
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let host = strip?.host, host.window?.attachedSheet == nil else { return nil }
        let tabs = host.tabs
        guard let tab = tabs.first(where: { $0.id == tag }) else { return nil }
        let menu = TabMenu(title: tab.title)
        menu.owner = host
        menu.pinned = tab.isPinned
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector, enabled: Bool = true) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.tag = tag
            item.isEnabled = enabled
        }
        add(tab.isPinned ? "Unpin Tab" : "Pin Tab", #selector(pinFromMenu(_:)))
        add("Move Tab to New Window", #selector(detachFromMenu(_:)), enabled: tabs.count > 1)
        menu.addItem(.separator())
        add("Close Tab", #selector(closeFromMenu(_:)), enabled: tabs.count > 1 && !tab.isPinned)
        return menu
    }

    // Menu tracking can outlive the original host, tab or pin state.
    private func currentHost(_ item: NSMenuItem, multiple: Bool) -> (any MissionTabHost)? {
        guard let menu = item.menu as? TabMenu, let host = strip?.host, host === menu.owner,
              host.window?.attachedSheet == nil, item.tag == tag else { return nil }
        let tabs = host.tabs
        guard !multiple || tabs.count > 1,
              tabs.first(where: { $0.id == tag })?.isPinned == menu.pinned else { return nil }
        return host
    }

    @objc private func pinFromMenu(_ item: NSMenuItem) {
        guard currentHost(item, multiple: false) != nil else { return }
        strip?.togglePin(self)
    }

    @objc private func closeFromMenu(_ item: NSMenuItem) {
        guard let host = currentHost(item, multiple: true),
              (item.menu as? TabMenu)?.pinned == false else { return }
        host.closeTab(tag)
    }

    @objc private func detachFromMenu(_ item: NSMenuItem) {
        guard let host = currentHost(item, multiple: true), let window = host.window else { return }
        let frame = window.constrainFrameRect(window.frame.offsetBy(dx: 22, dy: -22), to: window.screen)
        host.detachTab(tag, at: NSPoint(x: frame.minX, y: frame.maxY))
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            down = nil
            if let menu = menu(for: event) { NSMenu.popUpContextMenu(menu, with: event, for: self) }
            return
        }
        down = event.locationInWindow
    }

    override func mouseUp(with event: NSEvent) {
        guard down != nil else { return }
        down = nil
        if bounds.contains(convert(event.locationInWindow, from: nil)) { _ = sendAction(action, to: target) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down, let chip = superview as? TabChip, let host = strip?.host, host.dragDomain != nil,
              hypot(event.locationInWindow.x - down.x, event.locationInWindow.y - down.y) > 5,
              let rep = chip.bitmapImageRepForCachingDisplay(in: chip.bounds) else { return }
        self.down = nil
        draggedHost = host
        draggedTab = (tag, chip.pinned)
        draggedOwner = host.window?.windowController
        cancelled = false
        chip.cacheDisplay(in: chip.bounds, to: rep)
        let image = NSImage(size: chip.bounds.size)
        image.addRepresentation(rep)
        let item = NSPasteboardItem()
        item.setString(String(tag), forType: Self.type)
        let drag = NSDraggingItem(pasteboardWriter: item)
        drag.setDraggingFrame(bounds, contents: image)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.cancelled = true }
            return event
        }
        let session = beginDraggingSession(with: [drag], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = false
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }
    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        defer { draggedHost = nil; draggedOwner = nil; draggedTab = nil }
        guard operation.isEmpty, !cancelled, NSEvent.pressedMouseButtons & 1 == 0,
              let host = draggedHost, host.dragDomain != nil, let window = host.window,
              let tab = draggedTab, host.tabs.first(where: { $0.id == tab.id })?.isPinned == tab.pinned,
              !window.frame.insetBy(dx: -8, dy: -8).contains(point),
              !NSApp.orderedWindows.contains(where: { $0.isVisible && host.acceptsTabWindow($0) && $0.frame.contains(point) })
        else { return }
        host.detachTab(tab.id, at: point)
    }
}

@MainActor private final class TabChip: NSView {
    private let pick = MissionTabButton(frame: .zero)
    var pinned: Bool { chipState?.pinned == true }
    private let artwork = ArtworkView(frame: .zero)
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let pin = MissionTabStrip.tool("pin", "Pin Tab")
    private let close = MissionTabStrip.tool("xmark", "Close Tab")
    private var picture: CGImage?
    private var symbol: String?
    private var chipState: (selected: Bool, pinned: Bool, canClose: Bool)?

    init(id: Int, target: MissionTabStrip) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        artwork.wantsLayer = true
        artwork.layer?.cornerRadius = 11
        artwork.layer?.masksToBounds = true
        for (field, font) in [(title, NSFont.systemFont(ofSize: 13, weight: .semibold)),
                              (subtitle, NSFont.systemFont(ofSize: 11))] {
            field.font = font
            field.lineBreakMode = .byTruncatingTail
            field.maximumNumberOfLines = 1
            field.setAccessibilityElement(false)
        }
        artwork.setAccessibilityElement(false)
        title.textColor = .white
        title.cell?.wraps = true
        title.cell?.truncatesLastVisibleLine = true
        for control in [pin, close] {
            control.wantsLayer = true
            control.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.68).cgColor
            control.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
            control.layer?.borderWidth = 0.5
            control.contentTintColor = .white
            control.imageScaling = .scaleProportionallyDown
        }
        addSubview(artwork)
        addSubview(title)
        addSubview(subtitle)
        pick.strip = target
        pick.isBordered = false
        pick.title = ""
        pick.setAccessibilityRole(.radioButton)
        for (button, action) in [(pick, #selector(MissionTabStrip.choose(_:))),
                                 (pin, #selector(MissionTabStrip.togglePin(_:))),
                                 (close, #selector(MissionTabStrip.close(_:)))] {
            button.tag = id
            button.target = target
            button.action = action
            addSubview(button)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layout() {
        super.layout()
        artwork.frame = bounds
        pick.frame = bounds
        let compact = bounds.height < 98
        let side: CGFloat = compact ? 24 : 28
        let y = bounds.height - side - 7
        pin.frame = NSRect(x: 7, y: y, width: side, height: side)
        close.frame = NSRect(x: bounds.width - side - 7, y: y, width: side, height: side)
        pin.layer?.cornerRadius = side / 2
        close.layer?.cornerRadius = side / 2
        let captionX = artwork.captionX
        let width = max(1, bounds.width - captionX - 13)
        subtitle.isHidden = compact || subtitle.stringValue.isEmpty
        subtitle.frame = NSRect(x: captionX, y: 8, width: width, height: 15)
        let bottom: CGFloat = compact ? 6 : (subtitle.isHidden ? 9 : 25)
        let lines = compact ? 1 : 2
        let font = NSFont.systemFont(ofSize: compact ? 13 : 14, weight: .semibold)
        if title.font != font { title.font = font }
        if title.maximumNumberOfLines != lines { title.maximumNumberOfLines = lines }
        title.lineBreakMode = compact ? .byTruncatingTail : .byWordWrapping
        let used = ceil(title.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 38)).height ?? 18)
        title.frame = NSRect(x: captionX, y: bottom, width: width, height: min(y - bottom, max(18, used)))
    }

    private var hover: NSTrackingArea?
    private var hovered = false
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hover { removeTrackingArea(hover) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow], owner: self)
        addTrackingArea(area)
        hover = area
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; updateActions() }
    override func mouseExited(with event: NSEvent) { hovered = false; updateActions() }
    private func updateActions() {
        pin.alphaValue = hovered || pinned ? 1 : 0
        close.alphaValue = hovered ? 1 : 0
    }

    func apply(_ tab: MissionTabStrip.Tab, canClose: Bool) {
        if title.stringValue != tab.title || subtitle.stringValue != tab.subtitle {
            title.stringValue = tab.title
            subtitle.stringValue = tab.subtitle
            pick.setAccessibilityLabel(tab.title)
            pick.setAccessibilityHelp(tab.subtitle)
            pick.toolTip = [tab.title, tab.subtitle].filter { !$0.isEmpty }.joined(separator: "\n")
            needsLayout = true
        }
        if symbol != tab.symbol || picture !== tab.picture {
            picture = tab.picture
            symbol = tab.symbol
            artwork.update(picture: tab.picture, symbol: tab.symbol)
            needsLayout = true
        }
        if chipState?.selected != tab.isSelected || chipState?.pinned != tab.isPinned || chipState?.canClose != canClose {
            needsLayout = true
            chipState = (tab.isSelected, tab.isPinned, canClose)
            let ink = MissionTabStrip.ink
            layer?.backgroundColor = (tab.isSelected ? ink(40, 56, 76) : ink(36, 38, 45)).cgColor
            layer?.borderColor = (tab.isSelected ? ink(155, 208, 255) : NSColor.white.withAlphaComponent(0.15)).cgColor
            layer?.borderWidth = tab.isSelected ? 2 : 1
            title.textColor = .white
            subtitle.textColor = tab.isSelected ? ink(165, 194, 225) : ink(220, 226, 235)
            pick.setAccessibilityValue(tab.isSelected ? 1 : 0)
            pin.image = NSImage(systemSymbolName: tab.isPinned ? "pin.fill" : "pin", accessibilityDescription: nil)
            pin.contentTintColor = tab.isPinned ? ink(255, 191, 115) : .white
            let label = tab.isPinned ? "Unpin Tab" : "Pin Tab"
            pin.toolTip = label
            pin.setAccessibilityLabel(label)
            close.isHidden = !canClose
            updateActions()
        }
    }
}


@MainActor private final class ArtworkView: NSView {
    private let icon = NSImageView(frame: .zero)
    private let raster = CALayer()
    private let shade = CAGradientLayer()
    private var picture: CGImage?
    private var symbol = ""

    private var pictureWidth: CGFloat {
        guard let picture, symbol != "folder" else { return bounds.width }
        let aspect = CGFloat(picture.width) / CGFloat(picture.height)
        return min(bounds.width, bounds.height * aspect / 0.85)
    }

    var captionX: CGFloat {
        // Keep enough text width to move the caption into the empty side of a portrait.
        let remaining = bounds.width - pictureWidth
        return remaining >= 96 ? pictureWidth + 9 : 13
    }

    func update(picture: CGImage?, symbol: String) {
        self.picture = picture
        self.symbol = symbol
        if raster.superlayer == nil {
            layer?.backgroundColor = MissionTabStrip.ink(37, 49, 64).cgColor
            raster.contentsGravity = .resizeAspectFill
            layer?.addSublayer(raster)
            shade.startPoint = CGPoint(x: 0.5, y: 1)
            shade.endPoint = CGPoint(x: 0.5, y: 0)
            shade.locations = [0, 0.48, 0.8, 1]
            shade.colors = [0, 0.02, 0.5, 0.88].map { NSColor(srgbRed: 0.024, green: 0.031, blue: 0.05, alpha: $0).cgColor }
            layer?.addSublayer(shade)
            icon.imageScaling = .scaleNone
            icon.contentTintColor = MissionTabStrip.ink(139, 190, 248)
            icon.setAccessibilityElement(false)
            addSubview(icon)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        raster.contentsGravity = .resizeAspectFill
        raster.contents = picture
        CATransaction.commit()
        needsLayout = true
        icon.isHidden = picture != nil
        icon.image = picture == nil ? NSImage(systemSymbolName: symbol, accessibilityDescription: nil) : nil
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Portraits and near-square images keep a modest vertical crop. A narrow
        // artwork area leaves the remaining card for the caption.
        raster.frame = NSRect(x: 0, y: 0, width: pictureWidth, height: bounds.height)
        shade.frame = bounds
        CATransaction.commit()
        icon.frame = NSRect(x: bounds.midX - 11, y: bounds.height - 31, width: 22, height: 22)
    }
}

@MainActor private final class OverviewButton: NSButton {
    private let glyph = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(hierarchicalColor: NSColor(srgbRed: 0.53, green: 0.76, blue: 1, alpha: 1)))
    override func draw(_ dirtyRect: NSRect) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white
        ]
        let size = (title as NSString).size(withAttributes: attrs)
        let showCount = size.width + 30 < bounds.width
        let x = (bounds.width - 18 - (showCount ? size.width + 6 : 0)) / 2
        glyph?.draw(in: NSRect(x: x, y: bounds.midY - 9, width: 18, height: 18), from: .zero,
                    operation: .sourceOver, fraction: isHighlighted ? 0.6 : 1, respectFlipped: true, hints: nil)
        if showCount {
            (title as NSString).draw(at: NSPoint(x: x + 24, y: (bounds.height - size.height) / 2), withAttributes: attrs)
        }
    }
}


/// An empty layout reservation. The window owns the interactive strip.
@MainActor public final class MissionTabMount: NSView {
    private lazy var reservedHeight = heightAnchor.constraint(equalToConstant: MissionTabStrip.height)
    public var onHeight: ((CGFloat) -> Void)?

    public init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        reservedHeight.isActive = true
    }

    public required init?(coder: NSCoder) { nil }

    public func reserve(_ height: CGFloat) {
        guard reservedHeight.constant != height else { return }
        reservedHeight.constant = height
        onHeight?(height)
    }
}
