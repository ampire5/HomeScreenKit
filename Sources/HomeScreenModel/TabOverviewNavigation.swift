import Foundation

/// Shared tab overview rules for a host's stable tab IDs and live order.
public enum TabOverviewNavigation<ID: Hashable> {
    /// Keeps the input order. Each whitespace-separated word can match a different part of a tab's search text.
    public static func filtered(ids: [ID], query: String, searchText: (ID) -> String?) -> [ID] {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return ids }
        return ids.filter { id in
            guard let text = searchText(id) else { return false }
            return words.allSatisfy {
                text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil
            }
        }
    }

    /// Preserves the focused tab when present, then falls back to the current or first visible tab.
    public static func focus(in ids: [ID], keeping previous: ID?, current: ID?) -> ID? {
        if let previous, ids.contains(previous) { return previous }
        if let current, ids.contains(current) { return current }
        return ids.first
    }

    public enum Move: Sendable { case left, right, up, down }

    public static func move(_ direction: Move, from focused: ID?, in ids: [ID], columns: Int) -> ID? {
        guard let focused, let index = ids.firstIndex(of: focused) else { return ids.first }
        let columns = max(1, columns)
        let destination: Int
        switch direction {
        case .left: destination = max(0, index - 1)
        case .right: destination = min(ids.count - 1, index + 1)
        case .up: destination = index >= columns ? index - columns : index
        case .down:
            let nextRow = index / columns + 1
            destination = nextRow <= (ids.count - 1) / columns ? min(ids.count - 1, index + columns) : index
        }
        return ids[destination]
    }

    /// Places pinned tabs first while retaining the input order within each group.
    public static func grouped(_ ids: [ID], pinned: Set<ID>) -> [ID] {
        ids.filter { pinned.contains($0) } + ids.filter { !pinned.contains($0) }
    }

    /// Checks the proposed gap in the original order, including the gap after the last tab.
    public static func canMove(_ id: ID, toGap gap: Int, in ids: [ID], pinned: Set<ID>) -> Bool {
        moveIndices(id, toGap: gap, in: ids, pinned: pinned) != nil
    }

    /// Applies a nontrivial move within the tab's pin group.
    public static func moving(_ id: ID, toGap gap: Int, in ids: [ID], pinned: Set<ID>) -> [ID]? {
        guard let (source, destination) = moveIndices(id, toGap: gap, in: ids, pinned: pinned) else { return nil }
        var moved = ids
        moved.remove(at: source)
        moved.insert(id, at: destination)
        return moved
    }

    private static func moveIndices(_ id: ID, toGap gap: Int, in ids: [ID], pinned: Set<ID>) -> (Int, Int)? {
        guard let source = ids.firstIndex(of: id), (0...ids.count).contains(gap),
              gap != source, gap != source + 1 else { return nil }
        let destination = gap > source ? gap - 1 : gap
        guard pinned.contains(id) == pinned.contains(ids[destination]) else { return nil }
        return (source, destination)
    }
}
