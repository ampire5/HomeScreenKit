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
    var allowsDetaching: Bool { get }
    func detachTab(_ id: Int, at point: NSPoint)
    func acceptsTabWindow(_ window: NSWindow) -> Bool
}

public extension MissionTabHost { var allowsDetaching: Bool { true } }

/// The strip reflects the tab order supplied by the window coordinator.
@MainActor public final class MissionTabStrip: NSView {
    public var overviewHint = "Press T or pinch in"
    /// Keep accessibility names and actions even when the host hides artwork captions.
    public var showsCaptions = true {
        didSet {
            guard oldValue != showsCaptions else { return }
            for chip in chips.values { chip.showsCaptions = showsCaptions }
        }
    }

    private static let key = "mission-tab-preview-height"
    private static let expandedKey = "mission-tab-last-expanded-height"
    private static let defaultHeight: CGFloat = 90
    public static let cardHeightRange: ClosedRange<CGFloat> = 28...168
    public static let compactHeight: CGFloat = cardHeightRange.lowerBound + 18
    private static let maximumHeight = cardHeightRange.upperBound + 18
    private static func clamped(_ proposed: CGFloat) -> CGFloat {
        min(maximumHeight, max(compactHeight, proposed.rounded()))
    }
    public static func cardSize(stripHeight: CGFloat) -> CGSize {
        let h = clamped(stripHeight) - 18
        return CGSize(width: 242, height: h)
    }
    public static var height: CGFloat {
        let saved = UserDefaults.standard.integer(forKey: key)
        return clamped(saved == 0 ? defaultHeight : CGFloat(saved))
    }
    public var onHeight: ((CGFloat) -> Void)?
    /// A host can cap live resize to a cadence that fits its native chrome layout.
    public var maximumResizeFrameRate: Float?
    private lazy var resizeEdge = ResizeEdge(strip: self)
    public private(set) var displayedHeight = MissionTabStrip.height
    private var resizing = false
    private var pendingHeight: CGFloat?
    private var resizeLink: CADisplayLink?
    private var refreshAfterResize = false

    @discardableResult
    private func displayHeight(_ proposedHeight: CGFloat) -> Bool {
        let height = Self.clamped(proposedHeight)
        guard height != displayedHeight else { return false }
        // Apply the host frame, clip and artwork together, including the last mouse-up.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        displayedHeight = height
        invalidateIntrinsicContentSize()
        needsLayout = true
        onHeight?(height)
        if window != nil { layoutSubtreeIfNeeded() }
        return true
    }

    private func beginResize() { resizing = true }

    private func finishResize() {
        guard resizing else { return }
        flushResizeFrame()
        resizeLink?.invalidate()
        resizeLink = nil
        resizing = false
        let saved = saveHeight()
        if refreshAfterResize, !saved { host?.scheduleTabRefresh() }
        refreshAfterResize = false
    }

    /// A drag may deliver several mouse events per display frame. Only the newest
    /// proposed height needs a native titlebar layout. Pause when there is no input.
    @objc private func tickResize(_ link: CADisplayLink) { flushResizeFrame() }

    private func flushResizeFrame() {
        resizeLink?.isPaused = true
        guard let height = pendingHeight else { return }
        pendingHeight = nil
        displayHeight(height)
    }

    @discardableResult
    private func saveHeight() -> Bool {
        let previous = Self.height
        guard displayedHeight != previous else { return false }
        let defaults = UserDefaults.standard
        if displayedHeight > Self.compactHeight {
            defaults.set(Int(displayedHeight), forKey: Self.expandedKey)
        } else if previous > Self.compactHeight {
            defaults.set(Int(previous), forKey: Self.expandedKey)
        }
        defaults.set(Int(displayedHeight), forKey: Self.key)
        host?.scheduleTabRefresh()
        return true
    }

    private func togglePreviewHeight() {
        if displayedHeight == Self.compactHeight {
            let saved = CGFloat(UserDefaults.standard.integer(forKey: Self.expandedKey))
            resizeTabs(to: saved > Self.compactHeight ? saved : Self.defaultHeight)
        } else {
            resizeTabs(to: Self.compactHeight)
        }
    }

