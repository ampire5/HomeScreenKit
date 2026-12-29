import AppKit
import HomeChrome
import HomeScreenModel

/// What every card shares: the whole card is one button, the middle button is a click, a mouse's back and forward go
/// on to the screen, a right click shows the item's menu. Subclasses draw the item, the picture and the selection.
class GridCard: NSView {
    var onClick: ((_ middle: Bool, _ flags: NSEvent.ModifierFlags, _ clickCount: Int) -> Void)?
    var onHover: (() -> Void)?
    /// A context-menu request is an explicit choice, independent of pointer-following selection.
    var onContextMenu: (() -> Void)?
    var menuItems: (() -> [HomeMenuItem])?
    var onMenu: ((String) -> Void)?
    var isSelected = false { didSet { if isSelected != oldValue { selectionChanged() } } }
    var isHovered = false {
        didSet { if isHovered != oldValue { hoverChanged() } }
    }
    /// What the files are called in the card's facts (`FileStyle.noun`), set by the browser.
    var fileNoun = "photo" { didSet { if fileNoun != oldValue { itemChanged() } } }
    var usesFileViewAppearance = false {
        didSet {
            guard usesFileViewAppearance != oldValue else { return }
            appearanceChanged()
            selectionChanged()
            itemChanged()
            updateLastOpenedHighlight()
            needsLayout = true
        }
    }
    var showsFileViewData = true {
        didSet { if showsFileViewData != oldValue { itemChanged(); needsLayout = true } }
    }
    /// A persistent amber outer ring is independent of the blue selection ring.
    private(set) var lastOpenedHighlight: CALayer?
    var lastOpenedHighlightRect: CGRect { bounds }
    var lastOpenedHighlightRadius: CGFloat { 12 }
    var lastOpenedHighlightOutset: CGFloat { 8 }
    var isLastOpened = false {
        didSet {
            guard isLastOpened != oldValue else { return }
            updateLastOpenedHighlight()
            needsLayout = true
        }
    }
    private static let legacyLastOpenedColor = NSColor(srgbRed: 1, green: 0.69, blue: 0.25, alpha: 1).cgColor

    private func updateLastOpenedHighlight() {
        if isLastOpened, lastOpenedHighlight == nil {
            let halo = CALayer()
            halo.borderWidth = 1.5
            halo.zPosition = 2
            layer?.addSublayer(halo)
            lastOpenedHighlight = halo
        }
        guard let halo = lastOpenedHighlight else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        halo.isHidden = !isLastOpened
        halo.borderWidth = usesFileViewAppearance || (self as? PhotoCard)?.videoCard == true ? 2.5 : 1.5
        halo.borderColor = usesFileViewAppearance ? FileViewPalette.lastOpened.cgColor : Self.legacyLastOpenedColor
        let rect = lastOpenedHighlightRect
        halo.frame = rect.insetBy(dx: -lastOpenedHighlightOutset, dy: -lastOpenedHighlightOutset)
        halo.cornerRadius = min(lastOpenedHighlightRadius, min(rect.width, rect.height) / 2) + lastOpenedHighlightOutset
        CATransaction.commit()
    }
    override func layout() {
        super.layout()
        updateLastOpenedHighlight()
    }
    private(set) var item: HomeCardItem
    var image: CGImage? { didSet { imageChanged() } }

    init(item: HomeCardItem) {
        self.item = item
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// New text, label or dimming for the same card; the picture stays.
    func show(_ item: HomeCardItem) {
        if item.id != self.item.id { isHovered = false }
        self.item = item
        toolTip = item.tooltip
        alphaValue = item.isDimmed ? 0.45 : 1
        itemChanged()
        needsLayout = true
    }

    /// The appearance changed: layer colours are CGColors, so subclasses recompute them (`Chrome.resolve`).
    func appearanceChanged() {}
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        appearanceChanged()
    }

    /// Overridden to draw `item`, `isSelected` and `image`.
    func itemChanged() {}
    func selectionChanged() {}
    func hoverChanged() {}
    /// Where the rename field goes over the name, in the card's coordinates; zero: the browser's own guess.
    var nameFrame: CGRect { .zero }
    func imageChanged() {}

    override var isFlipped: Bool { true }

    override func isAccessibilityElement() -> Bool {
        onClick != nil && !item.id.isEmpty && !isHiddenOrHasHiddenAncestor
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { item.title }
    override func accessibilityHelp() -> String? { item.subtitle }
    override func accessibilityChildren() -> [Any]? { [] }
    override func isAccessibilitySelected() -> Bool { isSelected }

    override func accessibilityPerformPress() -> Bool {
        guard isAccessibilityElement(), let onClick else { return false }
        onClick(false, [], 2)
        return true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // The whole card is one button; a hidden one (put aside in the pool, still a subview) is none: it would take
        // the clicks meant for the card shown under it.
        !isHidden && frame.contains(point) ? self : nil
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        onHover?()
    }

    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func viewDidHide() {
        super.viewDidHide()
        isHovered = false
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// The press gives the grid the keys (from the filter or the sidebar); the click itself is on the release.
    override func mouseDown(with event: NSEvent) {
        if let browser = sequence(first: self as NSView, next: { $0.superview }).lazy.compactMap({ $0 as? HomeBrowserView }).first {
            window?.makeFirstResponder(browser)
        }
    }
    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick?(false, event.modifierFlags, event.clickCount)
    }
    /// The middle button is a click; the others (a mouse's back and forward) go on to the screen.
    override func otherMouseDown(with event: NSEvent) {
        if event.buttonNumber != 2 { super.otherMouseDown(with: event) }
    }
    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2 else { super.otherMouseUp(with: event); return }
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick?(true, event.modifierFlags, event.clickCount)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let items = menuItems?() ?? item.menu
        guard !items.isEmpty else { return nil }
        let action = onMenu
        (onContextMenu ?? onHover)?()
        let menu = NSMenu()
        for entry in items {
            HomeMenuAction.add(entry.title, to: menu) { action?(entry.id) }
        }
        return menu
    }

    /// A bottom band from clear to black 0.55, under names drawn on a picture.
    static func shade() -> CAGradientLayer {
        let g = CAGradientLayer()
        g.colors = [NSColor(white: 0, alpha: 0).cgColor, Chrome.Palette.overMedia.mediaShadow.cgColor]
        g.startPoint = CGPoint(x: 0.5, y: 1)
        g.endPoint = CGPoint(x: 0.5, y: 0)
        return g
    }
}
