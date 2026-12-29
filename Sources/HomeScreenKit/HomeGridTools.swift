import AppKit
import HomeScreenModel

/// Reuse Home's original AppKit items in a window with its own navigation delegate.
@MainActor public final class HomeGridTools: NSObject {
    private let source: HomeToolbarController
    static let rowItems: [HomeToolbarItem] = [.history, .filter, .sort, .aspect, .previews, .details, .zoom, .cards, .recursive, .inspector]
    private var controls: [HomeToolbarItem] = [.filter, .sort, .aspect, .previews, .details, .zoom, .inspector]
    private let modes: [MediaPresentation] = [.posters, .cover, .sheets, .strips]
    public let details = NSMenu(title: "Card Details")
    public var choose: ((MediaPresentation) -> Void)?
    public var sort: ((BrowserSort.Key) -> Void)?
    public var filter: ((BrowserKindFilter) -> Void)?
    public var shape: ((GridStyle) -> Void)?
    public var resize: ((HomeResize) -> Void)?
    public var inspect: (() -> Void)?

    public override init() {
        source = HomeToolbarController()
        super.init()
        source.detailsMenu = details
        source.configurePreviews(modes.map { ($0.toolbarSymbol, $0.rawValue, $0.rawValue) }, selected: 1) { [weak self] index in
            guard let self else { return }
            choose?(modes[index])
        }
        source.onKind = { [weak self] in self?.filter?($0) }
        source.onSortKey = { [weak self] in self?.sort?($0) }
        source.onStyle = { [weak self] in self?.shape?($0) }
        source.onZoom = { [weak self] in self?.resize?($0) }
        source.onInspector = { [weak self] in self?.inspect?() }
    }

    init(browser: HomeToolbarController) {
        source = browser
        controls = Self.rowItems
        super.init()
        history.isHidden = true
    }

    func refreshBrowser() {
        for control in controls {
            guard source.showsInGrid(control) else {
                views[control]?.isHidden = true
                continue
            }
            if let entry = item(control.identifier) { update(control, entry, hidden: false) }
        }
    }

    private let history = NSGlassEffectView()
    private var views: [HomeToolbarItem: NSView] = [:]
    public var groups: [NSView] { (controls.contains(.history) ? [] : [history]) + controls.compactMap { views[$0] }.filter { !$0.isHidden } }

