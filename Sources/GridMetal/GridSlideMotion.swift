import Foundation

/// A sibling-listing arrival. The immutable destination grid is translated
/// and faded on the presentation clock, including its interactive geometry.
public struct GridSlideMotion: Sendable {
    public struct Sample: Sendable {
        public let offset: CGPoint
        public let opacity: Float
        public let decorations: Bool
        public let finished: Bool
    }

    public let start: Double
    public let distance: CGFloat
    public static let duration = 0.215

    public init(start: Double, width: CGFloat, direction: CGFloat) {
        self.start = start
        self.distance = direction * min(66, width * 0.09)
    }

    public func sample(at time: Double) -> Sample {
        let p = Self.progress(elapsed: time - start)
        return Sample(offset: CGPoint(x: distance * (1-p), y: 0),
                      opacity: Float(0.25 + 0.75*p), decorations: p >= 0.8, finished: p >= 1)
    }

    public static func progress(elapsed: Double) -> CGFloat {
        let t = min(1, max(0, elapsed / duration))
        return CGFloat(t*t*(3-2*t))
    }
}
