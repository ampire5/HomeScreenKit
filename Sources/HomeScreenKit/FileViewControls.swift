import AppKit
import HomeScreenModel

/// Controls for one folder. The browser owns the choices, selection and listing.
final class FileViewControls: NSView {
    private static let gap: CGFloat = 6
    private static let top: CGFloat = 18
    private static let rowHeight: CGFloat = 30
    private static let rowGap: CGFloat = 10
    private static let bottom: CGFloat = 10
    private static let toolsWidth: CGFloat = 252
    private static let styleLabels = ["Posters", "Compact", "List"]
    private static let styles: [CardStyle] = [.posters, .cards, .list]
    private static let namesLabels = ["Captions · Auto", "Below Photo", "On Photo", "No Captions"]
    private static let namesOptions: [GridNames] = [.auto, .below, .photo, .off]

    private let heading = FileViewHeading()
    private let shapeBackground = FileViewControlPlate()
    let fit = FileViewControlButton(title: "▭  Fit", target: nil, action: nil)
    let square = FileViewControlButton(title: "□  Square", target: nil, action: nil)
    private let presentation = FileViewControlButton(title: "", target: nil, action: nil)
    private let names = FileViewControlButton(title: "", target: nil, action: nil)
    let data = FileViewControlButton(title: "Data", target: nil, action: nil)
    let favorite = FileViewControlButton(title: "", target: nil, action: nil)
    let inspector = FileViewControlButton(title: "ⓘ", target: nil, action: nil)
    let sort = FileViewControlButton(title: "", target: nil, action: nil)
    let zoom = NSSlider()
    let selected = NSTextField(labelWithString: "")
    private var state: Display?
    var onShape: ((GridStyle) -> Void)?
    var onPresentation: ((CardStyle) -> Void)?
    var onNames: ((GridNames) -> Void)?
    var onData: ((Bool) -> Void)?
    var onFavorite: (() -> Void)?
    var onInspector: (() -> Void)?
    var onSort: ((BrowserSort.Key) -> Void)?
    var onZoom: ((CGFloat) -> Void)?
    var inset: CGFloat = 16 { didSet { if inset != oldValue { needsLayout = true } } }

