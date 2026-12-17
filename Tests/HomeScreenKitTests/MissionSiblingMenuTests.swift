import AppKit
import Testing
@testable import HomeScreenKit
import HomeScreenModel

@MainActor @Suite struct MissionSiblingMenuTests {
    private func entry(_ name: String) -> BrowserEntry {
        BrowserEntry(url: URL(fileURLWithPath: "/Trips/\(name)", isDirectory: true), name: name, kind: .folder)
    }

    @Test func headerDoesNotReadParentsOnLayoutOrVisit() async throws {
        let bar = MissionNavigationBar()
        let current = BrowserLocation.folder(entry("Lake").url)
        let parent = BrowserLocation.folder(URL(fileURLWithPath: "/Trips", isDirectory: true))
        var requests = 0
        var visited: BrowserLocation?
        bar.siblingFolders = { _ in requests += 1; return [] }
        bar.onCommand = { if case .navigate(let place) = $0 { visited = place } }
        bar.frame = NSRect(x: 0, y: 0, width: 1200, height: 48)
        bar.update(history: BrowserHistory(start: current), sidebarVisible: false,
                   crumbs: [("Places", .places), ("Trips", parent), ("Lake", current)], filter: "")
        bar.layoutSubtreeIfNeeded()
        let buttons = bar.subviews.compactMap { $0 as? NSButton }.filter { !$0.isHidden }
        #expect(buttons.filter { $0.title == "›" }.map(\.toolTip) == ["Folders in Places", "Folders in Trips"])
        let name = try #require(buttons.first { $0.title == "Trips" })
        #expect(name.menu?.items.first?.title == "Open in New Tab")
        name.performClick(nil)
        await settle()
        #expect(visited == parent)
        #expect(requests == 0)
    }

    @Test func closeCancelsAndDropsLateReply() async {
        var reply: CheckedContinuation<[BrowserEntry], Never>?
        var cancelled = false
        let popup = MissionSiblingMenu(current: .places, load: {
            let entries = await withCheckedContinuation { reply = $0 }
            cancelled = Task.isCancelled
            return entries
        }, select: { _ in Issue.record("Unexpected selection") })
        await settle { reply != nil }
        popup.menuDidClose(popup.menu)
        reply?.resume(returning: [entry("Lake")])
        await settle()
        #expect(cancelled)
        #expect(popup.menu.items.map(\.title) == ["Loading…"])
    }

    @Test func groupLoadsOnDemandAndActionSurvivesCloseUntilInvalidation() async throws {
        let entries = (0..<32).map { entry("Trip \($0)") }
        var selected: BrowserLocation?
        let popup = MissionSiblingMenu(current: .folder(entries[30].url), load: { entries }, select: { selected = $0 })
        await settle { popup.menu.numberOfItems == 2 }
        let group = try #require(popup.menu.items.last?.submenu)
        #expect(group.numberOfItems == 0)
        popup.menuNeedsUpdate(group)
        #expect(group.items.map(\.title) == ["Trip 30", "Trip 31"])
        #expect(group.items.first?.state == .on)
        popup.menuDidClose(popup.menu)
        group.performActionForItem(at: 1)
        #expect(selected == .folder(entries[31].url))
        popup.invalidate()
        group.performActionForItem(at: 0)
        #expect(selected == .folder(entries[31].url))
    }
}