    @discardableResult
    private func resizeTabs(to proposedHeight: CGFloat) -> Bool {
        let height = Self.clamped(proposedHeight)
        if resizing, window?.isVisible == true {
            guard height != (pendingHeight ?? displayedHeight) else { return false }
            pendingHeight = height
            if resizeLink == nil {
                let link = displayLink(target: self, selector: #selector(tickResize(_:)))
                if let rate = maximumResizeFrameRate {
                    link.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
                }
                link.add(to: .main, forMode: .common)
                resizeLink = link
            }
            resizeLink?.isPaused = false
            return true
        }
        guard displayHeight(height) else { return false }
        if !resizing { saveHeight() }
        return true
    }

    /// A photo tab keeps its subject centered even when the filmstrip has
    /// no decoded neighbors. Absence of this value selects normal cover layout.
    public struct PhotoContext {
        let previous: CGImage?
        let next: CGImage?

        public init(previous: CGImage? = nil, next: CGImage? = nil) {
            self.previous = previous
            self.next = next
        }
    }

    public struct Tab {
        public let id: Int
        public let title: String
        public let subtitle: String
        public let folderPath: String?
        public let symbol: String
        public let picture: CGImage?
        public let photoContext: PhotoContext?
        public let isSelected: Bool
        public let isPinned: Bool

        public init(id: Int, title: String, subtitle: String, symbol: String, picture: CGImage?,
                    isSelected: Bool, isPinned: Bool, photoContext: PhotoContext? = nil, folderPath: String? = nil) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.folderPath = folderPath
            self.symbol = symbol
            self.picture = picture
            self.photoContext = photoContext
            self.isSelected = isSelected
            self.isPinned = isPinned
        }
    }

    /// Show only the shortest distinct parent suffix. Comparing path strings
    /// avoids resolving aliases or waking a mounted share on the main thread.
    static func folderHints(_ tabs: [Tab]) -> [Int: String] {
        var result: [Int: String] = [:]
        let groups = Dictionary(grouping: tabs.filter { $0.folderPath != nil }) { $0.title.lowercased() }
        for group in groups.values where group.count > 1 {
            let parents = Dictionary(grouping: group) { tab in
                Array((tab.folderPath ?? "").split(separator: "/").dropLast())
            }
            for (path, same) in parents {
                var n = 1
                while n < path.count && parents.keys.contains(where: { $0 != path && $0.suffix(n) == path.suffix(n) }) { n += 1 }
                var part = path.isEmpty ? "/" : path.suffix(n).joined(separator: " / ")
                if n == path.count && parents.keys.contains(where: { $0.count > n && $0.suffix(n) == path.suffix(n) }) {
                    part = "/" + part
                }
                for (index, tab) in same.enumerated() {
                    result[tab.id] = same.count == 1 ? part : "№\(index + 1) · " + part
                }
            }
        }
        return result
    }

    private final class TabScrollView: NSScrollView {
        weak var strip: MissionTabStrip?
        override func scrollWheel(with event: NSEvent) { strip?.scrollWheel(with: event) }
    }

