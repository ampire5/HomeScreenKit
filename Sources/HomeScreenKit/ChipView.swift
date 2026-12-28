import AppKit
import HomeChrome

/// A small chip on a picture (a video's length, style guide F1): the HUD scrim, radius 3, padding 4, the text's
/// baseline set by `CardText` so it sits in the middle of the chip whatever the font, a text field's cell would sit
/// it low. Takes no clicks.
final class ChipView: NSView {
    static let height: CGFloat = 16
    private var padding: CGFloat = 4
    private var height: CGFloat = ChipView.height

    func sizeForVideo(_ points: CGFloat) {
        guard !label.centersCapHeight || label.font.pointSize != points else { return }
        label.centersCapHeight = true
        label.font = .monospacedDigitSystemFont(ofSize: points, weight: .semibold)
        height = points + 8
        padding = ceil(points / 2)
        layer?.cornerRadius = height * 0.26
        invalidateIntrinsicContentSize()
        needsLayout = true
    }
    func baseline(in height: CGFloat) -> CGFloat {
        CardText.centeredBaseline(font: label.font, height: height, scale: window?.backingScaleFactor ?? 2)
    }
    private let label = CardText()

    var text: String {
        get { label.stringValue }
        set {
            guard newValue != label.stringValue else { return }
            label.stringValue = newValue
            invalidateIntrinsicContentSize()
        }
    }
    var textColor: NSColor {
        get { label.textColor }
        set { label.textColor = newValue }
    }

    init(font: NSFont, fill: NSColor) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = fill.cgColor
        layer?.cornerRadius = 4
        layer?.cornerCurve = .continuous
        label.font = font
        label.textColor = NSColor(srgbRed: 0xE6 / 255, green: 0xE8 / 255, blue: 0xEB / 255, alpha: 1)
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// The text's width and the padding either side, `height` tall.
    override var intrinsicContentSize: NSSize {
        NSSize(width: label.textWidth + 2 * padding, height: height)
    }

    override func layout() {
        super.layout()
        label.frame = bounds.insetBy(dx: padding, dy: 0)
    }
}
