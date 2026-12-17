import Foundation
import HomeScreenModel

extension URL {
    fileprivate var favoriteDragIdentity: String { String(hashValue) }
}

extension SidebarPresentation {
    func favoriteDragIdentity(at index: Int) -> String? {
        favoriteFolder(at: index)?.favoriteDragIdentity
    }

    func favoriteFolder(at index: Int) -> URL? {
        guard root(at: index)?.sectionID == HomeSidebarSection.favoritesID,
              case .row(let row, 0, _, _) = line(at: index),
              case .folder(let folder) = row.location else { return nil }
        return folder
    }
}

extension BrowserGridBridge {
    /// Resolve a drag from the displayed Favorites roots into the native persistence command.
    public func sidebarFavoriteMove(_ message: [String: Any], revision: Int) -> (folder: URL, before: URL?)? {
        let sidebar = tab.sidebar
        let presentation = sidebar.presentation
        guard tab.phase == .visible, message["action"] as? String == "moveFavorite",
              message["rev"] as? Int == revision,
              let source = message["i"] as? Int, let anchor = message["anchor"] as? Int,
              let after = message["after"] as? Bool,
              let folder = presentation.favoriteFolder(at: source),
              let target = presentation.favoriteFolder(at: anchor),
              folder.favoriteDragIdentity == message["favoriteID"] as? String,
              target.favoriteDragIdentity == message["anchorID"] as? String,
              folder != target else { return nil }

        let favorites: [URL] = sidebar.sections.first { $0.id == HomeSidebarSection.favoritesID }?.rows.compactMap {
            if case .folder(let folder) = $0.location { return folder }
            return nil as URL?
        } ?? []
        guard let from = favorites.firstIndex(of: folder), let to = favorites.firstIndex(of: target) else { return nil }
        let insertion = to + (after ? 1 : 0)
        guard insertion != from, insertion != from + 1 else { return nil }
        return (folder, favorites.indices.contains(insertion) ? favorites[insertion] : nil)
    }
}
