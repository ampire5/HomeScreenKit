import AppKit
import HomeChrome
import HomeScreenModel

/// A single line of centered text on a neutral, rounded backing.
final class MediaBadge: NSView {
    static let height: CGFloat = 16
    private var padding: CGFloat = 4
    private var height: CGFloat = MediaBadge.height
    private let text = CardText()
    private var videoSize: CGFloat?
    private var below = false
    private(set) var badge: FileFactsText.Badge?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Chrome.Palette.overMedia.glassTint.withAlphaComponent(0.68).cgColor
        layer?.cornerCurve = .continuous
        text.centersCapHeight = true
        addSubview(text)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    var label: String { badge?.text ?? "" }

    func show(_ badge: FileFactsText.Badge, videoSize: CGFloat? = nil, below: Bool = false) {
        guard badge != self.badge || self.videoSize != videoSize || below != self.below else { return }
        self.badge = badge
        self.videoSize = videoSize
        self.below = below
        layer?.backgroundColor = videoSize == nil ? Chrome.Palette.overMedia.glassTint.withAlphaComponent(0.8).cgColor : nil
        let size = videoSize ?? 10
        let primary = badge.kind == .codec || badge.kind == .bitrate
        text.font = .monospacedDigitSystemFont(ofSize: size, weight: primary ? .semibold : .medium)
        text.textColor = below ? (primary ? .labelColor : .secondaryLabelColor)
            : (primary ? .white : NSColor(white: 0.94, alpha: 1))
        text.stringValue = badge.text
        padding = below ? 0 : videoSize == nil ? 4 : ceil(size / 2)
        height = videoSize == nil ? Self.height : size + 8
        layer?.cornerRadius = height * 0.26
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: text.textWidth + 2 * padding, height: height)
    }

    override func layout() {
        super.layout()
        text.frame = bounds
    }
}
