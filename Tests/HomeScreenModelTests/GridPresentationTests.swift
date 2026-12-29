import Foundation
import Testing
@testable import HomeScreenModel

@Suite struct GridPresentationTests {
    @Test func sampleLimitsAndEndpoints() {
        #expect([300, 420, 720, 1050].map { MediaPresentation.stripCount(width: CGFloat($0)) } == [3, 5, 7, 9])
        #expect(MediaPresentation.samples(count: 5, available: 9) == [0, 2, 4, 6, 8])
        #expect(MediaPresentation.samples(count: 9, available: 3) == [0, 1, 2])
        #expect(MediaPresentation.samples(count: 5, available: 0).isEmpty)
    }

    @Test func zoomKeepsPointerFraction() {
        let focus = GridFocus(frame: CGRect(x: 0, y: 200, width: 160, height: 100), pointerY: 225, scrollY: 175)
        #expect(focus.offset(for: CGRect(x: 0, y: 500, width: 320, height: 200)) == 500)
    }
}
