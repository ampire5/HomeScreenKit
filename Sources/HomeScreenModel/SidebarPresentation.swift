import Foundation

/// A snapshot of the sidebar's visible tree and the loaded folders it can search.
public struct SidebarPresentation: Sendable {
    public struct Row: Equatable, Sendable {
        public enum Kind: String, Equatable, Sendable {
            case section, source, place, favorite, folder
        }

        public let index: Int
        public let name: String
        public let depth: Int
        public let isCurrent: Bool
        public let isExpanded: Bool
        public let isExpandable: Bool
        public let subtitle: String
        public let kind: Kind
        public let isDimmed: Bool
        public let isLoading: Bool
    }

    public struct Ancestor: Equatable, Sendable {
        public let index: Int
        public let name: String
    }

    private static let maximumReadCount = 512
    private static let maximumSearchResults = 100
    package let tree: SidebarTree
    private let treeIndices: [Int]?
    private let branchParents: [Int?]

    package let lines: [SidebarTree.Line]
    package let roots: [SidebarTree.Root?]
    package let sourceRows: [HomeSidebarRow]
    public let currentLine: Int?
    public var count: Int { lines.count }

    /// The Places and Favorites roots, including rows within collapsed sections.
    public var startRoots: (favorites: [HomeSidebarRow], places: [HomeSidebarRow]) {
        let favorites = tree.sections.first { $0.id == HomeSidebarSection.favoritesID }?.rows.prefix(100)
        let places = tree.sections.first { $0.id == "places" }?.rows.prefix(100)
        return (Array(favorites ?? []), Array(places ?? []))
    }

    public init(tree: SidebarTree, searchEnabled: Bool = false) {
        self.tree = tree
        let full = tree.presentation
        if searchEnabled {
            func isSource(_ row: HomeSidebarRow) -> Bool {
                if case .source = row.location { return true }
                return false
            }
            sourceRows = tree.sections.flatMap(\.rows).filter(isSource)
            let sourceSections = Set(tree.sections.filter { !$0.rows.isEmpty && $0.rows.allSatisfy(isSource) }.map(\.id))
            let kept = full.lines.indices.filter { index in
                switch full.lines[index] {
                case .heading(let section, _, _): return !sourceSections.contains(section)
                case .row(let row, _, _, _): return !isSource(row)
                }
            }
            treeIndices = kept
            lines = kept.map { full.lines[$0] }
            roots = kept.map { full.roots[$0] }
            currentLine = full.currentLine.flatMap { kept.firstIndex(of: $0) }
        } else {
            sourceRows = []
            treeIndices = nil
            lines = full.lines
            roots = full.roots
            currentLine = full.currentLine
        }

        var ancestors: [Int] = []
        branchParents = lines.enumerated().map { index, line in
            guard case .row(_, let depth, _, _) = line else {
                ancestors.removeAll(keepingCapacity: true)
                return nil
            }
            if ancestors.count > depth { ancestors.removeLast(ancestors.count - depth) }
            let parent = depth == 0 ? nil : ancestors.last
            ancestors.append(index)
            return parent
        }
    }

    public func line(at index: Int) -> SidebarTree.Line? {
        lines.indices.contains(index) ? lines[index] : nil
    }

    public func root(at index: Int) -> SidebarTree.Root? {
        roots.indices.contains(index) ? roots[index] : nil
    }

    package func move(_ key: SidebarTree.Key, from index: Int) -> SidebarTree.Move {
        guard let treeIndex = treeIndex(at: index) else { return .none }
        func isRow(_ index: Int) -> Bool {
            if case .row = lines[index] { return true }
            return false
        }
        switch key {
        case .up:
            return (0..<index).reversed().first(where: isRow).map { .select($0) } ?? .none
        case .down:
            return ((index + 1)..<lines.count).first(where: isRow).map { .select($0) } ?? .none
        case .left, .right, .open:
            let move = tree.move(key, from: treeIndex)
            guard case .select(let target) = move else { return move }
            return visibleIndex(forTreeIndex: target).map { .select($0) } ?? .none
        }
    }

    private func treeIndex(at index: Int) -> Int? {
        guard lines.indices.contains(index) else { return nil }
        return treeIndices?[index] ?? index
    }

    private func visibleIndex(forTreeIndex index: Int) -> Int? {
        if let treeIndices { return treeIndices.firstIndex(of: index) }
        return lines.indices.contains(index) ? index : nil
    }

    package func parentIndex(of index: Int) -> Int? {
        branchParents.indices.contains(index) ? branchParents[index] : nil
    }

    /// Ancestors in nearest-first order, capped at 512 rows.
    public func ancestors(of index: Int) -> [Ancestor] {
        var result: [Ancestor] = []
        var ancestor = parentIndex(of: index)
        while let index = ancestor, result.count < Self.maximumReadCount,
              case .row(let row, _, _, _) = lines[index] {
            result.append(Ancestor(index: index, name: row.title))
            ancestor = branchParents[index]
        }
        return result
    }

    /// A clamped range in display order, capped at 512 rows.
    public func rows(start: Int, count: Int) -> [Row] {
        guard count > 0 else { return [] }
        let start = min(max(0, start), self.count)
        let end = start + min(count, Self.maximumReadCount, self.count - start)
        return (start..<end).map { index in
            switch lines[index] {
            case .heading(_, let title, let collapsed):
                return Row(index: index, name: title, depth: 0, isCurrent: index == currentLine,
                           isExpanded: !collapsed, isExpandable: true, subtitle: "", kind: .section,
                           isDimmed: false, isLoading: false)
            case .row(let row, let depth, let expanded, let loading):
                let section = roots[index]?.sectionID
                let kind: Row.Kind
                switch row.location {
                case .source: kind = .source
                case .places: kind = .place
                case .folder:
                    if depth == 0, section == HomeSidebarSection.favoritesID { kind = .favorite }
                    else if depth == 0, section == "places" { kind = .place }
                    else { kind = .folder }
                }
                return Row(index: index, name: row.title, depth: depth, isCurrent: index == currentLine,
                           isExpanded: expanded, isExpandable: row.expandable, subtitle: row.locationHint ?? "",
                           kind: kind, isDimmed: row.isDimmed, isLoading: loading)
            }
        }
    }

    /// Search the loaded tree, including collapsed folders. Call off the main actor.
    public func searchFolders(_ query: String, order: FolderSearchOrder = .rank, ascending: Bool = true) -> [URL] {
        folderMatches(query, order: order, ascending: ascending).compactMap { match in
            guard case .folder(let url) = match.row.location else { return nil }
            return url
        }
    }

    package func folderMatches(_ query: String, under scope: [URL] = [],
                               order: FolderSearchOrder = .rank, ascending: Bool = true)
        -> [(row: HomeSidebarRow, root: SidebarTree.Root)] {
        tree.findFolders(query, under: scope, limit: Self.maximumSearchResults, order: order, ascending: ascending)
    }
}
