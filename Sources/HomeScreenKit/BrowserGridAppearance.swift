import Foundation
import HomeScreenModel

/// The host resolves persistence. A page sends one changed value, never its entire local state.
public struct BrowserGridAppearance: Equatable, Sendable {
    public var style: GridStyle
    public var names: GridNames
    public var metadata: Bool
    public var folderStyle: CardStyle

    public init(style: GridStyle, names: GridNames, metadata: Bool, folderStyle: CardStyle = .posters) {
        self.style = style
        self.names = names
        self.metadata = metadata
        self.folderStyle = folderStyle
    }

    public var message: [String: Any] {
        ["style": style.rawValue, "names": names.rawValue, "metadata": metadata,
         "folderStyle": folderStyle.rawValue, "namesBelowFrom": Double(GridMetrics().namesBelowFrom)]
    }

    public enum Change: Equatable, Sendable {
        case style(GridStyle)
        case names(GridNames)
        case metadata(Bool)
    }

    public static func change(_ message: [String: Any], place: Int) -> Change? {
        guard message["place"] as? Int == place, let value = message["value"] as? String else { return nil }
        switch message["field"] as? String {
        case "style": return GridStyle(rawValue: value).map(Change.style)
        case "names": return GridNames(rawValue: value).map(Change.names)
        case "metadata": return Bool(value).map(Change.metadata)
        default: return nil
        }
    }
}