    func installHistory(_ buttons: [NSButton]) {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: buttons.count * 38, height: 36))
        for (i, button) in buttons.enumerated() {
            button.isBordered = false
            button.frame = NSRect(x: i * 38, y: 0, width: 38, height: 36)
            content.addSubview(button)
        }
        history.frame = content.bounds
        history.cornerRadius = 18
        history.contentView = content
        history.identifier = .init("file.navigation.history")
    }

    private func makeView(_ entry: NSToolbarItem) -> NSView {
        if entry.view is NSSegmentedControl { return choicePlate() }
        if let zoom = entry.view {
            let plate = NSGlassEffectView(frame: NSRect(x: 0, y: 0, width: zoom.intrinsicContentSize.width, height: 36))
            plate.cornerRadius = 18
            let content = NSView(frame: plate.bounds)
            zoom.frame = NSRect(origin: .zero, size: zoom.intrinsicContentSize)
            zoom.frame.origin.y = floor((36 - zoom.frame.height) / 2)
            content.addSubview(zoom)
            plate.contentView = content
            return plate
        }
        if entry.itemIdentifier == HomeToolbarItem.history.identifier, let group = entry as? NSToolbarItemGroup {
            let buttons = group.subitems.enumerated().map { i, part in
                let button = NSButton(image: part.image ?? NSImage(), target: self, action: #selector(navigate(_:)))
                button.imagePosition = .imageOnly
                button.toolTip = part.toolTip
                button.tag = i
                return button
            }
            installHistory(buttons)
            return history
        }
        if entry is NSToolbarItemGroup { return choicePlate() }
        let button = NSButton(image: entry.image ?? NSImage(), target: self, action: #selector(click(_:)))
        button.bezelStyle = .glass
        button.controlSize = .large
        button.frame.size = NSSize(width: 40, height: 36)
        return button
    }

    @objc private func navigate(_ sender: NSButton) { source.clickHistory(sender.tag) }

    // AppKit supplies the glass for expanded groups only in a window toolbar.
    // Below tabs, share the history plate and retain the original actions.
    private func choicePlate() -> NSGlassEffectView {
        let plate = NSGlassEffectView()
        plate.cornerRadius = 18
        plate.contentView = NSView()
        return plate
    }

    private func syncChoices(_ plate: NSGlassEffectView, entry: NSToolbarItem) {
        guard let content = plate.contentView else { return }
        let text = entry.view as? NSSegmentedControl
        let group = entry as? NSToolbarItemGroup
        let parts = group?.subitems ?? []
        let count = text?.segmentCount ?? parts.count
        var buttons = content.subviews.compactMap { $0 as? NSButton }
        while buttons.count > count { buttons.removeLast().removeFromSuperview() }
        while buttons.count < count {
            let button = NSButton(title: "", target: self, action: #selector(chooseItem(_:)))
            button.tag = buttons.count
            button.bezelStyle = .glass
            button.borderShape = .capsule
            button.controlSize = .large
            button.font = .systemFont(ofSize: 13, weight: .medium)
            button.imagePosition = text == nil ? .imageOnly : .noImage
            button.imageScaling = .scaleNone
            buttons.append(button)
            content.addSubview(button)
        }
        var x: CGFloat = 3
        for (i, button) in buttons.enumerated() {
            let width = text?.width(forSegment: i) ?? 38
            let selected = text?.isSelected(forSegment: i) ?? group?.isSelected(at: i) ?? false
            if let text {
                button.title = text.label(forSegment: i) ?? ""
                button.toolTip = text.toolTip(forSegment: i) ?? entry.toolTip
                button.setAccessibilityLabel(button.title)
            } else {
                button.image = parts[i].image
                button.toolTip = parts[i].toolTip
                button.setAccessibilityLabel(parts[i].toolTip ?? parts[i].label)
            }
            button.isBordered = selected
            button.setAccessibilityValue(selected ? 1 : 0)
            button.frame = NSRect(x: x, y: 2, width: width, height: 32)
            x += width
        }
        plate.frame.size = NSSize(width: x + 3, height: 36)
        content.frame = plate.bounds
    }

    @objc private func chooseItem(_ sender: NSButton) {
        guard let key = controls.first(where: { view in
            guard let plate = views[view] as? NSGlassEffectView else { return false }
            return sender.superview === plate.contentView
        }), let entry = item(key.identifier) else { return }
        if let segments = entry.view as? NSSegmentedControl, let action = segments.action {
            segments.selectedSegment = sender.tag
            NSApp.sendAction(action, to: segments.target, from: segments)
        } else if let group = entry as? NSToolbarItemGroup, let action = group.action {
            if key != .recursive { group.selectedIndex = sender.tag }
            NSApp.sendAction(action, to: group.target, from: group)
        }
    }

    @objc private func click(_ sender: NSButton) {
        guard let control = controls.first(where: { views[$0] === sender }),
              let entry = item(control.identifier) else { return }
        if control == .details {
            source.detailsMenu?.popUp(positioning: nil, at: .zero, in: sender)
        } else if let action = entry.action {
            NSApp.sendAction(action, to: entry.target, from: entry)
        }
    }

    func item(_ id: NSToolbarItem.Identifier) -> NSToolbarItem? {
        guard controls.contains(where: { $0.identifier == id }) else { return nil }
        return source.toolbar(source.nsToolbar, itemForItemIdentifier: id, willBeInsertedIntoToolbar: false)
    }

    public func show(active: Bool, folders: Bool, kind: BrowserKindFilter, order: BrowserSort,
                     keys: [BrowserSort.Key], style: GridStyle, mode: MediaPresentation,
                     size: CGFloat, inspector: Bool) {
        source.show(filter: kind, visible: true)
        source.show(sort: order, keys: keys)
        source.show(style: style)
        source.show(cardSize: size, range: 60...960)
        source.showInspector(visible: inspector)
        source.selectPreview(modes.firstIndex(of: mode) ?? 1)
        for control in controls {
            guard let entry = item(control.identifier) else { continue }
            let hidden = !active || (control == .sort && keys.isEmpty)
                || (!folders && (control == .filter || control == .previews || control == .inspector))
            if entry.isHidden != hidden { entry.isHidden = hidden }
            if control == .previews { entry.label = "Folder Previews"; entry.toolTip = entry.label }
            if control == .details { entry.toolTip = "Captions, metadata and spacing" }
            update(control, entry, hidden: hidden)
        }
    }

    private func update(_ control: HomeToolbarItem, _ entry: NSToolbarItem, hidden: Bool) {
        let view = views[control] ?? makeView(entry)
        views[control] = view
        view.identifier = .init(entry.itemIdentifier.rawValue)
        view.isHidden = hidden
        if control == .history, let group = entry as? NSToolbarItemGroup {
            for (button, part) in zip(history.contentView?.subviews ?? [], group.subitems) {
                (button as? NSButton)?.isEnabled = part.isEnabled
            }
        } else if control != .zoom, let plate = view as? NSGlassEffectView {
            syncChoices(plate, entry: entry)
        } else if let button = view as? NSButton {
            button.image = entry.image
            if control == .details { button.menu = source.detailsMenu }
            button.toolTip = entry.toolTip
            button.setAccessibilityLabel(entry.label)
        }
    }

    /// Never compress a control to make it fit. Wrap between groups.
    public func arrange(in parent: NSView, from left: CGFloat, to right: CGFloat, top: CGFloat) -> CGPoint {
        var x = left, y = top + 8
        for view in groups {
            if view.superview !== parent { parent.addSubview(view) }
            if x > left && x + view.frame.width > right { x = left; y += 44 }
            let offset = y + floor((36-view.frame.height)/2)
            let origin = NSPoint(x: x, y: parent.isFlipped ? offset : parent.bounds.height - offset - view.frame.height)
            if view.frame.origin != origin { view.setFrameOrigin(origin) }
            x += view.frame.width + 8
        }
        return CGPoint(x: x, y: y)
    }
}
