import AppKit
import HomeScreenModel

/// File View's dark surfaces follow the HTML design. The light variant retains the system's window colours.
enum FileViewPalette {
    static let background = color("fileViewBackground", dark: (20, 21, 25), light: .windowBackgroundColor)
    static let picture = color("fileViewPicture", dark: (31, 33, 39), light: .quaternarySystemFill)
    static let folder = color("fileViewFolder", dark: (37, 54, 74), light: .quaternarySystemFill)
    static let accent = color("fileViewAccent", dark: (136, 194, 255), light: .controlAccentColor)
    static let selection = color("fileViewSelection", dark: (116, 186, 255), light: .controlAccentColor)
    static let unread = color("fileViewUnread", dark: (53, 157, 255), light: .controlAccentColor)
    static let progress = color("fileViewProgress", dark: (99, 182, 255), light: .controlAccentColor)
    static let viewed = color("fileViewViewed", dark: (117, 216, 179), light: .systemGreen)
    static let caption = color("fileViewCaption", dark: (175, 182, 195), light: .secondaryLabelColor)
    static let folderPlate = color("fileViewFolderPlate", dark: (34, 37, 45), light: .controlBackgroundColor)
    static let control = color("fileViewControl", dark: (39, 41, 48), light: .quaternarySystemFill)
    static let controlText = color("fileViewControlText", dark: (227, 229, 234), light: .labelColor)
    static let controlActive = color("fileViewControlActive", dark: (40, 68, 96), light: .selectedContentBackgroundColor)
    static let controlActiveText = color("fileViewControlActiveText", dark: (167, 210, 255), light: .alternateSelectedControlTextColor)
    static let shapeHighlight = color("fileViewShapeHighlight", dark: (206, 228, 255), light: .controlAccentColor)
    static let shapeText = color("fileViewShapeText", dark: (18, 36, 58), light: .alternateSelectedControlTextColor)
    static let favorite = color("fileViewFavorite", dark: (255, 183, 121), light: .systemOrange)
    static let headingDetail = color("fileViewHeadingDetail", dark: (167, 170, 179), light: .secondaryLabelColor)
    static let lastOpened = NSColor(srgbRed: 255 / 255, green: 174 / 255, blue: 70 / 255, alpha: 1)
    static let separator = NSColor(name: NSColor.Name("fileViewSeparator")) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.07) : .separatorColor
    }

    private static func color(_ name: String, dark: (CGFloat, CGFloat, CGFloat), light: NSColor) -> NSColor {
        NSColor(name: NSColor.Name(name)) { appearance in
            guard appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua else { return light }
            return NSColor(srgbRed: dark.0 / 255, green: dark.1 / 255, blue: dark.2 / 255, alpha: 1)
        }
    }
}

final class FileViewHeading: NSView {
    private let title = NSTextField(labelWithString: "")
    private let counts = NSTextField(labelWithString: "")
    private var totals: (folders: Int, files: Int, noun: String)?
    var maximumTitleWidth = CGFloat.greatestFiniteMagnitude {
        didSet { if maximumTitleWidth != oldValue { needsLayout = true } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        title.font = .systemFont(ofSize: 21, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        title.maximumNumberOfLines = 1
        counts.font = .systemFont(ofSize: 12)
        counts.textColor = FileViewPalette.headingDetail
        counts.maximumNumberOfLines = 1
        counts.lineBreakMode = .byTruncatingTail
        addSubview(title)
        addSubview(counts)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    func show(name: String, folders: Int, files: Int, noun: String) {
        if title.stringValue != name {
            title.attributedStringValue = NSAttributedString(string: name, attributes: [
                .font: NSFont.systemFont(ofSize: 21, weight: .semibold),
                .kern: -0.55
            ])
            title.toolTip = name
            needsLayout = true
        }
        if totals?.folders != folders || totals?.files != files || totals?.noun != noun {
            totals = (folders, files, noun)
            var parts: [String] = []
            if folders > 0 { parts.append(CardSummaryText.count(folders, "folder")) }
            if files > 0 { parts.append(CardSummaryText.count(files, noun)) }
            counts.stringValue = parts.joined(separator: " · ")
            counts.isHidden = parts.isEmpty
            needsLayout = true
        }
    }

    private var countsWidth: CGFloat {
        counts.isHidden ? 0 : min(ceil(counts.intrinsicContentSize.width) + 6, max(0, bounds.width - 44))
    }

    private var titleWidth: CGFloat {
        let trailingGap: CGFloat = counts.isHidden ? 0 : 6
        let available = max(0, bounds.width - 32 - trailingGap - countsWidth)
        return min(ceil(title.intrinsicContentSize.width) + 6, available, maximumTitleWidth)
    }

    var favoriteOffset: CGFloat { titleWidth + 6 }

    override func layout() {
        super.layout()
        let titleSize = title.intrinsicContentSize
        let countsSize = counts.intrinsicContentSize
        title.frame = CGRect(x: 0, y: ((bounds.height - titleSize.height) / 2).rounded(),
                             width: titleWidth, height: titleSize.height)
        counts.frame = CGRect(x: favoriteOffset + 32, y: ((bounds.height - countsSize.height) / 2).rounded(),
                              width: countsWidth, height: countsSize.height)
    }
}
