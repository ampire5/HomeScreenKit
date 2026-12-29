import Foundation

public enum GridDensity: String, CaseIterable, Codable, Sendable {
    case compact = "Compact", regular = "Regular", spacious = "Spacious"
    public func gap(_ usual: CGFloat) -> CGFloat {
        switch self {
        case .compact: max(4, (usual * 0.55).rounded())
        case .regular: usual
        case .spacious: usual + 10
        }
    }
}

public enum MediaPresentation: String, CaseIterable, Codable, Sendable {
    case posters = "Posters", cover = "Cover", sheets = "Sheets", strips = "Strips", scenes = "Scenes", cinema = "Cinema"
    public var toolbarSymbol: String {
        switch self {
        case .posters: "photo"
        case .cover: "rectangle.split.2x1"
        case .sheets: "square.grid.3x3"
        case .strips: "film"
        case .scenes: "rectangle.split.2x2"
        case .cinema: "rectangle.expand.vertical"
        }
    }

    public static func stripCount(width: CGFloat) -> Int {
        width < 420 ? 3 : width < 720 ? 5 : width < 1050 ? 7 : 9
    }
    public static func samples(count: Int, available: Int) -> [Int] {
        guard available > 0, count > 0 else { return [] }
        let n = min(count, available)
        return (0..<n).map { Int((Double($0) * Double(available - 1) / Double(max(1, n - 1))).rounded()) }
    }
}

/// Point inside the item that should stay at the same viewport height after reflow.
public struct GridFocus: Sendable {
    private let fraction, screenY: CGFloat
    public init(frame: CGRect, pointerY: CGFloat, scrollY: CGFloat) {
        fraction = min(1, max(0, (pointerY - frame.minY) / max(1, frame.height)))
        screenY = pointerY - scrollY
    }
    public func offset(for frame: CGRect) -> CGFloat { frame.minY + fraction * frame.height - screenY }
}

public struct GridTabAppearance: Codable, Equatable, Sendable {
    public var size: CGFloat
    public var density: GridDensity
    public var mode: MediaPresentation
    public var order: String
    public init(size: CGFloat, density: GridDensity, mode: MediaPresentation, order: BrowserSort) {
        self.size = size
        self.density = density
        self.mode = mode
        self.order = order.text
    }
}
