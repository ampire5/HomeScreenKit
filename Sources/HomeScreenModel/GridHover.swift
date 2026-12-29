import Foundation

/// Input is coalesced by the host display link. A new card always starts at the center.
public struct GridHover: Sendable {
    public init() {}
    public private(set) var id: String?
    private var start: Double = 0
    private var target = CGPoint(x: 0.5, y: 0.5)
    private var animated = false

    public mutating func move(to id: String, position: CGPoint, animated: Bool, now: Double) -> Bool {
        guard position.x.isFinite, position.y.isFinite else { return false }
        guard self.id != id || position != target || self.animated != animated else { return false }
        if self.id != id { start = now }
        self.id = id
        target = position
        self.animated = animated
        return true
    }

    public var animation: (start: Double, target: CGPoint)? { animated ? (start, target) : nil }

    public func value(at time: Double) -> (position: CGPoint, amount: Float, animating: Bool) {
        let t = animated ? min(1, max(0, (time-start) / 0.15)) : 0
        let eased = 1 - (1-t)*(1-t)*(1-t)
        func anchor(_ x: CGFloat) -> CGFloat { 0.5 + (min(1, max(0, x)) - 0.5) * eased }
        return (CGPoint(x: anchor(target.x), y: anchor(target.y)), Float(eased), animated && t < 1)
    }
}
