import AppKit
import HomeChrome
import HomeScreenModel

/// A photo in the grid (photo-cards spec 2026-10-26). Square: the picture fills the slot's square, cropped. Aspect:
/// the whole picture sits in the square inset by 8 pt. Either way everything is drawn on the picture: radius up to 8, the
/// selection a 2 pt ring inside it with a dark hairline inside the ring, a dot at the top right for a photo not
/// viewed yet, a ⧉ chip at the top left for a page of a pair, and on hover a strip along the bottom with the format
/// and the size. The dot, the chip and the strip are made the first time they show. The name goes on the picture,
/// under the square, or nowhere. The slot's picture box is `aspect` wide over tall (a square for photos); with
/// `showsFacts` (`FileStyle.facts`, a video app) the card's own line sits in a chip at the picture's bottom right and
/// its progress is a track along the bottom edge.
final class PhotoCard: GridCard {
    var style = GridStyle.aspect { didSet { if style != oldValue { needsLayout = true } } }
    var names = GridNames.off { didSet { if names != oldValue { needsLayout = true } } }
    /// False on slots too narrow for a name (`GridLayout.showsNames`): no chip and no strip there either.
    var showsNames = true { didSet { if showsNames != oldValue { marksChanged(); needsLayout = true } } }
    /// The photo is not viewed yet (`HomeBrowserView.setPhotoMarks`).
    var isUnseen = false { didSet { if isUnseen != oldValue { marksChanged() } } }
    /// The photo is a page of a two-page pair.
    var isPaired = false { didSet { if isPaired != oldValue { marksChanged() } } }
    var aspect: CGFloat = 1 { didSet { if aspect != oldValue { needsLayout = true } } }
    var showsFacts = false { didSet { if showsFacts != oldValue { itemChanged() } } }
    /// The facts line under the name in `.below` (`FileStyle.factsLine`, file-cards spec §2).
    var showsFactsLine = false { didSet { if showsFactsLine != oldValue { needsLayout = true } } }

