import Foundation
import HomeScreenModel
import Testing

@MainActor struct BrowserListingLoaderTests {
    @MainActor private final class Clips: BrowserListingSource {
        var requests: [String] = []
        func folders(in folder: URL) async throws -> [BrowserEntry] { [] }
        func list(_ location: BrowserLocation) -> AsyncThrowingStream<BrowserListing, Error> {
            requests.append("direct")
            return AsyncThrowingStream { $0.finish() }
        }
        func lastListing(for location: BrowserLocation) -> BrowserListing? {
            requests.append("cache")
            return BrowserListing(entries: [], complete: true)
        }
        func supportsRecursiveListing(in folder: URL) -> Bool { true }
        func listRecursively(in folder: URL) -> AsyncThrowingStream<BrowserListing, Error> {
            requests.append("recursive")
            let entry = BrowserEntry(url: folder.appendingPathComponent("clip.mov"), name: "clip.mov", kind: .file)
            return AsyncThrowingStream { output in
                output.yield(BrowserListing(entries: [entry], complete: true))
                output.finish()
            }
        }
    }

    @Test func standaloneHostOpensCachedThenRecursiveClips() async {
        let tab = BrowserTab()
        let provider = Clips()
        let location = BrowserLocation.folder(URL(fileURLWithPath: "/Media"))
        var states: [BrowserListingStatus.Phase] = []
        tab.open(location, from: provider) { states.append(tab.listingStatus.phase) }
        #expect(states == [.cached])
        tab.open(location, from: provider, recursive: true, info: .init(fileNoun: "clip")) {
            states.append(tab.listingStatus.phase)
        }
        await waitUntil { !tab.listings.isListing }
        #expect(states == [.cached, .loading, .complete])
        #expect(tab.collection.entries.map(\.name) == ["clip.mov"])
        tab.transition(to: .closed)
        tab.open(.places, from: provider) { Issue.record("closed tab reopened") }
        #expect(tab.collection.location == location)
    }

    @Test func historyRestoresAnchorAndRearrangesWithoutAnotherSubscription() async throws {
        let tab = BrowserTab()
        let provider = Clips()
        let first = BrowserLocation.folder(URL(fileURLWithPath: "/Media"))
        let second = BrowserLocation.folder(URL(fileURLWithPath: "/Other"))
        tab.open(first, from: provider, recursive: true) {}
        await waitUntil { !tab.listings.isListing }
        let entry = try #require(tab.collection.entries.first)
        let anchor = BrowserAnchor(id: entry.id, offset: 7, index: 0)
        tab.rememberViewport(anchor, offset: 43)
        tab.open(second, from: provider, recursive: true) {}
        await waitUntil { !tab.listings.isListing }
        let arrival = try #require(tab.navigate(.back, offset: 0))
        tab.open(arrival.location, from: provider, recursive: true, selecting: arrival.selection) {}
        await waitUntil { !tab.listings.isListing }
        #expect(tab.anchor == anchor && tab.scrollOffset == 43)
        #expect(tab.collection.selection.primaryID == entry.id)
        tab.rearrange(filter: BrowserFilter(text: "missing")) {}
        #expect(tab.collection.entries.isEmpty)
        tab.rearrange(sort: .name, filter: BrowserFilter()) {}
        #expect(tab.collection.entries.first?.id == entry.id)
        #expect(provider.requests == ["recursive", "recursive", "recursive"])
        let command = BrowserCardCommand(multiple: true, middle: false, command: false, shift: false, double: true)
        tab.collection.select(.clear)
        let accepted = tab.perform(command, id: entry.id, selectionChanged: { tab.transition(to: .parked) },
                                   open: { _, _ in Issue.record("opened after park") })
        #expect(!accepted)
    }

