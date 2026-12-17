import HomeScreenModel
import Testing

struct TabOverviewNavigationTests {
    private typealias Overview = TabOverviewNavigation<String>

    @Test func matchesAcrossFieldsAndRetainsStableOrder() {
        let ids = ["b", "c", "a"]
        let text = ["a": "Cover.jpg\nJune", "b": "Ｃｏｖｅｒ.jpg\nÅlesund", "c": "Other"]
        #expect(Overview.filtered(ids: ids, query: "cover") { text[$0] } == ["b", "a"])
        #expect(Overview.filtered(ids: ids, query: "  ALESUND\tcover ") { text[$0] } == ["b"])
        #expect(Overview.filtered(ids: ids, query: " \n") { _ in nil } == ids)
    }

    @Test func focusUsesIdentityAndMoveHandlesShortRows() {
        let ids = ["b", "a", "c", "d", "e"]
        #expect(Overview.focus(in: ids, keeping: "c", current: "b") == "c")
        #expect(Overview.focus(in: ids, keeping: "missing", current: "e") == "e")
        #expect(Overview.move(.down, from: "c", in: ids, columns: 3) == "e")
        #expect(Overview.move(.down, from: "e", in: ids, columns: 3) == "e")
    }

    @Test func validatesGapsBeforeReorderingWithinPinGroup() {
        let pins: Set = ["b", "c", "missing"]
        let ordered = Overview.grouped(["a", "b", "c", "d"], pinned: pins)
        #expect(ordered == ["b", "c", "a", "d"])
        #expect(Overview.canMove("a", toGap: 4, in: ordered, pinned: pins))
        #expect(Overview.moving("a", toGap: 4, in: ordered, pinned: pins) == ["b", "c", "d", "a"])
        #expect(!Overview.canMove("a", toGap: 1, in: ordered, pinned: pins))
        #expect(!Overview.canMove("a", toGap: 3, in: ordered, pinned: pins))
        #expect(!Overview.canMove("a", toGap: 5, in: ordered, pinned: pins))
    }
}
