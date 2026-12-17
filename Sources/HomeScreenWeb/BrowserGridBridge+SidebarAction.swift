import Foundation
import HomeScreenModel

extension BrowserGridBridge {
    /// Resolve commands against the current sidebar revision. The host opens the returned
    /// destination. Expansion and folding update the tab's sidebar in place.
    public func sidebarAction(_ message: [String: Any], revision: Int,
                              searchResults: [URL]? = nil) -> SidebarNavigation.Destination? {
        guard tab.phase == .visible, message["rev"] as? Int == revision,
              let index = message["i"] as? Int, let action = message["action"] as? String else { return nil }

        if let searchResults {
            guard searchResults.indices.contains(index) else { return nil }
            let url = searchResults[index]
            switch action {
            case "open": return .here(.folder(url), nil)
            case "newTab": return .newTab(url)
            default: return nil
            }
        }

        switch action {
        case "open": return tab.sidebar.perform(.open, at: index)
        case "newTab": return tab.sidebar.perform(.newTab, at: index)
        case "toggle": return tab.sidebar.perform(.toggle, at: index)
        case "fold": tab.sidebar.foldAll()
        default: break
        }
        return nil
    }
}
