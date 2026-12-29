import Darwin
import EverythingCore
import EverythingSearchUI
import Foundation
import HomeScreenModel

/// Query only on explicit indexed search. The server sorts before applying its page limit.
public enum IndexedFolderSearch {
    private static let api = EverythingAPI()
    enum Failure: Error { case noConnection, noShare }

    static func sort(_ field: SidebarSearch.IndexedSortField, ascending: Bool) -> SearchSort {
        let key = switch field {
        case .name: "name"
        case .path: "path"
        case .dateModified: "date_modified"
        case .size: "size"
        }
        return SearchSort(field: key, ascending: ascending)
    }

    public static func folders(_ text: String, _ field: SidebarSearch.IndexedSortField,
                               _ ascending: Bool) async throws -> [SidebarSearch.IndexedFolder] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        guard await SavedEverythingConnection.isConfigured() else { throw Failure.noConnection }
        try Task.checkCancellation()
        let settings = try await SavedEverythingConnection.load()
        try Task.checkCancellation()
        let page = try await api.search(server: settings.server, login: settings.login, password: settings.password,
                                        query: SearchScope(kind: .folders).expression(for: query),
                                        sort: sort(field, ascending: ascending), offset: 0)
        try Task.checkCancellation()
        let results = resolve(page.results, mappings: settings.mappings, shares: mountedShares())
        try Task.checkCancellation()
        if results.isEmpty && !page.results.isEmpty { throw Failure.noShare }
        return results
    }

    static func resolve(_ results: [SearchResult], mappings: [PathMapping],
                        shares: [(point: String, remote: String)]) -> [SidebarSearch.IndexedFolder] {
        var seen = Set<URL>()
        var folders: [SidebarSearch.IndexedFolder] = []
        for result in results where result.type == "folder" {
            if Task.isCancelled { break }
            let path = result.windowsPath
            // A disconnected nested share must never fall through to a parent mapping.
            guard let rule = PathResolver.resolve(path, mappings: mappings)?.mapping,
                  let mounted = shares.lazy.compactMap({ rule.mounted(at: $0.point, remoteURL: $0.remote) }).first,
                  let local = PathResolver.resolve(path, mappings: [mounted])?.localURL,
                  seen.insert(local).inserted else { continue }
            folders.append(.init(local, bytes: result.size))
        }
        return folders
    }

    /// Read the local mount table once. Never ask an individual share to enumerate or stat results.
    private static func mountedShares() -> [(point: String, remote: String)] {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return [] }
        var entries = Array(repeating: statfs(), count: Int(count) + 8)
        let written = entries.withUnsafeMutableBufferPointer {
            getfsstat($0.baseAddress, Int32($0.count * MemoryLayout<statfs>.stride), MNT_NOWAIT)
        }
        func string<T>(_ value: T) -> String {
            withUnsafeBytes(of: value) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
        return entries.prefix(max(0, Int(written))).compactMap { entry in
            guard string(entry.f_fstypename) == "smbfs",
                  var remote = URLComponents(string: "smb:" + string(entry.f_mntfromname)) else { return nil }
            remote.user = nil
            remote.password = nil
            guard let url = remote.url else { return nil }
            return (string(entry.f_mntonname), url.absoluteString)
        }
    }
}
