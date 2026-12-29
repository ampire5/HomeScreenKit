import AppKit
import Testing
@testable import HomeScreenKit

@MainActor @Suite struct FilePreviewTabsTests {
    @Test func eachFileTabRetainsItsOwnGridAppearance() throws {
        let source = FakeHomeSource()
        let home = HomeView(source: source)
        home.fileTabsEnabled = true
        let browser = home.browser
        browser.onTabPresentation = { [weak browser] mode in browser?.mediaPresentation = mode }
        home.openFileTab(at: .folder(URL(fileURLWithPath: "/Movies/One", isDirectory: true)))
        let first = try #require(home.selectedFileTabID)
        browser.cardSize = 312
        browser.gridDensity = .spacious
        browser.mediaPresentation = .strips
        home.openFileTab(at: .folder(URL(fileURLWithPath: "/Movies/Two", isDirectory: true)))
        let second = try #require(home.selectedFileTabID)
        browser.cardSize = 168
        browser.gridDensity = .compact
        browser.mediaPresentation = .sheets
        #expect(home.selectFileTab(first))
        #expect(browser.cardSize == 312 && browser.gridDensity == .spacious && browser.mediaPresentation == .strips)
        #expect(home.selectFileTab(second))
        #expect(browser.cardSize == 168 && browser.gridDensity == .compact && browser.mediaPresentation == .sheets)
        let data = try JSONEncoder().encode(home.fileTabSession())
        let session = try JSONDecoder().decode(FileTabSession.self, from: data)
        #expect(session.tabs.first { $0.id == first }?.appearance?.mode == .strips)
    }

    @Test func pinMovesBeforeOrdinaryTabsAndSurvivesRelaunch() throws {
        let source = FakeHomeSource()
        let home = HomeView(source: source)
        home.usesPreviewTabs = true
        home.fileTabsEnabled = true
        let first = try #require(home.selectedFileTabID)
        let folder = URL(fileURLWithPath: "/Movies/Two", isDirectory: true)
        home.openFileTab(at: .folder(folder))
        let second = try #require(home.selectedFileTabID)
        let host = try #require(home.previewTabs)
        let token = try #require(host.tabs.last?.id)
        host.toggleTabPin(token)
        #expect(home.selectedFileTabID == second)
        #expect(host.tabs.map(\.isPinned) == [true, false])
        #expect(!host.moveTab(token, from: host, gap: 2))
        host.closeTab(token)
        let session = try #require(home.fileTabSession())
        #expect(session.tabs.map(\.id) == [second, first])
        let data = try JSONEncoder().encode(session)
        let loaded = try JSONDecoder().decode(FileTabSession.self, from: data)
        #expect(loaded == session)
        #expect(loaded.pinsOnly?.tabs.map(\.id) == [second])

        let next = HomeView(source: source)
        next.usesPreviewTabs = true
        next.fileTabsEnabled = true
        next.browser.show(.source("recent"), selecting: nil)
        let before = source.listed.count
        next.addSavedPins(loaded)
        next.addSavedPins(loaded)
        #expect(next.browser.location == .source("recent"))
        #expect(source.listed.count == before)
        #expect(next.fileTabs.count == 2)
        #expect(next.selectFileTab(second))
        #expect(next.browser.location == .folder(folder))
        let restored = try #require(next.previewTabs)
        let id = try #require(restored.tabs.first?.id)
        restored.toggleTabPin(id)
        #expect(next.fileTabSession()?.pinsOnly == nil)
        restored.closeTab(id)
        #expect(next.selectedFileTabID != second)
    }

    @Test func oldSessionHasNoPins() throws {
        let id = UUID()
        let data = Data(#"{"version":1,"selectedID":"\#(id)","tabs":[{"id":"\#(id)"}]}"#.utf8)
        let session = try JSONDecoder().decode(FileTabSession.self, from: data)
        #expect(session.pinnedIDs.isEmpty)
        #expect(session.pinsOnly == nil)
    }
}