    @Test func aVideoHostCanListAndRequestPreviewsWithoutAView() async {
        let location = BrowserLocation.folder(URL(fileURLWithPath: "/Media"))
        let tab = BrowserTab(collection: BrowserCollection(start: location))
        let provider = Clips()
        let loader = tab.listings
        #expect(loader.cachedListing(from: provider, at: location, recursive: false) != nil)
        #expect(loader.cachedListing(from: provider, at: location, recursive: true) == nil)
        var requests: [BrowserImageDemand.Request] = []
        tab.images.deliver = { requests.append($0) }
        loader.subscribe(from: provider, at: location, recursive: true) { [weak tab] input in
            guard let tab, tab.collection.accept(input) else { return }
            tab.collection.submit(input, sort: .standard, info: .init(fileNoun: "clip")) { [weak tab] snapshot in
                guard let tab, let entry = snapshot.entries.first else { return }
                tab.collection.install(snapshot)
                tab.requestImages([entry.id], visible: 1, width: 256)
            }
        } onCompletion: { result in
            if case .failure(let error) = result { Issue.record(error) }
        }
        await waitUntil { !loader.isListing }
        #expect(provider.requests == ["cache", "recursive"])
        #expect(tab.collection.entries.first?.name == "clip.mov")
        #expect(requests.first?.ids == tab.collection.entries.map { $0.id })
        tab.transition(to: .closed)
        #expect(requests.last?.ids == [])
    }

    private enum ListingError: Error, Equatable { case unreadable }

    @Test func completeListingDoesNotEndAnOpenStream() async {
        let loader = BrowserListingLoader()
        let input = AsyncThrowingStream<BrowserListing, Error>.makeStream()
        var received: [Bool] = []
        var ended = false
        loader.subscribe(to: input.stream) { listing in
            received.append(listing.complete)
        } onCompletion: { result in
            #expect(!loader.isListing)
            if case .failure(let error) = result { Issue.record(error) }
            ended = true
        }

        input.continuation.yield(BrowserListing(entries: [], complete: false))
        input.continuation.yield(BrowserListing(entries: [], complete: true))
        await waitUntil { received.count == 2 }
        #expect(received == [false, true])
        #expect(loader.isListing)
        #expect(!ended)

        input.continuation.finish()
        await waitUntil { ended }
        #expect(ended)
        #expect(!loader.isListing)
    }

    @Test func replacementInARunningCallbackSuppressesBufferedValuesAndFailure() async {
        let loader = BrowserListingLoader()
        let superseded = AsyncThrowingStream<BrowserListing, Error>.makeStream()
        let current = AsyncThrowingStream<BrowserListing, Error>.makeStream()
        var supersededCount = 0
        var supersededEnded = false
        var currentCount = 0
        var currentFailure: ListingError?
        loader.subscribe(to: superseded.stream) { listing in
            supersededCount += 1
            if !listing.complete {
                loader.subscribe(to: current.stream) { _ in
                    currentCount += 1
                } onCompletion: { result in
                    if case .failure(let error) = result { currentFailure = error as? ListingError }
                }
            }
        } onCompletion: { _ in
            supersededEnded = true
        }

        superseded.continuation.yield(BrowserListing(entries: [], complete: false))
        superseded.continuation.yield(BrowserListing(entries: [], complete: true))
        superseded.continuation.finish(throwing: ListingError.unreadable)
        current.continuation.yield(BrowserListing(entries: [], complete: false))
        current.continuation.finish(throwing: ListingError.unreadable)

        await waitUntil { currentFailure != nil }
        #expect(supersededCount == 1)
        #expect(!supersededEnded)
        #expect(currentCount == 1)
        #expect(currentFailure == .unreadable)
        #expect(!loader.isListing)
    }

    @Test func cancelStopsTheProducerAndSuppressesCompletion() async {
        let loader = BrowserListingLoader()
        let input = AsyncThrowingStream<BrowserListing, Error>.makeStream()
        let cancellation = AsyncStream<Bool>.makeStream()
        input.continuation.onTermination = { termination in
            if case .cancelled = termination { cancellation.continuation.yield(true) }
            cancellation.continuation.finish()
        }
        var received = false
        var producerCancelled = false
        let observation = Task {
            for await event in cancellation.stream { producerCancelled = event }
        }
        loader.subscribe(to: input.stream) { _ in
            received = true
        } onCompletion: { _ in
            Issue.record("Cancellation delivered a terminal callback")
        }

        input.continuation.yield(BrowserListing(entries: [], complete: false))
        await waitUntil { received }
        #expect(received)

        loader.cancel()
        #expect(!loader.isListing)
        await waitUntil { producerCancelled }
        #expect(producerCancelled)
        observation.cancel()
    }

    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(2)
        while !condition() && ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}
