import AppKit
import HomeChrome
import HomeScreenModel

/// A folder or an archive as a poster (mockup E «Плакат»): one card, as wide as the cover, radius 12 with a 0.5 pt
/// ring. At its top the cover (an archive's `ZIP` chip at its top left); under it a 3 pt seam, the progress
/// track filled as far as the folder was viewed; then the band (`GridMetrics.posterBand`, which the grid reserves
/// exactly), by width:
/// - under 200 pt: the name, and at the line's end `+12` and ✓;
/// - from 200 pt: also `248 photos · 3 folders · 1.9 GB` whole, the years at the line's end, and the dates' bars
///   between the two where they fit (the tooltip has every fact whatever the card cuts);
/// - from 280 pt: the facts line with the subfolders' photos (`3 folders (412)`), and a third line of larger bars
///   with the dates' span, the progress and when the folder was viewed: `Jun – Aug 2024 · 153 / 248 · 3 d ago` (short
///   of room the last goes first, before any cutting).
/// A folder whose volume is away, or an archive that cannot be read, has its cover faint with a warning glyph over
/// it and a warning line in place of the facts.
final class PosterCard: FolderCard {
    static let radius: CGFloat = 12
    static let side: CGFloat = 12
    /// The warning glyph over the cover: 34 pt, 92 pt down a 232 pt cover (the mockup's place, scaled).
    let coverAlert = GlyphView(nil, color: Chrome.Palette.card.label, lineWidth: 1.2)
    private var titleIcon: GlyphView?

