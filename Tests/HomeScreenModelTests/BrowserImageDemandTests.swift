import Foundation
import HomeScreenModel
import Testing

@MainActor
struct BrowserImageDemandTests {
    @Test func ordersAndDeduplicatesWithinTheReportedViewport() {
        let demand = BrowserImageDemand()
        var delivered: [BrowserImageDemand.Request] = []
        demand.deliver = { delivered.append($0) }
        demand.update(
            ["missing", "b", "b", "a", "a", "c"], visible: 4, width: 120.2, coverWidth: 36.1,
            contains: { $0 != "missing" }
        )
        #expect(delivered.count == 1)
        #expect(demand.request.ids == ["b", "a", "c"])
        #expect(demand.visibleIDs == ["b", "a"])
        #expect(demand.request.width == 121)
        #expect(demand.request.coverWidth == 37)
        #expect(demand.contains("c"))
        #expect(!demand.contains("missing"))
    }

    @Test func capsReportedIDsAndWidthAndRejectsInvalidWidths() {
        let demand = BrowserImageDemand()
        let ids = (0..<800).map(String.init)
        var delivered = 0
        demand.deliver = { _ in delivered += 1 }
        demand.update(ids, visible: 800, width: .infinity, contains: { _ in true })
        #expect(delivered == 0)
        demand.update(ids, visible: 800, width: 9000, contains: { _ in true })
        #expect(delivered == 1)
        #expect(demand.visibleIDs == Array(ids.prefix(512)))
        #expect(demand.request.width == 4096)
        #expect(demand.request.coverWidth == 4096)
        #expect(!demand.contains(ids[512]))
    }

    @Test func onlyReissuesChangedOrInvalidatedDemandAndCancelsOnce() {
        let demand = BrowserImageDemand()
        var delivered: [BrowserImageDemand.Request] = []
        demand.deliver = { delivered.append($0) }
        func report(coverWidth: CGFloat) {
            demand.update(["a", "b"], visible: 1, width: 120, coverWidth: coverWidth, contains: { _ in true })
        }
        report(coverWidth: 40)
        report(coverWidth: 40)
        report(coverWidth: 41)
        demand.invalidate()
        #expect(demand.contains("a"))
        report(coverWidth: 41)
        demand.setSuspended(true)
        #expect(!demand.contains("a"))
        demand.clear()
        report(coverWidth: 41)
        #expect(delivered.map(\.ids) == [["a", "b"], ["a", "b"], ["a", "b"], []])
        #expect(demand.visibleIDs.isEmpty)
        #expect(demand.request.width == 120)
        #expect(demand.request.coverWidth == 41)
        demand.setSuspended(false)
        report(coverWidth: 41)
        #expect(demand.visibleIDs == ["a"])
        #expect(delivered.count == 5)
    }
}
