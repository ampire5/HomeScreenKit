import Foundation

/// Tracks the image requests for a bounded browser viewport.
@MainActor
public final class BrowserImageDemand {
    public struct Request: Equatable, Sendable {
        public let ids: [String]
        public let visibleCount: Int
        public let width: CGFloat
        public let coverWidth: CGFloat
    }

    // Existing pilot transport limits on reported IDs and slot width.
    private static let maximumIDs = 512
    private static let maximumWidth: CGFloat = 4096

    public private(set) var request = Request(ids: [], visibleCount: 0, width: 0, coverWidth: 0)
    private var liveIDs: Set<String> = []
    public var deliver: ((Request) -> Void)?
    private var isCurrent = false
    private var isSuspended = false

    public init() {}

    public var visibleIDs: [String] { Array(request.ids.prefix(request.visibleCount)) }

    public func contains(_ id: String) -> Bool { liveIDs.contains(id) }

    /// The visible prefix is considered first, so an ID repeated in preload remains visible.
    public func update(
        _ ids: [String], visible: Int, width: CGFloat, coverWidth: CGFloat? = nil,
        contains isListed: (String) -> Bool
    ) {
        guard !isSuspended, width.isFinite, width > 0 else { return }
        let limit = min(ids.count, Self.maximumIDs)
        let visible = min(max(0, visible), limit)
        var seen = Set<String>()
        let prefix = ids.prefix(limit)
        let shown = prefix.prefix(visible).filter { isListed($0) && seen.insert($0).inserted }
        let buffered = prefix.dropFirst(visible).filter { isListed($0) && seen.insert($0).inserted }
        let width = min(width, Self.maximumWidth).rounded(.up)
        let cover = coverWidth.flatMap { $0.isFinite && $0 > 0 ? min($0, Self.maximumWidth).rounded(.up) : nil } ?? width
        let next = Request(ids: shown + buffered, visibleCount: shown.count, width: width, coverWidth: cover)
        guard !isCurrent || next != request else { return }
        request = next
        liveIDs = seen
        isCurrent = true
        deliver?(next)
    }

    /// Keep the viewport, but send the next report again even when its IDs and dimensions match.
    public func invalidate() {
        isCurrent = false
    }

    public func setSuspended(_ suspended: Bool) {
        guard suspended != isSuspended else { return }
        isSuspended = suspended
        if suspended { clear() }
    }

    /// Drop live IDs before notifying the caller, retaining the last known dimensions.
    public func clear() {
        let hadDemand = !request.ids.isEmpty
        request = Request(ids: [], visibleCount: 0, width: request.width, coverWidth: request.coverWidth)
        liveIDs.removeAll()
        invalidate()
        if hadDemand { deliver?(request) }
    }
}
