import Foundation

public struct FolderGridLayout: Equatable, Sendable {
    public enum FolderStyle: String, Sendable {
        case posters, cards, list
    }

    public enum CaptionPlacement: String, Sendable {
        case off, below, photo, auto
    }

    public struct Preferences: Equatable, Sendable {
        public var density = GridDensity.regular
        public var presentation = MediaPresentation.cover
        public var photoTarget: CGFloat
        public var folderTarget: CGFloat
        public var linked: Bool
        public var folderStyle: FolderStyle
        public var square: Bool
        public var independentFolderCoverAspect: Bool
        public var captionPlacement: CaptionPlacement
        public var metadata: Bool
        public var namesBelowFrom: CGFloat

        public init(
            photoTarget: CGFloat = 177, folderTarget: CGFloat = 195, linked: Bool = true,
            folderStyle: FolderStyle = .posters, square: Bool = false, independentFolderCoverAspect: Bool = false,
            captionPlacement: CaptionPlacement = .below, metadata: Bool = false,
            namesBelowFrom: CGFloat = 160
        ) {
            self.photoTarget = photoTarget
            self.folderTarget = folderTarget
            self.linked = linked
            self.folderStyle = folderStyle
            self.square = square
            self.independentFolderCoverAspect = independentFolderCoverAspect
            self.captionPlacement = captionPlacement
            self.metadata = metadata
            self.namesBelowFrom = namesBelowFrom
        }
    }

    public struct Metrics: Equatable, Sendable {
        public let columns: Int
        public let width: CGFloat
        public let media: CGFloat
        public let row: CGFloat
        public let overlay: Bool
    }

    public static let gap: CGFloat = 12
    public static let squareGap: CGFloat = 4
    public enum Direction: Sendable { case left, right, up, down }

    private let count, folderCount, first: Int
    public let photoGap: CGFloat
    public let folderGap: CGFloat
    public let photos: Metrics
    public let folders: Metrics
    public let pad: CGFloat
    public let top: CGFloat = 10
    public let photoY: CGFloat
    public let extent: CGFloat

    /// Coordinates are relative to the scroll viewport. Pass the window width as
    /// referenceWidth when the sidebar narrows the viewport.
    public init(
        viewportSize: CGSize, totalCount: Int, folderCount: Int, folded: Bool,
        preferences: Preferences, referenceWidth: CGFloat? = nil
    ) {
        let viewportWidth = viewportSize.width.isFinite ? max(0, viewportSize.width) : 0
        let viewportHeight = viewportSize.height.isFinite ? max(0, viewportSize.height) : 0
        let windowWidth = referenceWidth.flatMap { $0.isFinite ? $0 : nil } ?? viewportWidth
        let margin = min(40, max(16, windowWidth * 0.025))
        pad = margin.rounded()
        let available = max(0, viewportWidth - 2 * margin).rounded()
        let photoTarget = Self.target(preferences.photoTarget, min: 60, normal: 177, max: 960)
        let folderTarget = preferences.linked
            ? photoTarget : Self.target(preferences.folderTarget, min: 110, normal: 195, max: 310)
        photos = Self.measurePosters(available: available, target: photoTarget, preferences: preferences, photo: true)
        let folderMetrics: Metrics
        switch preferences.folderStyle {
        case .posters:
            var folderPreferences = preferences
            if preferences.independentFolderCoverAspect { folderPreferences.square = false }
            folderMetrics = Self.measurePosters(available: available, target: folderTarget, preferences: folderPreferences)
        case .cards, .list:
            let normal: CGFloat = preferences.linked ? 177 : 195
            let minimum: CGFloat = preferences.linked ? 60 : 110
            let maximum: CGFloat = preferences.linked ? 960 : 310
            let scale = (folderTarget - normal) / (folderTarget < normal ? normal - minimum : maximum - normal)
            func metric(_ small: CGFloat, _ regular: CGFloat, _ large: CGFloat) -> CGFloat {
                (regular + scale * (scale < 0 ? regular - small : large - regular)).rounded()
            }
            if preferences.folderStyle == .list {
                folderMetrics = Metrics(columns: 1, width: max(1, available), media: metric(24, 32, 44),
                                        row: metric(34, 44, 56), overlay: false)
            } else {
                let (columns, width) = Self.columnsAndWidth(available: available, target: metric(260, 300, 360))
                let height = metric(80, 92, 110)
                folderMetrics = Metrics(columns: columns, width: width, media: height - 16,
                                        row: height + Self.gap, overlay: false)
            }
        }
        let total = max(0, totalCount)
        let folderCount = min(total, max(0, folderCount))
        count = total
        self.folderCount = folderCount
        first = folded ? folderCount : 0
        photoGap = preferences.density.gap(preferences.square ? Self.squareGap : Self.gap)
        folderGap = preferences.folderStyle == .posters ? preferences.density.gap(preferences.square && !preferences.independentFolderCoverAspect ? Self.squareGap : Self.gap) : Self.gap
        let folderRows = folded ? 0 : Self.rows(folderCount, columns: folderMetrics.columns)
        let photoRows = Self.rows(total - folderCount, columns: photos.columns)
        folders = folderMetrics
        photoY = CGFloat(folderRows) * folderMetrics.row + (photoRows > 0 ? 32 : 0)
        extent = max(viewportHeight, (top + photoY + CGFloat(photoRows) * photos.row + margin).rounded())
    }

