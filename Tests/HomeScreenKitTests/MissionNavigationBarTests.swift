import AppKit
import Testing
@testable import HomeScreenKit
import HomeScreenModel

@MainActor @Suite struct MissionNavigationBarTests {
    @Test func breadcrumbsUseNaturalWidthsAndPrioritizeCurrentLocation() throws {
        let bar = MissionNavigationBar()
        bar.siblingFolders = { _ in [] }
        let current = BrowserLocation.folder(URL(fileURLWithPath: "/Trips/Lake", isDirectory: true))
        let title = "A very long folder title that should be entirely visible"
        let crumbs: [(String, BrowserLocation)] = [("Places", .places), (title, current)]
        bar.frame = NSRect(x: 0, y: 0, width: 1800, height: 48)
        bar.update(history: BrowserHistory(start: current), sidebarVisible: false, crumbs: crumbs, filter: "")
        bar.layoutSubtreeIfNeeded()
        let buttons = bar.subviews.compactMap { $0 as? NSButton }
        let final = try #require(buttons.first { $0.title == title })
        let ancestor = try #require(buttons.first { $0.title == "Places" })
        let font = try #require(final.font)
        let naturalWidth = (title as NSString).size(withAttributes: [.font: font]).width
        #expect(naturalWidth > 210)
        #expect(final.frame.width >= naturalWidth)
        #expect(!ancestor.isHidden)

        bar.frame.size.width = 650
        bar.needsLayout = true
        bar.layoutSubtreeIfNeeded()
        #expect(!final.isHidden)
        #expect(final.frame.width < naturalWidth)
        #expect(ancestor.isHidden)

        bar.frame.size.width = 1800
        bar.needsLayout = true
        bar.layoutSubtreeIfNeeded()
        #expect(final.frame.width >= naturalWidth)
        #expect(!ancestor.isHidden)
    }

    @Test func commandButtonsUseNeutralSymbolsWithoutPermanentBorders() throws {
        let bar = MissionNavigationBar()
        bar.frame = NSRect(x: 0, y: 0, width: 1200, height: 48)
        bar.update(history: BrowserHistory(start: .places), sidebarVisible: false, crumbs: [], filter: "")
        let buttons = bar.subviews.compactMap { $0 as? NSButton }
        let back = try #require(buttons.first { $0.toolTip == "Back" })
        let sidebar = try #require(buttons.first { $0.toolTip == "Toggle Sidebar" })
        #expect(!back.isEnabled)
        #expect(buttons.allSatisfy { !$0.isBordered && $0.contentTintColor == .labelColor })
        bar.updateSidebar(true)
        #expect(sidebar.contentTintColor == .labelColor)
        bar.updateSidebar(false)
        #expect(sidebar.contentTintColor == .labelColor)
    }
}