    private let scroller = TabScrollView()
    // Keep the document origin at the fixed top edge when the clip height changes.
    private final class TabRow: NSView { override var isFlipped: Bool { true } }
    private let row = TabRow()
    private let previous = MissionTabStrip.tool("chevron.left", "Scroll Tabs Left")
    private let next = MissionTabStrip.tool("chevron.right", "Scroll Tabs Right")
    private let add = MissionTabStrip.tool("plus", "New Tab")
    private let overview = NSButton(frame: .zero)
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
        scroller.strip = self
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
            addSubview(button)
        }
        add.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "New Tab")?
            .withSymbolConfiguration(.init(pointSize: 24, weight: .medium))
        add.imageScaling = .scaleNone
        overview.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 19, weight: .medium))
        overview.imagePosition = .imageLeading
        overview.imageScaling = .scaleNone
        overview.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        for button in [add, overview] {
            button.bezelStyle = .glass
            button.borderShape = .capsule
            button.isBordered = true
            button.controlSize = .large
            button.contentTintColor = nil
        }
        registerForDraggedTypes([MissionTabButton.type])
        marker.wantsLayer = true
        marker.layer?.backgroundColor = Self.ink(137, 222, 196).cgColor
        marker.isHidden = true
        addSubview(marker)
        addSubview(resizeEdge)
        addGestureRecognizer(NSMagnificationGestureRecognizer(target: self, action: #selector(pinchOverview(_:))))
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: displayedHeight) }

    public func refresh(host: any MissionTabHost) {
        if self.host !== host { pinToReveal = nil }
        self.host = host
        observeNativeGroup(host.window?.tabGroup)
        // A thumbnail may arrive during a resize. Keep the current artwork and
        // card membership for the gesture, then apply the current model once.
        if resizing { refreshAfterResize = true; return }
        displayHeight(Self.height)
        apply(host.tabs)
    }

    /// Cards retain their controls and focus across a title, selection or thumbnail update.
    public func apply(_ tabs: [Tab]) {
        let hints = Self.folderHints(tabs)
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
                chip.showsCaptions = showsCaptions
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
            chip.apply(tab, hint: hints[tab.id], canClose: tabs.count > 1 && !tab.isPinned)
        }
        let title = "Tab Overview (\(tabs.count) Tabs)"
        overview.title = "\(tabs.count)"
        overview.setAccessibilityLabel(title)
        overview.toolTip = overviewHint.isEmpty ? title : "\(title)\n\(overviewHint)"
    }

    public override func layout() {
        super.layout()
        let gap: CGFloat = bounds.width < 835 ? 4 : 8
        let outer: CGFloat = gap == 4 ? 5 : 13
        let cardHeight = max(Self.cardHeightRange.lowerBound, bounds.height - 18)
        let arrowHeight = min(45, cardHeight)
        let arrowY = (bounds.height - arrowHeight) / 2
        previous.frame = NSRect(x: outer, y: arrowY, width: 25, height: arrowHeight)
        let buttonHeight = min(56, max(0, bounds.height - 8))
        let buttonY = floor((bounds.height - buttonHeight) / 2)
        let overviewWidth = max(84, ceil(overview.intrinsicContentSize.width))
        overview.frame = NSRect(x: bounds.width - outer - overviewWidth, y: buttonY,
                                width: overviewWidth, height: buttonHeight)
        add.frame = NSRect(x: overview.frame.minX - gap - 68, y: buttonY, width: 68, height: buttonHeight)
        next.frame = NSRect(x: add.frame.minX - gap - 25, y: arrowY, width: 25, height: arrowHeight)
        // Keep the lower edge of both buttons clickable in the compact strip.
        resizeEdge.frame = NSRect(x: bounds.minX, y: bounds.minY, width: max(0, add.frame.minX), height: 8)
        let left = previous.frame.maxX + gap
        let right = next.frame.minX - gap
        scroller.frame = NSRect(x: left, y: floor((bounds.height - cardHeight) / 2),
                                width: max(0, right - left), height: cardHeight)
        let desired = Self.cardSize(stripHeight: bounds.height).width
        let width = min(max(145, scroller.contentView.bounds.width), desired.rounded())
        var x: CGFloat = 0
        var pinned = false
        for id in order {
            guard let chip = chips[id] else { continue }
            if pinned && !chip.pinned { x += 9 }
            chip.frame = NSRect(x: x, y: 0, width: width, height: cardHeight)
            pinned = chip.pinned
            x = chip.frame.maxX + 8
        }
        row.frame = NSRect(x: 0, y: 0, width: max(0, x - 8), height: cardHeight)
        if let tabToReveal, scroller.frame.width > 0 {
            self.tabToReveal = nil
            if let chip = chips[tabToReveal] {
                _ = row.scrollToVisible(chip.frame)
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
        let x = gap == order.count ? row.bounds.maxX : (chips[order[gap]]?.frame.minX ?? 0)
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

    public override func scrollWheel(with event: NSEvent) {
        let x = event.scrollingDeltaX
        let y = event.scrollingDeltaY
        let delta = abs(x) > abs(y) ? x : y
        let scale = event.hasPreciseScrollingDeltas ? 1 : max(1, scroller.horizontalLineScroll)
        scroll(to: scroller.contentView.bounds.minX - delta * scale)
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
        private var hovered = false

        init(strip: MissionTabStrip) {
            self.strip = strip
            super.init(frame: .zero)
            pointer = MissionResizeCursor(grip: self, cursor: .resizeUpDown)
            addTrackingArea(NSTrackingArea(rect: .zero,
                options: [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited], owner: self))
            NotificationCenter.default.addObserver(self, selector: #selector(windowResigned(_:)),
                                                   name: NSWindow.didResignKeyNotification, object: nil)
            toolTip = "Drag to Resize Tabs · Double-click to Collapse or Expand"
            setAccessibilityElement(true)
            setAccessibilityRole(.slider)
            setAccessibilityLabel("Tab Preview Size")
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func draw(_ dirtyRect: NSRect) {
            // The visible grip marks the divider. Keep the whole edge draggable.
            let active = hovered || dragStart != nil
            let width = min(bounds.width, active ? 64 : 42)
            let grip = NSRect(x: floor(bounds.midX - width / 2), y: bounds.midY - 1.5, width: width, height: 3)
            let color = active ? NSColor.controlAccentColor : NSColor.secondaryLabelColor
            color.withAlphaComponent(active ? 1 : 0.48).setFill()
            NSBezierPath(roundedRect: grip, xRadius: 1.5, yRadius: 1.5).fill()
        }

        override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
        override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }

        @objc private func windowResigned(_ note: Notification) {
            guard let resigned = note.object as? NSWindow, resigned === window else { return }
            cancelDrag()
        }

        private func cancelDrag() {
            pointer?.cancel()
            if dragStart != nil { strip?.finishResize() }
            dragStart = nil
            hovered = false
            needsDisplay = true
        }

        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        // A transparent titlebar accessory normally participates in window dragging.
        // The grip owns the entire gesture, including a drag outside its bounds.
        override var mouseDownCanMoveWindow: Bool { false }

        // Fullscreen AppKit can move the accessory window as its height changes.
        // Its local pointer coordinates then include the previous resize step.
        private func screenY(_ event: NSEvent) -> CGFloat {
            let point = event.locationInWindow
            return event.window?.convertPoint(toScreen: point).y ?? point.y
        }

        override func mouseDown(with event: NSEvent) {
            guard let strip else { return }
            if event.clickCount == 2 {
                strip.togglePreviewHeight()
                NSAccessibility.post(element: self, notification: .valueChanged)
                return
            }
            pointer?.begin(event)
            strip.beginResize()
            dragStart = (screenY(event), strip.displayedHeight)
            needsDisplay = true
        }

        override func mouseDragged(with event: NSEvent) {
            guard let dragStart else { return }
            strip?.resizeTabs(to: dragStart.height + dragStart.y - screenY(event))
        }

        override func mouseUp(with event: NSEvent) {
            guard let dragStart else { return }
            self.dragStart = nil
            pointer?.end(event)
            strip?.finishResize()
            needsDisplay = true
            if strip?.displayedHeight != dragStart.height {
                NSAccessibility.post(element: self, notification: .valueChanged)
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            cancelDrag()
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidHide() {
            cancelDrag()
            super.viewDidHide()
        }

        override func keyDown(with event: NSEvent) { interpretKeyEvents([event]) }
        override func insertNewline(_ sender: Any?) {
            strip?.togglePreviewHeight()
            NSAccessibility.post(element: self, notification: .valueChanged)
        }
        override func cancelOperation(_ sender: Any?) { cancelDrag() }
        override func moveUp(_ sender: Any?) { _ = adjust(by: 1) }
        override func moveDown(_ sender: Any?) { _ = adjust(by: -1) }
        override func accessibilityMinValue() -> Any? { Int(MissionTabStrip.compactHeight) }
        override func accessibilityMaxValue() -> Any? { Int(MissionTabStrip.maximumHeight) }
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
        button.contentTintColor = NSColor(white: 1, alpha: 0.90)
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
        if host.allowsDetaching { add("Move Tab to New Window", #selector(detachFromMenu(_:)), enabled: tabs.count > 1) }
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
              let host = draggedHost, host.allowsDetaching, host.dragDomain != nil, let window = host.window,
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
    var showsCaptions = true {
        didSet { needsLayout = true }
    }
    private var chipState: (selected: Bool, pinned: Bool, canClose: Bool)?

    init(id: Int, target: MissionTabStrip) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        artwork.wantsLayer = true
        artwork.layer?.cornerRadius = 14
        artwork.layer?.cornerCurve = .continuous
        artwork.layer?.masksToBounds = true
        for (field, font) in [(title, NSFont.systemFont(ofSize: 13, weight: .semibold)),
                              (subtitle, NSFont.systemFont(ofSize: 11))] {
            field.font = font
            field.lineBreakMode = .byTruncatingTail
            field.maximumNumberOfLines = 1
            field.setAccessibilityElement(false)
        }
        artwork.setAccessibilityElement(false)
        title.lineBreakMode = .byTruncatingMiddle
        title.textColor = .white
        title.cell?.wraps = false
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
        let height = bounds.height
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        artwork.frame = bounds
        pick.frame = bounds

        // Keep the controls and caption typography fixed. In compact mode the
        // caption has its own space between the two buttons; on expansion the
        // artwork fades in and the caption gains room without line remeasurement.
        let side: CGFloat = 24
        let buttonY = max(2, height - side - 4)
        pin.frame = NSRect(x: 7, y: buttonY, width: side, height: side)
        close.frame = NSRect(x: bounds.width - side - 7, y: buttonY, width: side, height: side)
        pin.layer?.cornerRadius = side / 2
        close.layer?.cornerRadius = side / 2
        let preview = showsCaptions ? min(1, max(0, (height - 28) / 36)) : 1
        artwork.alphaValue = preview
        artwork.isHidden = preview == 0
        // Reserve space for a pinned icon at every height. Hidden hover
        // controls should never make the title slide sideways during a drag.
        let showTools = hovered && height < 66
        let inset: CGFloat = (pinned && height < 66) || showTools ? 36 : 13
        let captionX = inset
        let width = max(1, bounds.width - captionX - inset)
        let detail = subtitle.stringValue.isEmpty ? 0 : min(1, max(0, (height - 48) / 16))
        let caption = detail < 0.5 && hasHint ? subtitle.stringValue + " · " + fullTitle : fullTitle
        if title.stringValue != caption { title.stringValue = caption }
        title.isHidden = !showsCaptions
        subtitle.isHidden = !showsCaptions || detail == 0
        artwork.showsCaption = showsCaptions
        subtitle.alphaValue = detail
        subtitle.frame = NSRect(x: captionX, y: 5, width: width, height: 14)
        title.frame = NSRect(x: captionX, y: 6 + 14 * detail, width: width, height: 17)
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
        needsLayout = true
        pin.alphaValue = hovered || pinned ? 1 : 0
        close.alphaValue = hovered ? 1 : 0
    }

    private var fullTitle = ""
    private var hasHint = false
    private var fullPath = ""
    func apply(_ tab: MissionTabStrip.Tab, hint: String?, canClose: Bool) {
        let path = tab.folderPath ?? tab.subtitle
        let detail = hint ?? (tab.folderPath == nil ? tab.subtitle : "")
        if fullTitle != tab.title || subtitle.stringValue != detail || fullPath != path {
            fullTitle = tab.title
            fullPath = path
            hasHint = hint != nil
            title.stringValue = tab.title
            subtitle.stringValue = detail
            pick.setAccessibilityLabel([tab.title, detail].filter { !$0.isEmpty }.joined(separator: ", "))
            pick.setAccessibilityHelp(path)
            pick.toolTip = [tab.title, path].filter { !$0.isEmpty }.joined(separator: "\n")
            needsLayout = true
        }
        if symbol != tab.symbol || picture !== tab.picture || !artwork.matches(tab.photoContext) {
            picture = tab.picture
            symbol = tab.symbol
            artwork.update(picture: tab.picture, symbol: tab.symbol, context: tab.photoContext)
            needsLayout = true
        }
        if chipState?.selected != tab.isSelected || chipState?.pinned != tab.isPinned || chipState?.canClose != canClose {
            needsLayout = true
            chipState = (tab.isSelected, tab.isPinned, canClose)
            let ink = MissionTabStrip.ink
            layer?.backgroundColor = (tab.isSelected ? ink(66, 66, 68) : ink(44, 44, 46)).cgColor
            layer?.borderColor = (tab.isSelected ? NSColor.white.withAlphaComponent(0.92) : NSColor.white.withAlphaComponent(0.19)).cgColor
            layer?.borderWidth = tab.isSelected ? 2 : 0.5
            title.textColor = .white
            subtitle.textColor = tab.isSelected ? ink(245, 245, 245) : ink(207, 207, 209)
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
    var showsCaption: Bool {
        get { !shade.isHidden }
        set { shade.isHidden = !newValue }
    }
    private var picture: CGImage?

    private var centered = false
    private var previous: CALayer?
    private var next: CALayer?

    func matches(_ context: MissionTabStrip.PhotoContext?) -> Bool {
        centered == (context != nil) && (previous?.contents as AnyObject?) === context?.previous && (next?.contents as AnyObject?) === context?.next
    }

    private func neighbor(_ existing: CALayer?, image: CGImage?) -> CALayer? {
        guard let image else {
            existing?.removeFromSuperlayer()
            return nil
        }
        let side = existing ?? CALayer()
        if existing == nil {
            side.contentsGravity = .resizeAspectFill
            side.masksToBounds = true
            side.opacity = 0.48
            layer?.insertSublayer(side, below: raster)
        }
        side.contents = image
        return side
    }

    func update(picture: CGImage?, symbol: String, context: MissionTabStrip.PhotoContext?) {
        self.picture = picture
        if raster.superlayer == nil {
            layer?.backgroundColor = MissionTabStrip.ink(57, 57, 59).cgColor
            raster.contentsGravity = .resizeAspectFill
            layer?.addSublayer(raster)
            shade.startPoint = CGPoint(x: 0.5, y: 1)
            shade.endPoint = CGPoint(x: 0.5, y: 0)
            shade.locations = [0, 0.29, 0.73, 1]
            shade.colors = [0, 0.16, 0.78, 0.91].map { NSColor(white: 0.025, alpha: $0).cgColor }
            layer?.addSublayer(shade)
            icon.imageScaling = .scaleNone
            icon.contentTintColor = NSColor(white: 1, alpha: 0.82)
            icon.setAccessibilityElement(false)
            addSubview(icon)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        centered = context != nil
        previous = neighbor(previous, image: context?.previous)
        next = neighbor(next, image: context?.next)
        raster.contentsGravity = centered || picture.map({ $0.width < $0.height }) == true ? .resizeAspect : .resizeAspectFill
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
        if let picture, centered || picture.width < picture.height {
            let width = min(bounds.width, bounds.height * CGFloat(picture.width) / CGFloat(picture.height))
            let margin = (bounds.width - width) / 2
            raster.frame = NSRect(x: margin, y: 0, width: width, height: bounds.height)
            let side = max(0, margin - 1)
            previous?.frame = NSRect(x: 0, y: 0, width: side, height: bounds.height)
            next?.frame = NSRect(x: bounds.width - side, y: 0, width: side, height: bounds.height)
        } else {
            raster.frame = bounds
            previous?.frame = .zero
            next?.frame = .zero
        }
        shade.frame = CGRect(x: 0, y: 0, width: bounds.width, height: min(92, bounds.height))
        CATransaction.commit()
        icon.frame = NSRect(x: bounds.midX - 11, y: bounds.height - 31, width: 22, height: 22)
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
