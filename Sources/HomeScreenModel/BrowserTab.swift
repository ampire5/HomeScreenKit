import Foundation

/// Listing feedback shared by presentations of the same tab.
public struct BrowserListingStatus: Equatable, Sendable {
    public enum Phase: String, Sendable {
        case loading, partial, cached, complete
        case failed = "error"
    }

    public let phase: Phase
    public let failureReason: String?
    public let emptyMessage: String?
    /// The current listing is still expected to deliver more names.
    public let isWaiting: Bool
}

/// One logical browser per host tab, independent of window and renderer lifetime.
@MainActor public final class BrowserTab {
    public enum Phase: Equatable {
        case visible
        /// A sibling tab or overview covers the browser. The renderer may retain its window.
        case parked
        /// A different surface (for example a media viewer) owns the tab.
        case hidden
        case closed
    }

    public let collection: BrowserCollection
    public let sidebar: SidebarNavigation
    public let listings = BrowserListingLoader()
    public let images = BrowserImageDemand()
    public let cards = BrowserCardState()
    public private(set) var phase: Phase = .visible
    public private(set) var revision: UInt64 = 0
    public private(set) var anchor: BrowserAnchor?
    public private(set) var scrollOffset: Double = 0

    var listingLifetime: UInt64 = 0
    package var usingCachedListing = false
    package var listingFailureReason: String?
    package var listingEmptyHint: String?

    public var listingStatus: BrowserListingStatus {
        let listing = collection.listing
        let phase: BrowserListingStatus.Phase
        if listingFailureReason != nil {
            phase = .failed
        } else if let listing {
            if usingCachedListing || listing.isProvisional {
                phase = .cached
            } else {
                phase = listing.complete ? .complete : .partial
            }
        } else {
            phase = .loading
        }
        let isWaiting = self.phase != .closed && phase != .failed && (listing == nil || listing?.more == true)
        let emptyMessage: String? = if phase == .complete, !isWaiting, collection.entries.isEmpty {
            collection.filter.isActive ? "No matching items" : listingEmptyHint
        } else {
            nil
        }
        return BrowserListingStatus(phase: phase, failureReason: listingFailureReason,
                                    emptyMessage: emptyMessage, isWaiting: isWaiting)
    }

    public init(collection: BrowserCollection = BrowserCollection(), sidebar: SidebarNavigation = SidebarNavigation()) {
        self.collection = collection
        self.sidebar = sidebar
    }

    public enum Move { case back, forward, up(parent: BrowserLocation) }
    public struct Arrival {
        public let location: BrowserLocation
        public let selection: String?
        public let scroll: CGFloat?
    }

    /// Record the old viewport before changing history. The host resolves volume roots
    /// and applies the returned selection and scroll once its listing arrives.
    public func navigate(_ move: Move, offset: CGFloat) -> Arrival? {
        guard phase != .closed, offset.isFinite else { return nil }
        if case .up = move { guard case .folder = collection.location else { return nil } }
        collection.history.remember(selection: collection.selection.primaryID, scroll: offset, anchor: anchor)
        switch move {
        case .back: guard collection.history.back() else { return nil }
        case .forward: guard collection.history.forward() else { return nil }
        case .up(let parent):
            let selection = collection.history.up(parent: parent)
            return Arrival(location: collection.location, selection: selection, scroll: nil)
        }
        let location = collection.location
        return Arrival(location: location, selection: collection.history.selection(for: location),
                       scroll: collection.history.scroll(for: location))
    }

    public func requestImages(_ ids: [String], visible: Int, width: CGFloat, coverWidth: CGFloat? = nil) {
        guard phase == .visible else { return }
        images.update(ids, visible: visible, width: width, coverWidth: coverWidth,
                      contains: { collection.index(of: $0) != nil })
    }

    public func rememberViewport(_ anchor: BrowserAnchor?, offset: Double) {
        guard phase != .closed, offset.isFinite else { return }
        self.anchor = anchor
        scrollOffset = max(0, offset)
    }

    /// Keep a live listing across temporary occlusion. Reopening must issue fresh demand
    /// even when the visible IDs and dimensions are unchanged.
    @discardableResult
    public func transition(to next: Phase) -> Bool {
        guard phase != .closed, next != phase else { return false }
        phase = next
        revision &+= 1
        if next == .closed {
            listings.cancel()
            collection.invalidateOrder()
            sidebar.cancelPendingLoads()
        }
        images.setSuspended(next != .visible)
        if next == .closed { images.deliver = nil }
        return true
    }
}
