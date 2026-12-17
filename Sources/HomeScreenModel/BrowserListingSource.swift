import Foundation

/// A host's in-memory snapshots and asynchronous listing streams. No rendering dependencies.
@MainActor public protocol BrowserListingSource: AnyObject {
    /// A location's listings, as they come: the places, a folder, or a list source; the browser stops iterating when it
    /// leaves the location.
    func list(_ location: BrowserLocation) -> AsyncThrowingStream<BrowserListing, Error>
    /// The flattened files in a folder, when the host supports recursive browsing.
    func supportsRecursiveListing(in folder: URL) -> Bool
    func listRecursively(in folder: URL) -> AsyncThrowingStream<BrowserListing, Error>
    /// The listing of `location` the source kept from an earlier visit (complete), at once: the browser draws it in the
    /// same turn as the move, before `list`'s stream has delivered anything (that stream's first copy of it changes
    /// nothing). Nil when none is kept (the default).
    func lastListing(for location: BrowserLocation) -> BrowserListing?
    /// The folders and archives in `folder` (names are enough), for the path's sibling menus and the sidebar's tree: from
    /// the source's cache when it has the listing, so the menu fills at once. Throws when the folder could not be
    /// listed (a share's error): the tree then leaves it unlisted, to be asked again, not empty for good.
    func folders(in folder: URL) async throws -> [BrowserEntry]
}

public extension BrowserListingSource {
    func supportsRecursiveListing(in folder: URL) -> Bool { false }
    func listRecursively(in folder: URL) -> AsyncThrowingStream<BrowserListing, Error> {
        AsyncThrowingStream { $0.finish() }
    }
    func lastListing(for location: BrowserLocation) -> BrowserListing? { nil }
}
