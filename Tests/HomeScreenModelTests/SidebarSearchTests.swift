import Foundation
import Testing
@testable import HomeScreenModel

@MainActor @Suite struct SidebarSearchTests {
    @Test func indexedSizeOrderReachesTheProvider() async {
        let lookup = ControlledLookup()
        let search = makeSearch(lookup)
        search.submit("folder", scope: .indexed, requestID: 4, order: "size", ascending: false)
        let call = await lookup.next()
        #expect(call.field == .size)
        #expect(!call.ascending)
        call.result.resume(returning: [])
        await search.task?.value
    }

    @Test func localResultsRespectRequestedOrder() async {
        let root = URL(fileURLWithPath: "/Library", isDirectory: true)
        let first = root.appendingPathComponent("Folder 2", isDirectory: true)
        let last = root.appendingPathComponent("Folder 10", isDirectory: true)
        var tree = SidebarTree(sections: [.init(id: "places", title: nil, rows: [
            .init(id: root.path, title: "Library", symbol: "folder", location: .folder(root), expandable: true)
        ])])
        tree.setChildren([last, first].map { BrowserEntry(url: $0, name: $0.lastPathComponent, kind: .folder) }, of: root)
        let search = SidebarSearch(presentation: { SidebarPresentation(tree: tree) }, indexedLookup: { _, _, _ in
            Issue.record("Local search called the indexed lookup")
            return []
        }, debounce: { _ in }, didChange: {})

        search.submit("Folder", scope: .local, requestID: 1, order: "name", ascending: true)
        await search.task?.value
        #expect(search.matches == [first, last])
        #expect(search.requestID == 1)
        #expect(!search.isBusy)
    }

    @Test func supersededResultCannotReplaceNewerResultWithTheSameRequestID() async {
        let lookup = ControlledLookup()
        let search = makeSearch(lookup)
        search.submit("first", scope: .indexed, requestID: 1, order: nil, ascending: true)
        let first = search.task
        let oldLookup = await lookup.next()
        search.submit("second", scope: .indexed, requestID: 1, order: "date", ascending: false)
        let newLookup = await lookup.next()

        #expect(newLookup.field == .dateModified)
        #expect(!newLookup.ascending)
        let urls = (0..<101).map { URL(fileURLWithPath: "/Result/\($0)") }
        newLookup.result.resume(returning: urls)
        await search.task?.value
        oldLookup.result.resume(returning: [URL(fileURLWithPath: "/Old")])
        await first?.value

        #expect(search.query == "second")
        #expect(search.matches == Array(urls.prefix(100)))
        #expect(!search.isBusy)
    }

    @Test func parkingRestartsPendingSearchAndKeepsCompletedResults() async {
        let lookup = ControlledLookup()
        let search = makeSearch(lookup)
        search.submit("parked", scope: .indexed, requestID: 5, order: "path", ascending: true)
        let cancelled = search.task
        let beforePause = await lookup.next()
        search.setPaused(true)
        #expect(!search.isBusy)
        #expect(search.requestID == 5)
        beforePause.result.resume(throwing: CancellationError())
        await cancelled?.value
        #expect(!search.hasIssue)

        search.setPaused(false)
        let afterResume = await lookup.next()
        #expect(afterResume.query == "parked")
        #expect(afterResume.field == .path)
        let match = URL(fileURLWithPath: "/Match")
        afterResume.result.resume(returning: [match])
        await search.task?.value

        search.setPaused(true)
        search.setPaused(false)
        #expect(search.matches == [match])
        #expect(!search.isBusy)
    }

    private func makeSearch(_ lookup: ControlledLookup) -> SidebarSearch {
        SidebarSearch(presentation: { nil }, indexedLookup: lookup.search, debounce: { _ in }, didChange: {})
    }

    @MainActor private final class ControlledLookup {
        struct Call {
            let query: String
            let field: SidebarSearch.IndexedSortField
            let ascending: Bool
            let result: CheckedContinuation<[URL], any Error>
        }

        private let calls = AsyncStream.makeStream(of: Call.self)
        private var iterator: AsyncStream<Call>.Iterator

        init() {
            iterator = calls.stream.makeAsyncIterator()
        }

        func search(_ query: String, _ field: SidebarSearch.IndexedSortField, _ ascending: Bool) async throws -> [URL] {
            try await withCheckedThrowingContinuation { result in
                calls.continuation.yield(Call(query: query, field: field, ascending: ascending, result: result))
            }
        }

        func next() async -> Call {
            var active = iterator
            let call = await active.next(isolation: MainActor.shared)!
            iterator = active
            return call
        }
    }
}
