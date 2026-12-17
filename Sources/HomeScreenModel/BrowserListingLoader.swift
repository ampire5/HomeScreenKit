import Foundation

/// Consumes one location's stream on the main actor and suppresses replies from superseded requests.
@MainActor public final class BrowserListingLoader {
    private var generation = 0
    private var task: Task<Void, Never>?

    public init() {}

    deinit { task?.cancel() }

    /// The current stream is still open, even if it has already delivered a complete listing.
    public var isListing: Bool { task != nil }

    /// A recursive walk never reuses a direct folder snapshot.
    public func cachedListing(from source: BrowserListingSource, at location: BrowserLocation,
                              recursive: Bool) -> BrowserListing? {
        guard !recursive, let cached = source.lastListing(for: location), cached.complete else { return nil }
        return cached
    }

    public func subscribe(from source: BrowserListingSource, at location: BrowserLocation, recursive: Bool,
                          onListing: @escaping @MainActor (BrowserListing) -> Void,
                          onCompletion: @escaping @MainActor (Result<Void, Error>) -> Void) {
        cancel()
        let stream: AsyncThrowingStream<BrowserListing, Error>
        if recursive, case .folder(let folder) = location {
            stream = source.listRecursively(in: folder)
        } else {
            stream = source.list(location)
        }
        consume(stream, onListing: onListing, onCompletion: onCompletion)
    }

    /// Replaces the current subscription. Cancellation delivers no terminal callback.
    public func subscribe(
        to stream: AsyncThrowingStream<BrowserListing, Error>,
        onListing: @escaping @MainActor (BrowserListing) -> Void,
        onCompletion: @escaping @MainActor (Result<Void, Error>) -> Void
    ) {
        cancel()
        consume(stream, onListing: onListing, onCompletion: onCompletion)
    }

    private func consume(_ stream: AsyncThrowingStream<BrowserListing, Error>,
                         onListing: @escaping @MainActor (BrowserListing) -> Void,
                         onCompletion: @escaping @MainActor (Result<Void, Error>) -> Void) {
        let generation = generation
        task = Task { @MainActor [weak self] in
            do {
                for try await listing in stream {
                    guard self?.generation == generation, !Task.isCancelled else { return }
                    onListing(listing)
                }
                self?.finish(.success(()), generation: generation, onCompletion: onCompletion)
            } catch {
                self?.finish(.failure(error), generation: generation, onCompletion: onCompletion)
            }
        }
    }

    /// Ends the current subscription and invalidates any queued delivery.
    public func cancel() {
        generation += 1
        task?.cancel()
        task = nil
    }

    private func finish(
        _ result: Result<Void, Error>,
        generation: Int,
        onCompletion: @MainActor (Result<Void, Error>) -> Void
    ) {
        guard self.generation == generation, !Task.isCancelled else { return }
        task = nil
        onCompletion(result)
    }
}