    override init(item: HomeCardItem) {
        super.init(item: item)
        addSubview(coverAlert, positioned: .above, relativeTo: coverClip)
        itemChanged()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    var band: PosterBand { metrics.posterBand(width: bounds.width) }
    private var nameInset: CGFloat { metrics.wideFolderPosters ? 0 : Self.side }

    override var pictureFrame: CGRect {
        CGRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - band.height - metrics.seam))
    }
    override var nameLine: CGRect {
        let w = bounds.width
        let leading = nameInset + (metrics.wideFolderPosters ? 20 : 0)
        return CGRect(x: leading, y: pictureFrame.maxY + metrics.seam + band.top,
                      width: max(0, w - leading - nameInset), height: band.nameLine)
    }

    /// Waiting: the placeholder over the whole cover, its top corners round; a line in each facts line of the band
    /// (the board's 70 % and 45 % of the band's width), centred in it.
    override var waitingCover: (rect: CGRect, radius: CGFloat, topOnly: Bool) {
        (pictureFrame, metrics.wideFolderPosters ? 7 : Self.radius, !metrics.wideFolderPosters)
    }
    override var waitingLines: [CGRect] {
        let band = band, h = Self.waitingLineHeight
        let width = max(0, bounds.width - 2 * nameInset)
        var y = nameLine.maxY + band.gap
        var lines: [CGRect] = []
        for fraction in Self.waitingWidths.prefix(max(0, band.lines - 1)) {
            lines.append(CGRect(x: nameInset, y: (y + (band.factsLine - h) / 2).rounded(), width: (width * fraction).rounded(),
                                height: h))
            y += band.factsLine + band.gap
        }
        return lines
    }

    /// The third line's words without and with when the folder was viewed (`· 3 d ago`; nil when not known), and
    /// the width of the latter as last measured (its text and font).
    private var progressWords = ""
    private var wideProgress = ""
    private var wideDate = ""
    private var progressWithRecency: String?
    private var measuredWithRecency: (text: String, font: NSFont, width: CGFloat)?

    /// The facts line's words: with the subfolders' photos on a large poster.
    private var withInside: Bool { bounds.width >= metrics.bandProgressFrom }

    override func itemChanged() {
        super.itemChanged()
        problemIcon.isHidden = true   // a poster says it on its cover and in the warning line
        coverAlert.glyph = problemIcon.glyph
        coverAlert.isHidden = problem == nil
        guard let s = summary else {
            insideLabel.stringValue = fallbackLabel.stringValue
            yearsLabel.stringValue = sortDateText ?? ""
            progressWords = sortDateText ?? ""
            viewedLabel.stringValue = progressWords
            progressWithRecency = nil
            wideProgress = ""
            wideDate = ""
            return
        }
        insideLabel.stringValue = CardSummaryText.facts(s, pages: holdsPages,
                                                       withInside: withInside || metrics.wideFolderPosters, noun: fileNoun)
        if metrics.wideFolderPosters {
            let when = s.visited.map { CardSummaryText.ago($0, now: Self.now()) }
            if let viewed = CardSummaryText.viewed(s) {
                wideProgress = [viewed, when].compactMap { $0 }.joined(separator: " · ")
            } else {
                wideProgress = CardSummaryText.progressLine(s, now: Self.now()) ?? ""
            }
            wideDate = sortDateText ?? CardSummaryText.span(s) ?? ""
        }
        yearsLabel.stringValue = sortDateText ?? CardSummaryText.years(s) ?? ""
        let words = [sortDateText ?? CardSummaryText.span(s), CardSummaryText.viewed(s)].compactMap { $0 }
        progressWords = words.joined(separator: " · ")
        progressWithRecency = s.visited.map { (words + [CardSummaryText.ago($0, now: Self.now())]).joined(separator: " · ") }
        viewedLabel.stringValue = progressWithRecency ?? progressWords
    }

    override func setFrameSize(_ newSize: NSSize) {
        let was = withInside
        super.setFrameSize(newSize)
        if withInside != was { itemChanged() }   // the facts line's words change with the size
    }

    override func selectionChanged() {
        super.selectionChanged()
        nameLabel.textColor = metrics.wideFolderPosters && (isSelected || isHovered)
            ? FileViewPalette.accent : Chrome.Palette.card.label
    }

    override func layout() {
        super.layout()
        let w = bounds.width, band = band
        let wide = metrics.wideFolderPosters
        let radius: CGFloat = wide ? 7 : Self.radius
        plate.isHidden = wide
        edge.isHidden = wide
        layoutPlate(wide ? pictureFrame : bounds, radius: radius)
        layoutCover(pictureFrame, radius: radius, topOnly: !wide)
        let chip = coverChip.fittingSize
        let chipInset: CGFloat = wide ? 6 : 8
        coverChip.frame = CGRect(x: chipInset, y: chipInset, width: chip.width, height: chip.height)
        if wide, titleIcon == nil {
            let icon = GlyphView(ChromeGlyph.folder, color: FileViewPalette.accent, lineWidth: 1.45)
            titleIcon = icon
            addSubview(icon)
        }
        titleIcon?.isHidden = !wide
        titleIcon?.frame = CGRect(x: 0, y: nameLine.midY - 7, width: 14, height: 14)
        let alert: CGFloat = 34
        coverAlert.frame = CGRect(x: ((w - alert) / 2).rounded(), y: ((pictureFrame.height - alert) / 2).rounded(), width: alert, height: alert)
        // The seam: the track the whole width, the fill as far as viewed.
        let seam: CGFloat = wide ? 3 : metrics.seam
        let seamY = pictureFrame.maxY - (wide ? seam : 0)
        let inset: CGFloat = wide ? 2 : 0
        let trackWidth = max(0, w - 2 * inset)
        progressTrack.frame = CGRect(x: inset, y: seamY, width: trackWidth, height: seam)
        let showsTrack = wide ? shownProgress != nil && problem == nil : !isWaitingForFacts
        progressTrack.isHidden = !showsTrack
        progressBar.isHidden = !showsTrack || shownProgress == nil
        // Cover progress uses the real visual-history sample. It is independent of selection.
        let fraction = min(1, max(0, shownProgress ?? 0))
        progressBar.frame = CGRect(x: inset, y: seamY, width: (trackWidth * fraction).rounded(), height: seam)
        // Line 1: the name, ⧉ and RTL after it; `+12` and ✓ at the end.
        nameLabel.font = CardFont.text(band.nameSize, wide ? .semibold : .medium)
        let line1 = nameLine
        let s = summary
        layoutNameLine(line1, after: [(twoPagesIcon, CGSize(width: 13, height: 13), s?.twoPages ?? false),
                                      (rtlLabel, rtlLabel.fittingSize, s?.rightToLeft ?? false)],
                       end: [(newPill, newPill.fittingSize, !newPill.text.isEmpty),
                             (checkIcon, CGSize(width: 13, height: 13), s?.done ?? false)])
        sizeLabel.isHidden = true
        fallbackLabel.isHidden = true
        if wide {
            layoutWideFacts()
            return
        }
        guard band.lines > 1 else {
            for view in [insideLabel, histogram, yearsLabel, viewedLabel, warningLabel] as [NSView] { view.isHidden = true }
            return
        }
        let x = Self.side, width = max(0, w - 2 * Self.side)
        let y2 = line1.maxY + band.gap
        let line2 = CGRect(x: x, y: y2, width: width, height: band.factsLine)
        let font = CardFont.text(band.factsSize)
        for label in [insideLabel, yearsLabel, viewedLabel] { label.font = font }
        if let problem {
            warningLabel.font = CardFont.text(11)
            warningLabel.stringValue = Self.warning(problem, short: true)
            warningLabel.isHidden = false
            warningLabel.frame = line2
            insideLabel.isHidden = true
        } else {
            warningLabel.isHidden = true
            insideLabel.isHidden = insideLabel.stringValue.isEmpty
        }
        if band.lines == 2 {
            viewedLabel.isHidden = true
            // The years at the line's end; the facts whole before them, and the bars between the two only where
            // they fit (owner, 2026-10-23: the facts are what the card is for, the bars are the garnish).
            histogram.barWidth = 2.5
            histogram.barGap = 1.5
            var right = line2.maxX
            yearsLabel.isHidden = problem != nil || yearsLabel.stringValue.isEmpty
            if !yearsLabel.isHidden {
                let yw = yearsLabel.textWidth
                right -= yw
                yearsLabel.frame = CGRect(x: right, y: y2, width: yw, height: band.factsLine)
                right -= 8
            }
            let factsWidth = insideLabel.isHidden ? 0 : insideLabel.textWidth + 8
            histogram.isHidden = showsSortDate || problem != nil || !histogram.hasBars || x + factsWidth + histogram.barsWidth > right
            if !histogram.isHidden {
                let hw = histogram.barsWidth
                right -= hw
                histogram.frame = CGRect(x: right, y: line2.maxY - 12, width: hw, height: 12)
                right -= 8
            }
            insideLabel.frame = CGRect(x: x, y: y2, width: max(0, right - x), height: band.factsLine)
            return
        }
        // Three lines: the facts alone, then the larger bars with the span and the progress.
        insideLabel.frame = line2
        yearsLabel.isHidden = true
        let y3 = line2.maxY + band.gap
        histogram.barWidth = 4
        histogram.barGap = 2
        histogram.isHidden = showsSortDate || !histogram.hasBars
        var cursor = x
        if !histogram.isHidden {
            let hw = histogram.barsWidth
            histogram.frame = CGRect(x: x, y: y3 + band.factsLine - 14, width: hw, height: 14)
            cursor += hw + 8
        }
        let room = max(0, x + width - cursor)
        viewedLabel.stringValue = fits(progressWithRecency, room) ? progressWithRecency! : progressWords
        viewedLabel.isHidden = viewedLabel.stringValue.isEmpty
        viewedLabel.frame = CGRect(x: cursor, y: y3, width: room, height: band.factsLine)
    }

    private func layoutWideFacts() {
        for view in [insideLabel, histogram, yearsLabel, viewedLabel, warningLabel, sizeLabel] as [NSView] {
            view.isHidden = true
        }
        let band = band
        let x = nameLine.minX
        let row = CGRect(x: x, y: nameLine.maxY + band.gap, width: nameLine.width, height: band.factsLine)
        if let problem, showsFileViewData {
            warningLabel.font = CardFont.text(band.factsSize)
            warningLabel.stringValue = Self.warning(problem, short: true)
            warningLabel.isHidden = false
            warningLabel.frame = row
            return
        }
        guard showsFileViewData else { return }
        let font = CardFont.text(band.factsSize)
        for label in [insideLabel, viewedLabel, yearsLabel] {
            label.font = font
            label.textColor = FileViewPalette.caption
        }
        guard summary != nil else {
            insideLabel.stringValue = sortDateText ?? fallbackLabel.stringValue
            insideLabel.isHidden = insideLabel.stringValue.isEmpty
            insideLabel.frame = row
            return
        }
        insideLabel.isHidden = insideLabel.stringValue.isEmpty
        insideLabel.frame = row

        let next = row.offsetBy(dx: 0, dy: band.factsLine + band.gap)
        viewedLabel.stringValue = wideProgress
        if band.lines < 4, let sortDateText {
            viewedLabel.stringValue = wideProgress.isEmpty ? sortDateText : sortDateText + " · " + wideProgress
        }
        viewedLabel.isHidden = viewedLabel.stringValue.isEmpty
        viewedLabel.frame = next

        guard band.lines >= 4 else { return }
        var dates = next.offsetBy(dx: 0, dy: band.factsLine + band.gap)
        yearsLabel.stringValue = wideDate
        yearsLabel.isHidden = yearsLabel.stringValue.isEmpty
        histogram.barWidth = 2.5
        histogram.barGap = 2
        histogram.isHidden = showsSortDate || !histogram.hasBars
        if !histogram.isHidden {
            let width = histogram.barsWidth
            histogram.frame = CGRect(x: x, y: dates.maxY - 12, width: width, height: 12)
            dates.origin.x += width + 8
            dates.size.width = max(0, dates.width - width - 8)
        }
        yearsLabel.frame = dates
    }

    /// Whether the third line's words with the recency fit `room` in the label's font (measured once per text and
    /// font).
    private func fits(_ text: String?, _ room: CGFloat) -> Bool {
        guard let text else { return false }
        if measuredWithRecency?.text != text || measuredWithRecency?.font != viewedLabel.font {
            measuredWithRecency = (text, viewedLabel.font, viewedLabel.textWidth(of: text))
        }
        return measuredWithRecency!.width <= room
    }
}
