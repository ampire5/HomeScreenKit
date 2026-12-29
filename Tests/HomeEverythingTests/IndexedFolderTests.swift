import Foundation
import EverythingCore
import Testing
@testable import HomeEverything

struct IndexedFolderTests {
    @Test func sizeIsSortedByTheIndex() {
        for direction in [false, true] {
            #expect(IndexedFolderSearch.sort(.size, ascending: direction) == SearchSort(field: "size", ascending: direction))
        }
    }

    @Test func resolvesOnlyMappedFoldersOnConnectedShares() {
        let mapped = PathMapping(windowsRoot: "X:", shareURL: "smb://example.test/photos", mountPath: "/old")
        let nested = PathMapping(windowsRoot: "X:\\Other", shareURL: "smb://example.test/other", mountPath: "/old2")
        let folder = SearchResult(type: "folder", name: "Winter", path: "X:\\Trips", size: 24000)
        let source = [folder, folder, SearchResult(type: "file", name: "a.jpg", path: "X:\\Trips"),
                      SearchResult(type: "folder", name: "New", path: "X:\\Other"),
                      SearchResult(type: "folder", name: "..", path: "X:\\Trips"),
                      SearchResult(type: "folder", name: "Wrong", path: "Z:\\Trips")]
        let urls = IndexedFolderSearch.resolve(source, mappings: [mapped, nested],
                                               shares: [("/Volumes/Connected", "smb://example.test/photos")])
        #expect(urls.first?.bytes == 24000)
        #expect(urls.map(\.url.path) == ["/Volumes/Connected/Trips/Winter"])
        #expect(IndexedFolderSearch.resolve(source, mappings: [mapped], shares: []).isEmpty)
    }

    @Test func whitespaceDoesNotStartASearch() async throws {
        let results = try await IndexedFolderSearch.folders("   ", .size, false)
        #expect(results.isEmpty)
    }
}
