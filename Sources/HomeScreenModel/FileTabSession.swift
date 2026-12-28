import Foundation

/// The File View tabs a host can save between launches. A tab without a folder or a source represents Places.
public struct FileTabSession: Codable, Equatable, Sendable {
    public struct Tab: Codable, Equatable, Sendable {
        public let id: UUID
        public let folder: URL?
        public let source: String?
        public let selection: String?
        public let anchor: BrowserAnchor?
        public let appearance: GridTabAppearance?

        public init(id: UUID, folder: URL?, selection: String?, anchor: BrowserAnchor?, appearance: GridTabAppearance? = nil, source: String? = nil) {
            self.id = id
            self.folder = folder
            self.source = source
            self.selection = selection
            self.anchor = anchor
            self.appearance = appearance
        }
    }

    public let version: Int
    public let tabs: [Tab]
    public let selectedID: UUID
    public let pinnedIDs: Set<UUID>

    public var pinsOnly: FileTabSession? {
        let kept = tabs.filter { pinnedIDs.contains($0.id) }
        guard let first = kept.first else { return nil }
        return FileTabSession(tabs: kept, selectedID: pinnedIDs.contains(selectedID) ? selectedID : first.id,
                              pinnedIDs: pinnedIDs)
    }

    public init(tabs: [Tab], selectedID: UUID, pinnedIDs: Set<UUID> = []) {
        version = 1
        self.pinnedIDs = pinnedIDs.intersection(tabs.map(\.id))
        self.tabs = tabs.filter { pinnedIDs.contains($0.id) } + tabs.filter { !pinnedIDs.contains($0.id) }
        self.selectedID = selectedID
    }

    package var isValid: Bool {
        let ids = Set(tabs.map(\.id))
        return ids.count == tabs.count && ids.contains(selectedID) && tabs.allSatisfy { $0.folder?.isFileURL ?? true }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        guard version == 1 else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: container,
                                                   debugDescription: "Unsupported File View session version")
        }
        let decoded = try container.decode([Tab].self, forKey: .tabs)
        let pins = try container.decodeIfPresent(Set<UUID>.self, forKey: .pinnedIDs) ?? []
        pinnedIDs = pins.intersection(decoded.map(\.id))
        tabs = decoded.filter { pins.contains($0.id) } + decoded.filter { !pins.contains($0.id) }
        selectedID = try container.decode(UUID.self, forKey: .selectedID)
        guard isValid else {
            throw DecodingError.dataCorruptedError(forKey: .tabs, in: container,
                                                   debugDescription: "Invalid File View tab set")
        }
    }
}
