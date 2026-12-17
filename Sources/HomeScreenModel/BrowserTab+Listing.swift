import Foundation

extension BrowserTab {
    public struct ListingChange {
        public let input: BrowserListing
        public let verified: Bool
        public let firstComplete: Bool
        public let orderChanged: Bool
        public let requiresLayout: Bool
    }

    /// One subscription per logical tab. Presentation adapters decide when to
    /// install a snapshot and restore their scroll position.
    public func subscribe(from source: BrowserListingSource, recursive: Bool,
                          onChange: @escaping @MainActor (ListingChange) -> Void,
                          onFailure: @escaping @MainActor (Error) -> Void) {
        guard phase != .closed else { return }
        let location = collection.location
        listings.subscribe(from: source, at: location, recursive: recursive) { [weak self] input in
            guard let self, self.collection.location == location,
                  let change = self.receive(input, fromStream: true) else { return }
            onChange(change)
        } onCompletion: { [weak self] result in
            guard let self, self.collection.location == location, case .failure(let error) = result else { return }
            if self.collection.hasComplete {
                self.collection.listing?.isProvisional = false
                self.usingCachedListing = false
            } else {
                self.listingFailureReason = error.localizedDescription
            }
            onFailure(error)
        }
    }

    /// A verified cache hit needs no new arrangement. A local change of sort
    /// or filter must still arrange the same input.
    package func receive(_ input: BrowserListing, fromStream: Bool) -> ListingChange? {
        guard phase != .closed else { return nil }
        let previous = collection.listing
        let first = input.complete && !collection.hasComplete
        let verified = input.complete && !input.isProvisional && previous?.isProvisional == true
        let before = collection.shownSort
        let cached = usingCachedListing
        if fromStream && input.complete { usingCachedListing = false }
        let same = fromStream && input.complete && collection.hasComplete &&
            previous?.more == input.more && previous?.entries == input.entries
        if same && !verified && !cached { return nil }
        guard collection.accept(input) else { return nil }
        listingFailureReason = nil
        if first || verified { images.invalidate() }
        return ListingChange(input: input, verified: verified, firstComplete: first,
                             orderChanged: first && before != nil && before != collection.shownSort,
                             requiresLayout: !same)
    }

    public func resetListing(keepingFilter: Bool = false) {
        listingLifetime &+= 1
        listings.cancel()
        collection.reset(keepingFilter: keepingFilter)
        usingCachedListing = false
        listingFailureReason = nil
        listingEmptyHint = nil
        cards.resetSummaries()
        rememberViewport(nil, offset: 0)
    }

    /// Hosts without a native browser use the same subscription and ordering
    /// policy. The callback also runs for a status-only change.
    public func open(_ location: BrowserLocation, from source: BrowserListingSource,
                     recursive: Bool = false, sort: BrowserSort = .standard,
                     info: BrowserCollection.Options = .init(),
                     selecting: String? = nil, filter: BrowserFilter = BrowserFilter(),
                     selectionBookmark: BrowserSelection.Bookmark? = nil,
                     changed: @escaping @MainActor () -> Void) {
        guard phase != .closed else { return }
        if location != collection.location {
            collection.history.remember(selection: collection.selection.primaryID, scroll: CGFloat(scrollOffset), anchor: anchor)
            cards.resetPlace()
        }
        collection.history.go(to: location)
        let savedAnchor = collection.history.anchor(for: location)
        let savedScroll = collection.history.scroll(for: location) ?? 0
        resetListing()
        rememberViewport(savedAnchor, offset: Double(savedScroll))
        images.clear()
        collection.filter = filter
        collection.resumeSelection(selectionBookmark)
        collection.beginOrder(sort)
        let selectionIntent = collection.selectionIntent
        var preferred = selecting ?? collection.history.selection(for: location)
        let apply: @MainActor (ListingChange) -> Void = { [weak self] change in
            guard let self, self.phase != .closed else { return }
            guard change.requiresLayout, let order = self.collection.shownSort else { changed(); return }
            self.collection.submit(change.input, sort: order, info: info) { [weak self] snapshot in
                guard let self, self.phase != .closed, self.collection.location == location else { return }
                if self.collection.selectionIntent != selectionIntent { preferred = nil }
                self.collection.install(snapshot, selecting: preferred)
                if change.input.complete || preferred.flatMap(self.collection.index(of:)) != nil { preferred = nil }
                changed()
            }
        }
        subscribe(from: source, recursive: recursive, onChange: apply, onFailure: { _ in changed() })
        if let cache = listings.cachedListing(from: source, at: location, recursive: recursive) {
            usingCachedListing = true
            if let change = receive(cache, fromStream: false) { apply(change) }
        } else { changed() }
    }
}