    let ring = CALayer()
    let nameLabel = NSTextField(labelWithString: "")
    /// Under the name: `FHD · 60p · HEVC · 1.2 GB`, `1/250 · f/2.8 · ISO 400`.
    let factsLabel = NSTextField(labelWithString: "")
    let hairline = CALayer()
    private let picture = CALayer()
    weak var previewOverlay: CALayer? {
        didSet {
            guard oldValue !== previewOverlay else { return }
            oldValue?.removeFromSuperlayer()
            if let previewOverlay {
                previewOverlay.frame = CGRect(origin: .zero, size: pictureRect.size)
                previewOverlay.setNeedsLayout()
                picture.addSublayer(previewOverlay)
            }
        }
    }
    private var movement: NSTrackingArea?
    var onPreviewPointer: ((String, CGFloat?) -> Void)? {
        didSet { updatePointerTracking() }
    }
    private func updatePointerTracking() {
        let wanted = onPreviewPointer != nil && VideoCardScale(pictureRect.size).allowsSkim
        if wanted, movement == nil {
            let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInActiveApp, .inVisibleRect],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            movement = area
        } else if !wanted, let movement {
            removeTrackingArea(movement)
            self.movement = nil
            onPreviewPointer?(item.id, nil)
        }
    }
    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        reportPointer(event)
    }
    override func mouseMoved(with event: NSEvent) {
        if movement != nil { reportPointer(event) } else { super.mouseMoved(with: event) }
    }
    private func reportPointer(_ event: NSEvent) {
        guard movement != nil else { return }
        let rect = pictureRect
        let point = convert(event.locationInWindow, from: nil)
        onPreviewPointer?(item.id, rect.contains(point) ? (point.x - rect.minX) / max(1, rect.width) : nil)
    }
    private let shade = GridCard.shade()
    private(set) var dotLayer: CALayer?
    private(set) var chipLayer: CALayer?
    private var selectionCheck: CALayer?
    private(set) var lastOpenedChip: ChipView?
    private(set) var unavailableIcon: GlyphView?
    private(set) var strip: NSView?
    private var stripFormat: NSTextField?
    private var stripSize: NSTextField?
    /// The facts (`showsFacts`): the progress track and its fill along the picture's bottom, the line's chip.
    private let track = CALayer()
    private let fill = CALayer()
    /// A video's length (or `0:04 / 23:03`) at the picture's bottom right: mono 11 on the scrim (style guide F1).
    let lengthChip = ChipView(font: .monospacedDigitSystemFont(ofSize: 11, weight: .medium), fill: Chrome.Palette.overMedia.glassTint.withAlphaComponent(0.68))
    /// The badges at the picture's top left (`FileFactsText.badges`: `RAW`, `24 MP`; `UHD`, `HLG`), made the first
    /// time they show; on slots from `badgesFrom`.
    private var badgeBacking: CALayer?
    private var badgeLabels: [MediaBadge] = []
    private static let badgesFrom: CGFloat = 120

    private static let aspectInset: CGFloat = 8
    private static let ringWidth: CGFloat = 2
    private static let hoverBorder = NSColor(white: 1, alpha: 0.72).cgColor

    /// The dot: 8 pt in a 1.5 pt white ring, 6 pt in from the picture's top right (the chip: from its top left).
    private static let dot: CGFloat = 8, dotRing: CGFloat = 1.5, markInset: CGFloat = 6
    /// The chip: a 12 pt glyph, padding 2 × 3, radius 5.
    private static let chipSize = CGSize(width: 18, height: 16)
    /// The exposure as a camera's screen writes it (style guide F5): monospaced, values apart by two spaces.
    private static let fileViewNameFont = NSFont.systemFont(ofSize: 12, weight: .medium)
    private static let stripFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
    private static let stripPadding = CGSize(width: 7, height: 5)
    private static let markFill = NSColor(srgbRed: 18 / 255, green: 18 / 255, blue: 20 / 255, alpha: 1)

    var pictureLayer: CALayer { picture }

    override init(item: HomeCardItem) {
        super.init(item: item)
        picture.masksToBounds = true
        picture.borderColor = Self.hoverBorder
        layer?.addSublayer(picture)
        layer?.addSublayer(shade)
        // This view is flipped: fade from clear above the caption to dark below it.
        shade.startPoint = CGPoint(x: 0.5, y: 0)
        shade.endPoint = CGPoint(x: 0.5, y: 1)
        ring.isHidden = true
        ring.borderWidth = Self.ringWidth
        // Above the strip, a subview whose layer comes later: a hovered card is the selected one.
        ring.zPosition = 1
        // Inside the ring, on the photo's own pixels: dark whatever the window is.
        hairline.borderColor = NSColor(white: 0, alpha: 0.35).cgColor
        hairline.borderWidth = 1
        ring.addSublayer(hairline)
        layer?.addSublayer(ring)
        nameLabel.lineBreakMode = .byTruncatingMiddle
        addSubview(nameLabel)
        factsLabel.lineBreakMode = .byTruncatingTail
        factsLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        factsLabel.isHidden = true
        addSubview(factsLabel)
        // Over the picture: dark whatever the window is, as the over-media chrome.
        track.backgroundColor = NSColor(white: 0, alpha: 0.55).cgColor
        track.addSublayer(fill)
        layer?.addSublayer(track)
        lengthChip.textColor = Chrome.Palette.overMedia.text
        addSubview(lengthChip)
        show(item)
        appearanceChanged()
    }

    override func appearanceChanged() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let fillColor = usesFileViewAppearance ? FileViewPalette.picture : Chrome.Palette.window.fill
        let accent = usesFileViewAppearance ? FileViewPalette.selection : Chrome.Palette.window.accent
        let unread = usesFileViewAppearance ? FileViewPalette.unread : Chrome.Palette.window.accent
        picture.backgroundColor = inPosterPlane ? nil : Chrome.resolve(fillColor, in: self)
        fill.backgroundColor = Chrome.resolve(Chrome.Palette.card.accent, in: self)
        ring.borderColor = Chrome.resolve(accent, in: self)
        dotLayer?.sublayers?.first?.backgroundColor = Chrome.resolve(unread, in: self)
        CATransaction.commit()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Video metadata shares one scrim over the picture or sits on the caption background.
    var minimal = false { didSet { if oldValue != minimal { needsLayout = true } } }
    var metadataFields = ["codec","bitrate","resolution","transfer","rate","dimensions","size"] {
        didSet { if oldValue != metadataFields { needsLayout = true } }
    }
    var caption: VideoCaption? { didSet { if oldValue != caption { needsLayout = true } } }
    var metadataOnHover = false { didSet { if oldValue != metadataOnHover { needsLayout = true } } }
    var showsDuration = true { didSet { if oldValue != showsDuration { needsLayout = true } } }
    var videoCard = false { didSet { if oldValue != videoCard { needsLayout = true } } }
    private var isVideo: Bool { videoCard || showsFacts || item.facts?.isVideo == true }
    private func layoutBadges(in rect: CGRect) {
        let scale = VideoCardScale(rect.size)
        let video = isVideo
        let badges: [FileFactsText.Badge]
        let below = caption?.hasData == true
        if (cinemaHeight != nil && below && bounds.width < 192) || !showsBadges || (video && !scale.showsMetadata && !below && !(metadataOnHover && caption != nil)) { badges = [] }
        else if let facts = item.facts, video {
            let all = FileFactsText.videoBadges(facts)
            badges = metadataFields.compactMap { field in all.first { String(describing: $0.kind) == field } }
        }
        else { badges = FileFactsText.badges(item.facts, format: item.format) }
        let badgeCount = !video && usesFileViewAppearance && bounds.width < 160 ? min(1, badges.count) : badges.count
        if video, !below, badgeCount > 0, badgeBacking == nil {
            let backing = CALayer()
            backing.backgroundColor = Chrome.Palette.overMedia.glassTint.withAlphaComponent(0.64).cgColor
            backing.cornerRadius = 5
            backing.cornerCurve = .continuous
            layer?.insertSublayer(backing, above: shade)
            badgeBacking = backing
        }
        badgeBacking?.isHidden = true
        while badgeLabels.count < badgeCount {
            let badge = MediaBadge()
            addSubview(badge)
            badgeLabels.append(badge)
        }
        let inset = below ? 2 : video ? scale.inset : Self.markInset
        let start = (below ? 0 : rect.minX) + inset + (!below && showsPairMark ? Self.chipSize.width + 4 : 0)
        let end = (below ? bounds.width : rect.maxX) - inset - (below ? 0 : isSelected ? 20 : video && !isUnseen ? 0 : 14)
        var x = start
        let y = below ? boxHeight + (caption.map { $0.top + $0.titleHeight + $0.separation } ?? 0) : rect.minY + inset
        for (i, label) in badgeLabels.enumerated() {
            guard i < badgeCount else { label.isHidden = true; continue }
            let badge = badges[i]
            label.show(badge, videoSize: video ? (caption?.badgeSize ?? scale.badgeSize) : nil, below: below)
            let size = label.intrinsicContentSize
            let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
            label.isHidden = frame.maxX > end
            if label.isHidden { continue }
            label.frame = frame
            x = frame.maxX + (below ? 10 : video ? 0 : 4)
            if video && !below {
                badgeBacking?.frame = CGRect(x: start, y: y, width: x - start, height: size.height)
                badgeBacking?.isHidden = false
            }
        }
    }


    /// The progress seam and the timecode share the lower edge. Lift the timecode clear of an on-image caption.
    private func layoutFacts(in rect: CGRect, captionTop: CGFloat?) {
        let scale = VideoCardScale(rect.size)
        let durationFits = cinemaHeight != nil && caption != nil ? bounds.width >= 104 : scale.showsDuration
        if isVideo && (!durationFits || !showsDuration || (minimal && !isHovered)) {
            track.isHidden = true
            lengthChip.isHidden = true
            return
        }
        if isVideo { lengthChip.sizeForVideo(caption?.badgeSize ?? scale.timeSize) }
        let inset = isVideo ? scale.inset : 8
        let progress = isVideo || usesFileViewAppearance ? item.progress : nil
        track.isHidden = progress == nil
        if let progress {
            track.frame = CGRect(x: rect.minX, y: rect.maxY - 2, width: rect.width, height: 2)
            fill.frame = CGRect(x: 0, y: 0, width: (rect.width * min(1, max(0, progress))).rounded(), height: 2)
        }
        // Duration and progress are playback cues, so keep them visible when detailed metadata is off.
        let line = isVideo ? lengthText : ""
        let size = lengthChip.intrinsicContentSize
        let bottom = captionTop.map { $0 - 4 } ?? (rect.maxY - inset)
        var y = bottom - size.height
        if captionTop != nil, !line.isEmpty, !nameLabel.isHidden, usesFileViewAppearance || names == .photo {
            let available = rect.maxX - inset - size.width - 6 - nameLabel.frame.minX
            if (videoCard && available >= 64) || nameLabel.intrinsicContentSize.width <= available {
                nameLabel.frame.size.width = available
                y = videoCard ? nameLabel.frame.minY + nameLabel.firstBaselineOffsetFromTop - lengthChip.baseline(in: size.height)
                              : (nameLabel.frame.midY - size.height / 2).rounded()
            }
        }
        let availableWidth = caption != nil ? bounds.width : rect.width
        lengthChip.isHidden = line.isEmpty || size.width > availableWidth - 16 || (caption == nil && y < rect.minY + 8)
        lengthChip.frame = CGRect(x: rect.maxX - inset - size.width, y: y,
                                  width: size.width, height: size.height)
    }

    /// The slot's picture box: its width, `aspect` wide over tall.
    var cinemaHeight: CGFloat? { didSet { if oldValue != cinemaHeight { needsLayout = true } } }
    private var boxHeight: CGFloat { cinemaHeight ?? (bounds.width / max(0.1, aspect)).rounded() }

    /// Square: the slot's box. Aspect: the image fitted in the box inset by 8 pt (that box while there is none).
    override var lastOpenedHighlightRect: CGRect {
        if !usesFileViewAppearance && style == .square && names == .below && showsNames { return bounds }
        return pictureRect
    }
    override var lastOpenedHighlightRadius: CGFloat { pictureCornerRadius }
    override var lastOpenedHighlightOutset: CGFloat { usesFileViewAppearance ? 6 : 4 }

    /// Small tiles keep restrained corners; every contour follows the same radius.
    var pictureCornerRadius: CGFloat {
        min(usesFileViewAppearance ? 7 : 8, min(pictureRect.width, pictureRect.height) * 0.08)
    }

    var pictureRect: CGRect {
        let slot = CGRect(x: 0, y: 0, width: bounds.width, height: boxHeight)
        if cinemaHeight != nil, let image, image.width > 0, image.height > 0 {
            let fit = min(slot.width / CGFloat(image.width), slot.height / CGFloat(image.height))
            let w = CGFloat(image.width) * fit, h = CGFloat(image.height) * fit
            return CGRect(x: (slot.width - w) / 2, y: (slot.height - h) / 2, width: w, height: h)
        }
        switch style {
        case .square:
            return slot
        case .aspect:
            if usesFileViewAppearance { return slot }
            let box = slot.insetBy(dx: Self.aspectInset, dy: Self.aspectInset)
            guard let image, image.width > 0, image.height > 0, box.width > 0 else { return box }
            let scale = min(box.width / CGFloat(image.width), box.height / CGFloat(image.height))
            let w = CGFloat(image.width) * scale, h = CGFloat(image.height) * scale
            // With the name under it the picture sits on the box's bottom, as Finder's icons do: the names of a row
            // stay on one line, right under their pictures.
            let y = names == .below ? box.maxY - h : box.minY + (box.height - h) / 2
            return CGRect(x: box.minX + (box.width - w) / 2, y: y, width: w, height: h)
        }
    }

    /// The chip on a video's picture: the entry's own line (`12:30 / 1:02:10`), else the length from its facts.
    var lengthText: String {
        let time = item.subtitle ?? item.facts?.duration.map(FileFactsText.length) ?? ""
        return isVideo && (item.progress ?? 0) >= 0.95 ? "✓ " + time : time
    }

    /// The strip's two texts: the exposure (else the format) and the size as a file's ("" for what the item does not
    /// have). The exposure is fitted by whole values (`layoutStrip`).
    var stripText: (format: String, size: String) {
        (item.facts.flatMap(FileFactsText.exposureLine) ?? item.format ?? "", item.bytes.map(FileFactsText.size) ?? "")
    }

    /// The facts line under the name shows already: the strip then says what it does not (the camera), not the
    /// exposure again.
    private var factsLineShown: Bool { names == .below && showsFactsLine && !factsLabel.stringValue.isEmpty }

    /// The line under the name: a video with its badges on the picture says only its size.
    private var factsLine: String {
        if isVideo {
            let scale = VideoCardScale(pictureRect.size)
            guard scale.showsMetadata || caption != nil, showsBadges else { return "" }
            var parts: [String] = []
            if metadataFields.contains("dimensions"), scale.detailed || caption != nil, let w = item.facts?.width, let h = item.facts?.height, w > 0, h > 0 {
                parts.append("\(w) × \(h)")
            }
            if metadataFields.contains("size"), let bytes = item.bytes { parts.append(FileFactsText.size(bytes)) }
            return parts.joined(separator: "  ·  ")
        }
        return FileFactsText.posterLine(item.facts, bytes: item.bytes) ?? ""
    }

    private var showsBadges: Bool {
        if videoCard { return metadataOnHover ? isHovered : showsFileViewData }
        return usesFileViewAppearance ? showsFileViewData : (showsNames && bounds.width >= Self.badgesFrom)
    }
    private var showsPairMark: Bool { isPaired && (showsNames || usesFileViewAppearance) }

    private func fillStrip() {
        guard let stripSize else { return }
        stripSize.stringValue = stripText.size
        needsLayout = true   // the left text is fitted to the room the size leaves (`layoutStrip`)
    }

    /// The strip's left text in the room the size leaves: the exposure in mono, each value after its glyph
    /// (`ExposureLine`; whole values, as many as fit), or
    /// with the facts line under the name the camera and the lens; the format without either. The size gives way
    /// when the exposure would keep fewer than two values beside it.
    private func layoutStrip(_ line: CGRect) {
        guard let stripFormat, let stripSize else { return }
        let size = stripText.size
        let sizeWidth = size.isEmpty ? 0 : ceil(stripSize.intrinsicContentSize.width)
        func place(sizeShown: Bool) -> Bool {
            let room = max(0, line.width - (sizeShown ? sizeWidth + 8 : 0))
            stripSize.isHidden = !sizeShown
            stripSize.frame = line
            stripFormat.frame = CGRect(x: line.minX, y: line.minY, width: room, height: line.height)
            if !factsLineShown, let f = item.facts, case let parts = FileFactsText.exposureValues(f), !parts.isEmpty {
                var count = parts.count
                func line(_ n: Int) -> NSAttributedString {
                    ExposureLine.text(Array(parts.prefix(n)), font: Self.stripFont, color: .white,
                                      glyphColor: NSColor(white: 1, alpha: 0.7))
                }
                while count > 0, line(count).size().width > room - 2 { count -= 1 }
                if count == 0 || (sizeShown && count < parts.count && count < 2) { return false }
                stripFormat.attributedStringValue = line(count)
                return true
            }
            let words = factsLineShown ? item.facts.flatMap(FileFactsText.cameraLine) ?? item.format : item.format
            stripFormat.stringValue = words ?? ""
            return true
        }
        if !place(sizeShown: !size.isEmpty) { _ = place(sizeShown: false) }
    }

    override func show(_ item: HomeCardItem) {
        super.show(item)
        // No tooltip with the file's path: it covered the strip, and the path bar and the name already say it (the
        // owner, 2026-10-27).
        toolTip = nil
    }

    override func itemChanged() {
        nameLabel.stringValue = item.title
        fillStrip()
        lengthChip.text = lengthText
        factsLabel.stringValue = factsLine
        marksChanged()
        needsLayout = true
    }

    private static var nextRevision: UInt64 = 0
    private(set) var posterRevision: UInt64 = 0
    var inPosterPlane = false {
        didSet {
            picture.contents = inPosterPlane ? nil : image
            picture.backgroundColor = inPosterPlane ? nil : Chrome.resolve(
                usesFileViewAppearance ? FileViewPalette.picture : Chrome.Palette.window.fill, in: self)
        }
    }

    override func imageChanged() {
        Self.nextRevision &+= 1
        posterRevision = Self.nextRevision
        if inPosterPlane { inPosterPlane = false }
        picture.contents = image
        needsLayout = true
    }

    override func selectionChanged() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        updateRing()
        CATransaction.commit()
    }

    override func hoverChanged() {
        if !isHovered { onPreviewPointer?(item.id, nil) }
        selectionChanged()
        marksChanged()
        if names == .auto || metadataOnHover { needsLayout = true }
    }

    private func updateRing() {
        ring.isHidden = !isSelected
        if isSelected && selectionCheck == nil {
            let badge = CALayer()
            badge.bounds = CGRect(x: 0, y: 0, width: 16, height: 16)
            badge.cornerRadius = 8
            badge.borderWidth = 1
            badge.borderColor = NSColor.white.withAlphaComponent(0.86).cgColor
            let tick = CAShapeLayer()
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 4, y: 8))
            path.addLine(to: CGPoint(x: 7, y: 11))
            path.addLine(to: CGPoint(x: 12, y: 5))
            tick.path = path
            tick.strokeColor = NSColor.white.cgColor
            tick.fillColor = nil
            tick.lineWidth = 2
            tick.lineJoin = .round
            tick.lineCap = .round
            badge.addSublayer(tick)
            ring.addSublayer(badge)
            selectionCheck = badge
        }
        if isSelected { layoutCheck() }
        if videoCard { needsLayout = true }
        picture.borderWidth = isHovered && !isSelected ? 1 : 0
        if usesFileViewAppearance, names == .below {
            nameLabel.textColor = isSelected ? FileViewPalette.accent : .labelColor
        }
    }

    private func layoutCheck() {
        selectionCheck?.isHidden = !(usesFileViewAppearance || videoCard) || ring.bounds.width < 92 || ring.bounds.height < 38
        selectionCheck?.position = CGPoint(x: ring.bounds.width - 11, y: 11)
        selectionCheck?.backgroundColor = ring.borderColor
    }

    private var showsStrip: Bool {
        // A video's picture carries its length chip and progress; its facts are the line under its name. With
        // `auto` names on a small tile the band with the name takes the strip's place.
        guard isHovered, showsNames, !isVideo, names != .auto,
              !usesFileViewAppearance || showsFileViewData else { return false }
        let text = stripText
        return !text.format.isEmpty || !text.size.isEmpty
    }

    /// The marks shown or hidden; one shown for the first time is made, and laid out with the next layout.
    private func marksChanged() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var made = false
        if isUnseen, dotLayer == nil { makeDot(); made = true }
        dotLayer?.isHidden = !isUnseen
        let chip = showsPairMark
        if chip, chipLayer == nil { makeChip(); made = true }
        chipLayer?.isHidden = !chip
        let shows = showsStrip
        if shows, strip == nil { makeStrip(); made = true }
        let moved = strip.map { $0.isHidden == shows } ?? false
        strip?.isHidden = !shows
        CATransaction.commit()
        if made || moved { needsLayout = true }
    }

    private func makeDot() {
        let side = Self.dot + 2 * Self.dotRing
        let halo = CALayer()
        halo.backgroundColor = NSColor(white: 1, alpha: 0.85).cgColor
        halo.cornerRadius = side / 2
        let dot = CALayer()
        dot.frame = CGRect(x: Self.dotRing, y: Self.dotRing, width: Self.dot, height: Self.dot)
        dot.cornerRadius = Self.dot / 2
        let accent = usesFileViewAppearance ? FileViewPalette.unread : Chrome.Palette.window.accent
        dot.backgroundColor = Chrome.resolve(accent, in: self)
        halo.addSublayer(dot)
        layer?.insertSublayer(halo, below: ring)
        dotLayer = halo
    }

    private func makeChip() {
        let chip = CALayer()
        chip.backgroundColor = Self.markFill.withAlphaComponent(0.58).cgColor
        chip.cornerRadius = 5
        // ⧉: two 6 × 10 pages of a 16-unit box, stroked 1.5 units, drawn at 12 pt.
        let glyph = CAShapeLayer()
        let scale: CGFloat = 12.0 / 16
        let path = CGMutablePath()
        for x in [1.5, 8.5] as [CGFloat] {
            path.addRoundedRect(in: CGRect(x: x * scale, y: 3 * scale, width: 6 * scale, height: 10 * scale),
                                cornerWidth: scale, cornerHeight: scale)
        }
        glyph.path = path
        glyph.fillColor = nil
        glyph.strokeColor = NSColor.white.cgColor
        glyph.lineWidth = 1.5 * scale
        glyph.frame = CGRect(x: 3, y: 2, width: 12, height: 12)
        chip.addSublayer(glyph)
        layer?.insertSublayer(chip, below: ring)
        chipLayer = chip
    }

    private func makeStrip() {
        let strip = NSView()
        strip.wantsLayer = true
        strip.layer?.backgroundColor = Self.markFill.withAlphaComponent(0.6).cgColor
        strip.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]   // the bottom ones: not flipped
        let format = NSTextField(labelWithString: ""), size = NSTextField(labelWithString: "")
        for label in [format, size] {
            label.font = Self.stripFont
            label.textColor = .white
            label.lineBreakMode = .byTruncatingTail
            strip.addSubview(label)
        }
        size.alignment = .right
        stripFormat = format
        stripSize = size
        fillStrip()
        addSubview(strip)
        self.strip = strip
    }

    /// The text's line or the glyphs' height, whichever is taller, and the padding.
    private static let stripHeight =
        max(stripFont.ascender - stripFont.descender + stripFont.leading, stripFont.pointSize + 3).rounded(.up)
            + 2 * stripPadding.height

    override func layout() {
        super.layout()
        let rect = pictureRect
        let radius = pictureCornerRadius
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        updatePointerTracking()
        picture.frame = rect
        if let previewOverlay, previewOverlay.frame.size != rect.size {
            previewOverlay.frame = picture.bounds
            previewOverlay.setNeedsLayout()
        }
        picture.contentsGravity = style == .square ? .resizeAspectFill : .resizeAspect
        picture.cornerRadius = radius
        ring.borderWidth = usesFileViewAppearance || videoCard ? 3 : Self.ringWidth
        let outset: CGFloat = usesFileViewAppearance ? 2 : 0
        ring.frame = rect.insetBy(dx: -outset, dy: -outset)
        ring.cornerRadius = radius + outset
        layoutCheck()
        hairline.isHidden = false
        hairline.frame = ring.bounds.insetBy(dx: ring.borderWidth, dy: ring.borderWidth)
        hairline.cornerRadius = max(0, radius - ring.borderWidth)
        if let dotLayer {
            let side = Self.dot + 2 * Self.dotRing
            let inset: CGFloat = usesFileViewAppearance ? 7 : Self.markInset - Self.dotRing
            dotLayer.frame = CGRect(x: rect.maxX - inset - side, y: rect.minY + inset,
                                    width: side, height: side)
        }
        chipLayer?.frame = CGRect(origin: CGPoint(x: rect.minX + Self.markInset, y: rect.minY + Self.markInset),
                                  size: Self.chipSize)
        let stripHeight = Self.stripHeight
        if let strip {
            let nameRoom: CGFloat = names == .photo ? 24 : 0
            strip.isHidden = !showsStrip || rect.height < stripHeight + nameRoom
            strip.frame = CGRect(x: rect.minX, y: rect.maxY - stripHeight, width: rect.width, height: stripHeight)
            let pad = Self.stripPadding
            let line = CGRect(x: pad.width, y: pad.height, width: max(0, rect.width - 2 * pad.width),
                              height: stripHeight - 2 * pad.height)
            if !strip.isHidden { layoutStrip(line) }
        }
        let line = factsLine   // it depends on the width (the badges take a video's stream)
        if factsLabel.stringValue != line { factsLabel.stringValue = line }
        layoutBadges(in: rect)
        // `auto` on a small tile: the name and its facts as a band over the picture while the pointer is on it.
        let band = names == .auto
        factsLabel.font = usesFileViewAppearance
            ? .monospacedDigitSystemFont(ofSize: min(12, max(10, rect.width * 0.064)), weight: .regular)
            : .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        let fitsName = names == .below || rect.height >= 24
        let scale = VideoCardScale(rect.size)
        let nameFits = cinemaHeight != nil && caption != nil ? bounds.width >= 152 : scale.showsName
        let named = (!isVideo || nameFits) && showsNames && fitsName && names != .off && (!band || isHovered)
        nameLabel.isHidden = !named
        if isVideo != (shade.locations != nil) {
            // Reach readable contrast at the first line, including a two-line caption on bright footage.
            let shadow = Chrome.Palette.overMedia.mediaShadow
            shade.colors = isVideo
                ? [NSColor.clear.cgColor, shadow.withAlphaComponent(0.48).cgColor, shadow.withAlphaComponent(0.66).cgColor]
                : [NSColor.clear.cgColor, shadow.cgColor]
            shade.locations = isVideo ? [0, 0.4, 1] : nil
        }
        shade.isHidden = !(named && (names == .photo || band))
        if let caption {
            shade.isHidden = true
            nameLabel.font = .systemFont(ofSize: caption.nameSize, weight: .semibold)
            nameLabel.textColor = isSelected && usesFileViewAppearance ? FileViewPalette.accent : .labelColor
            nameLabel.shadow = nil
            nameLabel.frame = CGRect(x: 0, y: boxHeight + caption.top, width: bounds.width, height: caption.titleHeight)
            let x = (badgeLabels.last(where: { !$0.isHidden })?.frame.maxX).map { $0 + 10 } ?? 0
            factsLabel.font = .monospacedDigitSystemFont(ofSize: caption.badgeSize, weight: .regular)
            factsLabel.textColor = .secondaryLabelColor
            factsLabel.isHidden = !named || !caption.hasData || line.isEmpty || x + factsLabel.intrinsicContentSize.width > bounds.width
            let height = caption.badgeSize + 8
            let baseline = CardText.centeredBaseline(font: factsLabel.font!, height: height,
                                                    scale: window?.backingScaleFactor ?? 2)
            let top = nameLabel.frame.maxY + caption.separation + baseline - factsLabel.firstBaselineOffsetFromTop
            factsLabel.frame = CGRect(x: x, y: top, width: max(0, bounds.width - x), height: height)
        } else if isVideo && (band || names == .photo) {
            let hasFacts = scale.width >= 540 && !line.isEmpty && !videoCard
            let inset = scale.inset
            let font = NSFont.systemFont(ofSize: scale.nameSize, weight: .semibold)
            nameLabel.font = font
            nameLabel.textColor = .white
            nameLabel.shadow = nil
            let height = ceil(font.ascender - font.descender + font.leading) + 2
            let detail: CGFloat = hasFacts ? scale.badgeSize + 6 : 0
            let width = max(0, rect.width - 2 * inset)
            let bottom = rect.maxY - inset
            nameLabel.frame = CGRect(x: rect.minX + inset, y: bottom - height - detail, width: width, height: height)
            factsLabel.isHidden = !named || !hasFacts
            factsLabel.textColor = NSColor(white: 0.92, alpha: 1)
            factsLabel.font = .monospacedDigitSystemFont(ofSize: scale.badgeSize, weight: .medium)
            factsLabel.frame = CGRect(x: rect.minX + inset, y: bottom - detail, width: width, height: detail)
            let shadeHeight = min(rect.height, height + detail + inset * 3)
            shade.frame = CGRect(x: rect.minX, y: rect.maxY - shadeHeight, width: rect.width, height: shadeHeight)
        } else if band {
            nameLabel.font = usesFileViewAppearance ? Self.fileViewNameFont : Chrome.Text.font(.label, weight: .medium)
            nameLabel.textColor = Chrome.Palette.overMedia.text
            nameLabel.shadow = nil
            let hasFacts = rect.height >= 44 && !factsLabel.stringValue.isEmpty && (!usesFileViewAppearance || showsFileViewData)
            let height = min(rect.height, hasFacts ? 44 : 32)
            shade.frame = CGRect(x: rect.minX, y: rect.maxY - height, width: rect.width, height: height)
            nameLabel.frame = CGRect(x: rect.minX + 6, y: rect.maxY - (hasFacts ? 36 : 20), width: max(0, rect.width - 12), height: 16)
            factsLabel.isHidden = !named || !hasFacts
            factsLabel.textColor = Chrome.Palette.overMedia.secondaryText
            factsLabel.frame = CGRect(x: rect.minX + 6, y: rect.maxY - 19, width: max(0, rect.width - 12), height: 14)
        } else if names == .photo {
            nameLabel.font = usesFileViewAppearance ? Self.fileViewNameFont : Chrome.Text.font(.label, weight: .medium)
            nameLabel.textColor = Chrome.Palette.overMedia.text
            nameLabel.shadow = nil
            // Above the strip while it shows.
            let bottom = rect.maxY - (strip?.isHidden == false ? stripHeight : 0)
            let hasFacts = usesFileViewAppearance && showsFileViewData && rect.height >= 44 && !line.isEmpty
            let band = min(rect.height, hasFacts ? 44 : 32)
            shade.frame = CGRect(x: rect.minX, y: bottom - band, width: rect.width, height: band)
            nameLabel.frame = CGRect(x: rect.minX + 6, y: bottom - (hasFacts ? 36 : 20), width: max(0, rect.width - 12), height: 16)
            factsLabel.isHidden = !named || !hasFacts
            factsLabel.textColor = Chrome.Palette.overMedia.secondaryText
            factsLabel.frame = CGRect(x: rect.minX + 6, y: bottom - 19, width: max(0, rect.width - 12), height: 14)
        } else {
            nameLabel.font = isVideo ? .systemFont(ofSize: min(14, scale.nameSize), weight: .semibold)
                : (usesFileViewAppearance ? Self.fileViewNameFont : Chrome.Text.font(.label))
            nameLabel.textColor = usesFileViewAppearance
                ? (isSelected ? FileViewPalette.accent : .labelColor)
                : (showsFactsLine ? Chrome.Palette.window.label : Chrome.Palette.window.secondaryLabel)
            nameLabel.shadow = nil
            // Under the picture as drawn: a picture fitted narrower than its slot (Aspect) has its text at its own edges.
            let x = style == .aspect ? rect.minX : 0
            let width = max(0, bounds.width - 2 * x)
            let top = boxHeight + (usesFileViewAppearance ? 6 : 3)
            let nameHeight: CGFloat = usesFileViewAppearance ? 18 : 16
            nameLabel.frame = CGRect(x: x, y: top, width: width, height: nameHeight)
            factsLabel.isHidden = !(named && names == .below && showsFactsLine) || factsLabel.stringValue.isEmpty
            factsLabel.textColor = usesFileViewAppearance ? FileViewPalette.caption : Chrome.Palette.window.secondaryLabel
            factsLabel.frame = CGRect(x: x, y: top + nameHeight, width: width, height: usesFileViewAppearance ? 16 : 14)
        }
        let captionTop = shade.isHidden ? nil : (isVideo ? nameLabel.frame.minY : shade.frame.minY)
        layoutFacts(in: rect, captionTop: usesFileViewAppearance ? captionTop : (shade.isHidden ? nil : nameLabel.frame.minY))
        if caption != nil, !lengthChip.isHidden {
            lengthChip.frame.origin = CGPoint(x: bounds.width - lengthChip.frame.width - 2,
                                               y: nameLabel.frame.minY + nameLabel.firstBaselineOffsetFromTop
                                                  - lengthChip.baseline(in: lengthChip.frame.height))
            nameLabel.frame.size.width = max(0, lengthChip.frame.minX - 10)
        }
        layoutFileViewIndicators(in: rect, clearOf: captionTop)
        // Overlays share the picture's silhouette, including its lower corners.
        clip(shade, to: rect, radius: radius)
        clip(track, to: rect, radius: radius)
        if let strip, let layer = strip.layer {
            clip(layer, to: strip.convert(rect, from: self), radius: radius, local: true)
        }
        CATransaction.commit()
    }
    private func layoutFileViewIndicators(in rect: CGRect, clearOf captionTop: CGFloat?) {
        if (usesFileViewAppearance || videoCard), isLastOpened, lastOpenedChip == nil {
            let chip = ChipView(font: .systemFont(ofSize: 11, weight: .bold), fill: FileViewPalette.lastOpened)
            chip.text = "Last opened"
            chip.textColor = .black
            lastOpenedChip = chip
            addSubview(chip)
        }
        if let chip = lastOpenedChip {
            let size = chip.intrinsicContentSize
            let bottom = captionTop ?? rect.maxY
            let y = bottom - size.height - 5
            chip.isHidden = !(usesFileViewAppearance || videoCard) || !isLastOpened || y < rect.minY + 24
                || (isVideo && (!VideoCardScale(rect.size).showsMetadata || (!lengthChip.isHidden && size.width + lengthChip.frame.width + 24 > rect.width)))
                || size.width + 12 > rect.width
            chip.frame = CGRect(x: rect.minX + 5, y: y, width: size.width, height: size.height)
        }

        let unavailable = usesFileViewAppearance && item.isDimmed && image == nil
        if unavailable, unavailableIcon == nil {
            let icon = GlyphView(ChromeGlyph.warning, color: FileViewPalette.lastOpened, lineWidth: 1.5)
            unavailableIcon = icon
            addSubview(icon)
        }
        if let icon = unavailableIcon {
            icon.isHidden = !unavailable
            let side: CGFloat = min(24, rect.height / 2)
            icon.frame = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
        }
    }

    private func clip(_ layer: CALayer, to rect: CGRect, radius: CGFloat, local: Bool = false) {
        let mask = (layer.mask as? CAShapeLayer) ?? CAShapeLayer()
        mask.frame = layer.bounds
        let localRect = local ? rect : rect.offsetBy(dx: -layer.frame.minX, dy: -layer.frame.minY)
        mask.path = CGPath(roundedRect: localRect,
                           cornerWidth: radius, cornerHeight: radius, transform: nil)
        if layer.mask !== mask { layer.mask = mask }
    }

}
