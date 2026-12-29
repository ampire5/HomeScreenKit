import Foundation

extension BrowserTab {
    /// Select the basename for files and the entire name for containers, in UTF-16 units.
    package static func renameRange(for name: String, isFile: Bool) -> NSRange {
        let full = (name as NSString).length
        let ext = isFile ? (name as NSString).pathExtension : ""
        let base = ext.isEmpty ? full : full - (ext as NSString).length - 1
        return NSRange(location: 0, length: max(0, base))
    }

    /// The editor can open only for a single actionable, renameable selection.
    public func pilotRenameTarget() -> (entry: BrowserEntry, index: Int, selectionLength: Int)? {
        guard phase == .visible, collection.visibleSelectionCount == 1,
              let index = collection.selection.actionableIndex(indexByID: collection.indexByID,
                                                              visibleFrom: collection.visibleStart) else { return nil }
        let entry = cards.withLatestFacts(collection.entries[index])
        guard entry.canRename else { return nil }
        let range = Self.renameRange(for: entry.name, isFile: entry.kind == .file)
        return (entry, index, range.length)
    }

    /// Resolve the browser's ID against the current selection before calling the host.
    /// The returned listing can be presented without overriding a newer user selection.
    public func commitPilotRename(id: String, revision: Int, name: String,
                                  rename: (BrowserEntry, String) async throws -> BrowserEntry) async throws
        -> (listing: BrowserListing, selecting: String?)? {
        guard revision == collection.selection.revision, let target = pilotRenameTarget(),
              target.entry.id == id else { throw CancellationError() }
        guard name != target.entry.name else { return nil }
        let location = collection.location
        let lifetime = listingLifetime
        let renamed = try await rename(target.entry, name)
        guard phase != .closed, collection.location == location, listingLifetime == lifetime,
              var listing = collection.listing else { return nil }
        let selecting = revision == collection.selection.revision ? renamed.id : nil
        if let index = listing.entries.firstIndex(where: { $0.id == id && $0.url == target.entry.url }) {
            if renamed.id != id && listing.entries.contains(where: { $0.id == renamed.id }) {
                listing.entries.remove(at: index)
            } else {
                listing.entries[index] = renamed
            }
        } else if !listing.entries.contains(where: { $0.id == renamed.id }) {
            return nil
        }
        return (listing, selecting)
    }

    /// Install a local rename for a host without a native presentation adapter.
    public func presentPilotRename(_ result: (listing: BrowserListing, selecting: String?),
                                   info: BrowserCollection.Options = .init(),
                                   changed: @escaping @MainActor () -> Void) {
        guard let change = receive(result.listing, fromStream: false),
              let sort = collection.shownSort else { return }
        let revision = collection.selection.revision
        collection.submit(change.input, sort: sort, info: info) { [weak self] snapshot in
            guard let self, self.phase != .closed else { return }
            self.collection.install(snapshot, selecting: self.collection.selection.revision == revision ? result.selecting : nil)
            changed()
        }
    }
}
