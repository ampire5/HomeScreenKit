import Foundation
import Testing
@testable import HomeScreenModel

@Suite struct SidebarFolderMatchesTests {
    @Test func searchIncludesLoadedChildrenUnderCollapsedBranchesAndRespectsScope() {
        let archive = URL(fileURLWithPath: "/LibraryA", isDirectory: true)
        let other = URL(fileURLWithPath: "/LibraryB", isDirectory: true)
        let season = archive.appendingPathComponent("Winter", isDirectory: true)
        let photos = season.appendingPathComponent("Café", isDirectory: true)
        let secondCafe = other.appendingPathComponent("Café", isDirectory: true)
        var tree = SidebarTree(sections: [.init(id: "places", title: nil, rows: [archive, other].map { url in
            .init(id: url.path, title: url.lastPathComponent, symbol: "folder", location: .folder(url), expandable: true)
        })])
        tree.setChildren([BrowserEntry(url: season, name: "Winter", kind: .folder)], of: archive)
        tree.setChildren([BrowserEntry(url: photos, name: "Café", kind: .folder)], of: season)
        tree.setChildren([BrowserEntry(url: secondCafe, name: "Café", kind: .folder)], of: other)

        #expect(tree.findFolders("CAFE Winter", under: [archive], limit: 100).map(\.row.location) == [.folder(photos)])
        #expect(tree.findFolders("café", under: [other], limit: 100).map(\.row.location) == [.folder(secondCafe)])
        #expect(tree.lines.count == 2)
        #expect(tree.loadingPaths.isEmpty)
    }

    @Test func explicitOrdersSelectTheBestMatchesBeforeTheLimit() {
        let root = URL(fileURLWithPath: "/Search Fixture", isDirectory: true)
        let parent2 = root.appendingPathComponent("Parent 2", isDirectory: true)
        let parent10 = root.appendingPathComponent("Parent 10", isDirectory: true)
        let first = parent2.appendingPathComponent("Folder 2", isDirectory: true)
        let second = parent2.appendingPathComponent("Folder 20", isDirectory: true)
        let third = parent10.appendingPathComponent("Folder 1", isDirectory: true)
        var tree = SidebarTree(sections: [.init(id: "places", title: nil, rows: [
            .init(id: root.path, title: "Root", symbol: "folder", location: .folder(root), expandable: true),
        ])])
        func folders(_ urls: [URL]) -> [BrowserEntry] {
            urls.map { BrowserEntry(url: $0, name: $0.lastPathComponent, kind: .folder) }
        }
        tree.setChildren(folders([parent10, parent2]), of: root)
        tree.setChildren(folders([second, first]), of: parent2)
        tree.setChildren(folders([third]), of: parent10)

        #expect(tree.findFolders("folder", under: [], limit: 2, order: .name).map(\.row.location)
                == [.folder(third), .folder(first)])
        #expect(tree.findFolders("folder", under: [], limit: 2, order: .name, ascending: false).map(\.row.location)
                == [.folder(second), .folder(first)])
        #expect(tree.findFolders("folder", under: [], limit: 2, order: .path).map(\.row.location)
                == [.folder(first), .folder(second)])
        #expect(tree.findFolders("folder", under: [], limit: 2, order: .path, ascending: false).map(\.row.location)
                == [.folder(third), .folder(second)])
    }

    @Test func boundedResultsPreferFolderNamesAndKeepFinderOrder() {
        let root = URL(fileURLWithPath: "/Projects", isDirectory: true)
        let folders = [200, 10, 2, 1].map { root.appendingPathComponent("Project \($0)", isDirectory: true) }
        let file = root.appendingPathComponent("Project 0.jpg")
        let pathMatch = root.appendingPathComponent("000", isDirectory: true)
        var tree = SidebarTree(sections: [.init(id: "places", title: nil, rows: [
            .init(id: root.path, title: "Library", symbol: "folder", location: .folder(root), expandable: true),
        ])])
        tree.setChildren((folders + [pathMatch]).map { BrowserEntry(url: $0, name: $0.lastPathComponent, kind: .folder) }
            + [BrowserEntry(url: file, name: file.lastPathComponent, kind: .file)], of: root)
        let matches = tree.findFolders("project", under: [root], limit: 2)
        #expect(matches.map(\.row.title) == ["Project 1", "Project 2"])
    }
}
