import Foundation
import Testing
@testable import HomeScreenModel

@Suite struct SidebarPresentationTests {
    @Test func separatesSourcesAndKeepsCurrentRootAndAncestorInDisplayCoordinates() throws {
        let volume = URL(fileURLWithPath: "/Fixture", isDirectory: true)
        let parent = volume.appendingPathComponent("Parent", isDirectory: true)
        let child = parent.appendingPathComponent("Child", isDirectory: true)
        let source = HomeSidebarRow(id: "recent", title: "Recent", symbol: "clock", location: .source("recent"))
        let place = folderRow(volume)
        var tree = SidebarTree(sections: [
            .init(id: "sources", title: "Sources", rows: [source]),
            .init(id: "places", title: "Places", rows: [place]),
            .favorites([place]),
        ])
        tree.options.compactChains = false
        let preferredRoot = try #require(tree.root(at: 5))
        _ = tree.follow(.folder(child), preferredRoot: preferredRoot)
        tree.setChildren([BrowserEntry(url: parent, name: "Parent", kind: .folder)], of: volume)
        tree.setChildren([BrowserEntry(url: child, name: "Child", kind: .folder)], of: parent)

        let unfiltered = SidebarPresentation(tree: tree)
        let snapshot = SidebarPresentation(tree: tree, searchEnabled: true)
        #expect(unfiltered.rows(start: 0, count: 2).map(\.kind) == [.section, .source])
        #expect(snapshot.sourceRows == [source])
        #expect(snapshot.count == unfiltered.count - 2)
        let current = try #require(snapshot.currentLine)
        let ancestorRows = snapshot.ancestors(of: current)
        #expect(ancestorRows.map(\.name) == ["Parent", "Fixture"])
        #expect(ancestorRows.map { snapshot.root(at: $0.index) } == [preferredRoot, preferredRoot])
        #expect(snapshot.root(at: current) == preferredRoot)
        #expect(snapshot.rows(start: current, count: 1).first?.isCurrent == true)
        #expect(snapshot.move(.left, from: current) == .select(ancestorRows[0].index))

        guard case .row(let row, depth: 2, expanded: _, loading: _)? = snapshot.line(at: current) else {
            Issue.record("Expected the current folder's original row")
            return
        }
        #expect(row.location == .folder(child))
    }

    @Test func keyboardTraversalSkipsSourceRowsMovedToThePicker() {
        let first = folderRow(URL(fileURLWithPath: "/First", isDirectory: true))
        let second = folderRow(URL(fileURLWithPath: "/Second", isDirectory: true))
        let source = HomeSidebarRow(id: "recent", title: "Recent", symbol: "clock", location: .source("recent"))
        let tree = SidebarTree(sections: [
            .init(id: "mixed", title: "Browse", rows: [first, source, second]),
        ])
        let snapshot = SidebarPresentation(tree: tree, searchEnabled: true)

        #expect(snapshot.rows(start: 0, count: 10).map(\.name) == ["Browse", "First", "Second"])
        #expect(snapshot.move(.down, from: 1) == .select(2))
        #expect(snapshot.move(.up, from: 2) == .select(1))
        #expect(snapshot.move(.open, from: 2) == .open(second.location))
    }

    @Test func collapsedBranchesStillSupplyStartRootsAndSearchableFolders() {
        let root = URL(fileURLWithPath: "/Search Fixture", isDirectory: true)
        let folder2 = root.appendingPathComponent("Folder 2", isDirectory: true)
        let folder10 = root.appendingPathComponent("Folder 10", isDirectory: true)
        let place = folderRow(root)
        var tree = SidebarTree(sections: [
            .init(id: "places", title: "Places", rows: [place]),
            .favorites([place]),
        ])
        tree.setChildren([folder10, folder2].map {
            BrowserEntry(url: $0, name: $0.lastPathComponent, kind: .folder)
        }, of: root)
        tree.toggleSection("places")
        tree.toggleSection(HomeSidebarSection.favoritesID)

        let snapshot = SidebarPresentation(tree: tree, searchEnabled: true)
        #expect(snapshot.rows(start: 0, count: 10).map(\.kind) == [.section, .section])
        #expect(snapshot.startRoots.places == [place])
        #expect(snapshot.startRoots.favorites == [place])
        #expect(snapshot.searchFolders("folder", order: .name) == [folder2, folder10])
        #expect(snapshot.searchFolders("folder", order: .name, ascending: false) == [folder10, folder2])
    }

    @Test func boundedRowsClampWithoutOverflowAndAncestorsRejectInvalidIndices() {
        let roots = (0..<600).map {
            folderRow(URL(fileURLWithPath: "/Fixture \($0)", isDirectory: true))
        }
        let tree = SidebarTree(sections: [.init(id: "places", title: nil, rows: roots)])
        let snapshot = SidebarPresentation(tree: tree)

        let first = snapshot.rows(start: Int.min, count: Int.max)
        #expect(first.count == 512)
        #expect(first.first?.index == 0)
        #expect(first.last?.index == 511)
        #expect(snapshot.rows(start: 599, count: Int.max).map(\.index) == [599])
        #expect(snapshot.rows(start: Int.max, count: Int.max).isEmpty)
        #expect(snapshot.rows(start: 0, count: Int.min).isEmpty)
        #expect(snapshot.ancestors(of: -1).isEmpty)
        #expect(snapshot.ancestors(of: Int.max).isEmpty)
        #expect(snapshot.line(at: Int.max) == nil)
        #expect(snapshot.root(at: Int.max) == nil)
    }

    private func folderRow(_ url: URL) -> HomeSidebarRow {
        HomeSidebarRow(id: url.path, title: url.lastPathComponent, symbol: "folder",
                       location: .folder(url), expandable: true)
    }
}
