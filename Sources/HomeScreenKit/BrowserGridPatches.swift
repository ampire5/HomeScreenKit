import Foundation

/// Coalesces updates to resident grid slots and submits one batch at a time for the current page.
@MainActor public final class BrowserGridPatches {
    private enum State: Equatable {
        case idle, scheduled(UInt64), sending(UInt64)
    }

    private let isReady: () -> Bool
    private let isResident: (Int) -> Bool
    private let send: (Set<Int>, @escaping () -> Void) -> Void
    private let afterDelay: (@escaping @MainActor @Sendable () -> Void) -> Void
    private var dirty: Set<Int> = []
    private var state = State.idle
    private var token: UInt64 = 0

    /// Call the completion on the main actor after sending or discarding a batch.
    public convenience init(isReady: @escaping () -> Bool, isResident: @escaping (Int) -> Bool,
                            send: @escaping (Set<Int>, @escaping () -> Void) -> Void) {
        self.init(isReady: isReady, isResident: isResident, send: send) { action in
            // Merge short JPEG bursts without waiting a full frame. See Loupe's 2026-12-13 Web File View measurements.
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(3), execute: action)
        }
    }

    init(isReady: @escaping () -> Bool, isResident: @escaping (Int) -> Bool,
         send: @escaping (Set<Int>, @escaping () -> Void) -> Void,
         afterDelay: @escaping (@escaping @MainActor @Sendable () -> Void) -> Void) {
        self.isReady = isReady
        self.isResident = isResident
        self.send = send
        self.afterDelay = afterDelay
    }

    public func mark(_ index: Int) {
        guard isResident(index) else { return }
        dirty.insert(index)
        schedule()
    }

    public func mark(contentsOf indices: some Sequence<Int>) {
        for index in indices where isResident(index) {
            dirty.insert(index)
        }
        schedule()
    }

    /// Discards pending updates outside the current grid window.
    public func trimToResident() {
        dirty = dirty.filter(isResident)
    }

    /// Also call this when a previously unavailable page can accept patches again.
    public func schedule() {
        guard state == .idle, !dirty.isEmpty, isReady() else { return }
        token &+= 1
        let expected = token
        state = .scheduled(expected)
        afterDelay { [weak self] in self?.flush(expected) }
    }

    /// Call on a page or slot-generation reset. Completions from before the reset no longer drain the queue.
    public func reset() {
        dirty.removeAll(keepingCapacity: true)
        state = .idle
    }

    private func flush(_ expected: UInt64) {
        guard state == .scheduled(expected) else { return }
        state = .idle
        guard isReady() else { return }
        trimToResident()
        guard !dirty.isEmpty else { return }

        let batch = dirty
        dirty.removeAll()
        state = .sending(expected)
        send(batch) { [weak self] in
            guard let self, self.state == .sending(expected) else { return }
            self.state = .idle
            self.schedule()
        }
    }
}
