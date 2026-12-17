import Foundation
import HomeScreenModel
import HomeScreenWeb
import Testing

@MainActor struct BrowserGridBridgeSidebarActionTests {
    private let folder = URL(fileURLWithPath: "/Media", isDirectory: true)
    private let archive = URL(fileURLWithPath: "/Archived.zip")
    private let offline = URL(fileURLWithPath: "/Offline", isDirectory: true)

    private func bridge() -> BrowserGridBridge {
        let tab = BrowserTab(collection: BrowserCollection(start: .places))
        let media = HomeSidebarRow(id: "media", title: "Media", symbol: "folder",
                                   location: .folder(folder), expandable: true)
        let archived = HomeSidebarRow(id: "archive", title: "Archived", symbol: "doc.zipper",
                                      location: .folder(archive))
        let disconnected = HomeSidebarRow(id: "offline", title: "Offline", symbol: "folder",
                                          location: .folder(offline), expandable: true, isDimmed: true)
        tab.sidebar.setSections([
            HomeSidebarSection(id: "places", title: nil, rows: [media, archived]),
            .favorites([disconnected])
        ], at: .places)
        return BrowserGridBridge(tab: tab, images: BrowserImageStore())
    }

    @Test func resolvesCurrentTreeRowsAndRespectsTheirCapabilities() throws {
        let grid = bridge()
        let root = try #require(grid.tab.sidebar.presentation.root(at: 0))
        func send(_ action: String, _ index: Int, rev: Int = 7) -> SidebarNavigation.Destination? {
            grid.sidebarAction(["action": action, "i": index, "rev": rev], revision: 7)
        }

        #expect(send("open", 0) == .here(.folder(folder), root))
        #expect(send("newTab", 0) == .newTab(folder))
        #expect(send("open", 0, rev: 6) == nil)
        #expect(send("open", -1) == nil)
        #expect(send("newTab", 1) == nil)
        #expect(send("toggle", 1) == nil)
        #expect(grid.tab.sidebar.presentation.rows(start: 1, count: 1).first?.isExpanded == false)
        #expect(send("open", 3) == nil)
        #expect(send("newTab", 3) == nil)

        #expect(send("toggle", 0) == nil)
        #expect(grid.tab.sidebar.presentation.rows(start: 0, count: 1).first?.isExpanded == true)
        #expect(send("fold", -1, rev: 6) == nil)
        #expect(grid.tab.sidebar.presentation.rows(start: 0, count: 1).first?.isExpanded == true)
        #expect(send("fold", -1) == nil)
        #expect(grid.tab.sidebar.presentation.rows(start: 0, count: 1).first?.isExpanded == false)

        grid.tab.transition(to: .parked)
        #expect(send("open", 0) == nil)
    }

    @Test func searchCommandsUseOnlyCurrentMatchIndices() {
        let grid = bridge()
        let results = [URL(fileURLWithPath: "/Search/Match", isDirectory: true)]
        func send(_ action: String, _ index: Int, results: [URL]) -> SidebarNavigation.Destination? {
            grid.sidebarAction(["action": action, "i": index, "rev": 7], revision: 7, searchResults: results)
        }

        #expect(send("open", 0, results: results) == .here(.folder(results[0]), nil))
        #expect(send("newTab", 0, results: results) == .newTab(results[0]))
        #expect(send("open", 0, results: []) == nil)
        #expect(send("newTab", 1, results: results) == nil)
        #expect(send("toggle", 0, results: results) == nil)
        #expect(grid.tab.sidebar.presentation.rows(start: 0, count: 1).first?.isExpanded == false)
        grid.tab.sidebar.expand(folder)
        #expect(send("fold", 0, results: results) == nil)
        #expect(grid.tab.sidebar.presentation.rows(start: 0, count: 1).first?.isExpanded == true)
    }
}
