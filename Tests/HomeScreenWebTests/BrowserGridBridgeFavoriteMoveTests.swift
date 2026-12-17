import Foundation
import HomeScreenModel
import HomeScreenWeb
import Testing

@MainActor struct BrowserGridBridgeFavoriteMoveTests {
    @Test func resolvesFavoritesOnlyAgainstTheDisplayedRevisionAndIdentities() throws {
        let folders = ["Alpha", "Beta", "Gamma"].map { URL(fileURLWithPath: "/" + $0, isDirectory: true) }
        let rows = folders.map {
            HomeSidebarRow(id: $0.absoluteString, title: $0.lastPathComponent, symbol: "folder", location: .folder($0))
        }
        let tab = BrowserTab(collection: BrowserCollection(start: .places))
        tab.sidebar.setSections([
            HomeSidebarSection(id: "places", title: nil, rows: [rows[0]]),
            .favorites(rows)
        ], at: .places)
        let grid = BrowserGridBridge(tab: tab, images: BrowserImageStore())
        let range = try #require(grid.sidebarRange(["rev": 7, "start": 0, "count": 5], revision: 7))
        let visible = try #require(range["rows"] as? [[String: Any]])
        #expect(visible[0]["favoriteID"] == nil)
        #expect(visible[1]["favoriteHeading"] as? Bool == true)
        let identities = try visible[2...4].map { try #require($0["favoriteID"] as? String) }
        #expect(Set(identities).count == 3)
        #expect(identities.allSatisfy { !$0.contains("/") })

        var message: [String: Any] = [
            "action": "moveFavorite", "rev": 7, "i": 2, "favoriteID": identities[0],
            "anchor": 4, "anchorID": identities[2], "after": false
        ]
        let move = try #require(grid.sidebarFavoriteMove(message, revision: 7))
        #expect(move.folder == folders[0])
        #expect(move.before == folders[2])
        #expect(grid.sidebarFavoriteMove(message, revision: 8) == nil)

        message["after"] = true
        let append = try #require(grid.sidebarFavoriteMove(message, revision: 7))
        #expect(append.before == nil)
        message["anchorID"] = identities[1]
        #expect(grid.sidebarFavoriteMove(message, revision: 7) == nil)
        message["anchor"] = 3
        message["after"] = false
        #expect(grid.sidebarFavoriteMove(message, revision: 7) == nil)
        message["after"] = true
        message["i"] = 0
        #expect(grid.sidebarFavoriteMove(message, revision: 7) == nil)

        message["i"] = 2
        tab.transition(to: .parked)
        #expect(grid.sidebarFavoriteMove(message, revision: 7) == nil)
    }
}
