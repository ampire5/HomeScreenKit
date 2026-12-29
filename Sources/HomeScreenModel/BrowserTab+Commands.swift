import Foundation

extension BrowserTab {
    /// Browser-only hosts can apply the same commands as a native card without
    /// retaining a view. The host chooses how to open containers and media.
    @discardableResult
    public func perform(_ command: BrowserCardCommand, id: String,
                        selectionChanged: () -> Void,
                        open: (BrowserEntry, HomeClick) -> Void) -> Bool {
        guard phase == .visible, let index = collection.index(of: id),
              index >= collection.visibleStart else { return false }
        let entry = collection.entries[index]
        let location = collection.location
        if let action = command.selection {
            let previous = collection.selection.revision
            guard collection.select(action, id: id) else { return false }
            if previous != collection.selection.revision { selectionChanged() }
        }
        if let destination = command.open {
            guard phase == .visible, collection.location == location,
                  let current = collection.index(of: id), current >= collection.visibleStart,
                  collection.entries[current].url == entry.url else { return false }
            open(collection.entries[current], destination)
        }
        return true
    }

    /// Reuse the installed source subscription and the latest listing. A sort
    /// or filter change invalidates obsolete snapshots in BrowserCollection.
    public func rearrange(sort key: BrowserSort.Key? = nil, filter: BrowserFilter? = nil,
                          info: BrowserCollection.Options = .init(),
                          changed: @escaping @MainActor () -> Void) {
        guard phase != .closed else { return }
        if let key { _ = collection.chooseSort(key) }
        if let filter { collection.filter = filter }
        guard let input = collection.listing, let sort = collection.shownSort else { return }
        collection.submit(input, sort: sort, info: info) { [weak self] snapshot in
            guard let self, self.phase != .closed else { return }
            self.collection.install(snapshot)
            changed()
        }
    }
}
