import Foundation

/// The actual picture in points (not the slider target or the display pixel count).
/// A wide filmstrip can still be short enough to need compact labels.
public struct VideoCardScale: Equatable, Sendable {
    public let width: CGFloat
    public init(_ picture: CGSize) { width = min(picture.width, picture.height * 2.5) }

    public var showsDuration: Bool { width >= 104 }
    public var showsName: Bool { width >= 152 }
    public var showsMetadata: Bool { width >= 192 }
    public var allowsSkim: Bool { showsMetadata }
    public var allowsMosaic: Bool { showsName }
}

/// A stable reading area outside busy frames. Shared by row placement and text layout.
public struct VideoCaption: Equatable, Sendable {
    public let nameSize: CGFloat
    public let badgeSize: CGFloat
    public let hasData: Bool
    public var titleHeight: CGFloat { nameSize + 9 }
    public var top: CGFloat { nameSize <= 12 ? 6 : 9 }
    public var separation: CGFloat { nameSize <= 12 ? 1 : 3 }
    public var height: CGFloat { top + titleHeight + (hasData ? separation + badgeSize + 8 : 0) }

    public init?(width: CGFloat, strip: Bool, names: GridNames, data: Bool) {
        guard names == .auto || names == .below, width >= (strip ? 304 : 160) else { return nil }
        nameSize = width >= 1000 ? 20 : width >= 760 ? 18 : width >= 540 ? 16 : width >= 280 ? 14 : 12
        badgeSize = width >= 1000 ? 14 : width >= 760 ? 13 : width >= 540 ? 12 : width >= 280 ? 11 : 10
        hasData = data && (strip || width >= 192)
    }
}
