import Foundation
import os

/// A finite scroll at a constant velocity. The renderer can advance only
/// through the document interval represented by its current immutable grid.
/// Time spent waiting for another interval is never replayed as travel.
public final class GridScrollMotion: Sendable {
    public struct Sample: Sendable, Equatable {
        public let top: CGFloat
        public let finished: Bool
    }
    private struct State {
        var sampled: Sample
        var time: Double?
        var receipt: (sample: Sample, time: Double)?
        var cancelled = false
        var blocked = false
    }

    public let from: CGFloat
    public let to: CGFloat
    private let velocity: CGFloat
    private let state: OSAllocatedUnfairLock<State>

    public init(from: CGFloat, to: CGFloat, duration: Double) {
        let origin = from.isFinite ? from : 0
        let target = to.isFinite ? to : origin
        self.from = origin
        self.to = target
        let rate = duration > 0 && duration.isFinite ? (target - origin) / duration : 0
        velocity = rate.isFinite ? rate : 0
        let finished = velocity == 0 || origin == target
        state = OSAllocatedUnfairLock(initialState: State(sampled: Sample(top: finished ? target : origin, finished: finished)))
    }

    public var current: Sample { state.withLock { $0.sampled } }
    public var latest: (sample: Sample, time: Double)? { state.withLock { $0.receipt } }

    public func wantsFrame(in coverage: ClosedRange<CGFloat>) -> Bool {
        state.withLock {
            !$0.cancelled && !$0.sampled.finished && coverage.contains($0.sampled.top) &&
                (to > from ? $0.sampled.top < coverage.upperBound : $0.sampled.top > coverage.lowerBound)
        }
    }

    /// A changed prepared grid must still contain the current top. A stale
    /// window cannot rewind scrolling or move into unprepared space.
    public func sample(at time: Double, in coverage: ClosedRange<CGFloat>) -> Sample? {
        state.withLock {
            guard coverage.contains($0.sampled.top) else { return nil }
            guard !$0.cancelled, !$0.sampled.finished, time.isFinite else { return $0.sampled }
            let dt = $0.blocked ? 0 : min(0.05, max(0, time - ($0.time ?? time)))
            $0.time = max($0.time ?? time, time)
            let proposed = $0.sampled.top + velocity * dt
            let top = to > from ? min(to, coverage.upperBound, proposed) :
                max(to, coverage.lowerBound, proposed)
            $0.blocked = top != to && (to > from ? top == coverage.upperBound : top == coverage.lowerBound)
            $0.sampled = Sample(top: top, finished: top == to)
            return $0.sampled
        }
    }

    /// Drawables can be dropped, presented out of order or retired after a
    /// gesture takes over. Only the owning flight accepts its newest receipt.
    public func record(_ sample: Sample, at time: Double) {
        guard time.isFinite, time > 0 else { return }
        state.withLock {
            guard !$0.cancelled, time > ($0.receipt?.time ?? 0) else { return }
            $0.receipt = (sample, time)
        }
    }

    /// Manual input resumes from the latest actually presented offset.
    @discardableResult public func cancel() -> CGFloat {
        state.withLock {
            $0.cancelled = true
            let top = $0.receipt?.sample.top ?? (velocity == 0 ? to : from)
            $0.sampled = Sample(top: top, finished: true)
            return top
        }
    }
}
