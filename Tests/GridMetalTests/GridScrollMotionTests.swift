import Foundation
import GridMetal
import Testing

struct GridScrollMotionTests {
    @Test func forwardAndBackward() {
        for (from, to) in [(CGFloat(0), CGFloat(100)), (CGFloat(100), CGFloat(0))] {
            let motion = GridScrollMotion(from: from, to: to, duration: 0.2)
            #expect(motion.sample(at: 1, in: 0...100)?.top == from)
            #expect(abs(motion.sample(at: 1.04, in: 0...100)!.top - (from + (to-from)*0.2)) < 0.001)
            for tick in 2...6 {
                _ = motion.sample(at: 1 + Double(tick)*0.04, in: 0...100)
            }
            #expect(motion.current.top == to)
            #expect(motion.current.finished)
            #expect(!motion.wantsFrame(in: 0...100))
        }
    }

    @Test func coverageStarvationAndResume() {
        let motion = GridScrollMotion(from: 0, to: 100, duration: 0.2)
        _ = motion.sample(at: 1, in: 0...20)
        #expect(motion.sample(at: 1.05, in: 0...20)?.top == 20)
        #expect(!motion.wantsFrame(in: 0...20))
        #expect(motion.sample(at: 20, in: 0...10) == nil)
        #expect(motion.sample(at: 21, in: 10...60)?.top == 20)
        #expect(abs(motion.sample(at: 21.02, in: 10...60)!.top - 30) < 0.001)
    }

    @Test func cancelledFlightDiscardsLateOrOlderReceipts() {
        let motion = GridScrollMotion(from: 0, to: 100, duration: 0.2)
        let initial = motion.sample(at: 1, in: 0...100)!
        let confirmed = motion.sample(at: 1.04, in: 0...100)!
        motion.record(confirmed, at: 1.05)
        motion.record(initial, at: 1.03)
        _ = motion.sample(at: 1.08, in: 0...100)
        #expect(motion.cancel() == confirmed.top)
        motion.record(initial, at: 1.09)
        #expect(motion.latest?.sample == confirmed)
        #expect(motion.current.finished)
        #expect(!motion.wantsFrame(in: 0...100))
    }

    @Test func droppedTerminalSampleDoesNotMoveInputOrigin() {
        let motion = GridScrollMotion(from: 0, to: 10, duration: 0.02)
        _ = motion.sample(at: 1, in: 0...10)
        #expect(motion.sample(at: 1.04, in: 0...10)?.finished == true)
        #expect(motion.cancel() == 0)
    }

    @Test func degeneratePathsTerminate() {
        let empty = GridScrollMotion(from: 5, to: 5, duration: 1)
        #expect(empty.current.finished)
        for duration in [0.0, -1, .infinity, .nan] {
            let motion = GridScrollMotion(from: 1, to: 5, duration: duration)
            #expect(!motion.wantsFrame(in: 0...10))
        }
        #expect(GridScrollMotion(from: .nan, to: .infinity, duration: 1).current.finished)
    }
}