    /// Use the source column's midpoint when crossing sections of different density.
    /// Bound availability checks so a disconnected volume cannot stall keyboard input.
    public func destination(from index: Int, moving direction: Direction, midpoint: CGFloat,
                            available: (Int) -> Bool) -> Int? {
        guard index >= first, index < count, midpoint.isFinite else { return nil }
        let columns = index < folderCount ? folders.columns : photos.columns
        let step: Int
        switch direction {
        case .left: step = -1
        case .right: step = 1
        case .down: step = columns
        case .up: step = -columns
        }
        var next = index + step
        func column(_ metrics: Metrics, gap: CGFloat) -> Int {
            let offset = max(0, midpoint - pad) / (metrics.width + gap)
            return Int(min(CGFloat(metrics.columns - 1), offset))
        }
        if direction == .down && index < folderCount && next >= folderCount && folderCount < count {
            next = min(count - 1, folderCount + column(photos, gap: photoGap))
        } else if direction == .up && index >= folderCount && next < folderCount && first == 0 && folderCount > 0 {
            let row = ((folderCount - 1) / folders.columns) * folders.columns
            next = min(folderCount - 1, row + column(folders, gap: folderGap))
        }
        for _ in 0..<64 {
            guard next >= first, next < count else { return nil }
            if available(next) { return next }
            next += step
        }
        return nil
    }

    private static func rows(_ count: Int, columns: Int) -> Int {
        count / columns + (count % columns == 0 ? 0 : 1)
    }

    private static func target(_ value: CGFloat, min minimum: CGFloat, normal: CGFloat, max maximum: CGFloat) -> CGFloat {
        value.isFinite ? min(maximum, max(minimum, value)) : normal
    }

    private static func columnsAndWidth(available: CGFloat, target: CGFloat, gap: CGFloat = Self.gap) -> (Int, CGFloat) {
        let count = floor((available + gap) / (target + gap))
        let columns = max(1, Int(min(count, CGFloat(Int.max / 2))))
        let width = max(1, (available - CGFloat(columns - 1) * gap) / CGFloat(columns))
        return (columns, width)
    }

    private static func measurePosters(available: CGFloat, target: CGFloat, preferences: Preferences, photo: Bool = false) -> Metrics {
        let compact = preferences.square
        let (columns, width) = columnsAndWidth(available: available, target: target, gap: preferences.density.gap(compact ? squareGap : gap))
        let media = width / (preferences.square ? 1 : 1.5)
        let placement = preferences.captionPlacement
        let overlay = placement == .photo || (placement == .auto && (preferences.square || (!photo && width < preferences.namesBelowFrom)))
        let scale = VideoCardScale(CGSize(width: width, height: media))
        let caption: CGFloat = placement != .off && !overlay && (placement != .auto || scale.showsName) ? 18 : 0
        let detail: CGFloat = preferences.metadata && !overlay && (placement != .auto || scale.showsMetadata) && !(preferences.square && placement == .off) ? 17 : 0
        return Metrics(columns: columns, width: width, media: media, row: media + (compact && caption == 0 ? preferences.density.gap(squareGap) : 6 + caption + detail + preferences.density.gap(16)),
                       overlay: overlay)
    }
}
