import AppKit

/// The items of the browser's `NSToolbar`, with the order a narrow window hides them in.
enum HomeToolbarItem: CaseIterable {
    case title, home, history, path, aspect, filter, sort, zoom, progress, previews, details, cards, recursive, search, inspector

    var identifier: NSToolbarItem.Identifier {
        switch self {
        case .title: .init("home.title")
        case .home: .init("home.start")
        case .history: .init("home.history")
        case .path: .init("home.path")
        case .aspect: .init("home.aspect")
        case .filter: .init("home.filter")
        case .sort: .init("home.sort")
        case .zoom: .init("home.zoom")
        case .progress: .init("home.progress")
        case .details: .init("home.details")
        case .previews: .init("home.previews")
        case .cards: .init("home.cards")
        case .recursive: .init("home.recursive")
        case .search: .init("home.search")
        case .inspector: .init("home.inspector")
        }
    }

    var priority: Int {
        switch self {
        case .title: 1000
        case .cards: -250
        case .recursive: -80
        case .aspect: -100
        case .sort: -90
        case .details: 990
        case .previews: 1002
        case .filter: 900
        case .history: 0
        case .home: 10
        case .path: 50
        case .progress: 80
        case .search: 100
        case .inspector: 950
        case .zoom: 300
        }
    }

    /// As Finder's: the buttons first, then the title, so a long name takes the room up to the filter and moves none of
    /// them; the card size on the right, beside the card styles.
    static let browserOrder: [NSToolbarItem.Identifier] =
        [.flexibleSpace, .toggleSidebar, .sidebarTrackingSeparator] + [HomeToolbarItem.home, .history, .path, .title].map(\.identifier)
        + [.flexibleSpace, HomeToolbarItem.filter.identifier, .flexibleSpace]
        + [HomeToolbarItem.sort, .aspect, .progress, .previews, .details, .zoom, .cards, .recursive, .search, .inspector].map(\.identifier)
}
