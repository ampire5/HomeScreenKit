import AppKit
import HomeChrome
import HomeScreenModel

/// A section's heading over its cards: `Folders`, `Photos · 2 719`.
final class GridHeader: NSView {
    let label = NSTextField(labelWithString: "")

    struct FolderControls: Equatable {
        var count: Int
        var collapsed: Bool
        var fileHeading: String
        var returnsToFolders: Bool
    }

    var usesFileViewAppearance = false {
        didSet {
            guard usesFileViewAppearance != oldValue else { return }
            label.font = usesFileViewAppearance ? .systemFont(ofSize: 13, weight: .semibold)
                                               : Chrome.Text.digits(.title, weight: .medium)
            updateLabel()
            if let folderControls {
                applyButtonAppearance(to: toggle)
                applyButtonAppearance(to: jump)
                updateToggleTitle(folderControls.count)
            }
            needsDisplay = true
            needsLayout = true
        }
    }

    private(set) var folderControls: FolderControls?
    private(set) lazy var toggle = makeButton(action: #selector(toggleFolders))
    private(set) lazy var jump = makeButton(action: #selector(jumpSections))
    var onToggle: (() -> Void)?
    var onJump: (() -> Void)?

    private static let collapsedIcon = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
    private static let expandedIcon = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
    private static let filesIcon = NSImage(systemSymbolName: "arrow.down", accessibilityDescription: nil)
    private static let foldersIcon = NSImage(systemSymbolName: "arrow.up", accessibilityDescription: nil)

    private func makeButton(action: Selector) -> NSButton {
        let button = NSButton(title: "", target: self, action: action)
        button.bezelStyle = .accessoryBarAction
        button.imagePosition = .imageLeading
        button.imageScaling = .scaleProportionallyDown
        button.controlSize = .small
        let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        button.symbolConfiguration = config
        applyButtonAppearance(to: button)
        return button
    }

    private func applyButtonAppearance(to button: NSButton) {
        button.isBordered = !usesFileViewAppearance
        button.font = .systemFont(ofSize: usesFileViewAppearance ? 13 : NSFont.smallSystemFontSize,
                                  weight: button.action == #selector(toggleFolders) ? .semibold : .regular)
        button.contentTintColor = usesFileViewAppearance && button.action == #selector(jumpSections)
            ? FileViewPalette.accent : nil
    }

    func showFolderControls(_ controls: FolderControls?) {
        guard controls != folderControls else { return }
        let wasShowing = folderControls != nil
        folderControls = controls
        if let controls {
            if toggle.superview == nil {
                addSubview(toggle)
                addSubview(jump)
            }
            updateToggleTitle(controls.count)
            toggle.image = controls.collapsed ? Self.collapsedIcon : Self.expandedIcon
            let action = controls.collapsed ? "Expand folders" : "Collapse folders"
            toggle.setAccessibilityLabel(action)
            toggle.toolTip = action
            jump.isHidden = controls.collapsed
            jump.title = controls.returnsToFolders ? "To Folders" : "To \(controls.fileHeading)"
            jump.image = controls.returnsToFolders ? Self.foldersIcon : Self.filesIcon
            label.isHidden = true
            toggle.isHidden = false
        } else {
            label.isHidden = false
            toggle.isHidden = true
            jump.isHidden = true
        }
        if wasShowing != (controls != nil) { needsDisplay = true }
        needsLayout = true
    }

    @objc private func toggleFolders() { onToggle?() }
    @objc private func jumpSections() { onJump?() }

    var title = "" {
        didSet {
            if title != oldValue { updateLabel() }
        }
    }

    private func updateLabel() {
        let parts = title.components(separatedBy: " · ")
        if usesFileViewAppearance, parts.count == 2, !parts[1].isEmpty,
           parts[1].allSatisfy({ $0.isNumber || $0.isWhitespace || $0 == "," }) {
            label.attributedStringValue = sectionTitle(parts[0], count: parts[1])
        } else {
            label.stringValue = title
        }
    }

    private func updateToggleTitle(_ count: Int) {
        let count = BrowserSummary.number(count)
        if usesFileViewAppearance {
            toggle.attributedTitle = sectionTitle("Folders", count: count)
        } else {
            toggle.title = "Folders · \(count)"
        }
    }

    private func sectionTitle(_ name: String, count: String) -> NSAttributedString {
        let result = NSMutableAttributedString(string: name, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
        ])
        result.append(NSAttributedString(string: "  " + count, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular),
            .foregroundColor: FileViewPalette.caption,
        ]))
        return result
    }

    /// The text's distance from the sides: the grid's edge, or in the list the rows' covers' left.
    var inset: CGFloat = 20 { didSet { if inset != oldValue { needsLayout = true } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = Chrome.Text.digits(.title, weight: .medium)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        folderControls == nil ? nil : super.hitTest(point)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard usesFileViewAppearance || folderControls != nil else { return }
        if folderControls != nil {
            (usesFileViewAppearance ? FileViewPalette.background : Chrome.Palette.window.background).setFill()
            dirtyRect.intersection(bounds).fill()
        }
        let line = usesFileViewAppearance ? FileViewPalette.separator : .separatorColor
        line.setFill()
        let x = usesFileViewAppearance ? inset : 0
        let y = usesFileViewAppearance ? 0 : bounds.maxY - 1
        let lineWidth = max(0, bounds.width - 2 * x)
        CGRect(x: x, y: y, width: lineWidth, height: 1).fill()
        if usesFileViewAppearance && folderControls != nil {
            CGRect(x: x, y: bounds.maxY - 1, width: lineWidth, height: 1).fill()
        }
    }

    override func layout() {
        super.layout()
        if folderControls != nil {
            let toggleSize = toggle.fittingSize, jumpSize = jump.fittingSize
            let width = max(0, bounds.width - 2 * inset)
            let toggleWidth = min(toggleSize.width, width)
            let jumpWidth = min(jumpSize.width, max(0, width - toggleWidth - 8))
            toggle.frame = CGRect(x: inset, y: (bounds.height - toggleSize.height) / 2,
                                  width: toggleWidth, height: toggleSize.height)
            jump.frame = CGRect(x: bounds.width - inset - jumpWidth, y: (bounds.height - jumpSize.height) / 2,
                                width: jumpWidth, height: jumpSize.height)
            return
        }
        let h = label.intrinsicContentSize.height
        let y = usesFileViewAppearance ? ((bounds.height - h) / 2).rounded() : bounds.height - h - 6
        label.frame = CGRect(x: inset, y: y, width: max(0, bounds.width - 2 * inset), height: h)
    }
}
