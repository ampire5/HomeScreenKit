import HomeScreenModel

extension BrowserGridBridge {
    /// Resolve a bounded segment of the renderer's directional path, including offscreen slots.
    public func keyboardDestination(_ message: [String: Any], place: Int, keyboardFocused: Bool,
                                    firstVisibleIndex: Int, isUnavailable: (BrowserEntry) -> Bool) -> [String: Any]? {
        let entries = tab.collection.entries
        guard tab.phase == .visible, keyboardFocused, message["gen"] as? Int == generation,
              message["place"] as? Int == place, let indices = message["indices"] as? [Int],
              (1...64).contains(indices.count),
              indices.allSatisfy({ $0 >= firstVisibleIndex && entries.indices.contains($0) }) else { return nil }
        return ["i": indices.first(where: { !isUnavailable(entries[$0]) }) ?? -1]
    }
}