    struct Display: Equatable {
        var name: String
        var folders: Int
        var files: Int
        var noun: String
        var shape: GridStyle
        var presentation: CardStyle
        var names: GridNames
        var showsData: Bool
        var selected: Int
        var favorite: Bool
        var favoriteEnabled: Bool
        var inspector: Bool
        var inspectorEnabled: Bool
        var sort: BrowserSort
        var sortKeys: [BrowserSort.Key]
        var zoom: CGFloat
        var zoomRange: ClosedRange<CGFloat>
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(heading)
        addSubview(shapeBackground)
        let buttons: [(FileViewControlButton, Selector)] = [
            (fit, #selector(changeShape(_:))), (square, #selector(changeShape(_:))),
            (presentation, #selector(pickPresentation)), (names, #selector(pickNames)),
            (data, #selector(changeData)), (favorite, #selector(changeFavorite)),
            (sort, #selector(pickSort)), (inspector, #selector(changeInspector))
        ]
        for (button, action) in buttons {
            button.isBordered = false
            button.font = .systemFont(ofSize: 12)
            button.target = self
            button.action = action
            addSubview(button)
        }
        for button in [fit, square] {
            button.plain = true
            button.isSegment = true
            button.setButtonType(.pushOnPushOff)
        }
        fit.setAccessibilityLabel("Fit photos")
        square.setAccessibilityLabel("Square photos")
        let disclosure = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 8, weight: .semibold))
        for button in [sort, presentation, names] {
            button.image = disclosure
            button.imagePosition = .imageTrailing
        }
        for button in [presentation, names, sort] { button.setPressed(false) }
        favorite.plain = true
        favorite.setButtonType(.pushOnPushOff)
        data.setButtonType(.pushOnPushOff)
        data.toolTip = "Show metadata on cards"
        inspector.setButtonType(.pushOnPushOff)
        inspector.toolTip = "Show information about the selection"
        inspector.setAccessibilityLabel("Inspector")
        zoom.controlSize = .small
        zoom.isContinuous = true
        zoom.target = self
        zoom.action = #selector(changeZoom)
        zoom.setAccessibilityLabel("Thumbnail Size")
        addSubview(zoom)
        selected.alignment = .right
        selected.font = .systemFont(ofSize: 12)
        selected.textColor = FileViewPalette.accent
        selected.lineBreakMode = .byTruncatingTail
        addSubview(selected)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    func show(_ state: Display) {
        guard state != self.state else { return }
        let previous = self.state
        self.state = state
        heading.show(name: state.name, folders: state.folders, files: state.files, noun: state.noun)
        if previous?.name != state.name || previous?.files != state.files || previous?.folders != state.folders {
            needsLayout = true
        }
        if previous?.shape != state.shape {
            fit.setPressed(state.shape != .square)
            square.setPressed(state.shape == .square)
        }
        if previous?.presentation != state.presentation, let index = Self.styles.firstIndex(of: state.presentation) {
            presentation.title = Self.styleLabels[index]
            presentation.setAccessibilityLabel("Card style: \(presentation.title)")
        }
        if previous?.names != state.names, let index = Self.namesOptions.firstIndex(of: state.names) {
            names.title = Self.namesLabels[index]
            names.setAccessibilityLabel("Captions: \(names.title)")
        }
        if previous?.showsData != state.showsData { data.setPressed(state.showsData) }
        if previous?.favorite != state.favorite || previous?.favoriteEnabled != state.favoriteEnabled {
            favorite.isEnabled = state.favoriteEnabled
            favorite.setPressed(state.favorite)
            favorite.image = NSImage(systemSymbolName: state.favorite ? "star.fill" : "star", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 16, weight: .regular))
            favorite.contentTintColor = state.favorite ? FileViewPalette.favorite : .labelColor
            favorite.toolTip = state.favorite ? "Remove from Favorites" : "Add to Favorites"
            favorite.setAccessibilityLabel(favorite.toolTip)
        }
        if previous?.inspector != state.inspector { inspector.setPressed(state.inspector) }
        if previous?.inspectorEnabled != state.inspectorEnabled { inspector.isEnabled = state.inspectorEnabled }
        if previous?.sort != state.sort {
            sort.title = Self.sortLabel(state.sort)
            sort.setAccessibilityLabel("Sort: \(sort.title)")
        }
        if previous?.zoomRange != state.zoomRange {
            zoom.minValue = Double(state.zoomRange.lowerBound)
            zoom.maxValue = Double(state.zoomRange.upperBound)
        }
        if previous?.zoom != state.zoom || previous?.zoomRange != state.zoomRange {
            zoom.doubleValue = Double(state.zoom)
        }
        if previous?.selected != state.selected {
            selected.stringValue = state.selected > 0 ? "\(BrowserSummary.number(state.selected)) selected" : ""
            needsLayout = true
        }
    }

    private func contentWidth(at width: CGFloat) -> CGFloat { min(1330, max(0, width - inset * 2)) }

    func height(at width: CGFloat) -> CGFloat {
        let available = contentWidth(at: width)
        let rowCount = (viewPlacements(available).last?.row ?? 0) + 1
        let headerHeight = Self.rowHeight * (available <= 680 ? 2 : 1)
        return Self.top + headerHeight + Self.rowGap + CGFloat(rowCount) * Self.rowHeight + Self.bottom
    }

    private func viewPlacements(_ available: CGFloat) -> [(row: Int, x: CGFloat, width: CGFloat)] {
        let widths: [CGFloat] = [135, 101, 135, 45, 93]
        var row = 0
        var used: CGFloat = 0
        return widths.enumerated().map { index, ideal in
            let width = min(ideal, available)
            if used > 0, used + width > available {
                row += 1
                used = 0
            }
            let x = index == widths.count - 1 ? available - width : used
            used += width + Self.gap
            return (row, x, width)
        }
    }

    override func layout() {
        super.layout()
        let available = contentWidth(at: bounds.width)
        let x = ((bounds.width - available) / 2).rounded()
        let narrow = available <= 680
        let top = Self.top
        let toolsY = top + (narrow ? Self.rowHeight : 0)
        let toolsWidth = narrow ? available : Self.toolsWidth
        let toolsX = x + available - toolsWidth
        let sortWidth = min(123, max(0, toolsWidth - 39))
        let inspectorWidth = min(25, max(0, toolsWidth - sortWidth))
        let zoomWidth = max(0, toolsWidth - sortWidth - inspectorWidth - 14)
        sort.frame = CGRect(x: toolsX, y: toolsY + 2, width: sortWidth, height: 26)
        zoom.frame = CGRect(x: toolsX + sortWidth + 7, y: toolsY + 2, width: zoomWidth, height: 26)
        inspector.frame = CGRect(x: toolsX + toolsWidth - inspectorWidth, y: toolsY + 2, width: inspectorWidth, height: 26)

        let titleWidth = max(0, (narrow ? available : available - toolsWidth - Self.gap) - 32)
        heading.maximumTitleWidth = narrow ? (available * 0.73).rounded(.down) : .greatestFiniteMagnitude
        heading.frame = CGRect(x: x, y: top, width: titleWidth + 32, height: Self.rowHeight)
        favorite.frame = CGRect(x: x + heading.favoriteOffset, y: top + 2, width: 26, height: 26)

        let viewY = toolsY + Self.rowHeight + Self.rowGap
        let placements = viewPlacements(available)
        let views: [NSView] = [shapeBackground, presentation, names, data, selected]
        for (view, placement) in zip(views, placements) {
            view.frame = CGRect(x: x + placement.x, y: viewY + CGFloat(placement.row) * Self.rowHeight + 1,
                                width: placement.width, height: 28)
        }
        let shape = shapeBackground.frame.insetBy(dx: 2, dy: 2)
        let fitWidth = max(0, (shape.width * 0.43).rounded())
        fit.frame = CGRect(x: shape.minX, y: shape.minY, width: fitWidth, height: shape.height)
        square.frame = CGRect(x: shape.minX + fitWidth + 1, y: shape.minY,
                              width: max(0, shape.width - fitWidth - 1), height: shape.height)
        selected.frame = selected.frame.offsetBy(dx: 0, dy: 6)
    }

    override func draw(_ dirtyRect: NSRect) {
        FileViewPalette.background.setFill()
        dirtyRect.intersection(bounds).fill()
    }

    @objc private func changeShape(_ button: NSButton) {
        let value: GridStyle = button === square ? .square : .aspect
        if state?.shape == value { button.state = .on }
        else { onShape?(value) }
    }
    @objc private func changeData() { onData?(data.state == .on) }
    @objc private func changeZoom() { onZoom?(CGFloat(zoom.doubleValue)) }
    @objc private func changeFavorite() {
        favorite.state = state?.favorite == true ? .on : .off
        onFavorite?()
    }
    @objc private func changeInspector() {
        inspector.state = state?.inspector == true ? .on : .off
        onInspector?()
    }

    @objc private func pickPresentation() {
        showMenu(Self.styleLabels, selected: state.flatMap { Self.styles.firstIndex(of: $0.presentation) },
                 from: presentation, action: #selector(choosePresentation(_:)))
    }

    @objc private func pickNames() {
        showMenu(Self.namesLabels, selected: state.flatMap { Self.namesOptions.firstIndex(of: $0.names) },
                 from: names, action: #selector(chooseNames(_:)))
    }

    @objc private func choosePresentation(_ item: NSMenuItem) {
        guard Self.styles.indices.contains(item.tag) else { return }
        onPresentation?(Self.styles[item.tag])
    }

    @objc private func chooseNames(_ item: NSMenuItem) {
        guard Self.namesOptions.indices.contains(item.tag) else { return }
        onNames?(Self.namesOptions[item.tag])
    }

    private static func sortLabel(_ sort: BrowserSort) -> String {
        switch (sort.key, sort.ascending) {
        case (.name, true): "Name ↑"
        case (.name, false): "Name ↓"
        case (.date, true): "Oldest First"
        case (.date, false): "Newest First"
        case (.size, true): "Smallest First"
        case (.size, false): "Largest First"
        }
    }

    @objc private func pickSort() {
        guard let state else { return }
        let labels = state.sortKeys.map { key in
            Self.sortLabel(key == state.sort.key ? state.sort : BrowserSort(key: key, ascending: key == .name))
        }
        showMenu(labels, selected: state.sortKeys.firstIndex(of: state.sort.key),
                 from: sort, action: #selector(chooseSort(_:)))
    }

    @objc private func chooseSort(_ item: NSMenuItem) {
        guard let keys = state?.sortKeys, keys.indices.contains(item.tag) else { return }
        onSort?(keys[item.tag])
    }

    private func showMenu(_ labels: [String], selected: Int?, from button: NSButton, action: Selector) {
        let menu = NSMenu()
        for (index, label) in labels.enumerated() {
            let item = NSMenuItem(title: label, action: action, keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = selected == index ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: button.frame.minX, y: button.frame.maxY), in: self)
    }
}

final class FileViewControlButton: NSButton {
    var plain = false
    var isSegment = false

    func setPressed(_ pressed: Bool) {
        state = pressed ? .on : .off
        if !plain || isSegment {
            contentTintColor = pressed
                ? (isSegment ? FileViewPalette.shapeText : FileViewPalette.controlActiveText)
                : FileViewPalette.controlText
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let pressed = state == .on
        if !plain || (isSegment && pressed) {
            let fill = pressed
                ? (isSegment ? FileViewPalette.shapeHighlight : FileViewPalette.controlActive)
                : FileViewPalette.control
            (isHighlighted ? fill.blended(withFraction: 0.10, of: .labelColor) ?? fill : fill).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
        super.draw(dirtyRect)
    }
}

private final class FileViewControlPlate: NSView {
    override func draw(_ dirtyRect: NSRect) {
        FileViewPalette.control.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
    }
}
