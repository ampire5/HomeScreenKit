import Foundation

/// Owns the search request and results for one sidebar. A parked sidebar keeps
/// its results and restarts only a request that was in flight when it parked.
@MainActor public final class SidebarSearch {
    public enum Scope: Sendable {
        case local, indexed
    }

    public enum IndexedSortField: Sendable {
        case name, path, dateModified, size
    }

    public struct IndexedFolder: Sendable, Equatable {
        public let url: URL
        public let bytes: UInt64?

        public init(_ url: URL, bytes: UInt64? = nil) {
            self.url = url
            self.bytes = bytes
        }
    }

    public typealias FolderLookup = @MainActor (String, IndexedSortField, Bool) async throws -> [IndexedFolder]
    public typealias IndexedLookup = @MainActor (String, IndexedSortField, Bool) async throws -> [URL]

    public private(set) var query = ""
    public private(set) var scope: Scope = .local
    public private(set) var requestID = 0
    public private(set) var matches: [URL] = []
    public private(set) var hasIssue = false
    public var isSearching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    public var isBusy: Bool { task != nil }

    private let presentation: () -> SidebarPresentation?
    private let indexedLookup: IndexedLookup
    private let debounce: (Scope) async throws -> Void
    private let didChange: () -> Void
    private var order = "rank"
    private var ascending = true
    private var isPaused = false
    private var needsLookup = false
    private(set) var task: Task<Void, Never>?

    public convenience init(presentation: @escaping () -> SidebarPresentation?,
                            indexedLookup: @escaping IndexedLookup, didChange: @escaping () -> Void) {
        self.init(presentation: presentation, indexedLookup: indexedLookup, debounce: { scope in
            try await Task.sleep(for: .milliseconds(scope == .indexed ? 150 : 50))
        }, didChange: didChange)
    }

    init(presentation: @escaping () -> SidebarPresentation?, indexedLookup: @escaping IndexedLookup,
         debounce: @escaping (Scope) async throws -> Void, didChange: @escaping () -> Void) {
        self.presentation = presentation
        self.indexedLookup = indexedLookup
        self.debounce = debounce
        self.didChange = didChange
    }

    public func submit(_ text: String, scope: Scope, requestID: Int, order: String?, ascending: Bool) {
        cancel()
        query = String(text.prefix(256))
        self.scope = scope
        self.requestID = requestID
        self.order = order ?? (scope == .indexed ? "name" : "rank")
        self.ascending = ascending
        matches = []
        hasIssue = false
        needsLookup = isSearching
        startIfNeeded()
        didChange()
    }

    public func clear() {
        submit("", scope: .local, requestID: 0, order: nil, ascending: true)
    }

    public func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused
        if paused { cancel() } else { startIfNeeded() }
        didChange()
    }

    private func cancel() {
        task?.cancel()
        task = nil
    }

    private func startIfNeeded() {
        guard !isPaused, needsLookup else { return }
        task = Task { [weak self, query, scope, order, ascending, presentation, indexedLookup, debounce] in
            let results: [URL]
            let failed: Bool
            do {
                try await debounce(scope)
                try Task.checkCancellation()
                switch scope {
                case .indexed:
                    let field: IndexedSortField = switch order {
                    case "date": .dateModified
                    case "path": .path
                    case "size": .size
                    default: .name
                    }
                    results = try await indexedLookup(query, field, ascending)
                case .local:
                    let snapshot = presentation()
                    let lookup = Task.detached(priority: .userInitiated) {
                        snapshot?.searchFolders(query, order: FolderSearchOrder(rawValue: order) ?? .rank,
                                                ascending: ascending) ?? []
                    }
                    results = await withTaskCancellationHandler { await lookup.value } onCancel: { lookup.cancel() }
                }
                failed = false
            } catch {
                results = []
                failed = true
            }
            guard !Task.isCancelled, let self else { return }
            matches = Array(results.prefix(100))
            hasIssue = failed
            needsLookup = false
            task = nil
            didChange()
        }
    }
}
