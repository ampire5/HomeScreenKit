import Foundation

/// Per-tab navigation. The host provides folder contents and handles destinations.
/// Exploring another branch leaves the current collection alone.
@MainActor public final class SidebarNavigation {
    public enum Action { case open, newTab, toggle }
    public enum Destination: Equatable {
        case here(BrowserLocation, SidebarTree.Root?)
        case newTab(URL)
    }

    private var tree = SidebarTree(sections: [])
    public private(set) var presentation = SidebarPresentation(tree: SidebarTree(sections: []))
    public var onChange: (() -> Void)?
    public var folders: (@MainActor (URL) async throws -> [BrowserEntry])?
    public var searchEnabled = false { didSet { if oldValue != searchEnabled { publish() } } }
    public var options: SidebarTree.Options {
        get { tree.options }
        set { tree.options = newValue; publish() }
    }
    public var sections: [HomeSidebarSection] { tree.sections }
    public var loadingFolders: Set<String> { tree.loadingPaths }

    package var hasPendingFollow: Bool { pending != nil }
    private var pending: (location: BrowserLocation, folders: [URL])?
    private var followTask: Task<Void, Never>?
    private var following: URL?
    private var generation = 0
    private var expansions: [URL: Task<Void, Never>] = [:]

    public init() {}

    private func publish() {
        presentation = SidebarPresentation(tree: tree, searchEnabled: searchEnabled)
        onChange?()
    }

    public func setSections(_ sections: [HomeSidebarSection], at location: BrowserLocation) {
        tree.setSections(sections)
        let unknown = tree.follow(location)
        if followTask == nil, !unknown.isEmpty { pending = (location, unknown) }
        publish()
    }

    public func follow(_ location: BrowserLocation, root: SidebarTree.Root? = nil) {
        generation &+= 1
        followTask?.cancel()
        followTask = nil
        if let following { tree.setLoading(false, of: following) }
        following = nil
        pending = (location, tree.follow(location, preferredRoot: root))
        publish()
    }

    /// The displayed listing supplies its own children. Ask for unknown ancestors
    /// only after that listing arrives. A recursive listing cannot supply direct children.
    public func listingComplete(_ location: BrowserLocation, entries: [BrowserEntry], recursive: Bool) {
        if !recursive, case .folder(let folder) = location {
            expansions.removeValue(forKey: folder)?.cancel()
            tree.setChildren(entries, of: folder)
            publish()
        }
        guard let pending, pending.location == location else { return }
        self.pending = nil
        let unknown = pending.folders.filter { !tree.isListed($0) }
        guard !unknown.isEmpty, let folders else { return }
        let token = generation
        followTask = Task { [weak self] in
            defer { if self?.generation == token { self?.followTask = nil } }
            for folder in unknown {
                guard !Task.isCancelled, self?.generation == token else { return }
                if self?.tree.isListed(folder) == true || self?.expansions[folder] != nil { continue }
                self?.following = folder
                self?.tree.setLoading(true, of: folder)
                self?.publish()
                let result = try? await folders(folder)
                guard let self, generation == token, !Task.isCancelled else { return }
                following = nil
                finish(folder, result)
            }
        }
    }

    private func finish(_ folder: URL, _ result: [BrowserEntry]?) {
        if let result { tree.setChildren(result, of: folder) }
        else { tree.setLoading(false, of: folder) }
        publish()
    }

    public func refresh(_ entries: [BrowserEntry], in folder: URL) {
        guard tree.isListed(folder) else { return }
        finish(folder, entries)
    }

    public func expand(_ folder: URL) {
        let needed = tree.expand(folder)
        publish()
        guard needed, expansions[folder] == nil, folder != following else { return }
        guard let folders else { finish(folder, nil); return }
        expansions[folder] = Task { [weak self] in
            let result = try? await folders(folder)
            guard !Task.isCancelled, let self else { return }
            expansions[folder] = nil
            finish(folder, result)
        }
    }

    package func cancelPendingLoads() {
        generation &+= 1
        pending = nil
        followTask?.cancel()
        followTask = nil
        if let following { tree.setLoading(false, of: following) }
        following = nil
        for (folder, task) in expansions {
            task.cancel()
            tree.setLoading(false, of: folder)
        }
        expansions.removeAll()
        folders = nil
        onChange = nil
        presentation = SidebarPresentation(tree: tree, searchEnabled: searchEnabled)
    }

    public func collapse(_ folder: URL) { tree.collapse(folder); publish() }
    public func toggleSection(_ id: String) { tree.toggleSection(id); publish() }
    public func foldAll() {
        for case .row(let row, _, true, _) in presentation.lines {
            if case .folder(let url) = row.location { tree.collapse(url) }
        }
        publish()
    }

    public func perform(_ action: Action, at index: Int) -> Destination? {
        guard let line = presentation.line(at: index) else { return nil }
        switch line {
        case .heading(let section, _, _):
            if action != .newTab { toggleSection(section) }
        case .row(let row, _, let expanded, _):
            let root = presentation.root(at: index)
            switch action {
            case .toggle:
                guard row.expandable, case .folder(let folder) = row.location else { return nil }
                if expanded { collapse(folder) } else { expand(folder) }
            case .open:
                guard !row.isDimmed || root?.sectionID != HomeSidebarSection.favoritesID else { return nil }
                return .here(row.location, root)
            case .newTab:
                guard row.expandable, !row.isDimmed, case .folder(let folder) = row.location else { return nil }
                return .newTab(folder)
            }
        }
        return nil
    }
}
